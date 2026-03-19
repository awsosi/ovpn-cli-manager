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
    [ValidateSet('install', 'uninstall', 'update', 'backup', 'server', 'client', 'ca', 'status', 'help', 'gen-crl')]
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
    OpenVPNUrl        = "https://openvpn.net/community-downloads/"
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
        $utilsModule = $moduleFiles | Where-Object { $_.BaseName -eq 'Utils' }
        $moduleFiles = @($utilsModule) + ($moduleFiles | Where-Object { $_.BaseName -ne 'Utils' })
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
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "OpenVPN Management Suite v$($Global:OVPN_CONFIG.Version)" -ForegroundColor Cyan
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "USAGE:" -ForegroundColor Yellow
    Write-Host "  pwsh .\ovpn-mgmt.ps1 [command] [subcommand] [options]" -ForegroundColor White
    Write-Host ""
    Write-Host "COMMANDS:" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  install              Install OpenVPN and initialize PKI" -ForegroundColor White
    Write-Host "    -Quickstart        Extended certificate lifetimes (10 years)" -ForegroundColor Gray
    Write-Host "    -Force             Force reinstall" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  uninstall            Uninstall OpenVPN" -ForegroundColor White
    Write-Host "    -KeepData          Preserve PKI and configuration" -ForegroundColor Gray
    Write-Host "    -Force             Skip confirmation" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  update               Update OpenVPN/OpenSSL" -ForegroundColor White
    Write-Host "    --openvpn          Update only OpenVPN" -ForegroundColor Gray
    Write-Host "    --openssl          Update only OpenSSL" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  server               Server management" -ForegroundColor White
    Write-Host "    config             Configure server (interactive/automated)" -ForegroundColor Gray
    Write-Host "    start              Start OpenVPN service" -ForegroundColor Gray
    Write-Host "    stop               Stop OpenVPN service" -ForegroundColor Gray
    Write-Host "    restart            Restart OpenVPN service" -ForegroundColor Gray
    Write-Host "    status             Show service status" -ForegroundColor Gray
    Write-Host "    logs [lines]       Show server logs (default: 50 lines)" -ForegroundColor Gray
    Write-Host "    setup-auto-crl     Install daily CRL generation task" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  client               Client certificate management" -ForegroundColor White
    Write-Host "    create <name>      Create new client certificate" -ForegroundColor Gray
    Write-Host "    list [--all]       List clients (--all includes revoked)" -ForegroundColor Gray
    Write-Host "    show <name>        Show client details" -ForegroundColor Gray
    Write-Host "    export <name>      Export client .ovpn profile" -ForegroundColor Gray
    Write-Host "    revoke <name>      Revoke client certificate (updates CRL)" -ForegroundColor Gray
    Write-Host "    delete <name>      Delete client certificate" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  gen-crl              Regenerate Certificate Revocation List" -ForegroundColor White
    Write-Host "                       (useful after manual database edits)" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  backup [desc]        Create backup" -ForegroundColor White
    Write-Host "    --list             List available backups" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  status               Show system status" -ForegroundColor White
    Write-Host ""
    Write-Host "  help                 Show this help" -ForegroundColor White
    Write-Host ""
    Write-Host "EXAMPLES:" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  pwsh .\ovpn-mgmt.ps1 install -Quickstart" -ForegroundColor Gray
    Write-Host "  pwsh .\ovpn-mgmt.ps1 server config" -ForegroundColor Gray
    Write-Host "  pwsh .\ovpn-mgmt.ps1 server start" -ForegroundColor Gray
    Write-Host "  pwsh .\ovpn-mgmt.ps1 client create john-laptop" -ForegroundColor Gray
    Write-Host "  pwsh .\ovpn-mgmt.ps1 client revoke john-laptop" -ForegroundColor Gray
    Write-Host "  pwsh .\ovpn-mgmt.ps1 gen-crl" -ForegroundColor Gray
    Write-Host "  pwsh .\ovpn-mgmt.ps1 server setup-auto-crl" -ForegroundColor Gray
    Write-Host "  pwsh .\ovpn-mgmt.ps1 backup 'Daily backup'" -ForegroundColor Gray
    Write-Host ""
    Write-Host "For more information, see README.md" -ForegroundColor Cyan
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

        'gen-crl' {
            if (-not (Get-Command -Name New-CRL -ErrorAction SilentlyContinue)) {
                Write-Error "CA module not loaded. Please check modules directory."
                exit 1
            }
            
            New-CRL
        }
        
        'ca' {
            if (-not $SubCommand) {
                Write-Error "CA subcommand required. Use: create-machine-passphrase"
                exit 1
            }
            
            if (-not (Get-Command -Name New-MachineCAPassphrase -ErrorAction SilentlyContinue)) {
                Write-Error "CA module not loaded. Please check modules directory."
                exit 1
            }
            
            switch ($SubCommand.ToLower()) {
                'create-machine-passphrase' {
                    New-MachineCAPassphrase
                }
                default {
                    Write-Error "Unknown CA subcommand: $SubCommand"
                    Write-Host "Available subcommands: create-machine-passphrase" -ForegroundColor Yellow
                    exit 1
                }
            }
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
