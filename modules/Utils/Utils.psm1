################################################################################
# modules/Utils/Utils.psm1
# Utility Functions for OpenVPN Management Suite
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

    $opensslArgs = @(
        "x509"
        "-in", "`"$CertPath`""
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

function Get-OpenSSLModulesPath {
    [CmdletBinding()]
    param(
        [string]$OpenSSLPath
    )

    try {
        if (-not $OpenSSLPath -or -not (Test-Path $OpenSSLPath)) {
            return $null
        }

        $version = & $OpenSSLPath version 2>$null
        if ($version -notmatch '^OpenSSL\s+3\.') {
            return $null
        }

        $info = & $OpenSSLPath version -a 2>$null
        $moduleDir = $null
        if ($info -match 'MODULESDIR:\s*"([^"]+)"') {
            $moduleDir = $Matches[1]
            if ($moduleDir -and (Test-Path $moduleDir)) {
                return $moduleDir
            }
        }

        if ($info -match 'OPENSSLDIR:\s*"([^"]+)"') {
            $openSslDir = $Matches[1]
            if ($openSslDir) {
                $candidates = @(
                    (Join-Path $openSslDir "lib\\ossl-modules"),
                    (Join-Path $openSslDir "ossl-modules"),
                    (Join-Path $openSslDir "providers")
                )
                foreach ($candidate in $candidates) {
                    if (Test-Path $candidate) {
                        return $candidate
                    }
                }
            }
        }

        $binDir = Split-Path $OpenSSLPath -Parent
        if (-not $binDir) {
            return $null
        }
        $parentDir = Split-Path $binDir -Parent
        $candidates = @()
        $candidates += (Join-Path $binDir "providers")
        if ($parentDir) {
            $candidates += @(
                (Join-Path $parentDir "providers"),
                (Join-Path $parentDir "lib\\ossl-modules"),
                (Join-Path $parentDir "lib64\\ossl-modules"),
                (Join-Path $parentDir "ossl-modules")
            )
        }
        foreach ($candidate in $candidates) {
            if (Test-Path $candidate) {
                return $candidate
            }
        }
    }
    catch {
        return $null
    }

    return $null
}

function Test-OpenSSLProvidersAvailable {
    [CmdletBinding()]
    param(
        [string]$OpenSSLPath
    )

    try {
        if (-not $OpenSSLPath -or -not (Test-Path $OpenSSLPath)) {
            return $false
        }

        $version = & $OpenSSLPath version 2>$null
        if ($version -notmatch '^OpenSSL\s+3\.') {
            return $true
        }

        $moduleDir = Get-OpenSSLModulesPath -OpenSSLPath $OpenSSLPath
        return [bool]$moduleDir
    }
    catch {
        return $false
    }
}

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

function Get-ServerHostname {
    [CmdletBinding()]
    param()

    try {
        $hostname = [System.Net.Dns]::GetHostEntry([string]$env:COMPUTERNAME).HostName
        
        if (-not $hostname -or $hostname -eq $env:COMPUTERNAME) {
            # Fallback to computername
            return $env:COMPUTERNAME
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

    try {
        $ip = (Invoke-WebRequest -Uri "https://api.ipify.org" -UseBasicParsing -TimeoutSec 5).Content
        return $ip.Trim()
    }
    catch {
        Write-Log "Failed to get public IP address: $_" -Level Warning
        return $null
    }
}

# Export all functions
Export-ModuleMember -Function @(
    'Show-SystemStatus',
    'Get-CertificateInfo',
    'Get-OpenSSLModulesPath',
    'Test-OpenSSLProvidersAvailable',
    'Test-IPAddress',
    'Test-SubnetMask',
    'Test-PortNumber',
    'Test-ClientNameValid',
    'Get-ServerHostname',
    'Get-PublicIPAddress'
)
