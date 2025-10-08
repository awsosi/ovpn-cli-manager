################################################################################
# openvpn-mgmt-windows-suite
# Main Entry Point: ovpn-mgmt.ps1
################################################################################

<#
.SYNOPSIS
    OpenVPN Management Suite - Cross-platform CLI for Windows Server 2025

.DESCRIPTION
    Complete solution for installing, configuring, and managing OpenVPN Server
    on Windows Server 2025 with integrated CA and client management.

.PARAMETER Command
    Main command to execute: install, server, client, security, backup

.PARAMETER Quickstart
    Enable quickstart mode with simplified prompts and extended key lifetimes

.PARAMETER Verbose
    Enable verbose logging output

.PARAMETER Debug
    Enable debug-level logging

.EXAMPLE
    .\ovpn-mgmt.ps1 install --quickstart
    .\ovpn-mgmt.ps1 server config --port 1194 --protocol udp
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

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Arguments,

    [switch]$Quickstart,
    [switch]$Force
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
    RequiredModules   = @('Pester', 'PSSQLite')
}

# Import all modules
$ModulePath = Join-Path $PSScriptRoot "modules"
Get-ChildItem -Path $ModulePath -Filter "*.psm1" -Recurse | ForEach-Object {
    Import-Module $_.FullName -Force -ErrorAction Stop
}

# Main command router
try {
    # Initialize logging
    Initialize-Logging -LogPath $Global:OVPN_CONFIG.LogPath -Verbose:$VerbosePreference -Debug:$DebugPreference

    Write-Log "OpenVPN Management Suite v$($Global:OVPN_CONFIG.Version)" -Level Info
    Write-Log "Command: $Command $SubCommand" -Level Info

    # Route to appropriate handler
    switch ($Command.ToLower()) {
        'install' {
            Invoke-Installation -Quickstart:$Quickstart -Force:$Force
        }
        'server' {
            Invoke-ServerCommand -SubCommand $SubCommand -Arguments $Arguments -Quickstart:$Quickstart
        }
        'client' {
            Invoke-ClientCommand -SubCommand $SubCommand -Arguments $Arguments -Quickstart:$Quickstart
        }
        'security' {
            Invoke-SecurityCommand -SubCommand $SubCommand -Arguments $Arguments
        }
        'backup' {
            Invoke-BackupCommand -SubCommand $SubCommand -Arguments $Arguments
        }
        'status' {
            Show-SystemStatus
        }
        'help' {
            Show-Help -Topic $SubCommand
        }
    }

    Write-Log "Command completed successfully" -Level Success
    exit 0
}
catch {
    Write-Log "Error: $_" -Level Error
    Write-Log $_.ScriptStackTrace -Level Debug
    exit 1
}

################################################################################
# PROJECT DIRECTORY STRUCTURE
################################################################################
<#
openvpn-mgmt-windows-suite/
├── ovpn-mgmt.ps1                    # Main entry point
├── README.md                         # Project documentation
├── LICENSE                           # License file
├── .gitignore                        # Git ignore patterns
│
├── modules/                          # PowerShell modules
│   ├── Installer/
│   │   ├── Installer.psm1           # Installation logic
│   │   └── Installer.Tests.ps1      # Unit tests
│   │
│   ├── ServerConfig/
│   │   ├── ServerConfig.psm1        # Server configuration
│   │   └── ServerConfig.Tests.ps1
│   │
│   ├── ClientManagement/
│   │   ├── ClientManagement.psm1    # Client cert management
│   │   └── ClientManagement.Tests.ps1
│   │
│   ├── Security/
│   │   ├── CA.psm1                  # Certificate Authority
│   │   ├── CRL.psm1                 # Certificate Revocation List
│   │   ├── Encryption.psm1          # Crypto operations
│   │   └── Security.Tests.ps1
│   │
│   ├── Database/
│   │   ├── Database.psm1            # SQLite operations
│   │   ├── Schema.sql               # Database schema
│   │   └── Database.Tests.ps1
│   │
│   └── Utils/
│       ├── Logging.psm1             # Logging utilities
│       ├── Validation.psm1          # Input validation
│       ├── Network.psm1             # Network helpers
│       └── Utils.Tests.ps1
│
├── templates/                        # Configuration templates
│   ├── server.conf.template         # OpenVPN server config
│   ├── client.ovpn.template         # Client profile template
│   └── firewall-rules.xml           # Windows Firewall rules
│
├── scripts/                          # Helper scripts
│   ├── download-openvpn.ps1         # Download OpenVPN MSI
│   ├── setup-firewall.ps1           # Configure Windows Firewall
│   └── backup-scheduler.ps1         # Schedule automated backups
│
├── tests/                            # Integration tests
│   ├── Integration.Tests.ps1        # Full workflow tests
│   └── TestHelpers.psm1             # Test utilities
│
└── docs/                             # Documentation
    ├── INSTALLATION.md              # Installation guide
    ├── USAGE.md                     # Usage examples
    ├── SECURITY.md                  # Security best practices
    └── API.md                       # Command reference
#>