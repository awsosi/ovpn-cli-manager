################################################################################
# modules/Installer/Installer.psm1
# Installation and Prerequisites Management
################################################################################

function Invoke-Installation {
    [CmdletBinding()]
    param(
        [switch]$Quickstart,
        [switch]$Force
    )

    Write-Log "Starting OpenVPN Server installation..." -Level Info

    # Step 1: Verify Windows Server 2025
    Test-WindowsVersion
    
    # Step 2: Check and install prerequisites
    Install-Prerequisites
    
    # Step 3: Download and install OpenVPN
    Install-OpenVPN -Force:$Force
    
    # Step 4: Initialize directory structure
    Initialize-DirectoryStructure
    
    # Step 5: Initialize database
    Initialize-Database
    
    # Step 6: Initialize Certificate Authority
    if ($Quickstart) {
        Initialize-CA -KeyLifetime 3650 -Interactive:$false
    } else {
        Initialize-CA -KeyLifetime 1825 -Interactive:$true
    }
    
    # Step 7: Generate server certificates
    New-ServerCertificate -Quickstart:$Quickstart
    
    # Step 8: Create default server configuration
    New-DefaultServerConfig -Quickstart:$Quickstart
    
    Write-Log "Installation completed successfully!" -Level Success
    Write-Log "Next steps:" -Level Info
    Write-Log "  1. Review server config: ovpn-mgmt.ps1 server config --show" -Level Info
    Write-Log "  2. Create your first client: ovpn-mgmt.ps1 client create <name>" -Level Info
}

function Test-WindowsVersion {
    [CmdletBinding()]
    param()

    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $version = [System.Version]$os.Version
    
    Write-Log "Detected OS: $($os.Caption)" -Level Info
    
    if ($os.ProductType -ne 3) {
        throw "This tool requires Windows Server. Detected: $($os.Caption)"
    }
    
    if ($version.Major -lt 10 -or $version.Build -lt 26100) {
        Write-Log "Warning: Windows Server 2025 (build 26100+) recommended. Detected build: $($version.Build)" -Level Warning
    }
    
    Write-Log "OS version check passed" -Level Success
}

function Install-Prerequisites {
    [CmdletBinding()]
    param()

    Write-Log "Checking prerequisites..." -Level Info
    
    # Check PowerShell version
    $psVersion = $PSVersionTable.PSVersion
    $requiredVersion = [System.Version]$Global:OVPN_CONFIG.MinPowerShellVer
    
    if ($psVersion -lt $requiredVersion) {
        throw "PowerShell Core $requiredVersion or higher required. Current: $psVersion"
    }
    
    Write-Log "PowerShell version: $psVersion" -Level Success
    
    # Check and install required modules
    foreach ($module in $Global:OVPN_CONFIG.RequiredModules) {
        if (-not (Get-Module -ListAvailable -Name $module)) {
            Write-Log "Installing module: $module" -Level Info
            Install-Module -Name $module -Force -Scope CurrentUser -AllowClobber
        }
        Import-Module $module -Force
        Write-Log "Module loaded: $module" -Level Success
    }
    
    # Check for OpenSSL (via OpenVPN or standalone)
    if (-not (Test-OpenSSLAvailable)) {
        Write-Log "OpenSSL not found. It will be installed with OpenVPN." -Level Info
    }
    
    # Enable required Windows features
    $features = @('NetFx4Extended-ASPNET45', 'NetFx4ServerFeatures')
    foreach ($feature in $features) {
        $state = Get-WindowsFeature -Name $feature -ErrorAction SilentlyContinue
        if ($state -and $state.InstallState -ne 'Installed') {
            Write-Log "Installing Windows feature: $feature" -Level Info
            Install-WindowsFeature -Name $feature -IncludeManagementTools
        }
    }
    
    Write-Log "All prerequisites satisfied" -Level Success
}

function Install-OpenVPN {
    [CmdletBinding()]
    param(
        [switch]$Force
    )

    # Check if already installed
    $existing = Get-ItemProperty "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*" |
                Where-Object { $_.DisplayName -like "*OpenVPN*" }
    
    if ($existing -and -not $Force) {
        Write-Log "OpenVPN already installed: $($existing.DisplayName) v$($existing.DisplayVersion)" -Level Info
        return
    }
    
    Write-Log "Downloading OpenVPN Server..." -Level Info
    
    $msiPath = Join-Path $env:TEMP "openvpn-installer.msi"
    
    try {
        # Download latest stable version
        Invoke-WebRequest -Uri $Global:OVPN_CONFIG.OpenVPNUrl -OutFile $msiPath -UseBasicParsing
        
        Write-Log "Installing OpenVPN Server (silent)..." -Level Info
        
        # Silent installation with logging
        $logPath = Join-Path $Global:OVPN_CONFIG.LogPath "openvpn-install.log"
        $arguments = @(
            "/i"
            "`"$msiPath`""
            "/qn"
            "/norestart"
            "/L*v"
            "`"$logPath`""
            "ADDLOCAL=ALL"
        )
        
        $process = Start-Process -FilePath "msiexec.exe" -ArgumentList $arguments -Wait -PassThru
        
        if ($process.ExitCode -ne 0) {
            throw "OpenVPN installation failed with exit code: $($process.ExitCode). Check log: $logPath"
        }
        
        Write-Log "OpenVPN Server installed successfully" -Level Success
        
        # Verify installation
        $openVpnPath = "C:\Program Files\OpenVPN\bin\openvpn.exe"
        if (-not (Test-Path $openVpnPath)) {
            throw "OpenVPN executable not found at expected location: $openVpnPath"
        }
        
        # Get version
        $version = & $openVpnPath --version 2>&1 | Select-Object -First 1
        Write-Log "OpenVPN version: $version" -Level Info
    }
    finally {
        if (Test-Path $msiPath) {
            Remove-Item $msiPath -Force
        }
    }
}

function Initialize-DirectoryStructure {
    [CmdletBinding()]
    param()

    Write-Log "Creating directory structure..." -Level Info
    
    $directories = @(
        $Global:OVPN_CONFIG.BasePath
        $Global:OVPN_CONFIG.ConfigPath
        $Global:OVPN_CONFIG.CertPath
        (Join-Path $Global:OVPN_CONFIG.CertPath "ca")
        (Join-Path $Global:OVPN_CONFIG.CertPath "server")
        (Join-Path $Global:OVPN_CONFIG.CertPath "clients")
        (Join-Path $Global:OVPN_CONFIG.CertPath "crl")
        (Split-Path $Global:OVPN_CONFIG.DatabasePath -Parent)
        $Global:OVPN_CONFIG.LogPath
        $Global:OVPN_CONFIG.BackupPath
    )
    
    foreach ($dir in $directories) {
        if (-not (Test-Path $dir)) {
            New-Item -Path $dir -ItemType Directory -Force | Out-Null
            Write-Log "Created: $dir" -Level Debug
        }
    }
    
    # Set secure permissions (SYSTEM and Administrators only)
    $acl = Get-Acl $Global:OVPN_CONFIG.CertPath
    $acl.SetAccessRuleProtection($true, $false)
    
    $systemRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        "NT AUTHORITY\SYSTEM", "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow"
    )
    $adminRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        "BUILTIN\Administrators", "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow"
    )
    
    $acl.AddAccessRule($systemRule)
    $acl.AddAccessRule($adminRule)
    Set-Acl -Path $Global:OVPN_CONFIG.CertPath -AclObject $acl
    
    Write-Log "Directory structure created with secure permissions" -Level Success
}

function Test-OpenSSLAvailable {
    [CmdletBinding()]
    param()

    $opensslPaths = @(
        "C:\Program Files\OpenVPN\bin\openssl.exe"
        "C:\Program Files (x86)\OpenVPN\bin\openssl.exe"
    )
    
    foreach ($path in $opensslPaths) {
        if (Test-Path $path) {
            $Global:OPENSSL_PATH = $path
            return $true
        }
    }
    
    # Try PATH
    $openssl = Get-Command openssl.exe -ErrorAction SilentlyContinue
    if ($openssl) {
        $Global:OPENSSL_PATH = $openssl.Source
        return $true
    }
    
    return $false
}

Export-ModuleMember -Function Invoke-Installation, Test-WindowsVersion, Install-Prerequisites, Install-OpenVPN