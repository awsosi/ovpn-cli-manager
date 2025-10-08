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

function New-DefaultServerConfig {
    [CmdletBinding()]
    param(
        [switch]$Quickstart
    )

    Write-Log "Creating default server configuration..." -Level Info
    
    $config = @{
        Port = 1194
        Protocol = 'udp'
        Subnet = '10.8.0.0'
        Netmask = '255.255.255.0'
        DNS = @('1.1.1.1', '1.0.0.1')
        PushRoutes = @()
        LogLevel = 3
        MaxClients = 100
    }
    
    Set-ServerConfiguration -Config $config -Quickstart:$Quickstart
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

# Certificate Revocation
crl-verify "$certPath\crl\crl.pem"

# Compression (disabled for security, but negotiated)
compress lz4-v2
push "compress lz4-v2"

# Privileges
user "NT AUTHORITY\NETWORK SERVICE"

# Logging
verb $($Config.LogLevel)
status openvpn-status.log
log-append openvpn.log
mute 20

# Performance
sndbuf 393216
rcvbuf 393216
push "sndbuf 393216"
push "rcvbuf 393216"
fast-io

# Prevent DNS leaks on client
push "block-outside-dns"
push "register-dns"

# Scripting
script-security 2

# Windows-specific
windows-driver wintun
"@

    return $serverConf
}

function Set-FirewallRules {
    [CmdletBinding()]
    param(
        [int]$Port,
        [string]$Protocol
    )

    Write-Log "Configuring Windows Firewall rules..." -Level Info
    
    $ruleName = "OpenVPN Server - Port $Port ($Protocol)"
    
    # Remove existing rule if present
    $existing = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
    if ($existing) {
        Remove-NetFirewallRule -DisplayName $ruleName
        Write-Log "Removed existing firewall rule" -Level Debug
    }
    
    # Create new rule
    $params = @{
        DisplayName = $ruleName
        Direction = 'Inbound'
        Protocol = $Protocol.ToUpper()
        LocalPort = $Port
        Action = 'Allow'
        Profile = 'Any'
        Enabled = 'True'
        Description = "Allow OpenVPN server traffic on port $Port/$Protocol"
    }
    
    New-NetFirewallRule @params | Out-Null
    Write-Log "Firewall rule created: $ruleName" -Level Success
}

function Start-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Log "Starting OpenVPN service..." -Level Info
    
    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        # Register service if not exists
        Register-OpenVPNService
        $service = Get-Service -Name $serviceName
    }
    
    if ($service.Status -eq 'Running') {
        Write-Log "OpenVPN service is already running" -Level Info
        return
    }
    
    Start-Service -Name $serviceName
    Start-Sleep -Seconds 2
    
    $service = Get-Service -Name $serviceName
    if ($service.Status -eq 'Running') {
        Write-Log "OpenVPN service started successfully" -Level Success
    } else {
        throw "Failed to start OpenVPN service. Check logs for details."
    }
}

function Stop-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Log "Stopping OpenVPN service..." -Level Info
    
    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        Write-Log "OpenVPN service not found" -Level Warning
        return
    }
    
    if ($service.Status -ne 'Running') {
        Write-Log "OpenVPN service is not running" -Level Info
        return
    }
    
    Stop-Service -Name $serviceName -Force
    Start-Sleep -Seconds 2
    
    $service = Get-Service -Name $serviceName
    if ($service.Status -eq 'Stopped') {
        Write-Log "OpenVPN service stopped successfully" -Level Success
    } else {
        throw "Failed to stop OpenVPN service"
    }
}

function Restart-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Log "Restarting OpenVPN service..." -Level Info
    Stop-OpenVPNService
    Start-Sleep -Seconds 1
    Start-OpenVPNService
}

function Get-OpenVPNServiceStatus {
    [CmdletBinding()]
    param()

    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        Write-Host "`nOpenVPN service is NOT registered" -ForegroundColor Red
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
    Write-Host "Status       : $($service.Status)" -ForegroundColor $statusColor
    Write-Host "Start Type   : $($service.StartType)"
    
    # Get connected clients
    $statusFile = Join-Path $Global:OVPN_CONFIG.ConfigPath "openvpn-status.log"
    if (Test-Path $statusFile) {
        $content = Get-Content $statusFile
        $clients = $content | Where-Object { $_ -match "^CLIENT_LIST" } | Measure-Object
        Write-Host "Clients      : $($clients.Count) connected"
    }
    
    Write-Host "$('='*60)`n" -ForegroundColor Cyan
}

function Register-OpenVPNService {
    [CmdletBinding()]
    param()

    Write-Log "Registering OpenVPN as Windows Service..." -Level Info
    
    $openvpnExe = "C:\Program Files\OpenVPN\bin\openvpn.exe"
    $configFile = Join-Path $Global:OVPN_CONFIG.ConfigPath "server.ovpn"
    
    if (-not (Test-Path $openvpnExe)) {
        throw "OpenVPN executable not found: $openvpnExe"
    }
    
    if (-not (Test-Path $configFile)) {
        throw "Server configuration not found: $configFile. Run 'server config' first."
    }
    
    # Use sc.exe to create service
    $arguments = @(
        "create"
        "OpenVPNService"
        "binPath= `"$openvpnExe --config `"$configFile`" --service`""
        "start= auto"
        "DisplayName= `"OpenVPN Server`""
        "depend= Dhcp"
    )
    
    $result = & sc.exe $arguments 2>&1
    
    if ($LASTEXITCODE -ne 0 -and $result -notmatch "already exists") {
        throw "Failed to register service: $result"
    }
    
    Write-Log "OpenVPN service registered successfully" -Level Success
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
    
    Write-Host "`n$('='*80)" -ForegroundColor Cyan
    Write-Host "OPENVPN SERVER LOGS (Last $Lines lines)" -ForegroundColor Cyan
    Write-Host "$('='*80)`n" -ForegroundColor Cyan
    
    Get-Content $logPath -Tail $Lines | ForEach-Object {
        $color = 'White'
        if ($_ -match 'ERROR|FATAL') { $color = 'Red' }
        elseif ($_ -match 'WARNING|WARN') { $color = 'Yellow' }
        elseif ($_ -match 'Initialization Sequence Completed|CONNECTED') { $color = 'Green' }
        
        Write-Host $_ -ForegroundColor $color
    }
    
    Write-Host "`n$('='*80)`n" -ForegroundColor Cyan
}

function Convert-ServerArguments {
    [CmdletBinding()]
    param(
        [string[]]$Arguments
    )

    $config = @{
        Port = 1194
        Protocol = 'udp'
        Subnet = '10.8.0.0'
        Netmask = '255.255.255.0'
        DNS = @('1.1.1.1', '1.0.0.1')
        PushRoutes = @()
        LogLevel = 3
        MaxClients = 100
    }
    
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        switch ($Arguments[$i]) {
            '--port' { $config.Port = [int]$Arguments[++$i] }
            '--protocol' { $config.Protocol = $Arguments[++$i] }
            '--subnet' { $config.Subnet = $Arguments[++$i] }
            '--netmask' { $config.Netmask = $Arguments[++$i] }
            '--dns' { $config.DNS = $Arguments[++$i] -split ',' }
            '--push-route' { $config.PushRoutes += $Arguments[++$i] }
            '--log-level' { $config.LogLevel = [int]$Arguments[++$i] }
            '--max-clients' { $config.MaxClients = [int]$Arguments[++$i] }
        }
    }
    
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

Export-ModuleMember -Function Invoke-ServerCommand, New-DefaultServerConfig, Start-OpenVPNService, Stop-OpenVPNService, Restart-OpenVPNService, Get-OpenVPNServiceStatus