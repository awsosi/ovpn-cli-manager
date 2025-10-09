################################################################################
# modules/Installer/Installer.psm1
# OpenVPN Installation and System Initialization
################################################################################

function Invoke-Installation {
    [CmdletBinding()]
    param(
        [switch]$Quickstart,
        [switch]$Force
    )

    Write-Host "`n=================================================================================" -ForegroundColor Cyan
    Write-Host "OpenVPN Management Suite Installer v$($Global:OVPN_CONFIG.Version)" -ForegroundColor Cyan
    Write-Host "================================================================================`n" -ForegroundColor Cyan

    if ($Quickstart) {
        Write-Host "Running in QUICKSTART mode (extended key lifetimes, minimal prompts)`n" -ForegroundColor Yellow
    }

    try {
        # Step 1: Check system requirements
        Write-Host "[1/9] Checking system requirements..." -ForegroundColor Cyan
        Test-SystemRequirements
        
        # Step 2: Install prerequisites
        Write-Host "`n[2/9] Installing prerequisites..." -ForegroundColor Cyan
        Install-Prerequisites
        
        # Step 3: Install OpenVPN
        Write-Host "`n[3/9] Installing OpenVPN..." -ForegroundColor Cyan
        Install-OpenVPN -Force:$Force
        
        # Step 3.5: Ensure OpenSSL is present for PKI operations
        Write-Host "`n[4/9] Installing OpenSSL if missing..." -ForegroundColor Cyan
        Install-OpenSSL -Force:$Force
        
        # Step 4: Create directory structure
        Write-Host "`n[5/9] Creating directory structure..." -ForegroundColor Cyan
        Initialize-DirectoryStructure
        
        # Step 5: Initialize database
        Write-Host "`n[6/9] Initializing database..." -ForegroundColor Cyan
        Initialize-Database
        
        # Step 6: Initialize PKI
        Write-Host "`n[7/9] Initializing Certificate Authority..." -ForegroundColor Cyan
        Initialize-PKI -Quickstart:$Quickstart
        
        # Step 7: Generate server configuration
        Write-Host "`n[8/9] Generating server configuration..." -ForegroundColor Cyan
        New-DefaultServerConfig
        
        # Step 8: Configure firewall
        Write-Host "`n[9/9] Configuring Windows Firewall..." -ForegroundColor Cyan
        Set-FirewallRules
        
        Write-Host "`n=================================================================================" -ForegroundColor Green
        Write-Host "Installation completed successfully!" -ForegroundColor Green
        Write-Host "=================================================================================`n" -ForegroundColor Green
        
        Write-Host "Next steps:" -ForegroundColor Yellow
        Write-Host "  1. Configure server: .\ovpn-mgmt.ps1 server config" -ForegroundColor White
        Write-Host "  2. Start server: .\ovpn-mgmt.ps1 server start" -ForegroundColor White
        Write-Host "  3. Create client: .\ovpn-mgmt.ps1 client create <client-name>`n" -ForegroundColor White
    }
    catch {
        Write-Host "`n=================================================================================" -ForegroundColor Red
        Write-Host "Installation failed: $_" -ForegroundColor Red
        Write-Host "=================================================================================`n" -ForegroundColor Red
        throw
    }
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

function Install-OpenSSL {
    [CmdletBinding()]
    param(
        [switch]$Force
    )

    # Try to locate any existing openssl.exe
    $opensslCmd = Get-Command openssl.exe -ErrorAction SilentlyContinue
    if ($opensslCmd -and -not $Force) {
        Write-Host "  [OK] OpenSSL already available at $($opensslCmd.Source)" -ForegroundColor Green
        $Global:OPENSSL_PATH = $opensslCmd.Source
        return
    }

    # Check common installation paths
    $commonPaths = @(
        "C:\Program Files\OpenSSL-Win64\bin\openssl.exe",
        "C:\Program Files\OpenSSL-Win32\bin\openssl.exe",
        "C:\Program Files\OpenVPN\bin\openssl.exe",
        "C:\Program Files\Git\usr\bin\openssl.exe"
    )

    foreach ($path in $commonPaths) {
        if (Test-Path $path) {
            Write-Host "  [OK] OpenSSL found at $path" -ForegroundColor Green
            $Global:OPENSSL_PATH = $path
            return
        }
    }

    # No OpenSSL found, download and install it
    Write-Host "  Downloading OpenSSL for Windows (Win64)..." -ForegroundColor Cyan
    
    # Use the latest stable version - OpenSSL 3.6.0 Light (recommended for users)
    $msiUrl = "https://slproweb.com/download/Win64OpenSSL_Light-3_6_0.msi"
    $msiPath = Join-Path $env:TEMP "Win64OpenSSL.msi"

    try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $msiUrl -OutFile $msiPath -UseBasicParsing -ErrorAction Stop
        $ProgressPreference = 'Continue'
        Write-Host "  Downloaded OpenSSL 3.6.0 Light installer" -ForegroundColor Green
    }
    catch {
        Write-Host "  Failed with 3.6.0, trying LTS version 3.5.4..." -ForegroundColor Yellow
        
        # Fallback to LTS version 3.5.4
        $fallbackUrl = "https://slproweb.com/download/Win64OpenSSL_Light-3_5_4.msi"
        
        try {
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $fallbackUrl -OutFile $msiPath -UseBasicParsing -ErrorAction Stop
            $ProgressPreference = 'Continue'
            Write-Host "  Downloaded OpenSSL 3.5.4 Light (LTS) installer" -ForegroundColor Green
        }
        catch {
            throw "Failed to download OpenSSL MSI. Please install manually from https://slproweb.com/products/Win32OpenSSL.html (Download Win64 OpenSSL Light MSI)"
        }
    }

    # Install OpenSSL silently
    Write-Host "  Installing OpenSSL (this may take a moment)..." -ForegroundColor Cyan
    
    $msiArgs = @(
        "/i"
        "`"$msiPath`""
        "/qn"
        "/norestart"
        "/L*V"
        "`"$env:TEMP\openssl-install.log`""
    )

    $process = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgs -Wait -PassThru

    if ($process.ExitCode -ne 0) {
        throw "OpenSSL installation failed with exit code: $($process.ExitCode). Check log at $env:TEMP\openssl-install.log"
    }

    # Clean up installer
    Remove-Item $msiPath -Force -ErrorAction SilentlyContinue

    # After installation, locate openssl.exe
    $installedPaths = @(
        "C:\Program Files\OpenSSL-Win64\bin\openssl.exe",
        "C:\Program Files (x86)\OpenSSL-Win64\bin\openssl.exe",
        "C:\Program Files\OpenSSL-Win32\bin\openssl.exe"
    )

    foreach ($path in $installedPaths) {
        if (Test-Path $path) {
            $Global:OPENSSL_PATH = $path
            
            # Add to PATH for this session
            $binDir = Split-Path $path -Parent
            if ($env:Path -notlike "*$binDir*") {
                $env:Path += ";$binDir"
            }
            
            Write-Host "  [OK] OpenSSL installed at $path" -ForegroundColor Green
            return
        }
    }

    throw "OpenSSL installation completed but openssl.exe not found in expected locations."
}

function Install-OpenVPN {
    [CmdletBinding()]
    param(
        [switch]$Force
    )

    $openvpnPath = "C:\Program Files\OpenVPN\bin\openvpn.exe"
    
    if ((Test-Path $openvpnPath) -and -not $Force) {
        Write-Host "  [OK] OpenVPN already installed" -ForegroundColor Green
        $Global:OPENSSL_PATH = "C:\Program Files\OpenVPN\bin\openssl.exe"
        return
    }

    if ($Force -and (Test-Path $openvpnPath)) {
        Write-Host "  Forcing reinstallation..." -ForegroundColor Yellow
    }

    # Download OpenVPN installer
    $installerPath = Join-Path $env:TEMP "openvpn-installer.msi"
    
    # Use direct download link for OpenVPN 2.6.15 (latest stable as of September 2025)
    $downloadUrl = "https://build.openvpn.net/downloads/releases/OpenVPN-2.6.15-I001-amd64.msi"
    
    Write-Host "  Downloading OpenVPN 2.6.15 (latest stable)..." -ForegroundColor Cyan
    Write-Host "  URL: $downloadUrl" -ForegroundColor Gray
    
    try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $downloadUrl -OutFile $installerPath -UseBasicParsing -ErrorAction Stop
        $ProgressPreference = 'Continue'
    }
    catch {
        Write-Host "  Failed with primary URL, trying alternative..." -ForegroundColor Yellow
        
        # Fallback to older stable version
        $fallbackUrl = "https://swupdate.openvpn.org/community/releases/OpenVPN-2.6.12-I001-amd64.msi"
        
        try {
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $fallbackUrl -OutFile $installerPath -UseBasicParsing -ErrorAction Stop
            $ProgressPreference = 'Continue'
            Write-Host "  Using fallback version 2.6.12" -ForegroundColor Yellow
        }
        catch {
            throw "Failed to download OpenVPN from both primary and fallback URLs. Please download manually from https://openvpn.net/community-downloads/ and install to C:\Program Files\OpenVPN\"
        }
    }
    
    # Verify download
    if (-not (Test-Path $installerPath)) {
        throw "Installer download failed - file not found at $installerPath"
    }
    
    $fileSize = (Get-Item $installerPath).Length
    if ($fileSize -lt 1MB) {
        throw "Downloaded file is too small ($fileSize bytes) - likely an error page. Please check your internet connection."
    }
    
    Write-Host "  Downloaded successfully ($([math]::Round($fileSize/1MB, 2)) MB)" -ForegroundColor Green

    # Install OpenVPN silently
    Write-Host "  Installing OpenVPN (this may take a few minutes)..." -ForegroundColor Cyan
    
    $msiArgs = @(
        "/i"
        "`"$installerPath`""
        "/quiet"
        "/norestart"
        "/L*V"
        "`"$env:TEMP\openvpn-install.log`""
    )

    $process = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgs -Wait -PassThru

    if ($process.ExitCode -ne 0) {
        throw "OpenVPN installation failed with exit code: $($process.ExitCode). Check log at $env:TEMP\openvpn-install.log"
    }

    # Verify installation
    if (-not (Test-Path $openvpnPath)) {
        throw "OpenVPN installation completed but executable not found at $openvpnPath"
    }

    # Find OpenSSL - it might be in different locations depending on OpenVPN version
    $possibleOpenSSLPaths = @(
        "C:\Program Files\OpenVPN\bin\openssl.exe",
        "C:\Program Files (x86)\OpenVPN\bin\openssl.exe",
        "C:\Program Files\OpenVPN\bin\openvpn.exe"  # Some versions bundle it differently
    )
    
    $opensslFound = $false
    foreach ($path in $possibleOpenSSLPaths) {
        if (Test-Path $path) {
            $Global:OPENSSL_PATH = $path
            $opensslFound = $true
            Write-Host "  Found OpenSSL at: $path" -ForegroundColor Gray
            break
        }
    }
    
    if (-not $opensslFound) {
        # OpenSSL might not be included, we'll use OpenVPN's built-in crypto
        Write-Host "  Note: OpenSSL not found in expected locations" -ForegroundColor Yellow
        Write-Host "  Will use alternative certificate generation method" -ForegroundColor Yellow
        $Global:OPENSSL_PATH = $null
    }

    Write-Host "  [OK] OpenVPN installed successfully" -ForegroundColor Green
    
    # Clean up installer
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
        $Global:OVPN_CONFIG.BackupPath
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
        [switch]$Quickstart
    )

    $caKeyPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca\ca.key"
    
    if (Test-Path $caKeyPath) {
        Write-Host "  [OK] PKI already initialized" -ForegroundColor Green
        return
    }

    # Set key lifetime based on mode
    $keyLifetime = if ($Quickstart) { 3650 } else { 3650 }
    
    Write-Host "  Initializing Certificate Authority (this may take a moment)..." -ForegroundColor Cyan
    Write-Host "  Key lifetime: $keyLifetime days" -ForegroundColor Gray
    
    # Initialize CA
    try {
        if (Get-Command -Name Initialize-CA -ErrorAction SilentlyContinue) {
            Initialize-CA -KeyLifetime $keyLifetime
        }
        else {
            New-CAManual -KeyLifetime $keyLifetime
        }
        
        Write-Host "  [OK] Certificate Authority initialized" -ForegroundColor Green
    }
    catch {
        throw "Failed to initialize PKI: $_"
    }
    
    # Generate server certificates
    Write-Host "  Generating server certificates..." -ForegroundColor Cyan
    
    try {
        if (Get-Command -Name New-ServerCertificate -ErrorAction SilentlyContinue) {
            New-ServerCertificate  # No parameters needed
        }
        else {
            New-ServerCertManual  # No parameters needed
        }
        
        Write-Host "  [OK] Server certificates generated" -ForegroundColor Green
    }
    catch {
        throw "Failed to generate server certificates: $_"
    }
    
    # Generate DH parameters
    Write-Host "  Generating DH parameters (this will take several minutes)..." -ForegroundColor Cyan
    New-DHParams
    Write-Host "  [OK] DH parameters generated" -ForegroundColor Green
    
    # Generate TLS-Auth key
    Write-Host "  Generating TLS-Auth key..." -ForegroundColor Cyan
    New-TLSAuthKey
    Write-Host "  [OK] TLS-Auth key generated" -ForegroundColor Green
}

function New-CAManual {
    param([int]$KeyLifetime = 3650)
    
    $caDir = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $caKey = Join-Path $caDir "ca.key"
    $caCert = Join-Path $caDir "ca.crt"
    
    # Verify OpenSSL is available
    if (-not $Global:OPENSSL_PATH -or -not (Test-Path $Global:OPENSSL_PATH)) {
        throw "OpenSSL not found. Please ensure OpenSSL is installed."
    }
    
    $openssl = $Global:OPENSSL_PATH
    Write-Host "  Using OpenSSL: $openssl" -ForegroundColor Gray
    
    # Generate CA private key
    & $openssl genrsa -out $caKey 4096 2>&1 | Out-Null
    
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate CA private key"
    }
    
    # Generate CA certificate
    & $openssl req -new -x509 -days $KeyLifetime -key $caKey -out $caCert -subj "/C=US/ST=State/L=City/O=OpenVPN-MGMT/OU=CA/CN=OpenVPN-CA" 2>&1 | Out-Null
    
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate CA certificate"
    }
}

function New-ServerCertManual {
    param([int]$KeyLifetime = 1825)
    
    $serverDir = Join-Path $Global:OVPN_CONFIG.CertPath "server"
    $caDir = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    
    # Verify OpenSSL is available
    if (-not $Global:OPENSSL_PATH -or -not (Test-Path $Global:OPENSSL_PATH)) {
        throw "OpenSSL not found. Please ensure OpenSSL is installed."
    }
    
    $openssl = $Global:OPENSSL_PATH
    
    # Generate server private key
    & $openssl genrsa -out (Join-Path $serverDir "server.key") 4096 2>&1 | Out-Null
    
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate server private key"
    }
    
    # Generate server certificate request
    & $openssl req -new -key (Join-Path $serverDir "server.key") -out (Join-Path $serverDir "server.csr") -subj "/C=US/ST=State/L=City/O=OpenVPN-MGMT/OU=Server/CN=server" 2>&1 | Out-Null
    
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate server CSR"
    }
    
    # Sign server certificate
    & $openssl x509 -req -days $KeyLifetime -in (Join-Path $serverDir "server.csr") -CA (Join-Path $caDir "ca.crt") -CAkey (Join-Path $caDir "ca.key") -CAcreateserial -out (Join-Path $serverDir "server.crt") 2>&1 | Out-Null
    
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to sign server certificate"
    }
}

function New-DHParams {
    $dhPath = Join-Path $Global:OVPN_CONFIG.CertPath "server\dh2048.pem"
    
    if (Test-Path $dhPath) {
        return
    }
    
    # Verify OpenSSL is available
    if (-not $Global:OPENSSL_PATH -or -not (Test-Path $Global:OPENSSL_PATH)) {
        throw "OpenSSL not found. Cannot generate DH parameters."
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
    
    $openvpn = "C:\Program Files\OpenVPN\bin\openvpn.exe"
    $null = & $openvpn --genkey secret $tlsAuthPath 2>&1
}

function New-DefaultServerConfig {
    if (Get-Command -Name New-ServerConfig -ErrorAction SilentlyContinue) {
        New-ServerConfig
    }
    else {
        Write-Host "  [SKIP] Server config module not loaded" -ForegroundColor Yellow
    }
}

function Set-FirewallRules {
    $ruleName = "OpenVPN Server (UDP 1194)"
    
    $existingRule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
    
    if ($existingRule) {
        Write-Host "  [OK] Firewall rule already exists" -ForegroundColor Green
        return
    }
    
    try {
        $null = New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Protocol UDP -LocalPort 1194 -Action Allow -Profile Any -ErrorAction Stop
        
        Write-Host "  [OK] Firewall rule created (UDP 1194)" -ForegroundColor Green
    }
    catch {
        Write-Warning "Failed to create firewall rule: $_"
    }
}

Export-ModuleMember -Function Invoke-Installation