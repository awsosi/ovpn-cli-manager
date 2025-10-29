################################################################################
# modules/ServerConfig/ServerConfig.psm1
# OpenVPN Server Configuration Management
################################################################################

function Invoke-ServerCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('config', 'start', 'stop', 'restart', 'status', 'logs', 'setup-auto-crl')]
        [string]$SubCommand,
        
        [string[]]$Arguments,
        [switch]$Quickstart
    )

    switch ($SubCommand.ToLower()) {
        'config' {
            Set-ServerConfiguration -Arguments $Arguments -Quickstart:$Quickstart
        }
        'start' {
            Start-OpenVPNService
        }
        'stop' {
            Stop-OpenVPNService
        }
        'restart' {
            Restart-OpenVPNService
        }
        'status' {
            Get-OpenVPNServiceStatus
        }
        'logs' {
            $lineCount = if ($Arguments -and $Arguments -match '^\d+$') { [int]$Arguments } else { 50 }
            Show-OpenVPNLogs -Lines $lineCount
        }
        'setup-auto-crl' {
            Install-CRLScheduledTask
        }
    }
}

function Set-ServerConfiguration {
    [CmdletBinding()]
    param(
        [hashtable]$Config,
        [string[]]$Arguments,
        [switch]$Quickstart
    )

    if ($Arguments -contains '--show') {
        Show-ServerConfiguration
        return
    }
    
    # Parse arguments if provided
    if ($Arguments) {
        $Config = Convert-ServerArguments -Arguments $Arguments
    }
    
    if (-not $Config) {
        # Interactive configuration
        $Config = Get-InteractiveServerConfig
    }
    
    # Validate configuration
    Test-ServerConfiguration -Config $Config
    
    # Generate server.conf
    $configContent = New-ServerConfig -Config $Config -Quickstart:$Quickstart
    
    $configPath = Join-Path $Global:OVPN_CONFIG.ConfigPath "server.ovpn"
    $configContent | Out-File -FilePath $configPath -Encoding utf8
    
    Write-Host "`n[SUCCESS] Server configuration written to: $configPath" -ForegroundColor Green

    
    # Copy server config to auto-load directory
    try {
        $autoLoadDir = "C:\Program Files\OpenVPN\config-auto"
        if (-not (Test-Path $autoLoadDir)) {
            New-Item -Path $autoLoadDir -ItemType Directory -Force | Out-Null
        }
        
        $autoLoadConfig = Join-Path $autoLoadDir "server.ovpn"
        Copy-Item -Path $configPath -Destination $autoLoadConfig -Force
        Write-Host "[INFO] Server config copied to auto-load directory" -ForegroundColor Cyan
        Write-Host "       Location: $autoLoadConfig" -ForegroundColor Gray
    }
    catch {
        Write-Warning "Failed to copy config to auto-load directory: $_"
    }

    
    # Configure Windows Firewall
    Set-FirewallRules -Port $Config.Port -Protocol $Config.Protocol
    
    # Save configuration to database for later retrieval
    Save-ServerConfiguration -Config $Config
    
    Write-Host "[INFO] Start the server with: ovpn-mgmt.ps1 server start" -ForegroundColor Cyan
}

function Save-ServerConfiguration {
    [CmdletBinding()]
    param(
        [hashtable]$Config
    )

    try {
        $dbPath = $Global:OVPN_CONFIG.DatabasePath
        
        # Import PSSQLite if not already loaded
        if (-not (Get-Module -Name PSSQLite)) {
            Import-Module PSSQLite -ErrorAction Stop
        }

        # Convert arrays to comma-separated strings for easier storage
        $dnsString = $Config.DNS -join ','
        $routesString = if ($Config.PushRoutes) { $Config.PushRoutes -join ',' } else { '' }
        
        # Save each config item as a key-value pair
        $configItems = @{
            'hostname' = $Config.Hostname
            'port' = $Config.Port.ToString()
            'protocol' = $Config.Protocol
            'subnet' = $Config.Subnet
            'netmask' = $Config.Netmask
            'dns' = $dnsString
            'log_level' = $Config.LogLevel.ToString()
            'max_clients' = $Config.MaxClients.ToString()
            'push_routes' = $routesString
            'split_tunnel' = $Config.SplitTunnel.ToString()
            'compression' = $Config.Compression.ToString()
            'block_outside_dns' = $Config.BlockOutsideDNS.ToString()
        }
        
        foreach ($key in $configItems.Keys) {
            $upsertQuery = @"
INSERT INTO server_config (config_key, config_value, updated_at)
VALUES (@key, @value, datetime('now'))
ON CONFLICT(config_key) DO UPDATE SET 
    config_value = @value,
    updated_at = datetime('now');
"@
            
            $params = @{
                key = $key
                value = $configItems[$key]
            }
            
            Invoke-SqliteQuery -DataSource $dbPath -Query $upsertQuery -SqlParameters $params
        }
        
        Write-Host "[INFO] Server configuration saved to database" -ForegroundColor Gray
    }
    catch {
        Write-Warning "Failed to save server configuration to database: $_"
    }
}

function Get-ServerConfiguration {
    [CmdletBinding()]
    param()

    try {
        $dbPath = $Global:OVPN_CONFIG.DatabasePath
        
        if (-not (Test-Path $dbPath)) {
            return $null
        }
        
        # Import PSSQLite if not already loaded
        if (-not (Get-Module -Name PSSQLite)) {
            Import-Module PSSQLite -ErrorAction Stop
        }

        # Query all config items
        $query = "SELECT config_key, config_value FROM server_config;"
        $results = Invoke-SqliteQuery -DataSource $dbPath -Query $query
        
        if (-not $results) {
            return $null
        }
        
        # Convert results to hashtable
        $config = @{}
        foreach ($row in $results) {
            $config[$row.config_key] = $row.config_value
        }
        
        if ($config.Count -eq 0) {
            return $null
        }
        
        # Parse the configuration
        return @{
            Hostname = $config['hostname']
            Port = [int]$config['port']
            Protocol = $config['protocol']
            Subnet = $config['subnet']
            Netmask = $config['netmask']
            DNS = $config['dns'] -split ','
            LogLevel = [int]$config['log_level']
            MaxClients = [int]$config['max_clients']
            PushRoutes = if ($config['push_routes']) { $config['push_routes'] -split ',' } else { @() }
            SplitTunnel = [bool]::Parse($config['split_tunnel'])
            Compression = if ($config['compression']) { [bool]::Parse($config['compression']) } else { $false }
            BlockOutsideDNS = if ($config['block_outside_dns']) { [bool]::Parse($config['block_outside_dns']) } else { $false }
        }
    }
    catch {
        Write-Warning "Failed to retrieve server configuration: $_"
        return $null
    }
}

function New-ServerConfig {
    [CmdletBinding()]
    param(
        [hashtable]$Config,
        [switch]$Quickstart
    )

    $hostname = Get-ServerHostname
    $certPath = $Global:OVPN_CONFIG.CertPath
    
    # Build routing directives based on split tunnel setting
    $routingConfig = if ($Config.SplitTunnel) {
        @"
# Split Tunnel Configuration (only VPN subnet routed through VPN)
# Internet traffic uses client's default gateway
"@
    } else {
        @"
# Full Tunnel Configuration (all traffic routed through VPN)
push "redirect-gateway def1 bypass-dhcp"
"@
    }
    
    # FIX #2: Properly handle compression as boolean
    # Ensure $Config.Compression is actually boolean false, not string "no" or "false"
    $compressionEnabled = $false
    if ($Config.Compression -is [bool]) {
        $compressionEnabled = $Config.Compression
    } elseif ($Config.Compression -is [string]) {
        $compressionEnabled = ($Config.Compression -eq 'true' -or $Config.Compression -eq 'yes')
    }
    
    $compressionDirective = if ($compressionEnabled) {
        "compress lz4-v2`npush `"compress lz4-v2`""
    } else {
        "# Compression disabled"
    }
    
    $serverConf = @"
##############################################
# OpenVPN Server Configuration
# Server: $hostname
# Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
# Mode: $(if ($Config.SplitTunnel) { 'Split Tunnel' } else { 'Full Tunnel' })
##############################################

# Network Settings
port $($Config.Port)
proto $($Config.Protocol)
dev tun
topology subnet

# IP Pool
server $($Config.Subnet) $($Config.Netmask)
ifconfig-pool-persist ipp.txt

$routingConfig

# Additional Routes
$(if ($Config.PushRoutes) {
    $Config.PushRoutes | ForEach-Object { "push `"route $_`"" }
})

# DNS
$(if ($Config.DNS) {
    $Config.DNS | ForEach-Object { "push `"dhcp-option DNS $_`"" }
})

# DNS leak protection (Windows-specific)
$(if ($Config.BlockOutsideDNS) { "push `"block-outside-dns`"" })

# Compression
$compressionDirective

# Client Settings
client-to-client
keepalive 10 120
max-clients $($Config.MaxClients)

# Certificate Revocation List (if enabled)
$(
    try {
        $crlEnabled = Get-ServerConfig -Key "crl_enabled"
        if ($crlEnabled -eq "true") {
            "crl-verify `"$($Global:OVPN_CONFIG.ConfigPath)\\crl.pem`""
        } else {
            "# CRL not enabled"
        }
    }
    catch {
        "# CRL not configured"
    }
)

# Certificates and Keys
ca "$certPath\\ca\\ca.crt"
cert "$certPath\\server\\server.crt"
key "$certPath\\server\\server.key"
dh "$certPath\\server\\dh2048.pem"

# TLS Security
tls-auth "$certPath\\server\\ta.key" 0
tls-version-min 1.2

# Cipher and Authentication
cipher AES-256-GCM
auth SHA256
tls-cipher TLS-ECDHE-RSA-WITH-AES-256-GCM-SHA384


# Logging
verb $($Config.LogLevel)
status openvpn-status.log
log-append openvpn.log
mute 20

# Performance
sndbuf 0
rcvbuf 0

# Permissions
persist-key
persist-tun

# Windows-specific
windows-driver wintun
"@

    return $serverConf
}

function Convert-ServerArguments {
    [CmdletBinding()]
    param(
        [string[]]$Arguments
    )

    $config = @{}
    
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        switch ($Arguments[$i]) {
            '--port' { $config.Port = [int]$Arguments[++$i] }
            '--proto' { $config.Protocol = $Arguments[++$i] }
            '--protocol' { $config.Protocol = $Arguments[++$i] }
            '--subnet' { $config.Subnet = $Arguments[++$i] }
            '--netmask' { $config.Netmask = $Arguments[++$i] }
            '--dns' { $config.DNS = $Arguments[++$i] -split ',' }
            '--max-clients' { $config.MaxClients = [int]$Arguments[++$i] }
            '--split-tunnel' { $config.SplitTunnel = $true }
            '--full-tunnel' { $config.SplitTunnel = $false }
            '--log-level' { $config.LogLevel = [int]$Arguments[++$i] }
        }
    }
    
    # Set defaults for missing values
    if (-not $config.Port) { $config.Port = 1194 }
    if (-not $config.Protocol) { $config.Protocol = 'udp' }
    if (-not $config.Subnet) { $config.Subnet = '10.8.0.0' }
    if (-not $config.Netmask) { $config.Netmask = '255.255.255.0' }
    if (-not $config.DNS) { $config.DNS = @('1.1.1.1', '1.0.0.1') }
    if (-not $config.MaxClients) { $config.MaxClients = 100 }
    if (-not $config.ContainsKey('SplitTunnel')) { $config.SplitTunnel = $true }  # Default to split tunnel
    if (-not $config.LogLevel) { $config.LogLevel = 3 }
    if (-not $config.ContainsKey('Compression')) { $config.Compression = $false }  # Default to no compression
    if (-not $config.ContainsKey('BlockOutsideDNS')) { $config.BlockOutsideDNS = $false }
    
    $config.PushRoutes = @()
    
    return $config
}

function Get-InteractiveServerConfig {
    [CmdletBinding()]
    param()

    Write-Host "`n$('='*60)" -ForegroundColor Cyan
    Write-Host "OPENVPN SERVER CONFIGURATION" -ForegroundColor Cyan
    Write-Host "$('='*60)`n" -ForegroundColor Cyan
    
    $config = @{}
    
    # Get public IP suggestion
    $publicIP = Get-PublicIPAddress
    $defaultHostname = if ($publicIP) { $publicIP } else { Get-ServerHostname }
    
    $hostname = Read-Host "Server hostname or IP (for client configs) (default: $defaultHostname)"
    $config.Hostname = if ($hostname) { $hostname } else { $defaultHostname }
    
    $port = Read-Host "Port (default: 1194)"
    $config.Port = if ($port) { [int]$port } else { 1194 }
    
    $proto = Read-Host "Protocol [udp/tcp] (default: udp)"
    $config.Protocol = if ($proto) { $proto.ToLower() } else { 'udp' }
    
    $subnet = Read-Host "VPN Subnet (default: 10.8.0.0)"
    $config.Subnet = if ($subnet) { $subnet } else { '10.8.0.0' }
    
    $config.Netmask = '255.255.255.0'
    
    $dns = Read-Host "DNS Servers (comma-separated, default: 1.1.1.1,1.0.0.1)"
    $config.DNS = if ($dns) { $dns -split ',' } else { @('1.1.1.1', '1.0.0.1') }
    
    $tunnel = Read-Host "Split tunnel? [yes/no] (default: yes - only VPN traffic routed)"
    $config.SplitTunnel = if ($tunnel -eq 'no') { $false } else { $true }
    
    $blockDNS = Read-Host "Block outside DNS? [yes/no] (default: no - recommended for compatibility)"
    $config.BlockOutsideDNS = if ($blockDNS -eq 'yes') { $true } else { $false }
    
    $compression = Read-Host "Enable compression? [yes/no] (default: no)"
    $config.Compression = if ($compression -eq 'yes') { $true } else { $false }
    
    $config.LogLevel = 3
    $config.MaxClients = 100
    $config.PushRoutes = @()
    
    return $config
}

function Test-ServerConfiguration {
    [CmdletBinding()]
    param(
        [hashtable]$Config
    )

    if ($Config.Port -lt 1 -or $Config.Port -gt 65535) {
        throw "Invalid port number: $($Config.Port)"
    }
    
    if ($Config.Protocol -notin @('udp', 'tcp')) {
        throw "Invalid protocol: $($Config.Protocol). Must be 'udp' or 'tcp'"
    }
    
    if ($Config.LogLevel -lt 0 -or $Config.LogLevel -gt 11) {
        throw "Invalid log level: $($Config.LogLevel). Must be 0-11"
    }
}

function Show-ServerConfiguration {
    [CmdletBinding()]
    param()

    $config = Get-ServerConfiguration
    
    if (-not $config) {
        Write-Host "`nNo server configuration found. Run 'server config' first." -ForegroundColor Yellow
        return
    }
    
    Write-Host "`n$('='*60)" -ForegroundColor Cyan
    Write-Host "CURRENT SERVER CONFIGURATION" -ForegroundColor Cyan
    Write-Host "$('='*60)" -ForegroundColor Cyan
    Write-Host "Hostname           : $($config.Hostname)"
    Write-Host "Port               : $($config.Port)"
    Write-Host "Protocol           : $($config.Protocol)"
    Write-Host "Subnet             : $($config.Subnet)"
    Write-Host "Netmask            : $($config.Netmask)"
    Write-Host "DNS Servers        : $($config.DNS -join ', ')"
    Write-Host "Max Clients        : $($config.MaxClients)"
    Write-Host "Log Level          : $($config.LogLevel)"
    Write-Host "Tunnel Mode        : $(if ($config.SplitTunnel) { 'Split Tunnel' } else { 'Full Tunnel' })"
    Write-Host "Block Outside DNS  : $(if ($config.BlockOutsideDNS) { 'Enabled' } else { 'Disabled' })"
    Write-Host "Compression        : $(if ($config.Compression) { 'Enabled' } else { 'Disabled' })"
    Write-Host "$('='*60)`n" -ForegroundColor Cyan
}

function Get-ServerHostname {
    [CmdletBinding()]
    param()
    
    try {
        $hostname = [System.Net.Dns]::GetHostName()
        $fqdn = [System.Net.Dns]::GetHostEntry($hostname).HostName
        return $fqdn
    }
    catch {
        return $env:COMPUTERNAME
    }
}

function Set-FirewallRules {
    [CmdletBinding()]
    param(
        [int]$Port = 1194,
        [string]$Protocol = 'udp'
    )

    Write-Host "`nConfiguring Windows Firewall rules..." -ForegroundColor Cyan
    
    $ruleName = "OpenVPN Server - Port $Port ($Protocol)"
    
    $existingRule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
    
    if ($existingRule) {
        Write-Host "  [OK] Firewall rule already exists: $ruleName" -ForegroundColor Green
        return
    }
    
    try {
        $null = New-NetFirewallRule `
            -DisplayName $ruleName `
            -Direction Inbound `
            -Protocol $Protocol.ToUpper() `
            -LocalPort $Port `
            -Action Allow `
            -Profile Any `
            -ErrorAction Stop
        
        Write-Host "  [OK] Firewall rule created: $ruleName" -ForegroundColor Green
    }
    catch {
        Write-Warning "Failed to create firewall rule: $_"
    }
}

function Start-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Host "`nStarting OpenVPN service..." -ForegroundColor Cyan
    
    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        Write-Host "[ERROR] OpenVPN service not found. Please install OpenVPN first." -ForegroundColor Red
        return
    }
    
    if ($service.Status -eq 'Running') {
        Write-Host "[INFO] OpenVPN service is already running" -ForegroundColor Green
        return
    }
    
    try {
        Start-Service -Name $serviceName -ErrorAction Stop
        Write-Host "[SUCCESS] OpenVPN service started successfully" -ForegroundColor Green
    }
    catch {
        Write-Host "[ERROR] Failed to start OpenVPN service: $_" -ForegroundColor Red
        throw
    }
}

function Stop-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Host "`nStopping OpenVPN service..." -ForegroundColor Cyan
    
    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        Write-Host "[ERROR] OpenVPN service not found" -ForegroundColor Red
        return
    }
    
    if ($service.Status -eq 'Stopped') {
        Write-Host "[INFO] OpenVPN service is already stopped" -ForegroundColor Green
        return
    }
    
    try {
        Stop-Service -Name $serviceName -ErrorAction Stop
        Write-Host "[SUCCESS] OpenVPN service stopped successfully" -ForegroundColor Green
    }
    catch {
        Write-Host "[ERROR] Failed to stop OpenVPN service: $_" -ForegroundColor Red
        throw
    }
}

function Restart-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Host "`nRestarting OpenVPN service..." -ForegroundColor Cyan
    
    Stop-OpenVPNService
    Start-Sleep -Seconds 2
    Start-OpenVPNService
}

function Get-OpenVPNServiceStatus {
    [CmdletBinding()]
    param()

    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        Write-Host "`nOpenVPN Service: NOT INSTALLED" -ForegroundColor Red
        return
    }
    
    $statusColor = switch ($service.Status) {
        'Running' { 'Green' }
        'Stopped' { 'Red' }
        default { 'Yellow' }
    }
    
    Write-Host "`n$('='*60)" -ForegroundColor Cyan
    Write-Host "OPENVPN SERVICE STATUS" -ForegroundColor Cyan
    Write-Host "$('='*60)" -ForegroundColor Cyan
    Write-Host "Service Name : $($service.Name)"
    Write-Host "Display Name : $($service.DisplayName)"
    Write-Host "Status       : " -NoNewline
    Write-Host "$($service.Status)" -ForegroundColor $statusColor
    Write-Host "Start Type   : $($service.StartType)"
    Write-Host "$('='*60)`n" -ForegroundColor Cyan
}

function Show-OpenVPNLogs {
    [CmdletBinding()]
    param(
        [int]$Lines = 50
    )

    $logPath = Join-Path $Global:OVPN_CONFIG.ConfigPath "openvpn.log"
    
    if (-not (Test-Path $logPath)) {
        Write-Host "`nLog file not found: $logPath" -ForegroundColor Yellow
        Write-Host "The log file will be created after the server starts." -ForegroundColor Gray
        return
    }
    
    Write-Host "`n$('='*60)" -ForegroundColor Cyan
    Write-Host "OPENVPN LOGS (Last $Lines lines)" -ForegroundColor Cyan
    Write-Host "$('='*60)`n" -ForegroundColor Cyan
    
    Get-Content -Path $logPath -Tail $Lines | ForEach-Object {
        Write-Host $_
    }
    
    Write-Host "`n$('='*60)`n" -ForegroundColor Cyan
}

function Install-CRLScheduledTask {
    <#
    .SYNOPSIS
    Installs a scheduled task to regenerate CRL daily
    
    .DESCRIPTION
    Creates a Windows Scheduled Task running as SYSTEM to automatically
    regenerate the Certificate Revocation List (CRL) daily at 3:00 AM.
    This ensures revoked certificates are enforced even if the server hasn't been restarted.
    #>
    [CmdletBinding()]
    param()

    Write-Host "`n=== Installing Automatic CRL Generation ===" -ForegroundColor Cyan
    Write-Host "Configuring daily CRL regeneration task..." -ForegroundColor Yellow
    
    try {
        # Check if running as Administrator
        $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if (-not $isAdmin) {
            throw "This command requires Administrator privileges"
        }
        
        # Ensure PSSQLite is available system-wide for SYSTEM account
        Write-Host "`nChecking PSSQLite availability for SYSTEM account..." -ForegroundColor Cyan
        $allUsersPath = "$env:ProgramFiles\PowerShell\Modules"
        $pssqlitePath = Join-Path $allUsersPath "PSSQLite"
        
        if (-not (Test-Path $pssqlitePath)) {
            Write-Host "  PSSQLite not found in system-wide location" -ForegroundColor Yellow
            Write-Host "  Installing PSSQLite for all users (required for SYSTEM account)..." -ForegroundColor Cyan
            try {
                Install-Module -Name PSSQLite -Force -Scope AllUsers -AllowClobber -ErrorAction Stop
                Write-Host "  [OK] PSSQLite installed system-wide" -ForegroundColor Green
            }
            catch {
                Write-Host "  [ERROR] Failed to install PSSQLite system-wide: $_" -ForegroundColor Red
                Write-Host "  The scheduled task may fail without system-wide PSSQLite" -ForegroundColor Yellow
                Write-Host "  Please run: Install-Module PSSQLite -Scope AllUsers -Force" -ForegroundColor Yellow
            }
        }
        else {
            Write-Host "  [OK] PSSQLite is available system-wide" -ForegroundColor Green
        }
        
        # Ensure machine-level CA passphrase exists
        Write-Host "`nChecking CA passphrase for SYSTEM account..." -ForegroundColor Cyan
        $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
        $machinePassFile = Join-Path $caPath "ca.pass.machine"
        
        if (-not (Test-Path $machinePassFile)) {
            Write-Host "  Machine-level CA passphrase not found" -ForegroundColor Yellow
            Write-Host "  Creating machine-level CA passphrase..." -ForegroundColor Cyan
            try {
                if (-not (Get-Command -Name New-MachineCAPassphrase -ErrorAction SilentlyContinue)) {
                    throw "CA module function New-MachineCAPassphrase not available"
                }
                New-MachineCAPassphrase
            }
            catch {
                Write-Host "  [ERROR] Failed to create machine-level passphrase: $_" -ForegroundColor Red
                Write-Host "  Please run: pwsh .\ovpn-mgmt.ps1 ca create-machine-passphrase" -ForegroundColor Yellow
                throw "Machine-level CA passphrase is required for scheduled tasks"
            }
        }
        else {
            Write-Host "  [OK] Machine-level CA passphrase exists" -ForegroundColor Green
        }
        
        # Task configuration
        $taskName = "OpenVPN-CRL-Update"
        $taskDescription = "Regenerates OpenVPN Certificate Revocation List (CRL) daily"
        
        # Get the script directory
        $scriptPath = $PSScriptRoot
        if (-not $scriptPath) {
            $scriptPath = Split-Path -Parent $MyInvocation.MyCommand.Path
        }
        
        # Try multiple strategies to find ovpn-mgmt.ps1
        $possiblePaths = @(
            # If module is in modules/ subdirectory (expected structure)
            (Join-Path (Split-Path -Parent $scriptPath) "ovpn-mgmt.ps1"),
            # If module is in the same directory as main script
            (Join-Path $scriptPath "ovpn-mgmt.ps1"),
            # If we're in a nested module directory like modules/ServerConfig/
            (Join-Path (Split-Path -Parent (Split-Path -Parent $scriptPath)) "ovpn-mgmt.ps1")
        )
        
        $mainScript = $null
        foreach ($path in $possiblePaths) {
            if (Test-Path $path) {
                $mainScript = $path
                break
            }
        }
        
        if (-not $mainScript) {
            $searchedPaths = $possiblePaths -join "`n  "
            throw "Cannot find ovpn-mgmt.ps1. Searched paths:`n  $searchedPaths"
        }
        
        # PowerShell executable path (use pwsh for PowerShell 7+)
        # Try multiple methods to find pwsh.exe
        $pwshPath = $null
        $pwshLocations = @(
            "C:\Program Files\PowerShell\7\pwsh.exe",
            "C:\Program Files\PowerShell\7-preview\pwsh.exe",
            "$env:ProgramFiles\PowerShell\7\pwsh.exe"
        )
        
        # First try Get-Command
        try {
            $pwshCmd = Get-Command pwsh -ErrorAction Stop
            $pwshPath = $pwshCmd.Source
        }
        catch {
            # Fall back to searching known locations
            foreach ($location in $pwshLocations) {
                if (Test-Path $location) {
                    $pwshPath = $location
                    break
                }
            }
        }
        
        if (-not $pwshPath -or -not (Test-Path $pwshPath)) {
            throw "Could not find pwsh.exe. Please ensure PowerShell 7+ is installed."
        }
        
        Write-Host "  Using PowerShell: $pwshPath" -ForegroundColor Gray
        
        # Create wrapper script that handles logging
        $wrapperScript = Join-Path $Global:OVPN_CONFIG.BasePath "scripts\crl-update-wrapper.ps1"
        $wrapperDir = Split-Path -Parent $wrapperScript
        if (-not (Test-Path $wrapperDir)) {
            New-Item -Path $wrapperDir -ItemType Directory -Force | Out-Null
        }
        
        $taskLogDir = Join-Path $Global:OVPN_CONFIG.LogPath "scheduled-tasks"
        if (-not (Test-Path $taskLogDir)) {
            New-Item -Path $taskLogDir -ItemType Directory -Force | Out-Null
        }
        $taskLogFile = Join-Path $taskLogDir "crl-update.log"
        
        # Create wrapper script content
        $wrapperContent = @"
# CRL Update Wrapper Script
# This script is called by the scheduled task
`$ErrorActionPreference = 'Stop'
`$logFile = "$($taskLogFile -replace '\\', '\\')"

try {
    # Ensure log directory exists
    `$logDir = Split-Path -Parent `$logFile
    if (-not (Test-Path `$logDir)) {
        New-Item -Path `$logDir -ItemType Directory -Force | Out-Null
    }
    
    # Log start
    "========================================" | Out-File -FilePath `$logFile -Append
    "CRL Update Started: `$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Out-File -FilePath `$logFile -Append
    "Running as: `$([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)" | Out-File -FilePath `$logFile -Append
    "Working Directory: `$(Get-Location)" | Out-File -FilePath `$logFile -Append
    
    # Run the main script
    `$mainScript = "$($mainScript -replace '\\', '\\')"
    "Executing: `$mainScript gen-crl" | Out-File -FilePath `$logFile -Append
    
    & `$mainScript gen-crl *>&1 | Out-File -FilePath `$logFile -Append
    
    if (`$LASTEXITCODE -eq 0 -or `$null -eq `$LASTEXITCODE) {
        "CRL Update Completed Successfully: `$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Out-File -FilePath `$logFile -Append
        exit 0
    } else {
        "CRL Update Failed with exit code: `$LASTEXITCODE" | Out-File -FilePath `$logFile -Append
        exit `$LASTEXITCODE
    }
}
catch {
    "ERROR: `$(`$_.Exception.Message)" | Out-File -FilePath `$logFile -Append
    "Stack Trace: `$(`$_.ScriptStackTrace)" | Out-File -FilePath `$logFile -Append
    exit 1
}
"@
        
        $wrapperContent | Out-File -FilePath $wrapperScript -Encoding utf8 -Force
        Write-Host "  Created wrapper script: $wrapperScript" -ForegroundColor Gray
        
        # Task action: Run the wrapper script
        $action = New-ScheduledTaskAction `
            -Execute $pwshPath `
            -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$wrapperScript`"" `
            -WorkingDirectory (Split-Path -Parent $mainScript)
        
        # Task trigger: Daily at 3:00 AM
        $trigger = New-ScheduledTaskTrigger -Daily -At 3:00AM
        
        # Task settings
        $settings = New-ScheduledTaskSettingsSet `
            -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries `
            -StartWhenAvailable `
            -RunOnlyIfNetworkAvailable:$false `
            -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
        
        # Principal: Run as SYSTEM
        $principal = New-ScheduledTaskPrincipal `
            -UserId "SYSTEM" `
            -LogonType ServiceAccount `
            -RunLevel Highest
        
        # Check if task already exists
        $existingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if ($existingTask) {
            Write-Host "  Removing existing task..." -ForegroundColor Gray
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        }
        
        # Register the scheduled task
        Write-Host "  Creating scheduled task: $taskName" -ForegroundColor Gray
        Register-ScheduledTask `
            -TaskName $taskName `
            -Description $taskDescription `
            -Action $action `
            -Trigger $trigger `
            -Settings $settings `
            -Principal $principal
        
        Write-Host "`n[SUCCESS] Scheduled task installed successfully" -ForegroundColor Green
        Write-Host "`nTask Details:" -ForegroundColor Cyan
        Write-Host "  Name:        $taskName" -ForegroundColor Gray
        Write-Host "  Schedule:    Daily at 3:00 AM" -ForegroundColor Gray
        Write-Host "  Run As:      SYSTEM" -ForegroundColor Gray
        Write-Host "  Wrapper:     $wrapperScript" -ForegroundColor Gray
        Write-Host "  Log File:    $taskLogFile" -ForegroundColor Gray
        Write-Host "`nManagement Commands:" -ForegroundColor Cyan
        Write-Host "  View Task:   Get-ScheduledTask -TaskName '$taskName'" -ForegroundColor Gray
        Write-Host "  Run Now:     Start-ScheduledTask -TaskName '$taskName'" -ForegroundColor Gray
        Write-Host "  View Log:    Get-Content '$taskLogFile' -Tail 50" -ForegroundColor Gray
        Write-Host "  Task Info:   Get-ScheduledTask -TaskName '$taskName' | Get-ScheduledTaskInfo" -ForegroundColor Gray
        Write-Host "  Remove:      Unregister-ScheduledTask -TaskName '$taskName'" -ForegroundColor Gray
        Write-Host "`nNote: Check the log file after running to see detailed output." -ForegroundColor Yellow
    }
    catch {
        Write-Host "[ERROR] Failed to install scheduled task: $_" -ForegroundColor Red
        throw
    }
}

# Export all functions
Export-ModuleMember -Function @(
    'Invoke-ServerCommand',
    'Set-ServerConfiguration',
    'Save-ServerConfiguration',
    'Get-ServerConfiguration',
    'New-ServerConfig',
    'Start-OpenVPNService',
    'Stop-OpenVPNService',
    'Restart-OpenVPNService',
    'Get-OpenVPNServiceStatus',
    'Show-OpenVPNLogs',
    'Show-ServerConfiguration',
    'Get-ServerHostname',
    'Set-FirewallRules',
    'Convert-ServerArguments',
    'Get-InteractiveServerConfig',
    'Test-ServerConfiguration',
    'Install-CRLScheduledTask'
)