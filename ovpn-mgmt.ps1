<#
.SYNOPSIS
    OpenVPN Management Suite for Windows Server 2025

.DESCRIPTION
    Comprehensive CLI tool for installing, configuring, and managing OpenVPN Server
    on Windows Server 2025 with integrated Certificate Authority and client management.

.PARAMETER Command
    Main command to execute: install, server, client, security, backup

.PARAMETER SubCommand
    Subcommand for main commands (e.g., 'config' for 'server config')

.PARAMETER Quickstart
    Enable quickstart mode with simplified prompts and extended key lifetimes

.PARAMETER Force
    Force overwrite of existing configurations

.PARAMETER Verbose
    Enable verbose logging output

.PARAMETER Debug
    Enable debug-level logging

.EXAMPLE
    .\ovpn-mgmt.ps1 install
    .\ovpn-mgmt.ps1 install -Quickstart
    .\ovpn-mgmt.ps1 server config -Port 1194 -Protocol udp
    .\ovpn-mgmt.ps1 client create john-laptop
    .\ovpn-mgmt.ps1 client revoke john-laptop
    .\ovpn-mgmt.ps1 client list
    .\ovpn-mgmt.ps1 security renew-ca
    .\ovpn-mgmt.ps1 backup create

.NOTES
    Version: 1.0.0
    Author: DevOps Engineering Team
    Requires: PowerShell Core 7.4+, Windows Server 2025
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('install', 'server', 'client', 'security', 'backup', 'status', 'help')]
    [string]$Command,

    [Parameter(Position = 1)]
    [string]$SubCommand,

    [switch]$Quickstart,
    [switch]$Force,
    
    # Server config parameters
    [int]$Port,
    [ValidateSet('udp', 'tcp')]
    [string]$Protocol,
    [string]$Subnet,
    [string]$Netmask,
    [string[]]$DNS,
    [string[]]$PushRoute,
    [ValidateRange(0, 11)]
    [int]$LogLevel,
    [int]$MaxClients,
    [switch]$Show,
    
    # Client parameters
    [string]$ClientName,
    [switch]$All,
    
    # Backup/Log parameters
    [int]$Lines = 50,
    [string]$BackupName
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

# Import all modules with error handling
$ModulePath = Join-Path $PSScriptRoot "modules"
$modulesLoaded = 0

if (Test-Path $ModulePath) {
    Write-Verbose "Loading modules from: $ModulePath"
    
    # Get all .psm1 files recursively
    $moduleFiles = Get-ChildItem -Path $ModulePath -Filter "*.psm1" -Recurse -ErrorAction SilentlyContinue
    
    if ($moduleFiles) {
        foreach ($moduleFile in $moduleFiles) {
            try {
                Import-Module $moduleFile.FullName -Force -ErrorAction Stop
                Write-Verbose "✓ Loaded module: $($moduleFile.Name)"
                $modulesLoaded++
            }
            catch {
                Write-Warning "Failed to load module $($moduleFile.Name): $_"
            }
        }
        
        if ($modulesLoaded -eq 0) {
            Write-Warning "No modules were successfully loaded from $ModulePath"
        }
        else {
            Write-Verbose "Successfully loaded $modulesLoaded module(s)"
        }
    }
    else {
        Write-Warning "No module files (.psm1) found in $ModulePath"
    }
}
else {
    Write-Warning "Module directory not found: $ModulePath"
    Write-Host "`nPlease ensure the following directory structure exists:" -ForegroundColor Yellow
    Write-Host "  $PSScriptRoot\modules\" -ForegroundColor Cyan
    Write-Host "    ├── Installer\" -ForegroundColor Cyan
    Write-Host "    ├── Security\" -ForegroundColor Cyan
    Write-Host "    ├── ClientManagement\" -ForegroundColor Cyan
    Write-Host "    ├── ServerConfig\" -ForegroundColor Cyan
    Write-Host "    ├── Database\" -ForegroundColor Cyan
    Write-Host "    └── Utils\" -ForegroundColor Cyan
    exit 1
}

# Main Script Logic
try {
    # Initialize logging if utils module is loaded
    if (Get-Command Initialize-Logging -ErrorAction SilentlyContinue) {
        Initialize-Logging
    }

    switch ($Command) {
        'install' {
            Write-Host "`nOpenVPN Management Suite - Installation" -ForegroundColor Cyan
            Write-Host "========================================`n" -ForegroundColor Cyan
            
            if (Get-Command Start-OpenVPNInstallation -ErrorAction SilentlyContinue) {
                Start-OpenVPNInstallation -Quickstart:$Quickstart -Force:$Force
            }
            else {
                throw "Installation module not loaded. Ensure modules are in the 'modules' directory."
            }
        }

        'server' {
            if (-not $SubCommand) {
                Write-Host "`nAvailable server subcommands:" -ForegroundColor Yellow
                Write-Host "  config    - Configure OpenVPN server"
                Write-Host "  start     - Start OpenVPN service"
                Write-Host "  stop      - Stop OpenVPN service"
                Write-Host "  restart   - Restart OpenVPN service"
                Write-Host "  status    - Show server status"
                Write-Host "  logs      - Display server logs"
                return
            }

            switch ($SubCommand) {
                'config' {
                    if ($Show) {
                        Show-ServerConfiguration
                    }
                    else {
                        $configParams = @{}
                        if ($Port) { $configParams.Port = $Port }
                        if ($Protocol) { $configParams.Protocol = $Protocol }
                        if ($Subnet) { $configParams.Subnet = $Subnet }
                        if ($Netmask) { $configParams.Netmask = $Netmask }
                        if ($DNS) { $configParams.DNS = $DNS }
                        if ($PushRoute) { $configParams.PushRoutes = $PushRoute }
                        if ($LogLevel) { $configParams.LogLevel = $LogLevel }
                        if ($MaxClients) { $configParams.MaxClients = $MaxClients }
                        
                        Set-OpenVPNServerConfig @configParams
                    }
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
                    Get-OpenVPNStatus
                }
                'logs' {
                    Show-OpenVPNLogs -Lines $Lines
                }
                default {
                    Write-Host "Unknown server subcommand: $SubCommand" -ForegroundColor Red
                }
            }
        }

        'client' {
            if (-not $SubCommand) {
                Write-Host "`nAvailable client subcommands:" -ForegroundColor Yellow
                Write-Host "  create    - Create new client certificate"
                Write-Host "  revoke    - Revoke client certificate"
                Write-Host "  list      - List all clients"
                Write-Host "  show      - Show client details"
                Write-Host "  export    - Export client configuration"
                return
            }

            switch ($SubCommand) {
                'create' {
                    if (-not $ClientName) {
                        $ClientName = Read-Host "Enter client name"
                    }
                    New-ClientCertificate -ClientName $ClientName -Quickstart:$Quickstart
                }
                'revoke' {
                    if (-not $ClientName) {
                        $ClientName = Read-Host "Enter client name to revoke"
                    }
                    Revoke-ClientCertificate -ClientName $ClientName
                }
                'list' {
                    Get-ClientList -All:$All
                }
                'show' {
                    if (-not $ClientName) {
                        $ClientName = Read-Host "Enter client name"
                    }
                    Get-ClientDetails -ClientName $ClientName
                }
                'export' {
                    if (-not $ClientName) {
                        $ClientName = Read-Host "Enter client name"
                    }
                    Export-ClientProfile -ClientName $ClientName
                }
                default {
                    Write-Host "Unknown client subcommand: $SubCommand" -ForegroundColor Red
                }
            }
        }

        'security' {
            if (-not $SubCommand) {
                Write-Host "`nAvailable security subcommands:" -ForegroundColor Yellow
                Write-Host "  renew-ca    - Renew Certificate Authority"
                Write-Host "  update-crl  - Update Certificate Revocation List"
                Write-Host "  check       - Security status check"
                return
            }

            switch ($SubCommand) {
                'renew-ca' {
                    Invoke-CARenewal
                }
                'update-crl' {
                    Update-CRL
                }
                'check' {
                    Get-SecurityStatus
                }
                default {
                    Write-Host "Unknown security subcommand: $SubCommand" -ForegroundColor Red
                }
            }
        }

        'backup' {
            if (-not $SubCommand) {
                Write-Host "`nAvailable backup subcommands:" -ForegroundColor Yellow
                Write-Host "  create    - Create new backup"
                Write-Host "  restore   - Restore from backup"
                Write-Host "  list      - List all backups"
                return
            }

            switch ($SubCommand) {
                'create' {
                    New-SystemBackup -BackupName $BackupName
                }
                'restore' {
                    if (-not $BackupName) {
                        $BackupName = Read-Host "Enter backup name to restore"
                    }
                    Restore-SystemBackup -BackupName $BackupName
                }
                'list' {
                    Get-BackupList
                }
                default {
                    Write-Host "Unknown backup subcommand: $SubCommand" -ForegroundColor Red
                }
            }
        }

        'status' {
            Get-SystemStatus
        }

        'help' {
            Get-Help $MyInvocation.MyCommand.Path -Full
        }
    }
}
catch {
    Write-Host "`n[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    if ($VerbosePreference -eq 'Continue' -or $DebugPreference -eq 'Continue') {
        Write-Host "`nStack Trace:" -ForegroundColor Yellow
        Write-Host $_.ScriptStackTrace -ForegroundColor Gray
    }
    exit 1
}