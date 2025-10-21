<#
.SYNOPSIS
    OpenVPN Management Tool for Windows Server 2025

.DESCRIPTION
    CLI tool for managing OpenVPN server installation, configuration, and client certificates.
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('install', 'uninstall', 'server', 'client', 'status', 'help')]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$SubCommand,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Arguments,

    [switch]$Quickstart,
    [switch]$Force,
    [switch]$KeepData
)

# Global Configuration
$Global:OVPN_CONFIG = @{
    Version           = "1.0.0"
    BasePath          = "C:\ProgramData\OpenVPN-MGMT"
    ConfigPath        = "C:\ProgramData\OpenVPN\config"
    CertPath          = "C:\ProgramData\OpenVPN-MGMT\pki"
    DatabasePath      = "C:\ProgramData\OpenVPN-MGMT\database\clients.db"
    LogPath           = "C:\ProgramData\OpenVPN-MGMT\logs"
    BackupPath        = "C:\ProgramData\OpenVPN-MGMT\backups"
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
        New-Item -Path $logDir -ItemType Directory -Force | Out-Null
    }
    $Global:LOG_FILE = Join-Path $logDir "ovpn-mgmt-$(Get-Date -Format 'yyyy-MM-dd').log"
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

function Show-Help {
    Write-Host @"

OpenVPN Management Suite v$($Global:OVPN_CONFIG.Version)
================================================================================

USAGE:
    ovpn-mgmt.ps1 [command] [subcommand] [arguments] [options]

COMMANDS:
    install                     Install OpenVPN and initialize PKI
    uninstall                   Uninstall OpenVPN and optionally remove data
    server <subcommand>         Manage OpenVPN server
    client <subcommand>         Manage client certificates
    status                      Show system status
    help                        Show this help message

SERVER SUBCOMMANDS:
    config                      Configure server settings
    start                       Start OpenVPN service
    stop                        Stop OpenVPN service
    restart                     Restart OpenVPN service
    status                      Show service status
    logs [lines]                Show server logs (default: 50 lines)

CLIENT SUBCOMMANDS:
    create <name>               Create new client certificate
    revoke <name>               Revoke client certificate
    delete <name>               Delete client certificate and files
    list                        List active clients
    list --all                  List all clients (including revoked)
    export <name>               Export client profile
    show <name>                 Show client details

INSTALL/UNINSTALL OPTIONS:
    -Quickstart                 Use extended key lifetimes (10 years)
    -Force                      Force reinstallation/removal
    -KeepData                   Keep PKI and config data during uninstall

EXAMPLES:
    # Show help
    .\ovpn-mgmt.ps1
    .\ovpn-mgmt.ps1 help

    # Install OpenVPN
    .\ovpn-mgmt.ps1 install

    # Configure and start server
    .\ovpn-mgmt.ps1 server config
    .\ovpn-mgmt.ps1 server start

    # Create client
    .\ovpn-mgmt.ps1 client create john-laptop

    # List clients
    .\ovpn-mgmt.ps1 client list

    # Show status
    .\ovpn-mgmt.ps1 status

    # Uninstall (keep data)
    .\ovpn-mgmt.ps1 uninstall -KeepData

    # Complete uninstall
    .\ovpn-mgmt.ps1 uninstall -Force

For detailed documentation, see README.md

"@ -ForegroundColor Cyan
}