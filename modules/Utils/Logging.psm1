################################################################################
# modules/Utils/Logging.psm1
# Logging and Utility Functions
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
    
    $currentPriority = if ($Global:LOG_LEVEL) { $priorities[$Global:LOG_LEVEL] } else { 1 }
    $messagePriority = $priorities[$levelUpper]
    
    # Only log if message priority >= current log level
    if ($messagePriority -lt $currentPriority) {
        return
    }
    
    # Format log entry
    $logEntry = "[$timestamp] [$levelUpper] $Message"
    
    # Write to file
    if ($Global:LOG_FILE) {
        try {
            Add-Content -Path $Global:LOG_FILE -Value $logEntry -Encoding UTF8 -ErrorAction SilentlyContinue
        }
        catch {
            # Silently fail if can't write to log
        }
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
# Validation Functions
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
# Network Functions
################################################################################

function Get-ServerHostname {
    [CmdletBinding()]
    param()

    # Try to get FQDN
    try {
        $hostname = [System.Net.Dns]::GetHostEntry([string]$env:COMPUTERNAME).HostName
        
        if (-not $hostname -or $hostname -eq $env:COMPUTERNAME) {
            # Fallback to public IP
            try {
                $publicIP = (Invoke-RestMethod -Uri "https://api.ipify.org" -TimeoutSec 5 -ErrorAction Stop).Trim()
                if ($publicIP) {
                    return $publicIP
                }
            }
            catch {
                # Can't get public IP, use computer name
            }
            
            # Last resort: computer name
            return $env:COMPUTERNAME.ToLower()
        }
        
        return $hostname
    }
    catch {
        return $env:COMPUTERNAME
    }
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

    $adapters = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { 
        $_.IPAddress -ne '127.0.0.1' -and 
        ($_.PrefixOrigin -eq 'Manual' -or $_.PrefixOrigin -eq 'Dhcp')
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
# Cryptographic Functions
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
# Status Functions
################################################################################

function Show-SystemStatus {
    [CmdletBinding()]
    param()

    Write-Host "`n$('='*80)" -ForegroundColor Cyan
    Write-Host "SYSTEM STATUS" -ForegroundColor Cyan
    Write-Host "$('='*80)" -ForegroundColor Cyan
    
    # System Information
    $os = Get-CimInstance Win32_OperatingSystem
    Write-Host "`nSystem Information:" -ForegroundColor Yellow
    Write-Host "  OS: $($os.Caption) $($os.Version)"
    Write-Host "  Computer: $($env:COMPUTERNAME)"
    Write-Host "  PowerShell: $($PSVersionTable.PSVersion)"
    
    # OpenVPN Service Status
    Write-Host "`nOpenVPN Service:" -ForegroundColor Yellow
    $service = Get-Service -Name "OpenVPNService" -ErrorAction SilentlyContinue
    if ($service) {
        $statusColor = if ($service.Status -eq 'Running') { 'Green' } else { 'Red' }
        Write-Host "  Status: " -NoNewline
        Write-Host "$($service.Status)" -ForegroundColor $statusColor
        Write-Host "  Start Type: $($service.StartType)"
    } else {
        Write-Host "  Status: " -NoNewline
        Write-Host "NOT INSTALLED" -ForegroundColor Red
    }
    
    # Certificate Authority Status
    Write-Host "`nCertificate Authority:" -ForegroundColor Yellow
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca\ca.crt"
    if (Test-Path $caPath) {
        Write-Host "  Status: " -NoNewline
        Write-Host "Initialized" -ForegroundColor Green
        
        # Get CA certificate info
        try {
            $caInfo = Get-CertificateInfo -CertPath $caPath
            Write-Host "  Valid Until: $($caInfo.NotAfter)"
        } catch {
            Write-Host "  Details: Unable to read certificate"
        }
    } else {
        Write-Host "  Status: " -NoNewline
        Write-Host "Not Initialized" -ForegroundColor Red
    }
    
    # Database Status
    Write-Host "`nDatabase:" -ForegroundColor Yellow
    $dbPath = $Global:OVPN_CONFIG.DatabasePath
    if (Test-Path $dbPath) {
        Write-Host "  Status: " -NoNewline
        Write-Host "Initialized" -ForegroundColor Green
        Write-Host "  Path: $dbPath"
        
        # Get client count
        try {
            Import-Module PSSQLite -ErrorAction Stop
            $clientCount = (Invoke-SqliteQuery -DataSource $dbPath -Query "SELECT COUNT(*) as count FROM clients;").count
            $activeCount = (Invoke-SqliteQuery -DataSource $dbPath -Query "SELECT COUNT(*) as count FROM clients WHERE is_revoked = 0;").count
            Write-Host "  Total Clients: $clientCount"
            Write-Host "  Active Clients: $activeCount"
        } catch {
            Write-Host "  Clients: Unable to query database"
        }
    } else {
        Write-Host "  Status: " -NoNewline
        Write-Host "Not Initialized" -ForegroundColor Red
    }
    
    # Server Configuration
    Write-Host "`nServer Configuration:" -ForegroundColor Yellow
    $configPath = Join-Path $Global:OVPN_CONFIG.ConfigPath "server.ovpn"
    if (Test-Path $configPath) {
        Write-Host "  Status: " -NoNewline
        Write-Host "Configured" -ForegroundColor Green
        Write-Host "  Path: $configPath"
    } else {
        Write-Host "  Status: " -NoNewline
        Write-Host "Not Configured" -ForegroundColor Red
    }
    
    Write-Host "`n$('='*80)`n" -ForegroundColor Cyan
}

function Get-CertificateInfo {
    [CmdletBinding()]
    param(
        [string]$CertPath
    )

    if (-not (Test-Path $CertPath)) {
        throw "Certificate not found: $CertPath"
    }

    $opensslPath = $Global:OPENSSL_PATH
    if (-not $opensslPath) {
        $opensslPath = "C:\Program Files\OpenSSL-Win64\bin\openssl.exe"
    }

    if (-not (Test-Path $opensslPath)) {
        throw "OpenSSL not found"
    }

    $opensslArgs = @(
        "x509"
        "-in", $CertPath
        "-noout"
        "-subject"
        "-dates"
    )
    
    $output = & $opensslPath $opensslArgs 2>&1
    
    $info = @{
        Subject = ($output | Where-Object { $_ -match "subject=" }) -replace "subject=", ""
        NotBefore = ($output | Where-Object { $_ -match "notBefore=" }) -replace "notBefore=", ""
        NotAfter = ($output | Where-Object { $_ -match "notAfter=" }) -replace "notAfter=", ""
    }
    
    return [PSCustomObject]$info
}

# Export all functions
Export-ModuleMember -Function @(
    'Initialize-Logging',
    'Write-Log',
    'Test-IPAddress',
    'Test-SubnetMask',
    'Test-PortNumber',
    'Test-ClientNameValid',
    'Get-ServerHostname',
    'Get-PublicIPAddress',
    'Get-LocalIPAddresses',
    'Test-PortOpen',
    'New-RandomPassword',
    'Get-SecureString',
    'ConvertTo-PlainText',
    'Show-SystemStatus',
    'Get-CertificateInfo'
)