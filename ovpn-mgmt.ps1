<#
.SYNOPSIS
    OpenVPN Management Tool for Windows Server

.DESCRIPTION
    CLI tool for managing OpenVPN server installation, configuration, and client certificates.
    
.NOTES
    Requires PowerShell 7.4 or higher
    Run with: pwsh .\ovpn-mgmt.ps1 [command]
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('install', 'uninstall', 'update', 'backup', 'server', 'client', 'status', 'help')]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$SubCommand,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Arguments,

    [switch]$Quickstart,
    [switch]$Force,
    [switch]$KeepData
)

# Check PowerShell version FIRST - before anything else
$requiredVersion = [System.Version]"7.4.0"
$currentVersion = $PSVersionTable.PSVersion

if ($currentVersion -lt $requiredVersion) {
    Write-Host ""
    Write-Host "=================================================================================" -ForegroundColor Red
    Write-Host "POWERSHELL VERSION ERROR" -ForegroundColor Red
    Write-Host "=================================================================================" -ForegroundColor Red
    Write-Host ""
    Write-Host "This script requires PowerShell 7.4 or higher." -ForegroundColor Yellow
    Write-Host "Current version: $currentVersion" -ForegroundColor Yellow
    Write-Host "Required version: $requiredVersion or higher" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "HOW TO FIX:" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "1. Download PowerShell 7.4+ from:" -ForegroundColor White
    Write-Host "   https://github.com/PowerShell/PowerShell/releases" -ForegroundColor Gray
    Write-Host ""
    Write-Host "2. Install PowerShell 7.4+ (it installs alongside Windows PowerShell)" -ForegroundColor White
    Write-Host ""
    Write-Host "3. Run this script with PowerShell 7.4+:" -ForegroundColor White
    Write-Host "   pwsh .\ovpn-mgmt.ps1 [command]" -ForegroundColor Green
    Write-Host ""
    Write-Host "   Examples:" -ForegroundColor White
    Write-Host "   pwsh .\ovpn-mgmt.ps1 help" -ForegroundColor Gray
    Write-Host "   pwsh .\ovpn-mgmt.ps1 install" -ForegroundColor Gray
    Write-Host "   pwsh .\ovpn-mgmt.ps1 status" -ForegroundColor Gray
    Write-Host ""
    Write-Host "NOTE: Do NOT use 'powershell.exe' - use 'pwsh.exe' instead" -ForegroundColor Yellow
    Write-Host "=================================================================================" -ForegroundColor Red
    Write-Host ""
    exit 1
}

# Global Configuration
$Global:OVPN_CONFIG = @{
    Version           = "1.0.0"
    BasePath          = "C:\\ProgramData\\OpenVPN-MGMT"
    ConfigPath        = "C:\\ProgramData\\OpenVPN\\config"
    CertPath          = "C:\\ProgramData\\OpenVPN-MGMT\\pki"
    DatabasePath      = "C:\\ProgramData\\OpenVPN-MGMT\\database\\clients.db"
    LogPath           = "C:\\ProgramData\\OpenVPN-MGMT\\logs"
    BackupPath        = "C:\\ProgramData\\OpenVPN-MGMT\\backups"
    OpenVPNUrl        = "https://openvpn.net/downloads/openvpn-latest-stable.msi"
    MinPowerShellVer  = "7.4"
    RequiredModules   = @('PSSQLite')
}

# Initialize global paths
function Initialize-GlobalPaths {
    # Find OpenSSL
    $opensslPaths = @(
        "C:\Program Files\OpenSSL-Win64\bin\openssl.exe",
        "C:\Program Files\OpenSSL-Win32\bin\openssl.exe",
        "C:\OpenSSL-Win64\bin\openssl.exe",
        "C:\Program Files\OpenVPN\bin\openssl.exe"
    )
    
    foreach ($path in $opensslPaths) {
        if (Test-Path $path) {
            $Global:OPENSSL_PATH = $path
            break
        }
    }
    
    # Try to find openssl.exe in PATH
    if (-not $Global:OPENSSL_PATH) {
        $opensslCmd = Get-Command openssl.exe -ErrorAction SilentlyContinue
        if ($opensslCmd) {
            $Global:OPENSSL_PATH = $opensslCmd.Source
        }
    }
    
    # Initialize log file
    $logDir = $Global:OVPN_CONFIG.LogPath
    if (-not (Test-Path $logDir)) {
        New-Item -Path $logDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null
    }
    if (Test-Path $logDir) {
        $Global:LOG_FILE = Join-Path $logDir "ovpn-mgmt-$(Get-Date -Format 'yyyy-MM-dd').log"
    }
}

# Initialize paths before loading modules
Initialize-GlobalPaths

# Import all modules with error handling
$ModulePath = Join-Path $PSScriptRoot "modules"
$modulesLoaded = @()
$moduleErrors = @()

if (Test-Path $ModulePath) {
    $moduleFiles = Get-ChildItem -Path $ModulePath -Filter "*.psm1" -Recurse -ErrorAction SilentlyContinue
    
    if ($moduleFiles) {
        foreach ($moduleFile in $moduleFiles) {
            try {
                Import-Module $moduleFile.FullName -Force -ErrorAction Stop
                $modulesLoaded += $moduleFile.BaseName
                Write-Verbose "Loaded module: $($moduleFile.BaseName)"
            }
            catch {
                $moduleErrors += "$($moduleFile.BaseName): $_"
                Write-Verbose "Failed to load module $($moduleFile.BaseName): $_"
            }
        }
    }
}

# Show-Help function must be defined before the try block
function Show-Help {
    Write-Host ""
    Write-Host "OpenVPN Management Suite v$($Global:OVPN_CONFIG.Version)" -ForegroundColor Cyan
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "USAGE:" -ForegroundColor Yellow
    Write-Host "    pwsh .\ovpn-mgmt.ps1 [command] [subcommand] [arguments] [options]"
    Write-Host ""
    Write-Host "COMMANDS:" -ForegroundColor Yellow
    Write-Host "    install                     Install OpenVPN and initialize PKI"
    Write-Host "    uninstall                   Uninstall OpenVPN and optionally remove data"
    Write-Host "    server <subcommand>         Manage OpenVPN server"
    Write-Host "    client <subcommand>         Manage client certificates"
    Write-Host "    status                      Show system status"
    Write-Host "    help                        Show this help message"
    Write-Host ""
    Write-Host "SERVER SUBCOMMANDS:" -ForegroundColor Yellow
    Write-Host "    config                      Configure server settings"
    Write-Host "    start                       Start OpenVPN service"
    Write-Host "    stop                        Stop OpenVPN service"
    Write-Host "    restart                     Restart OpenVPN service"
    Write-Host "    status                      Show service status"
    Write-Host "    logs [lines]                Show server logs (default: 50 lines)"
    Write-Host ""
    Write-Host "CLIENT SUBCOMMANDS:" -ForegroundColor Yellow
    Write-Host "    create <name>               Create new client certificate"
    Write-Host "    revoke <name>               Revoke client certificate"
    Write-Host "    delete <name>               Delete client certificate and files"
    Write-Host "    list                        List active clients"
    Write-Host "    list --all                  List all clients (including revoked)"
    Write-Host "    export <name>               Export client profile"
    Write-Host "    show <name>                 Show client details"
    Write-Host ""
    Write-Host "INSTALL/UNINSTALL OPTIONS:" -ForegroundColor Yellow
    Write-Host "    -Quickstart                 Use extended key lifetimes (10 years)"
    Write-Host "    -Force                      Force reinstallation/removal"
    Write-Host "    -KeepData                   Keep PKI and config data during uninstall"
    Write-Host ""
    Write-Host "EXAMPLES:" -ForegroundColor Yellow
    Write-Host "    # Show help"
    Write-Host "    pwsh .\ovpn-mgmt.ps1" -ForegroundColor Gray
    Write-Host "    pwsh .\ovpn-mgmt.ps1 help" -ForegroundColor Gray
    Write-Host ""
    Write-Host "    # Install OpenVPN"
    Write-Host "    pwsh .\ovpn-mgmt.ps1 install" -ForegroundColor Gray
    Write-Host ""
    Write-Host "    # Configure and start server"
    Write-Host "    pwsh .\ovpn-mgmt.ps1 server config" -ForegroundColor Gray
    Write-Host "    pwsh .\ovpn-mgmt.ps1 server start" -ForegroundColor Gray
    Write-Host ""
    Write-Host "    # Create client"
    Write-Host "    pwsh .\ovpn-mgmt.ps1 client create john-laptop" -ForegroundColor Gray
    Write-Host ""
    Write-Host "    # List clients"
    Write-Host "    pwsh .\ovpn-mgmt.ps1 client list" -ForegroundColor Gray
    Write-Host ""
    Write-Host "    # Show status"
    Write-Host "    pwsh .\ovpn-mgmt.ps1 status" -ForegroundColor Gray
    Write-Host ""
    Write-Host "    # Uninstall (keep data)"
    Write-Host "    pwsh .\ovpn-mgmt.ps1 uninstall -KeepData" -ForegroundColor Gray
    Write-Host ""
    Write-Host "    # Complete uninstall"
    Write-Host "    pwsh .\ovpn-mgmt.ps1 uninstall -Force" -ForegroundColor Gray
    Write-Host ""
    Write-Host "For detailed documentation, see README.md" -ForegroundColor Cyan
    Write-Host ""
}

# Main command dispatcher
try {
    switch ($Command.ToLower()) {
        'install' {
            if (-not (Get-Command -Name Invoke-Installation -ErrorAction SilentlyContinue)) {
                Write-Error "Installer module not loaded. Please check modules directory."
                exit 1
            }
            Invoke-Installation -Quickstart:$Quickstart -Force:$Force
        }
        
        'uninstall' {
            if (-not (Get-Command -Name Invoke-Uninstallation -ErrorAction SilentlyContinue)) {
                Write-Error "Uninstaller module not loaded. Please check modules directory."
                exit 1
            }
            Invoke-Uninstallation -KeepData:$KeepData -Force:$Force
        }
        
        'update' {
            if (-not (Get-Command -Name Invoke-Update -ErrorAction SilentlyContinue)) {
                Write-Error "Installer module not loaded. Please check modules directory."
                exit 1
            }
            
            $openVPNOnly = $Arguments -contains '--openvpn'
            $openSSLOnly = $Arguments -contains '--openssl'
            
            Invoke-Update -OpenVPN:$openVPNOnly -OpenSSL:$openSSLOnly -Force:$Force
        }
        
        'backup' {
            if (-not (Get-Command -Name Invoke-Backup -ErrorAction SilentlyContinue)) {
                Write-Error "Backup module not loaded. Please check modules directory."
                exit 1
            }
            
            if ($Arguments -contains '--list') {
                Show-Backups
            } else {
                $description = if ($Arguments) { $Arguments -join ' ' } else { "Manual backup" }
                Invoke-Backup -Description $description
            }
        }
        
        'server' {
            if (-not $SubCommand) {
                Write-Error "Server subcommand required. Use: start, stop, restart, status, logs, config"
                exit 1
            }
            
            if (-not (Get-Command -Name Invoke-ServerCommand -ErrorAction SilentlyContinue)) {
                Write-Error "ServerConfig module not loaded. Please check modules directory."
                exit 1
            }
            
            Invoke-ServerCommand -SubCommand $SubCommand -Arguments $Arguments -Quickstart:$Quickstart
        }
        
        'client' {
            if (-not $SubCommand) {
                Write-Error "Client subcommand required. Use: create, revoke, list, export, show, delete"
                exit 1
            }
            
            if (-not (Get-Command -Name Invoke-ClientCommand -ErrorAction SilentlyContinue)) {
                Write-Error "Client module not loaded. Please check modules directory."
                exit 1
            }
            
            Invoke-ClientCommand -SubCommand $SubCommand -Arguments $Arguments -Quickstart:$Quickstart
        }
        
        'status' {
            if (-not (Get-Command -Name Show-SystemStatus -ErrorAction SilentlyContinue)) {
                Write-Error "Utils module not loaded. Please check modules directory."
                exit 1
            }
            
            Show-SystemStatus
        }
        
        'help' {
            Show-Help
        }
        
        default {
            Write-Error "Unknown command: $Command"
            Show-Help
            exit 1
        }
    }
}
catch {
    Write-Host "[ERROR] Error executing command: $_" -ForegroundColor Red
    Write-Error $_.Exception.Message
    exit 1
}