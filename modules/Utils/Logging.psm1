################################################################################
# modules/Utils/Logging.psm1
# Logging Utilities
################################################################################

$Global:LOG_FILE = $null
$Global:LOG_LEVEL = "INFO"

function Initialize-Logging {
    [CmdletBinding()]
    param(
        [string]$LogPath,
        [string]$Level = "INFO"
    )

    if (-not (Test-Path $LogPath)) {
        New-Item -Path $LogPath -ItemType Directory -Force | Out-Null
    }
    
    $timestamp = Get-Date -Format "yyyyMMdd"
    $Global:LOG_FILE = Join-Path $LogPath "ovpn-mgmt-$timestamp.log"
    $Global:LOG_LEVEL = $Level.ToUpper()
    
    Write-Log "=" * 80 -Level Info
    Write-Log "OpenVPN Management Suite - Session Started" -Level Info
    Write-Log "Log Level: $Global:LOG_LEVEL" -Level Info
    Write-Log "=" * 80 -Level Info
}

function Write-Log {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Message,
        
        [ValidateSet('Debug', 'Info', 'Success', 'Warning', 'Error')]
        [string]$Level = 'Info'
    )

    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $levelUpper = $Level.ToUpper()
    
    # Determine log priority
    $priorities = @{
        'DEBUG' = 0
        'INFO' = 1
        'SUCCESS' = 1
        'WARNING' = 2
        'ERROR' = 3
    }
    
    $currentPriority = $priorities[$Global:LOG_LEVEL]
    $messagePriority = $priorities[$levelUpper]
    
    # Only log if message priority >= current log level
    if ($messagePriority -lt $currentPriority) {
        return
    }
    
    # Format log entry
    $logEntry = "[$timestamp] [$levelUpper] $Message"
    
    # Write to file
    if ($Global:LOG_FILE) {
        Add-Content -Path $Global:LOG_FILE -Value $logEntry -Encoding UTF8
    }
    
    # Write to console with colors
    $color = switch ($Level) {
        'Debug' { 'Gray' }
        'Info' { 'White' }
        'Success' { 'Green' }
        'Warning' { 'Yellow' }
        'Error' { 'Red' }
    }
    
    Write-Host $logEntry -ForegroundColor $color
}

################################################################################
# modules/Utils/Validation.psm1
# Input Validation Utilities
################################################################################

function Test-IPAddress {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$IPAddress
    )

    try {
        $null = [System.Net.IPAddress]::Parse($IPAddress)
        return $true
    }
    catch {
        return $false
    }
}

function Test-SubnetMask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Mask
    )

    $validMasks = @(
        '255.0.0.0', '255.128.0.0', '255.192.0.0', '255.224.0.0',
        '255.240.0.0', '255.248.0.0', '255.252.0.0', '255.254.0.0',
        '255.255.0.0', '255.255.128.0', '255.255.192.0', '255.255.224.0',
        '255.255.240.0', '255.255.248.0', '255.255.252.0', '255.255.254.0',
        '255.255.255.0', '255.255.255.128', '255.255.255.192', '255.255.255.224',
        '255.255.255.240', '255.255.255.248', '255.255.255.252'
    )
    
    return $Mask -in $validMasks
}

function Test-PortNumber {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int]$Port
    )

    return ($Port -ge 1 -and $Port -le 65535)
}

function Test-ClientNameValid {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    # Allow alphanumeric, hyphens, underscores, 1-63 chars
    return $ClientName -match '^[a-zA-Z0-9][a-zA-Z0-9\-_]{0,62}$'
}

################################################################################
# modules/Utils/Network.psm1
# Network Utilities
################################################################################

function Get-ServerHostname {
    [CmdletBinding()]
    param()

    # Try to get FQDN
    $hostname = [System.Net.Dns]::GetHostEntry([string]$env:COMPUTERNAME).HostName
    
    if (-not $hostname -or $hostname -eq $env:COMPUTERNAME) {
        # Fallback to public IP
        try {
            $publicIP = (Invoke-RestMethod -Uri "https://api.ipify.org" -TimeoutSec 5).Trim()
            if ($publicIP) {
                return $publicIP
            }
        }
        catch {
            Write-Log "Could not determine public IP" -Level Warning
        }
        
        # Last resort: computer name
        return $env:COMPUTERNAME.ToLower()
    }
    
    return $hostname
}

function Get-PublicIPAddress {
    [CmdletBinding()]
    param()

    $services = @(
        "https://api.ipify.org"
        "https://icanhazip.com"
        "https://ifconfig.me/ip"
    )
    
    foreach ($service in $services) {
        try {
            $ip = (Invoke-RestMethod -Uri $service -TimeoutSec 5).Trim()
            if (Test-IPAddress -IPAddress $ip) {
                return $ip
            }
        }
        catch {
            Write-Log "Failed to get IP from $service" -Level Debug
        }
    }
    
    throw "Could not determine public IP address"
}

function Get-LocalIPAddresses {
    [CmdletBinding()]
    param()

    $adapters = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { 
        $_.IPAddress -ne '127.0.0.1' -and 
        $_.PrefixOrigin -eq 'Manual' -or $_.PrefixOrigin -eq 'Dhcp'
    }
    
    return $adapters | Select-Object -ExpandProperty IPAddress
}

function Test-PortOpen {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Hostname,
        
        [Parameter(Mandatory = $true)]
        [int]$Port,
        
        [int]$Timeout = 1000
    )

    try {
        $tcpClient = New-Object System.Net.Sockets.TcpClient
        $connect = $tcpClient.BeginConnect($Hostname, $Port, $null, $null)
        $wait = $connect.AsyncWaitHandle.WaitOne($Timeout, $false)
        
        if ($wait) {
            $tcpClient.EndConnect($connect)
            $tcpClient.Close()
            return $true
        }
        else {
            $tcpClient.Close()
            return $false
        }
    }
    catch {
        return $false
    }
}

################################################################################
# modules/Utils/Crypto.psm1
# Cryptographic Utilities
################################################################################

function New-RandomPassword {
    [CmdletBinding()]
    param(
        [int]$Length = 16
    )

    $chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*()-_=+"
    $random = New-Object System.Random
    
    $password = -join (1..$Length | ForEach-Object { $chars[$random.Next(0, $chars.Length)] })
    
    return $password
}

function Get-SecureString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt,
        
        [int]$MinLength = 8
    )

    do {
        $secure = Read-Host -AsSecureString $Prompt
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        )
        
        if ($plain.Length -lt $MinLength) {
            Write-Host "Password must be at least $MinLength characters" -ForegroundColor Red
        }
    } while ($plain.Length -lt $MinLength)
    
    return $secure
}

function ConvertTo-PlainText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.Security.SecureString]$SecureString
    )

    return [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureString)
    )
}

################################################################################
# modules/Utils/Backup.psm1
# Backup Utilities
################################################################################

function Invoke-BackupCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('create', 'restore', 'list', 'delete')]
        [string]$SubCommand,
        
        [string[]]$Arguments
    )

    switch ($SubCommand.ToLower()) {
        'create' {
            New-SystemBackup
        }
        'restore' {
            if ($Arguments.Count -lt 1) {
                throw "Backup name required. Usage: backup restore <backup-name>"
            }
            Restore-SystemBackup -BackupName $Arguments[0]
        }
        'list' {
            Get-BackupList
        }
        'delete' {
            if ($Arguments.Count -lt 1) {
                throw "Backup name required. Usage: backup delete <backup-name>"
            }
            Remove-SystemBackup -BackupName $Arguments[0]
        }
    }
}

function New-SystemBackup {
    [CmdletBinding()]
    param()

    Write-Log "Creating system backup..." -Level Info
    
    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $backupName = "backup-$timestamp"
    $backupPath = Join-Path $Global:OVPN_CONFIG.BackupPath $backupName
    
    New-Item -Path $backupPath -ItemType Directory -Force | Out-Null
    
    # Backup PKI
    $pkiBackup = Join-Path $backupPath "pki"
    Copy-Item -Path $Global:OVPN_CONFIG.CertPath -Destination $pkiBackup -Recurse -Force
    
    # Backup database
    $dbBackup = Join-Path $backupPath "database"
    New-Item -Path $dbBackup -ItemType Directory -Force | Out-Null
    Copy-Item -Path $Global:OVPN_CONFIG.DatabasePath -Destination $dbBackup -Force
    
    # Backup server config
    $configBackup = Join-Path $backupPath "config"
    New-Item -Path $configBackup -ItemType Directory -Force | Out-Null
    $serverConfig = Join-Path $Global:OVPN_CONFIG.ConfigPath "server.ovpn"
    if (Test-Path $serverConfig) {
        Copy-Item -Path $serverConfig -Destination $configBackup -Force
    }
    
    # Create manifest
    $manifest = @{
        BackupName = $backupName
        Timestamp = $timestamp
        Version = $Global:OVPN_CONFIG.Version
        Hostname = Get-ServerHostname
    }
    
    $manifest | ConvertTo-Json | Out-File -FilePath (Join-Path $backupPath "manifest.json") -Encoding UTF8
    
    # Compress backup
    $zipPath = "$backupPath.zip"
    Compress-Archive -Path $backupPath -DestinationPath $zipPath -CompressionLevel Optimal
    Remove-Item -Path $backupPath -Recurse -Force
    
    Write-Log "Backup created: $zipPath" -Level Success
    
    # Add audit log
    Add-AuditLog -Action "BACKUP" -EntityType "SYSTEM" -EntityName $backupName -Details "Full system backup created"
}

function Get-BackupList {
    [CmdletBinding()]
    param()

    $backups = Get-ChildItem -Path $Global:OVPN_CONFIG.BackupPath -Filter "backup-*.zip" -ErrorAction SilentlyContinue
    
    if ($backups.Count -eq 0) {
        Write-Log "No backups found" -Level Info
        return
    }
    
    Write-Host "`n$('='*80)" -ForegroundColor Cyan
    Write-Host "SYSTEM BACKUPS" -ForegroundColor Cyan
    Write-Host "$('='*80)`n" -ForegroundColor Cyan
    
    $backups | ForEach-Object {
        Write-Host "Name: $($_.BaseName)" -ForegroundColor White
        Write-Host "Size: $([math]::Round($_.Length / 1MB, 2)) MB"
        Write-Host "Date: $($_.LastWriteTime)"
        Write-Host ""
    }
    
    Write-Host "$('='*80)`n" -ForegroundColor Cyan
}

function Update-CRL {
    [CmdletBinding()]
    param()

    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $crlPath = Join-Path $Global:OVPN_CONFIG.CertPath "crl"
    $crlFile = Join-Path $crlPath "crl.pem"
    $configPath = Join-Path $caPath "openssl.cnf"
    
    $caPass = Get-CAPassphrase
    $passFile = Join-Path $env:TEMP "ca.tmp"
    $caPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
    
    try {
        $opensslArgs = @(
            "ca"
            "-config", $configPath
            "-gencrl"
            "-passin", "file:$passFile"
            "-out", $crlFile
        )
        Invoke-OpenSSL -Arguments $opensslArgs
        
        Write-Log "CRL updated: $crlFile" -Level Success
    }
    finally {
        if (Test-Path $passFile) {
            Remove-Item $passFile -Force
        }
    }
}

Export-ModuleMember -Function Initialize-Logging, Write-Log, Test-IPAddress, Test-SubnetMask, Test-PortNumber, Test-ClientNameValid, Get-ServerHostname, Get-PublicIPAddress, New-RandomPassword, Invoke-BackupCommand, Update-CRL