################################################################################
# modules/Installer/Installer.psm1
# OpenVPN Installation and System Initialization
################################################################################

function Invoke-Installation {
    [CmdletBinding()]
    param(
        [switch]$Quickstart,
        [switch]$Force,
        [switch]$NoCRL
    )

    Write-Host "`n=================================================================================" -ForegroundColor Cyan
    Write-Host "OpenVPN Management Suite Installer v$($Global:OVPN_CONFIG.Version)" -ForegroundColor Cyan
    Write-Host "================================================================================`n" -ForegroundColor Cyan

    if ($Quickstart) {
        Write-Host "Running in QUICKSTART mode (extended key lifetimes, minimal prompts)`n" -ForegroundColor Yellow
    }

    try {
        # Step 1: Check system requirements
        Write-Host "[1/10] Checking system requirements..." -ForegroundColor Cyan
        Test-SystemRequirements
        
        # Step 2: Install prerequisites
        Write-Host "`n[2/10] Installing prerequisites..." -ForegroundColor Cyan
        Install-Prerequisites
        
        # Step 3: Install OpenVPN (latest version)
        Write-Host "`n[3/10] Installing OpenVPN (checking latest version)..." -ForegroundColor Cyan
        Install-OpenVPN -Force:$Force
        
        # Step 4: Install OpenSSL (latest version)
        Write-Host "`n[4/10] Installing OpenSSL (checking latest version)..." -ForegroundColor Cyan
        Install-OpenSSL -Force:$Force
        
        # Step 5: Create directory structure
        Write-Host "`n[5/10] Creating directory structure..." -ForegroundColor Cyan
        Initialize-DirectoryStructure
        
        # Step 6: Initialize database
        Write-Host "`n[6/10] Initializing database..." -ForegroundColor Cyan
        Initialize-Database
        
        # Step 7: Initialize PKI
        Write-Host "`n[7/10] Initializing Certificate Authority..." -ForegroundColor Cyan
        $certConfig = Get-CertificateConfiguration -Quickstart:$Quickstart
        Initialize-PKI -Quickstart:$Quickstart -CertConfig $certConfig -EnableCRL:(-not $NoCRL)
        
        # Step 8: Generate server configuration
        Write-Host "`n[8/10] Generating server configuration..." -ForegroundColor Cyan
        New-DefaultServerConfig
        
        # Step 9: Initial backup
        Write-Host "`n[10/10] Creating initial backup..." -ForegroundColor Cyan
        Invoke-Backup -Description "Initial installation backup"
        
        Write-Host "`n=================================================================================" -ForegroundColor Green
        Write-Host "Installation completed successfully!" -ForegroundColor Green
        Write-Host "=================================================================================`n" -ForegroundColor Green
        
        Write-Host "Next steps:" -ForegroundColor Yellow
        Write-Host "  1. Configure server: .\ovpn-mgmt.ps1 server config" -ForegroundColor White
        Write-Host "  2. Start server: .\ovpn-mgmt.ps1 server start" -ForegroundColor White
        Write-Host "  3. Create client: .\ovpn-mgmt.ps1 client create <client-name>`n" -ForegroundColor White
        
        if (-not $NoCRL) {
            Write-Host "CRL (Certificate Revocation List) is enabled by default." -ForegroundColor Cyan
        }
    }
    catch {
        Write-Host "`n=================================================================================" -ForegroundColor Red
        Write-Host "Installation failed: $_" -ForegroundColor Red
        Write-Host "=================================================================================`n" -ForegroundColor Red
        throw
    }
}

function Invoke-Update {
    [CmdletBinding()]
    param(
        [switch]$OpenVPN,
        [switch]$OpenSSL,
        [switch]$Force
    )

    Write-Host "`n=================================================================================" -ForegroundColor Cyan
    Write-Host "OpenVPN Management Suite Updater v$($Global:OVPN_CONFIG.Version)" -ForegroundColor Cyan
    Write-Host "================================================================================`n" -ForegroundColor Cyan

    try {
        # Backup before update
        Write-Host "[1/4] Creating backup before update..." -ForegroundColor Cyan
        Invoke-Backup -Description "Pre-update backup $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        
        # Update OpenVPN if requested or by default
        if ($OpenVPN -or (-not $OpenSSL)) {
            Write-Host "`n[2/4] Updating OpenVPN to latest version..." -ForegroundColor Cyan
            Install-OpenVPN -Force:$true
        }
        
        # Update OpenSSL if requested or by default
        if ($OpenSSL -or (-not $OpenVPN)) {
            Write-Host "`n[3/4] Updating OpenSSL to latest version..." -ForegroundColor Cyan
            Install-OpenSSL -Force:$true
        }
        
        # Verify installation
        Write-Host "`n[4/4] Verifying installation..." -ForegroundColor Cyan
        Test-SystemRequirements
        
        Write-Host "`n=================================================================================" -ForegroundColor Green
        Write-Host "Update completed successfully!" -ForegroundColor Green
        Write-Host "=================================================================================`n" -ForegroundColor Green
    }
    catch {
        Write-Host "`n=================================================================================" -ForegroundColor Red
        Write-Host "Update failed: $_" -ForegroundColor Red
        Write-Host "=================================================================================`n" -ForegroundColor Red
        throw
    }
}

function Get-CertificateConfiguration {
    [CmdletBinding()]
    param(
        [switch]$Quickstart
    )

    if ($Quickstart) {
        # Use defaults for quickstart
        return @{
            CACountry = "US"
            CAState = "State"
            CALocality = "City"
            CAOrganization = "OpenVPN-MGMT"
            CAOrganizationalUnit = "CA"
            CACommonName = "OpenVPN-CA-$(Get-ServerHostname)"
            CAKeyLifetime = 3650
            ServerKeyLifetime = 3650
            ClientKeyLifetime = 3650
        }
    }

    Write-Host "`nCertificate Authority Configuration" -ForegroundColor Yellow
    Write-Host "Press Enter to use defaults shown in [brackets]`n" -ForegroundColor Gray

    $config = @{}
    
    $country = Read-Host "Country Code [US]"
    $config.CACountry = if ($country) { $country } else { "US" }
    
    $state = Read-Host "State/Province [State]"
    $config.CAState = if ($state) { $state } else { "State" }
    
    $city = Read-Host "City/Locality [City]"
    $config.CALocality = if ($city) { $city } else { "City" }
    
    $org = Read-Host "Organization [OpenVPN-MGMT]"
    $config.CAOrganization = if ($org) { $org } else { "OpenVPN-MGMT" }
    
    $ou = Read-Host "Organizational Unit [CA]"
    $config.CAOrganizationalUnit = if ($ou) { $ou } else { "CA" }
    
    $defaultCN = "OpenVPN-CA-$(Get-ServerHostname)"
    $cn = Read-Host "Common Name [$defaultCN]"
    $config.CACommonName = if ($cn) { $cn } else { $defaultCN }
    
    $caLife = Read-Host "CA Certificate Lifetime (days) [3650]"
    $config.CAKeyLifetime = if ($caLife) { [int]$caLife } else { 3650 }
    
    $serverLife = Read-Host "Server Certificate Lifetime (days) [825]"
    $config.ServerKeyLifetime = if ($serverLife) { [int]$serverLife } else { 825 }
    
    $clientLife = Read-Host "Client Certificate Lifetime (days) [365]"
    $config.ClientKeyLifetime = if ($clientLife) { [int]$clientLife } else { 365 }
    
    return $config
}

function Test-SystemRequirements {
    # Check Windows version
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    Write-Host "  [OK] OS: $($os.Caption)" -ForegroundColor Green
    
    if ($os.ProductType -ne 3) {
        Write-Warning "This tool is designed for Windows Server. You are running: $($os.Caption)"
    }
    
    # Check PowerShell version
    $psVersion = $PSVersionTable.PSVersion
    $requiredVersion = [System.Version]$Global:OVPN_CONFIG.MinPowerShellVer
    
    if ($psVersion -lt $requiredVersion) {
        throw "PowerShell $requiredVersion or higher required. Current version: $psVersion"
    }
    
    Write-Host "  [OK] PowerShell version: $psVersion" -ForegroundColor Green
    
    # Check if running as administrator
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    
    if (-not $isAdmin) {
        throw "This script must be run as Administrator"
    }
    
    Write-Host "  [OK] Running as Administrator" -ForegroundColor Green
}

function Get-TempDir {
    $tempDir = $env:TEMP
    if (-not $tempDir) {
        $tempDir = $env:TMP
    }
    if (-not $tempDir) {
        $tempDir = [System.IO.Path]::GetTempPath()
    }
    if (-not $tempDir) {
        throw "TEMP directory is not available. Please set TEMP or TMP."
    }
    return $tempDir
}

function Install-Prerequisites {
    # Install required PowerShell modules
    foreach ($moduleName in $Global:OVPN_CONFIG.RequiredModules) {
        if (-not (Get-Module -ListAvailable -Name $moduleName)) {
            Write-Host "  Installing module: $moduleName..." -ForegroundColor Cyan
            Install-Module -Name $moduleName -Force -Scope CurrentUser -AllowClobber -ErrorAction Stop
            Write-Host "  [OK] $moduleName installed" -ForegroundColor Green
        }
        else {
            Write-Host "  [OK] $moduleName already installed" -ForegroundColor Green
        }
    }
}

function Get-OpenVPNCommunityInstallerUrl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$CommunityUrl
    )

    try {
        $headers = @{ "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) OpenVPN-MGMT/1.0" }
        $response = Invoke-WebRequest -Uri $CommunityUrl -UseBasicParsing -Headers $headers -ErrorAction Stop
        $baseUri = $response.BaseResponse.ResponseUri

        $link = $response.Links |
            Where-Object { $_.href -match 'OpenVPN-[0-9._a-zA-Z-]+-amd64\.msi' } |
            Select-Object -First 1

        $url = $null
        if ($link) {
            $url = $link.href
        }
        else {
            $match = [regex]::Match($response.Content, 'https?://[^"\s>]*OpenVPN-[0-9._a-zA-Z-]+-amd64\.msi')
            if ($match.Success) {
                $url = $match.Value
            }
        }

        if (-not $url) {
            return $null
        }

        if ($url -match '^https?://') {
            return $url
        }

        return (New-Object System.Uri($baseUri, $url)).AbsoluteUri
    }
    catch {
        return $null
    }
}

function Get-LatestOpenVPNInstallerInfo {
    [CmdletBinding()]
    param()

    $communityUrl = $Global:OVPN_CONFIG.OpenVPNUrl
    $resolvedUrl = Get-OpenVPNCommunityInstallerUrl -CommunityUrl $communityUrl

    $version = $null
    $build = $null

    if ($resolvedUrl) {
        $fileName = Split-Path $resolvedUrl -Leaf
        if ($fileName -match '^OpenVPN-([0-9.]+)-I(\d+)-amd64\.msi$') {
            $version = $Matches[1]
            $build = $Matches[2]
        }
        elseif ($fileName -match '^OpenVPN-([0-9.]+)-amd64\.msi$') {
            $version = $Matches[1]
        }
    }

    return [PSCustomObject]@{
        Version      = $version
        Build        = $build
        InstallerUrl = $resolvedUrl
        SourcePage   = $communityUrl
    }
}

function Install-OpenSSL {
    [CmdletBinding()]
    param(
        [switch]$Force
    )

    # Try to locate any existing openssl.exe
    $opensslCmd = Get-Command openssl.exe -ErrorAction SilentlyContinue
    if ($opensslCmd -and -not $Force) {
        $providersOk = if (Get-Command Test-OpenSSLProvidersAvailable -ErrorAction SilentlyContinue) {
            Test-OpenSSLProvidersAvailable -OpenSSLPath $opensslCmd.Source
        } else {
            $true
        }
        if ($providersOk) {
            Write-Host "  [OK] OpenSSL already available at $($opensslCmd.Source)" -ForegroundColor Green
            $Global:OPENSSL_PATH = $opensslCmd.Source
            $modulesPath = if (Get-Command Get-OpenSSLModulesPath -ErrorAction SilentlyContinue) {
                Get-OpenSSLModulesPath -OpenSSLPath $Global:OPENSSL_PATH
            } else { $null }
            if ($modulesPath) { $env:OPENSSL_MODULES = $modulesPath }
            return
        }
        Write-Host "  [WARN] OpenSSL at $($opensslCmd.Source) lacks provider modules, continuing search..." -ForegroundColor Yellow
    }

    $openvpnOpenSSL = "C:\Program Files\OpenVPN\bin\openssl.exe"
    if (Test-Path $openvpnOpenSSL) {
        $providersOk = if (Get-Command Test-OpenSSLProvidersAvailable -ErrorAction SilentlyContinue) {
            Test-OpenSSLProvidersAvailable -OpenSSLPath $openvpnOpenSSL
        } else {
            $true
        }
        if ($providersOk) {
            Write-Host "  [OK] OpenSSL found at $openvpnOpenSSL" -ForegroundColor Green
            $Global:OPENSSL_PATH = $openvpnOpenSSL
            $modulesPath = if (Get-Command Get-OpenSSLModulesPath -ErrorAction SilentlyContinue) {
                Get-OpenSSLModulesPath -OpenSSLPath $Global:OPENSSL_PATH
            } else { $null }
            if ($modulesPath) { $env:OPENSSL_MODULES = $modulesPath }
            return
        }
        Write-Host "  [WARN] OpenSSL at $openvpnOpenSSL lacks provider modules, continuing search..." -ForegroundColor Yellow
    }

    # Check common installation paths
    $commonPaths = @(
        "C:\Program Files\OpenSSL-Win64\bin\openssl.exe",
        "C:\Program Files\OpenSSL-Win32\bin\openssl.exe",
        "C:\Program Files\Git\usr\bin\openssl.exe"
    )

    foreach ($path in $commonPaths) {
        if (Test-Path $path) {
            $providersOk = if (Get-Command Test-OpenSSLProvidersAvailable -ErrorAction SilentlyContinue) {
                Test-OpenSSLProvidersAvailable -OpenSSLPath $path
            } else {
                $true
            }
            if ($providersOk) {
                Write-Host "  [OK] OpenSSL found at $path" -ForegroundColor Green
                $Global:OPENSSL_PATH = $path
                $modulesPath = if (Get-Command Get-OpenSSLModulesPath -ErrorAction SilentlyContinue) {
                    Get-OpenSSLModulesPath -OpenSSLPath $Global:OPENSSL_PATH
                } else { $null }
                if ($modulesPath) { $env:OPENSSL_MODULES = $modulesPath }
                if (-not $Force) { return }
            }
            else {
                Write-Host "  [WARN] OpenSSL at $path lacks provider modules, continuing search..." -ForegroundColor Yellow
            }
        }
    }

    $installerDir = Join-Path $Global:OVPN_CONFIG.BasePath "installers"
    if (-not (Test-Path $installerDir)) {
        New-Item -Path $installerDir -ItemType Directory -Force | Out-Null
    }
    $preseedPaths = @(
        $env:OPENSSL_MSI_PATH,
        (Join-Path $installerDir "Win64OpenSSL_Light.msi"),
        (Join-Path $installerDir "Win64OpenSSL.msi"),
        (Join-Path $installerDir "OpenSSL.msi")
    )
    foreach ($path in $preseedPaths) {
        if ($path -and (Test-Path $path)) {
            Write-Host "  [OK] Using local OpenSSL installer at $path" -ForegroundColor Green
            $msiPath = $path
            break
        }
    }
    
    if (-not $msiPath) {
        Write-Host "  Downloading latest OpenSSL for Windows (Win64)..." -ForegroundColor Cyan
    
        # Use the latest stable version - OpenSSL 3.6.1 Light
        $msiUrl = "https://slproweb.com/download/Win64OpenSSL_Light-3_6_1.msi"
        $tempDir = Get-TempDir
        $msiPath = Join-Path $tempDir "Win64OpenSSL.msi"

        try {
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $msiUrl -OutFile $msiPath -UseBasicParsing -ErrorAction Stop
            $ProgressPreference = 'Continue'
            Write-Host "  Downloaded OpenSSL 3.6.1 Light installer" -ForegroundColor Green
        }
        catch {
            Write-Host "  Failed with 3.6.1, trying LTS version 3.5.4..." -ForegroundColor Yellow
            
            $fallbackUrl = "https://slproweb.com/download/Win64OpenSSL_Light-3_5_4.msi"
            
            try {
                $ProgressPreference = 'SilentlyContinue'
                Invoke-WebRequest -Uri $fallbackUrl -OutFile $msiPath -UseBasicParsing -ErrorAction Stop
                $ProgressPreference = 'Continue'
                Write-Host "  Downloaded OpenSSL 3.5.4 Light (LTS) installer" -ForegroundColor Green
            }
            catch {
                $bits = Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue
                if ($bits) {
                    try {
                        Start-BitsTransfer -Source $fallbackUrl -Destination $msiPath -ErrorAction Stop
                        Write-Host "  Downloaded OpenSSL 3.5.4 Light (LTS) installer via BITS" -ForegroundColor Green
                    }
                    catch {
                        throw "Failed to download OpenSSL MSI. Place the installer at $installerDir\\Win64OpenSSL.msi or set OPENSSL_MSI_PATH."
                    }
                }
                else {
                    throw "Failed to download OpenSSL MSI. Place the installer at $installerDir\\Win64OpenSSL.msi or set OPENSSL_MSI_PATH."
                }
            }
        }
    }

    Write-Host "  Installing OpenSSL..." -ForegroundColor Cyan
    
    $msiArgs = @(
        "/i"
        "`"$msiPath`""
        "/qn"
        "/norestart"
        "/L*V"
        "`"$tempDir\openssl-install.log`""
    )

    $process = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgs -Wait -PassThru

    if ($process.ExitCode -ne 0) {
        throw "OpenSSL installation failed with exit code: $($process.ExitCode)"
    }

    Remove-Item $msiPath -Force -ErrorAction SilentlyContinue

    $installedPaths = @(
        "C:\Program Files\OpenSSL-Win64\bin\openssl.exe",
        "C:\Program Files\OpenSSL-Win32\bin\openssl.exe"
    )

    foreach ($path in $installedPaths) {
        if (Test-Path $path) {
            Write-Host "  [OK] OpenSSL installed at $path" -ForegroundColor Green
            $Global:OPENSSL_PATH = $path
            $modulesPath = if (Get-Command Get-OpenSSLModulesPath -ErrorAction SilentlyContinue) {
                Get-OpenSSLModulesPath -OpenSSLPath $Global:OPENSSL_PATH
            } else { $null }
            if ($modulesPath) { $env:OPENSSL_MODULES = $modulesPath }
            return
        }
    }

    throw "OpenSSL installation completed but executable not found"
}

function Install-OpenVPN {
    [CmdletBinding()]
    param(
        [switch]$Force
    )

    $openvpnPath = "C:\Program Files\OpenVPN\bin\openvpn.exe"

    if ((Test-Path $openvpnPath) -and -not $Force) {
        Write-Host "  [OK] OpenVPN already installed" -ForegroundColor Green
        return
    }

    $installerInfo = Get-LatestOpenVPNInstallerInfo
    $version = $installerInfo.Version
    $installerUrl = $installerInfo.InstallerUrl

    if (-not $installerUrl) {
        throw "Failed to discover OpenVPN installer from $($installerInfo.SourcePage)"
    }

    if ($version) {
        Write-Host "  Latest OpenVPN version: $version" -ForegroundColor Gray
        Write-Host "  Downloading OpenVPN $version..." -ForegroundColor Cyan
    }
    else {
        Write-Host "  Latest OpenVPN version: unknown (downloading latest MSI)..." -ForegroundColor Gray
        Write-Host "  Downloading OpenVPN..." -ForegroundColor Cyan
    }

    $tempDir = Get-TempDir
    $installerPath = Join-Path $tempDir "OpenVPN-Installer.msi"

    try {
        $ProgressPreference = 'SilentlyContinue'
        $headers = @{ "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) OpenVPN-MGMT/1.0" }
        Invoke-WebRequest -Uri $installerUrl -OutFile $installerPath -UseBasicParsing -Headers $headers -ErrorAction Stop
        $ProgressPreference = 'Continue'
        
        $fileSizeMB = [math]::Round((Get-Item $installerPath).Length / 1MB, 2)
        Write-Host "  Downloaded successfully ($fileSizeMB MB)" -ForegroundColor Green
    }
    catch {
        throw "Failed to download OpenVPN installer from $installerUrl. Error: $($_.Exception.Message)"
    }

    Write-Host "  Installing OpenVPN..." -ForegroundColor Cyan
    
    $msiArgs = @(
        "/i"
        "`"$installerPath`""
        "/qn"
        "/norestart"
        "ADDLOCAL=ALL"
        "/L*V"
        "`"$tempDir\openvpn-install.log`""
    )

    $process = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgs -Wait -PassThru

    if ($process.ExitCode -ne 0 -and $process.ExitCode -ne 3010) {
        throw "OpenVPN installation failed with exit code: $($process.ExitCode)"
    }

    if (-not (Test-Path $openvpnPath)) {
        throw "OpenVPN installation completed but executable not found"
    }

    if ($version) {
        Write-Host "  [OK] OpenVPN $version installed successfully" -ForegroundColor Green
    }
    else {
        Write-Host "  [OK] OpenVPN installed successfully" -ForegroundColor Green
    }
    Remove-Item $installerPath -Force -ErrorAction SilentlyContinue
}

function Initialize-DirectoryStructure {
    $directories = @(
        $Global:OVPN_CONFIG.BasePath,
        $Global:OVPN_CONFIG.ConfigPath,
        (Join-Path $Global:OVPN_CONFIG.CertPath "ca"),
        (Join-Path $Global:OVPN_CONFIG.CertPath "server"),
        (Join-Path $Global:OVPN_CONFIG.CertPath "clients"),
        (Join-Path $Global:OVPN_CONFIG.CertPath "crl"),
        (Split-Path $Global:OVPN_CONFIG.DatabasePath -Parent),
        $Global:OVPN_CONFIG.LogPath,
        $Global:OVPN_CONFIG.BackupPath,
        (Join-Path $Global:OVPN_CONFIG.BasePath "profiles")
    )

    foreach ($dir in $directories) {
        if (-not (Test-Path $dir)) {
            New-Item -Path $dir -ItemType Directory -Force | Out-Null
            Write-Host "  Created: $dir" -ForegroundColor Gray
        }
    }

    Write-Host "  [OK] Directory structure created" -ForegroundColor Green
}

function Initialize-PKI {
    [CmdletBinding()]
    param(
        [switch]$Quickstart,
        [hashtable]$CertConfig,
        [bool]$EnableCRL = $true
    )

    $caKeyPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca\ca.key"
    $serverKeyPath = Join-Path $Global:OVPN_CONFIG.CertPath "server\server.key"
    
    if (Test-Path $caKeyPath) {
        Write-Host "  [OK] CA already initialized" -ForegroundColor Green
        
        if (-not (Test-Path $serverKeyPath)) {
            Write-Host "  [WARN] Server certificates missing, generating now..." -ForegroundColor Yellow
            New-ServerCertManual -KeyLifetime $CertConfig.ServerKeyLifetime -CertConfig $CertConfig
            New-DHParams
            New-TLSAuthKey
        }
        
        if ($EnableCRL) {
            Initialize-CRL
        }
        return
    }

    Write-Host "  Initializing Certificate Authority..." -ForegroundColor Cyan
    New-CAManual -KeyLifetime $CertConfig.CAKeyLifetime -CertConfig $CertConfig
    Write-Host "  [OK] Certificate Authority initialized" -ForegroundColor Green
    
    Write-Host "  Generating server certificates..." -ForegroundColor Cyan
    New-ServerCertManual -KeyLifetime $CertConfig.ServerKeyLifetime -CertConfig $CertConfig
    Write-Host "  [OK] Server certificates generated" -ForegroundColor Green
    
    Write-Host "  Generating DH parameters (this will take several minutes)..." -ForegroundColor Cyan
    New-DHParams
    Write-Host "  [OK] DH parameters generated" -ForegroundColor Green
    
    Write-Host "  Generating TLS-Auth key..." -ForegroundColor Cyan
    New-TLSAuthKey
    Write-Host "  [OK] TLS-Auth key generated" -ForegroundColor Green
    
    if ($EnableCRL) {
        Write-Host "  Initializing Certificate Revocation List..." -ForegroundColor Cyan
        Initialize-CRL
        Write-Host "  [OK] CRL initialized" -ForegroundColor Green
        
        # Save CRL status
        Set-ServerConfig -Key "crl_enabled" -Value "true"
    }
}

function Initialize-CRL {
    $crlPath = Join-Path $Global:OVPN_CONFIG.CertPath "crl\crl.pem"
    $crlDir = Split-Path $crlPath -Parent
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $caPass = Join-Path $caPath "ca.pass"
    $indexFile = Join-Path $caPath "index.txt"
    $serialFile = Join-Path $caPath "serial"
    $issuedDir = Join-Path $caPath "issued"
    
    # Ensure CRL/CA directories exist
    if (-not (Test-Path $crlDir)) {
        New-Item -Path $crlDir -ItemType Directory -Force | Out-Null
    }
    if (-not (Test-Path $issuedDir)) {
        New-Item -Path $issuedDir -ItemType Directory -Force | Out-Null
    }
    
    # Create index.txt if missing
    if (-not (Test-Path $indexFile)) {
        New-Item -Path $indexFile -ItemType File -Force | Out-Null
    }
    
    # Create serial if missing (required by OpenSSL CA config)
    if (-not (Test-Path $serialFile)) {
        "01" | Out-File -FilePath $serialFile -Encoding ASCII -NoNewline
    }
    
    # Read CA password (supports DPAPI-encrypted or legacy plaintext)
    $password = Get-CAPlaintextPassphrase -PassFilePath $caPass
    
    $providerConfig = ""
    if ($Global:OPENSSL_PATH -and (Test-Path $Global:OPENSSL_PATH)) {
        $opensslVersion = & $Global:OPENSSL_PATH version 2>$null
        if ($opensslVersion -match '^OpenSSL\s+3\.') {
            $providerConfig = @"
openssl_conf = openssl_init

[ openssl_init ]
providers = provider_sect

[ provider_sect ]
default = default_sect
base = base_sect

[ default_sect ]
activate = 1

[ base_sect ]
activate = 1
"@
        }
    }
    
    # Create minimal openssl.cnf for CRL generation
    $caPathEsc = $caPath -replace '\\','\\\\'
    $crlConfig = @"
$providerConfig
[ ca ]
default_ca = CA_default

[ CA_default ]
dir = $caPathEsc
database = `$dir/index.txt
serial = `$dir/serial
new_certs_dir = `$dir/issued
certificate = `$dir/ca.crt
private_key = `$dir/ca.key
default_md = sha256
default_crl_days = 30
policy = policy_anything

[ policy_anything ]
countryName            = optional
stateOrProvinceName    = optional
localityName           = optional
organizationName       = optional
organizationalUnitName = optional
commonName             = supplied
emailAddress           = optional
"@
    
    $configPath = Join-Path $caPath "crl.cnf"
    $crlConfig | Out-File -FilePath $configPath -Encoding ASCII
    
    # Generate CRL
    $providerArgs = ""
    $providerPath = $null
    if ($Global:OPENSSL_PATH -and (Test-Path $Global:OPENSSL_PATH)) {
        $opensslVersion = & $Global:OPENSSL_PATH version 2>$null
        if ($opensslVersion -match '^OpenSSL\s+3\.') {
            $providerArgs = "-provider default -provider base"
            $providerPath = if (Get-Command Get-OpenSSLModulesPath -ErrorAction SilentlyContinue) {
                Get-OpenSSLModulesPath -OpenSSLPath $Global:OPENSSL_PATH
            } else { $null }
            if ($providerPath) {
                $providerArgs = "-provider default -provider base -provider-path `"$providerPath`""
            }
        }
    }
    
    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $Global:OPENSSL_PATH
    $processInfo.Arguments = "ca $providerArgs -config `"$configPath`" -gencrl -passin stdin -out `"$crlPath`""
    $processInfo.RedirectStandardInput = $true
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true
    if ($providerPath) {
        $processInfo.Environment["OPENSSL_MODULES"] = $providerPath
    }
    
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $processInfo
    $process.Start() | Out-Null
    $process.StandardInput.WriteLine($password)
    $process.StandardInput.Close()
    $process.WaitForExit()
    
    if ($process.ExitCode -ne 0) {
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $detail = if ($stderr) { $stderr.Trim() } elseif ($stdout) { $stdout.Trim() } else { "No output captured" }
        Write-Warning "CRL generation returned exit code $($process.ExitCode): $detail"
    }
}

function Get-CAPlaintextPassphrase {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PassFilePath
    )

    if (Get-Command Get-CAPassphrase -ErrorAction SilentlyContinue) {
        try {
            return (Get-CAPassphrase)
        }
        catch {
            # fall back to manual handling below
        }
    }

    if (-not (Test-Path $PassFilePath)) {
        throw "CA passphrase file not found: $PassFilePath"
    }

    $rawContent = Get-Content $PassFilePath -Raw
    $rawContent = if ($null -ne $rawContent) { $rawContent.Trim() } else { "" }

    if (-not $rawContent) {
        throw "CA passphrase file is empty: $PassFilePath"
    }

    try {
        $securePassword = $rawContent | ConvertTo-SecureString -ErrorAction Stop
        $plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
        )
        if ($plainPass) { return $plainPass }
    }
    catch {
        # assume plaintext
    }

    return $rawContent
}

function New-CAManual {
    param(
        [int]$KeyLifetime = 3650,
        [hashtable]$CertConfig
    )
    
    $caDir = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $caKey = Join-Path $caDir "ca.key"
    $caCert = Join-Path $caDir "ca.crt"
    $caPass = Join-Path $caDir "ca.pass"
    
    if (-not $Global:OPENSSL_PATH -or -not (Test-Path $Global:OPENSSL_PATH)) {
        throw "OpenSSL not found"
    }
    
    $openssl = $Global:OPENSSL_PATH
    $password = New-RandomPassword -Length 32
    
    $securePassword = ConvertTo-SecureString $password -AsPlainText -Force
    $encryptedPassword = $securePassword | ConvertFrom-SecureString
    $encryptedPassword | Out-File -FilePath $caPass -Encoding UTF8 -NoNewline
    
    try {
        icacls $caPass /inheritance:r /grant "Administrators:F" 2>&1 | Out-Null
    }
    catch {
        Write-Warning "Could not set file permissions on CA password file"
    }
    
    # Generate CA key
    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $openssl
    $processInfo.Arguments = "genrsa -aes256 -passout stdin -out `"$caKey`" 4096"
    $processInfo.RedirectStandardInput = $true
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true
    
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $processInfo
    $process.Start() | Out-Null
    $process.StandardInput.WriteLine($password)
    $process.StandardInput.Close()
    $process.WaitForExit()
    
    if ($process.ExitCode -ne 0) {
        throw "Failed to generate CA private key"
    }
    
    # Create CA certificate with config
    $tempDir = Get-TempDir
    $caExtConfigPath = Join-Path $tempDir "ca_ext_$([Guid]::NewGuid().ToString()).cnf"
    $caExtConfig = @"
[ req ]
distinguished_name = req_distinguished_name
x509_extensions = v3_ca

[ req_distinguished_name ]

[ v3_ca ]
basicConstraints = critical, CA:TRUE
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
extendedKeyUsage = serverAuth, clientAuth
"@
    $caExtConfig | Out-File -FilePath $caExtConfigPath -Encoding ASCII
    
    try {
        $subj = "/C=$($CertConfig.CACountry)/ST=$($CertConfig.CAState)/L=$($CertConfig.CALocality)/O=$($CertConfig.CAOrganization)/OU=$($CertConfig.CAOrganizationalUnit)/CN=$($CertConfig.CACommonName)"
        
        $processInfo = New-Object System.Diagnostics.ProcessStartInfo
        $processInfo.FileName = $openssl
        $processInfo.Arguments = "req -new -x509 -days $KeyLifetime -key `"$caKey`" -passin stdin -out `"$caCert`" -subj `"$subj`" -config `"$caExtConfigPath`""
        $processInfo.RedirectStandardInput = $true
        $processInfo.RedirectStandardOutput = $true
        $processInfo.RedirectStandardError = $true
        $processInfo.UseShellExecute = $false
        $processInfo.CreateNoWindow = $true
        
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $processInfo
        $process.Start() | Out-Null
        $process.StandardInput.WriteLine($password)
        $process.StandardInput.Close()
        $process.WaitForExit()
        
        if ($process.ExitCode -ne 0) {
            throw "Failed to generate CA certificate"
        }
    }
    finally {
        if (Test-Path $caExtConfigPath) {
            Remove-Item $caExtConfigPath -Force -ErrorAction SilentlyContinue
        }
    }
    
    # Create index.txt for CRL
    $indexFile = Join-Path $caDir "index.txt"
    New-Item -Path $indexFile -ItemType File -Force | Out-Null
}

function New-ServerCertManual {
    param(
        [int]$KeyLifetime = 825,
        [hashtable]$CertConfig
    )
    
    $serverDir = Join-Path $Global:OVPN_CONFIG.CertPath "server"
    $caDir = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $caPass = Join-Path $caDir "ca.pass"
    
    if (-not $Global:OPENSSL_PATH -or -not (Test-Path $Global:OPENSSL_PATH)) {
        throw "OpenSSL not found"
    }
    
    $openssl = $Global:OPENSSL_PATH
    
    try {
        $password = Get-CAPlaintextPassphrase -PassFilePath $caPass
    }
    catch {
        throw "Failed to read CA password: $($_.Exception.Message)"
    }
    
    if (-not (Test-Path $serverDir)) {
        New-Item -Path $serverDir -ItemType Directory -Force | Out-Null
    }

    $serverKeyPath = Join-Path $serverDir "server.key"
    $serverCsrPath = Join-Path $serverDir "server.csr"

    & $openssl genrsa -out $serverKeyPath 4096 2>&1 | Out-Null
    
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate server private key"
    }

    $tempDir = Get-TempDir
    $reqConfigPath = Join-Path $tempDir "server_req_$([Guid]::NewGuid().ToString()).cnf"

    $escape = {
        param([string]$value)
        if ($null -eq $value) { return "" }
        return ($value -replace '\\', '\\\\') -replace '"', "'"
    }

    $reqConfig = @"
[ req ]
prompt = no
distinguished_name = req_dn
string_mask = utf8only

[ req_dn ]
C = $(& $escape $CertConfig.CACountry)
ST = $(& $escape $CertConfig.CAState)
L = $(& $escape $CertConfig.CALocality)
O = $(& $escape $CertConfig.CAOrganization)
OU = Server
CN = server
"@

    $reqConfig | Out-File -FilePath $reqConfigPath -Encoding UTF8

    try {
        $processInfo = New-Object System.Diagnostics.ProcessStartInfo
        $processInfo.FileName = $openssl
        $processInfo.Arguments = "req -new -key `"$serverKeyPath`" -out `"$serverCsrPath`" -config `"$reqConfigPath`""
        $processInfo.RedirectStandardOutput = $true
        $processInfo.RedirectStandardError = $true
        $processInfo.UseShellExecute = $false
        $processInfo.CreateNoWindow = $true

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $processInfo
        $process.Start() | Out-Null
        $process.WaitForExit()

        if ($process.ExitCode -ne 0) {
            $errorOutput = $process.StandardError.ReadToEnd()
            if (-not $errorOutput) {
                $errorOutput = $process.StandardOutput.ReadToEnd()
            }
            throw "Failed to generate server CSR: $errorOutput"
        }
    }
    finally {
        if (Test-Path $reqConfigPath) {
            Remove-Item $reqConfigPath -Force -ErrorAction SilentlyContinue
        }
    }
    
    $tempDir = Get-TempDir
    $extConfigPath = Join-Path $tempDir "server_ext_$([Guid]::NewGuid().ToString()).cnf"
    $extConfig = @"
[ server_cert ]
basicConstraints = CA:FALSE
nsCertType = server
nsComment = "OpenVPN Server Certificate"
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer:always
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
"@
    $extConfig | Out-File -FilePath $extConfigPath -Encoding ASCII
    
    try {
        $processInfo = New-Object System.Diagnostics.ProcessStartInfo
        $processInfo.FileName = $openssl
        $processInfo.Arguments = "x509 -req -days $KeyLifetime -in `"$(Join-Path $serverDir 'server.csr')`" -CA `"$(Join-Path $caDir 'ca.crt')`" -CAkey `"$(Join-Path $caDir 'ca.key')`" -CAcreateserial -out `"$(Join-Path $serverDir 'server.crt')`" -passin stdin -extensions server_cert -extfile `"$extConfigPath`""
        $processInfo.RedirectStandardInput = $true
        $processInfo.RedirectStandardOutput = $true
        $processInfo.RedirectStandardError = $true
        $processInfo.UseShellExecute = $false
        $processInfo.CreateNoWindow = $true
        
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $processInfo
        $process.Start() | Out-Null
        $process.StandardInput.WriteLine($password)
        $process.StandardInput.Close()
        $process.WaitForExit()
        
        if ($process.ExitCode -ne 0) {
            throw "Failed to sign server certificate"
        }
    }
    finally {
        if (Test-Path $extConfigPath) {
            Remove-Item $extConfigPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function New-DHParams {
    $dhPath = Join-Path $Global:OVPN_CONFIG.CertPath "server\dh2048.pem"
    
    if (Test-Path $dhPath) {
        return
    }
    
    $openssl = $Global:OPENSSL_PATH
    & $openssl dhparam -out $dhPath 2048 2>&1 | Out-Null
    
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate DH parameters"
    }
}

function New-TLSAuthKey {
    $tlsAuthPath = Join-Path $Global:OVPN_CONFIG.CertPath "server\ta.key"
    
    if (Test-Path $tlsAuthPath) {
        return
    }
    
    $serverDir = Join-Path $Global:OVPN_CONFIG.CertPath "server"
    if (-not (Test-Path $serverDir)) {
        New-Item -Path $serverDir -ItemType Directory -Force | Out-Null
    }
    
    $openvpn = "C:\Program Files\OpenVPN\bin\openvpn.exe"
    
    if (-not (Test-Path $openvpn)) {
        throw "OpenVPN executable not found at: $openvpn"
    }
    
    $result = & $openvpn --genkey secret $tlsAuthPath 2>&1
    
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tlsAuthPath)) {
        throw "Failed to generate TLS-Auth key: $result"
    }
}

function New-DefaultServerConfig {
    Write-Host "  [SKIP] Server config will be created when you run 'server config'" -ForegroundColor Yellow
}

Export-ModuleMember -Function Invoke-Installation, Invoke-Update
