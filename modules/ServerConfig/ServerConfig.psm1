################################################################################
# modules/ServerConfig/ServerConfig.psm1
# OpenVPN Server Configuration Management
################################################################################

function Invoke-ServerCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('config', 'start', 'stop', 'restart', 'status', 'logs')]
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
            $lineCount = if ($Arguments -and $Arguments[0]) { [int]$Arguments[0] } else { 50 }
            Show-OpenVPNLogs -Lines $lineCount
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
    
    Write-Log "Server configuration written to: $configPath" -Level Success
    
    # Configure Windows Firewall
    Set-FirewallRules -Port $Config.Port -Protocol $Config.Protocol
    
    # Save configuration to database for later retrieval
    Save-ServerConfiguration -Config $Config
    
    Write-Log "Server configured successfully!" -Level Success
    Write-Log "Start the server with: ovpn-mgmt.ps1 server start" -Level Info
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

        # The existing schema uses config_key/config_value pairs
        # Convert arrays to JSON strings
        $dnsJson = $Config.DNS | ConvertTo-Json -Compress
        $routesJson = if ($Config.PushRoutes) { $Config.PushRoutes | ConvertTo-Json -Compress } else { '[]' }
        $hostname = Get-ServerHostname
        
        # Save each config item as a key-value pair
        $configItems = @{
            'hostname' = $hostname
            'port' = $Config.Port.ToString()
            'protocol' = $Config.Protocol
            'subnet' = $Config.Subnet
            'netmask' = $Config.Netmask
            'dns' = $dnsJson
            'log_level' = $Config.LogLevel.ToString()
            'max_clients' = $Config.MaxClients.ToString()
            'push_routes' = $routesJson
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
        
        Write-Log "Server configuration saved to database" -Level Info
    }
    catch {
        Write-Log "Failed to save server configuration to database: $_" -Level Warning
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

        $query = "SELECT * FROM server_config WHERE id = 1;"
        $result = Invoke-SqliteQuery -DataSource $dbPath -Query $query
        
        if ($result) {
            return @{
                Hostname = $result.hostname
                Port = $result.port
                Protocol = $result.protocol
                Subnet = $result.subnet
                Netmask = $result.netmask
                DNS = $result.dns | ConvertFrom-Json
                LogLevel = $result.log_level
                MaxClients = $result.max_clients
                PushRoutes = $result.push_routes | ConvertFrom-Json
            }
        }
        
        return $null
    }
    catch {
        Write-Log "Failed to retrieve server configuration: $_" -Level Warning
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
    
    $serverConf = @"
##############################################
# OpenVPN Server Configuration
# Server: $hostname
# Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
##############################################

# Network Settings
port $($Config.Port)
proto $($Config.Protocol)
dev tun
topology subnet

# IP Pool
server $($Config.Subnet) $($Config.Netmask)
ifconfig-pool-persist ipp.txt

# Routes
$(if ($Config.PushRoutes) {
    $Config.PushRoutes | ForEach-Object { "push `"route $_`"" }
})

# DNS
$(if ($Config.DNS) {
    $Config.DNS | ForEach-Object { "push `"dhcp-option DNS $_`"" }
})

# Client Settings
client-to-client
keepalive 10 120
max-clients $($Config.MaxClients)

# Certificates and Keys
ca "$certPath\ca\ca.crt"
cert "$certPath\server\server.crt"
key "$certPath\server\server.key"
dh "$certPath\server\dh2048.pem"

# TLS Security
tls-auth "$certPath\server\ta.key" 0
tls-version-min 1.2

# Cipher and Authentication
cipher AES-256-GCM
auth SHA256
tls-cipher TLS-ECDHE-RSA-WITH-AES-256-GCM-SHA384

# Compression
comp-lzo

# Logging
verb $($Config.LogLevel)
status openvpn-status.log
log-append openvpn.log

# Performance
sndbuf 0
rcvbuf 0

# Permissions
user nobody
group nogroup
persist-key
persist-tun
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
            '--subnet' { $config.Subnet = $Arguments[++$i] }
            '--dns' { $config.DNS = $Arguments[++$i] -split ',' }
            '--max-clients' { $config.MaxClients = [int]$Arguments[++$i] }
        }
    }
    
    # Set defaults for missing values
    if (-not $config.Port) { $config.Port = 1194 }
    if (-not $config.Protocol) { $config.Protocol = 'udp' }
    if (-not $config.Subnet) { $config.Subnet = '10.8.0.0' }
    if (-not $config.DNS) { $config.DNS = @('1.1.1.1', '1.0.0.1') }
    if (-not $config.MaxClients) { $config.MaxClients = 100 }
    
    $config.Netmask = '255.255.255.0'
    $config.LogLevel = 3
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
    
    $port = Read-Host "Port (default: 1194)"
    $config.Port = if ($port) { [int]$port } else { 1194 }
    
    $proto = Read-Host "Protocol [udp/tcp] (default: udp)"
    $config.Protocol = if ($proto) { $proto.ToLower() } else { 'udp' }
    
    $subnet = Read-Host "VPN Subnet (default: 10.8.0.0)"
    $config.Subnet = if ($subnet) { $subnet } else { '10.8.0.0' }
    
    $config.Netmask = '255.255.255.0'
    
    $dns = Read-Host "DNS Servers (comma-separated, default: 1.1.1.1,1.0.0.1)"
    $config.DNS = if ($dns) { $dns -split ',' } else { @('1.1.1.1', '1.0.0.1') }
    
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
        Write-Log "No server configuration found. Run 'server config' first." -Level Warning
        return
    }
    
    Write-Host "`n$('='*60)" -ForegroundColor Cyan
    Write-Host "CURRENT SERVER CONFIGURATION" -ForegroundColor Cyan
    Write-Host "$('='*60)" -ForegroundColor Cyan
    Write-Host "Hostname     : $($config.Hostname)"
    Write-Host "Port         : $($config.Port)"
    Write-Host "Protocol     : $($config.Protocol)"
    Write-Host "Subnet       : $($config.Subnet)"
    Write-Host "Netmask      : $($config.Netmask)"
    Write-Host "DNS Servers  : $($config.DNS -join ', ')"
    Write-Host "Max Clients  : $($config.MaxClients)"
    Write-Host "Log Level    : $($config.LogLevel)"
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

    Write-Log "Configuring Windows Firewall rules..." -Level Info
    
    $ruleName = "OpenVPN Server - Port $Port ($Protocol)"
    
    $existingRule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
    
    if ($existingRule) {
        Write-Log "Firewall rule already exists: $ruleName" -Level Info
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
        
        Write-Log "Firewall rule created: $ruleName" -Level Success
    }
    catch {
        Write-Log "Failed to create firewall rule: $_" -Level Error
        throw
    }
}

function Start-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Host "`nStarting OpenVPN service..." -ForegroundColor Cyan
    
    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        Write-Log "OpenVPN service not found. Please install OpenVPN first." -Level Error
        return
    }
    
    if ($service.Status -eq 'Running') {
        Write-Log "OpenVPN service is already running" -Level Info
        return
    }
    
    try {
        Start-Service -Name $serviceName -ErrorAction Stop
        Write-Log "OpenVPN service started successfully" -Level Success
    }
    catch {
        Write-Log "Failed to start OpenVPN service: $_" -Level Error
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
        Write-Log "OpenVPN service not found" -Level Error
        return
    }
    
    if ($service.Status -eq 'Stopped') {
        Write-Log "OpenVPN service is already stopped" -Level Info
        return
    }
    
    try {
        Stop-Service -Name $serviceName -ErrorAction Stop
        Write-Log "OpenVPN service stopped successfully" -Level Success
    }
    catch {
        Write-Log "Failed to stop OpenVPN service: $_" -Level Error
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
        Write-Log "Log file not found: $logPath" -Level Warning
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
    'Show-ServerConfiguration'
)