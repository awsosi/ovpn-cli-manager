# OpenVPN Management Suite

A comprehensive PowerShell-based management tool for deploying, configuring, and administering OpenVPN servers on Windows Server systems with automated certificate authority management, client provisioning, and operational utilities.

**Version:** 1.0.0  
**Platform:** Windows Server (PowerShell 7.4+)  
**License:** Open Source

---

## Table of Contents

- [Overview](#overview)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick Start](#quick-start)
- [Core Features](#core-features)
- [Project Structure](#project-structure)
- [Usage Guide](#usage-guide)
- [Module Documentation](#module-documentation)
- [Configuration](#configuration)
- [Troubleshooting](#troubleshooting)
- [Development](#development)

---

## Overview

The **OpenVPN Management Suite** is a production-ready automation framework designed to streamline OpenVPN deployment and administration on Windows Server. It provides a unified command-line interface for:

- **Automated Installation**: Downloads and installs OpenVPN with prerequisite validation
- **PKI Management**: Full-featured Certificate Authority with server and client certificate generation
- **Server Configuration**: Interactive and automated server setup with flexible networking options
- **Client Management**: Certificate lifecycle management (create, revoke, export)
- **Data Persistence**: SQLite database for tracking clients and server configuration
- **Backup & Recovery**: Automated backup of certificates, keys, and configurations
- **Comprehensive Logging**: Detailed operational logging and system status monitoring
- **Windows Integration**: Firewall rule management, service installation, and system path detection

### Use Cases

- **VPN Infrastructure Deployment**: Rapid setup of production VPN servers
- **Multi-Client Provisioning**: Bulk creation and management of client certificates
- **Operational Automation**: Scripted deployment across multiple servers
- **Disaster Recovery**: Backup and restore complete VPN configurations
- **Compliance Management**: Audit logging and certificate revocation tracking

---

## Requirements

### System Requirements

| Component | Requirement |
|-----------|-------------|
| **Operating System** | Windows Server 2016 or later |
| **PowerShell** | 7.4 or higher (not Windows PowerShell) |
| **Administrator Access** | Required for service installation and firewall rules |
| **Disk Space** | Minimum 500 MB for installation and certificates |
| **Network** | Internet access for initial downloads |

### Software Dependencies

- **OpenVPN**: Automatically downloaded and installed (latest stable version)
- **OpenSSL**: Bundled with OpenVPN or installed separately
- **PSSQLite**: PowerShell module for SQLite database access (auto-imported)
- **.NET Framework**: Already installed on Windows Server

### Architecture

The suite operates on Windows Server with:
- PowerShell 7.4+ runtime environment
- Administrator privileges (required operations)
- Windows Service Controller integration
- Windows Firewall API access
- Local filesystem permissions for `C:\ProgramData\`

---

## Installation

### Step 1: Download PowerShell 7.4+

The suite requires PowerShell 7.4 or newer (not the built-in Windows PowerShell).

```powershell
# Check current PowerShell version
$PSVersionTable.PSVersion

# If version is less than 7.4:
# 1. Download from: https://github.com/PowerShell/PowerShell/releases
# 2. Run: PowerShell-7.x.x-win-x64.msi (64-bit recommended)
# 3. PowerShell 7 installs alongside Windows PowerShell (no replacement)
```

### Step 2: Prepare Installation Files

```powershell
# Create working directory
$workDir = "C:\OpenVPN-MGMT"
New-Item -Path $workDir -ItemType Directory -Force

# Copy the entire suite (ovpn-mgmt.ps1 + modules folder)
# Directory structure should be:
# C:\OpenVPN-MGMT\
#   ├── ovpn-mgmt.ps1
#   └── modules\
#       ├── Installer.psm1
#       ├── Uninstaller.psm1
#       ├── ServerConfig.psm1
#       ├── Client.psm1
#       ├── CA.psm1
#       ├── Database.psm1
#       ├── Backup.psm1
#       ├── Logging.psm1
#       └── Utils.psm1
```

### Step 3: Run Installation

```powershell
# Open PowerShell 7.4+ (NOT Windows PowerShell)
# Navigate to working directory
cd C:\OpenVPN-MGMT

# Run the installer
pwsh .\ovpn-mgmt.ps1 install

# Or for fast setup with extended 10-year certificate lifetimes:
pwsh .\ovpn-mgmt.ps1 install -Quickstart
```

### Step 4: Configure Server

After installation, configure the OpenVPN server:

```powershell
# Interactive configuration
pwsh .\ovpn-mgmt.ps1 server config

# Or automated configuration with custom parameters
pwsh .\ovpn-mgmt.ps1 server config `
    --hostname vpn.example.com `
    --port 1194 `
    --proto udp `
    --subnet 10.8.0.0 `
    --netmask 255.255.255.0 `
    --dns 1.1.1.1,1.0.0.1 `
    --full-tunnel
```

### Step 5: Start Server

```powershell
# Start the OpenVPN service
pwsh .\ovpn-mgmt.ps1 server start

# Verify status
pwsh .\ovpn-mgmt.ps1 server status

# View logs
pwsh .\ovpn-mgmt.ps1 server logs 100
```

---

## Quick Start

### One-Minute Setup

```powershell
# 1. Install
pwsh .\ovpn-mgmt.ps1 install -Quickstart

# 2. Configure (accepts defaults)
pwsh .\ovpn-mgmt.ps1 server config

# 3. Start
pwsh .\ovpn-mgmt.ps1 server start

# 4. Create first client
pwsh .\ovpn-mgmt.ps1 client create my-laptop

# 5. Export client profile
pwsh .\ovpn-mgmt.ps1 client export my-laptop
```

### Common Operations

```powershell
# Create multiple clients
pwsh .\ovpn-mgmt.ps1 client create client1
pwsh .\ovpn-mgmt.ps1 client create client2
pwsh .\ovpn-mgmt.ps1 client create client3

# List active clients
pwsh .\ovpn-mgmt.ps1 client list

# List all clients (including revoked)
pwsh .\ovpn-mgmt.ps1 client list --all

# Revoke a client (disable without deletion)
pwsh .\ovpn-mgmt.ps1 client revoke client1

# Delete a client (removes certificate and files)
pwsh .\ovpn-mgmt.ps1 client delete client1

# Export client configuration for distribution
pwsh .\ovpn-mgmt.ps1 client export my-laptop
# Result: profile saved to profiles/my-laptop.ovpn

# View system status
pwsh .\ovpn-mgmt.ps1 status

# Create backup
pwsh .\ovpn-mgmt.ps1 backup "Monthly backup"

# View available backups
pwsh .\ovpn-mgmt.ps1 backup --list
```

---

## Core Features

### 1. Automated Installation & Deployment

- **One-Command Installation**: Validates prerequisites, downloads OpenVPN, installs dependencies
- **Version Management**: Automatic detection of existing installations
- **Force Reinstall**: Override existing installations with `-Force` flag
- **Quickstart Mode**: Extended certificate lifetimes for development/testing environments
- **Update Capability**: `update` command for patching OpenVPN or OpenSSL

### 2. Certificate Authority Management

- **Self-Signed CA**: Creates isolated, secure Certificate Authority
- **RSA 4096-bit Encryption**: Industry-standard asymmetric cryptography
- **SHA256 Hashing**: Modern secure hash algorithm
- **Passphrase Protection**: CA private keys secured with encrypted passphrases
- **Certificate Lifetime Configuration**: Adjustable validity periods (default 10 years for CA)
- **Certificate Revocation List (CRL)**: Support for certificate revocation tracking

### 3. Server Configuration

- **Interactive & Automated Setup**: Choose between guided wizard or command-line arguments
- **Flexible Routing**: Split-tunnel (selective VPN) or full-tunnel (all traffic through VPN)
- **DNS Configuration**: Push custom DNS servers to clients
- **DNS Leak Protection**: Windows-specific `block-outside-dns` directive
- **Network Customization**: 
  - Subnet and netmask configuration
  - Client pool management
  - Route pushing and firewall rules
- **Protocol Selection**: UDP (default, lower latency) or TCP (better firewall compatibility)
- **Compression**: Optional LZ4 compression support
- **Logging Levels**: Adjustable verbosity (0-11) for troubleshooting

### 4. Client Certificate Management

- **Bulk Certificate Generation**: Create multiple client certificates with one command
- **Lifecycle Management**: 
  - Create new certificates
  - Export ready-to-use `.ovpn` profiles
  - Revoke certificates (disable access without deletion)
  - Delete certificates and associated files
- **Profile Export**: Generates complete client configuration files with embedded certificates
- **Name Validation**: Alphanumeric client names with hyphens/underscores (1-63 chars)
- **Certificate Details**: View certificate expiration and status information
- **Bulk Operations**: List all/active clients with revocation status

### 5. Data Persistence

- **SQLite Database**: Lightweight, serverless relational database
- **Client Tracking**: Stores client names, certificate subjects, revocation status, creation dates
- **Server Configuration**: Persists server settings (port, subnet, DNS, etc.)
- **Query Capabilities**: Full SQL support for custom reporting
- **Location**: `C:\ProgramData\OpenVPN-MGMT\database\clients.db`

### 6. Backup & Recovery

- **Automated Snapshots**: Backup PKI, certificates, keys, database, and configurations
- **Timestamped Backups**: Named with `backup-YYYYMMDD-HHMMSS` format
- **Metadata Tracking**: Backup descriptions and version information
- **Retention Policy**: Automatic cleanup (keeps latest 10 backups)
- **Complete Recovery**: Single point restoration for disaster recovery
- **Location**: `C:\ProgramData\OpenVPN-MGMT\backups\`

### 7. System Monitoring & Logging

- **Real-Time Status**: System, service, database, and configuration health checks
- **Comprehensive Logging**: 
  - Console output with color-coded severity
  - File logging with timestamps
  - Daily log files
  - Configurable log levels (Debug, Info, Success, Warning, Error)
- **Service Monitoring**: OpenVPN service status, start type, process state
- **Certificate Verification**: CA and certificate expiration tracking
- **Database Validation**: Client count and active connection reporting

### 8. Windows Integration

- **Service Management**: Install/remove Windows Service for auto-start
- **Firewall Rules**: Automatic creation and removal of inbound rules
- **Path Detection**: Automatic discovery of OpenVPN and OpenSSL installations
- **Registry Access**: Version tracking and uninstall information
- **Event Logging**: Integration with Windows Event Viewer
- **Permissions**: Automatic permission elevation for privileged operations

---

## Project Structure

### Directory Layout

```
OpenVPN-MGMT/
├── ovpn-mgmt.ps1                 # Main entry point script
├── modules/
│   ├── Installer.psm1            # Installation and update logic
│   ├── Uninstaller.psm1          # Uninstallation and cleanup
│   ├── ServerConfig.psm1         # Server configuration management
│   ├── Client.psm1               # Client certificate operations
│   ├── CA.psm1                   # Certificate authority management
│   ├── Database.psm1             # SQLite database operations
│   ├── Backup.psm1               # Backup and restore functionality
│   ├── Logging.psm1              # Logging and validation utilities
│   └── Utils.psm1                # General utility functions
├── README.md                      # This documentation
└── LICENSE                        # License file

# Runtime directories created at first run:
C:\ProgramData\OpenVPN-MGMT/
├── pki/                          # Public Key Infrastructure
│   ├── ca/                       # Certificate Authority
│   │   ├── ca.crt               # CA certificate
│   │   ├── ca.key               # CA private key (encrypted)
│   │   ├── ca.pass              # CA passphrase (if -Quickstart)
│   │   └── openssl.cnf          # OpenSSL configuration
│   ├── server/                  # Server certificates
│   │   ├── server.crt           # Server certificate
│   │   ├── server.key           # Server private key
│   │   ├── dh2048.pem           # Diffie-Hellman parameters
│   │   └── ta.key               # TLS-Auth key
│   └── crl/                     # Certificate Revocation List
│       └── crl.pem              # CRL file
├── database/                     # Data persistence
│   └── clients.db               # SQLite database
├── logs/                         # Operational logs
│   └── ovpn-mgmt-YYYY-MM-DD.log # Daily logs
├── backups/                      # Backup snapshots
│   └── backup-YYYYMMDD-HHMMSS/  # Timestamped backups
├── profiles/                     # Client profiles
│   ├── client1.ovpn             # Client configuration files
│   ├── client2.ovpn
│   └── ...
└── config/                       # Configuration files
    └── server.ovpn              # Server configuration

C:\Program Files\OpenVPN\
├── bin/                         # OpenVPN executables
├── config/                      # Auto-load configurations
│   └── server.ovpn              # Server config (symlinked)
└── lib/                         # Libraries and plugins
```

### Configuration Paths

| Component | Default Location | Environment | Customizable |
|-----------|------------------|------------|:------------:|
| **Installation Root** | `C:\ProgramData\OpenVPN-MGMT` | `$Global:OVPN_CONFIG.BasePath` | Yes |
| **OpenVPN Config** | `C:\ProgramData\OpenVPN\config` | `$Global:OVPN_CONFIG.ConfigPath` | Yes |
| **PKI/Certificates** | `C:\ProgramData\OpenVPN-MGMT\pki` | `$Global:OVPN_CONFIG.CertPath` | Yes |
| **Database** | `C:\ProgramData\OpenVPN-MGMT\database\clients.db` | `$Global:OVPN_CONFIG.DatabasePath` | Yes |
| **Logs** | `C:\ProgramData\OpenVPN-MGMT\logs` | `$Global:OVPN_CONFIG.LogPath` | Yes |
| **Backups** | `C:\ProgramData\OpenVPN-MGMT\backups` | `$Global:OVPN_CONFIG.BackupPath` | Yes |
| **OpenSSL Binary** | Auto-detected from PATH | `$Global:OPENSSL_PATH` | Auto |

---

## Usage Guide

### Command-Line Interface

#### Main Commands

```powershell
pwsh .\ovpn-mgmt.ps1 [command] [subcommand] [arguments] [options]
```

#### Global Options

| Option | Usage | Description |
|--------|-------|-------------|
| `-Quickstart` | `install -Quickstart` | Extended key lifetimes (10 years) for testing |
| `-Force` | `install -Force` | Force reinstall/removal without confirmation |
| `-KeepData` | `uninstall -KeepData` | Preserve PKI and configs during uninstall |

### Command Reference

#### Installation & Setup

```powershell
# Install OpenVPN and initialize PKI
pwsh .\ovpn-mgmt.ps1 install

# Install with extended certificate lifetimes
pwsh .\ovpn-mgmt.ps1 install -Quickstart

# Force reinstall (overwrite existing)
pwsh .\ovpn-mgmt.ps1 install -Force

# Update OpenVPN to latest version
pwsh .\ovpn-mgmt.ps1 update

# Update only OpenSSL
pwsh .\ovpn-mgmt.ps1 update --openssl

# Uninstall and remove all data
pwsh .\ovpn-mgmt.ps1 uninstall -Force

# Uninstall but preserve certificates/config
pwsh .\ovpn-mgmt.ps1 uninstall -KeepData
```

#### Server Management

```powershell
# Interactive server configuration
pwsh .\ovpn-mgmt.ps1 server config

# Show current configuration
pwsh .\ovpn-mgmt.ps1 server config --show

# Start OpenVPN service
pwsh .\ovpn-mgmt.ps1 server start

# Stop OpenVPN service
pwsh .\ovpn-mgmt.ps1 server stop

# Restart OpenVPN service
pwsh .\ovpn-mgmt.ps1 server restart

# Show service status
pwsh .\ovpn-mgmt.ps1 server status

# Show last 100 log lines
pwsh .\ovpn-mgmt.ps1 server logs 100

# Show last 50 log lines (default)
pwsh .\ovpn-mgmt.ps1 server logs
```

#### Client Management

```powershell
# Create new client certificate
pwsh .\ovpn-mgmt.ps1 client create client-name

# Create with extended lifetime (Quickstart mode)
pwsh .\ovpn-mgmt.ps1 client create client-name -Quickstart

# List active clients only
pwsh .\ovpn-mgmt.ps1 client list

# List all clients (including revoked)
pwsh .\ovpn-mgmt.ps1 client list --all

# Show detailed client information
pwsh .\ovpn-mgmt.ps1 client show client-name

# Export client profile (.ovpn file)
pwsh .\ovpn-mgmt.ps1 client export client-name

# Revoke client (disable without deletion)
pwsh .\ovpn-mgmt.ps1 client revoke client-name

# Delete client (remove certificate and files)
pwsh .\ovpn-mgmt.ps1 client delete client-name
```

#### Backup & Recovery

```powershell
# Create backup with description
pwsh .\ovpn-mgmt.ps1 backup "Weekly backup"

# Create backup with auto-generated name
pwsh .\ovpn-mgmt.ps1 backup

# List available backups
pwsh .\ovpn-mgmt.ps1 backup --list
```

#### System Operations

```powershell
# Show comprehensive system status
pwsh .\ovpn-mgmt.ps1 status

# Show help/usage information
pwsh .\ovpn-mgmt.ps1 help
pwsh .\ovpn-mgmt.ps1
```

---

## Module Documentation

### Main Script: `ovpn-mgmt.ps1`

**Purpose**: Command dispatcher and global configuration  
**Responsibilities**:
- Parse command-line arguments
- Validate PowerShell version (7.4+ required)
- Initialize global configuration paths
- Load module files dynamically
- Route commands to appropriate modules
- Handle errors and display help

**Key Components**:
- PowerShell 7.4+ version check with helpful error messages
- Global configuration hashtable (`$Global:OVPN_CONFIG`)
- Module auto-discovery and loading
- Command validation and routing
- Help system

---

### Module: `Installer.psm1`

**Purpose**: OpenVPN installation, initialization, and software updates  
**Key Functions**:
- `Invoke-Installation`: Main installation orchestrator
- `Initialize-Database`: Create SQLite schema with client and config tables
- `Initialize-Directories`: Create required directory structures
- `Invoke-Update`: Update OpenVPN or OpenSSL to latest versions
- `Test-OpenVPNInstalled`: Verify existing installation
- `Download-OpenVPN`: Retrieve latest stable release

**Operations**:
1. Validates system prerequisites
2. Creates PKI directory structure
3. Downloads OpenVPN MSI installer
4. Executes silent installation
5. Initializes Certificate Authority
6. Creates server certificates and DH parameters
7. Initializes SQLite database
8. Configures Windows Service
9. Sets up firewall rules

**Database Schema** (initialized):
```sql
CREATE TABLE clients (
    id INTEGER PRIMARY KEY,
    name TEXT UNIQUE NOT NULL,
    subject TEXT,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    expires_at DATETIME,
    is_revoked INTEGER DEFAULT 0
);

CREATE TABLE server_config (
    config_key TEXT PRIMARY KEY,
    config_value TEXT,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
);
```

---

### Module: `Uninstaller.psm1`

**Purpose**: Clean removal of OpenVPN and optional data cleanup  
**Key Functions**:
- `Invoke-Uninstallation`: Main uninstall orchestrator
- `Stop-OpenVPNServiceForUninstall`: Graceful service shutdown
- `Remove-FirewallRules`: Clean firewall rule removal
- `Uninstall-OpenVPN`: MSI-based uninstallation
- `Remove-OpenVPNData`: Complete PKI and config removal
- `Remove-SystemEntries`: Registry and environment cleanup

**Operations**:
1. Prompts for confirmation (unless `-Force` used)
2. Stops OpenVPN service
3. Removes firewall rules
4. Uninstalls OpenVPN software via MSI
5. Optionally removes all PKI and configuration data
6. Cleans registry entries
7. Displays uninstall summary

**Options**:
- `-KeepData`: Preserve PKI and configs for later recovery
- `-Force`: Skip confirmation prompt

---

### Module: `ServerConfig.psm1`

**Purpose**: OpenVPN server configuration and management  
**Key Functions**:
- `Invoke-ServerCommand`: Command router for server operations
- `Set-ServerConfiguration`: Interactive or automated server setup
- `Get-ServerConfiguration`: Retrieve saved server configuration
- `New-ServerConfig`: Generate server.ovpn configuration file
- `Save-ServerConfiguration`: Persist configuration to database
- `Get-InteractiveServerConfig`: Guided configuration wizard
- `Test-ServerConfiguration`: Validate configuration parameters
- `Start/Stop/Restart-OpenVPNService`: Service lifecycle
- `Get-OpenVPNServiceStatus`: Current service state
- `Show-OpenVPNLogs`: Display server logs
- `Set-FirewallRules`: Windows Firewall configuration

**Configuration Options**:
- **Hostname**: Server FQDN or IP for client configs
- **Port**: UDP/TCP port (1-65535, default 1194)
- **Protocol**: UDP (default) or TCP
- **Subnet**: VPN client subnet (default 10.8.0.0)
- **Netmask**: Subnet mask (default 255.255.255.0)
- **DNS Servers**: List of DNS servers to push to clients
- **Tunnel Mode**: 
  - Split-tunnel (only VPN traffic routed through VPN)
  - Full-tunnel (all traffic through VPN)
- **Compression**: Enable/disable LZ4 compression
- **DNS Leak Protection**: Windows-specific DNS lock
- **Max Clients**: Maximum concurrent connections
- **Log Level**: Verbosity (0-11)

**Configuration File Generated**:
- **Path**: `C:\ProgramData\OpenVPN\config\server.ovpn`
- **Format**: Standard OpenVPN configuration with security hardening
- **Security**: AES-256-GCM cipher, SHA256 auth, TLS 1.2+
- **Auto-Load**: Copied to `C:\Program Files\OpenVPN\config-auto\`

---

### Module: `Client.psm1`

**Purpose**: Client certificate lifecycle and profile management  
**Key Functions**:
- `Invoke-ClientCommand`: Command router for client operations
- `New-ClientCertificate`: Generate new client certificate
- `Revoke-ClientCertificate`: Mark certificate as revoked
- `Delete-ClientCertificate`: Remove certificate and files
- `Export-ClientProfile`: Generate .ovpn profile file
- `Get-ClientList`: List all clients (active/revoked)
- `Get-ClientDetails`: Display certificate information
- `Show-ClientDetails`: Formatted client information display
- `Update-ClientDatabase`: Record certificate in database

**Client Operations**:
1. **Create**: 
   - Generates RSA 4096-bit private key
   - Creates certificate signing request
   - Signs with CA certificate
   - Records in database
   - Default 825-day validity (2.25 years)
   
2. **Export**:
   - Embeds CA certificate
   - Embeds server certificate
   - Embeds client certificate and key
   - Embeds TLS-Auth key
   - Generates ready-to-use .ovpn file
   - Includes server connection details

3. **Revoke**:
   - Updates database status
   - Updates CRL
   - Prevents new connections
   - Retains certificate record for audit

4. **Delete**:
   - Removes certificate files
   - Removes database record
   - Removes client profile
   - Complete cleanup

**Profile Export Format**:
Generates complete `.ovpn` configuration with:
- Server connection information
- Inline certificates and keys (no external files needed)
- Security directives
- DNS and routing configuration
- TLS-Auth key
- Client-specific settings

---

### Module: `CA.psm1`

**Purpose**: Certificate Authority lifecycle management  
**Key Functions**:
- `Initialize-CA`: Create new Certificate Authority
- `New-ServerCertificate`: Generate server certificate
- `Initialize-CRL`: Create Certificate Revocation List
- `Get-CAPassphrase`: Retrieve or prompt for CA passphrase
- `Invoke-OpenSSL`: Execute OpenSSL commands with error handling
- `Get-CertificateInfo`: Extract certificate details

**CA Operations**:
1. **Initialization**:
   - Generates 4096-bit RSA private key (encrypted with AES-256)
   - Creates self-signed X.509 certificate
   - Configures OpenSSL policy
   - Initializes certificate database
   - Sets up serial number tracking

2. **Server Certificate**:
   - Generates server private key
   - Creates certificate signing request
   - Signs with CA using SHA-256
   - Generates Diffie-Hellman parameters (2048-bit)
   - Creates TLS-Auth key

3. **Client Certificate** (handled by Client module):
   - Generates client private key
   - Creates CSR
   - Signs with CA

4. **Certificate Revocation**:
   - Maintains CRL.pem file
   - Updates revocation list
   - Optionally enforces CRL in server config

**Security Features**:
- **Encryption**: AES-256 for private keys
- **Hashing**: SHA-256 for signatures
- **Key Size**: 4096-bit RSA (industry standard)
- **Passphrase**: 8+ character minimum
- **Quickstart**: Auto-generates passphrase (stored securely)

**Certificate Validity**:
- CA: 10 years (3650 days)
- Server: 2.25 years (825 days) or 10 years in Quickstart mode
- Client: 2.25 years (825 days) or 10 years in Quickstart mode

---

### Module: `Database.psm1`

**Purpose**: SQLite database operations for data persistence  
**Key Functions**:
- `Initialize-Database`: Create database schema
- `Add-ClientToDatabase`: Insert new client record
- `Get-ClientFromDatabase`: Query client information
- `Update-ClientStatus`: Mark client as revoked/active
- `Get-AllClients`: Retrieve all clients
- `Get-ActiveClients`: Retrieve active (non-revoked) clients
- `Remove-ClientFromDatabase`: Delete client record
- `Get-ServerConfig`: Retrieve server configuration
- `Save-ServerConfig`: Persist server configuration

**Database Location**: `C:\ProgramData\OpenVPN-MGMT\database\clients.db`

**Database Schema**:
```sql
-- Clients table
CREATE TABLE clients (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT UNIQUE NOT NULL,
    subject TEXT NOT NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    expires_at DATETIME,
    is_revoked INTEGER DEFAULT 0,
    revoked_at DATETIME
);

-- Server configuration (key-value store)
CREATE TABLE server_config (
    config_key TEXT PRIMARY KEY,
    config_value TEXT,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- Indexes for performance
CREATE INDEX idx_clients_name ON clients(name);
CREATE INDEX idx_clients_revoked ON clients(is_revoked);
```

**Data Types**:
- **Clients**: Name, certificate subject, timestamps, revocation status
- **Config**: Hostname, port, protocol, subnet, DNS, tunnel mode, etc.
- **Retention**: Permanent record keeping for audit trails

---

### Module: `Backup.psm1`

**Purpose**: Backup and restore complete VPN configurations  
**Key Functions**:
- `Invoke-Backup`: Create timestamped backup
- `Show-Backups`: List available backups
- `Limit-BackupCount`: Enforce retention policy

**Backup Contents**:
1. **PKI Directory**
   - CA certificate and private key
   - Server certificates and keys
   - DH parameters
   - TLS-Auth key
   - Certificate Revocation List

2. **Database**
   - SQLite database (clients.db)
   - Complete client records
   - Configuration history

3. **Server Configuration**
   - server.ovpn file
   - OpenSSL configuration

4. **Client Profiles**
   - Generated .ovpn files
   - Ready for distribution

5. **Metadata**
   - Backup timestamp
   - Description
   - Version information
   - manifest.json file

**Backup Naming**: `backup-YYYYMMDD-HHMMSS`  
**Storage**: `C:\ProgramData\OpenVPN-MGMT\backups\`  
**Retention**: Automatic cleanup (keeps latest 10 backups)  
**Manual Backup**:
```powershell
pwsh .\ovpn-mgmt.ps1 backup "Descriptive backup name"
```

**Location-to-Backup Mapping**:
| Component | Source | Backup Location |
|-----------|--------|-----------------|
| PKI | `$OVPN_CONFIG.CertPath` | `backup-X/pki/` |
| Database | `$OVPN_CONFIG.DatabasePath` | `backup-X/database/` |
| Config | `$OVPN_CONFIG.ConfigPath` | `backup-X/config/` |
| Profiles | `$OVPN_CONFIG.BasePath/profiles` | `backup-X/profiles/` |

---

### Module: `Logging.psm1`

**Purpose**: Comprehensive logging, validation, and utility functions  
**Key Functions**:
- `Initialize-Logging`: Setup logging system
- `Write-Log`: Write timestamped log entries
- `Test-IPAddress`: Validate IP address format
- `Test-SubnetMask`: Validate subnet mask
- `Test-PortNumber`: Validate port number (1-65535)
- `Test-ClientNameValid`: Validate client name format
- `Get-ServerHostname`: Detect server FQDN
- `Get-PublicIPAddress`: Retrieve public IP
- `Get-LocalIPAddresses`: Get all local IPv4 addresses
- `Test-PortOpen`: Check port connectivity
- `New-RandomPassword`: Generate secure passwords
- `Get-SecureString`: Prompt for secure password
- `ConvertTo-PlainText`: Convert SecureString to plaintext
- `Show-SystemStatus`: Comprehensive status report
- `Get-CertificateInfo`: Extract certificate metadata

**Logging Features**:
- **Output Destination**: Console (color-coded) + file (timestamped)
- **Log Levels**: Debug, Info, Success, Warning, Error
- **Log Location**: `C:\ProgramData\OpenVPN-MGMT\logs\ovpn-mgmt-YYYY-MM-DD.log`
- **Format**: `[YYYY-MM-DD HH:MM:SS] [LEVEL] Message`
- **Color Coding**:
  - Gray: Debug
  - White: Info
  - Green: Success
  - Yellow: Warning
  - Red: Error

**Validation Functions**:
- IP address format (IPv4 only)
- Subnet mask (24 valid masks supported)
- Port numbers (1-65535)
- Client names (alphanumeric + hyphen/underscore, 1-63 chars)

**System Status Report**:
Displays:
- OS version and PowerShell version
- OpenVPN service status and start type
- CA initialization status and expiration
- Database status and client count
- Server configuration status

---

### Module: `Utils.psm1`

**Purpose**: General utility functions for system operations  
**Key Functions**:
- `Show-SystemStatus`: Comprehensive system health check
- `Get-CertificateInfo`: Parse X.509 certificate details
- `Test-IPAddress`: IP address validation
- `Test-SubnetMask`: Subnet mask validation
- `Test-PortNumber`: Port number validation
- `Test-ClientNameValid`: Client naming convention validation
- `Get-ServerHostname`: Server FQDN detection
- `Get-PublicIPAddress`: Retrieve server's public IP

**System Status Checks**:
1. **System Information**: OS, computer name, PowerShell version
2. **OpenVPN Service**: Status, start type, process state
3. **Certificate Authority**: Initialization status, expiration date
4. **Database**: Initialization, client count (total/active)
5. **Server Configuration**: Config file presence and location

---

## Configuration

### Global Configuration

Edit `$Global:OVPN_CONFIG` in `ovpn-mgmt.ps1` to customize paths:

```powershell
$Global:OVPN_CONFIG = @{
    Version           = "1.0.0"
    BasePath          = "C:\ProgramData\OpenVPN-MGMT"      # Main installation root
    ConfigPath        = "C:\ProgramData\OpenVPN\config"    # Server config location
    CertPath          = "C:\ProgramData\OpenVPN-MGMT\pki"  # PKI/certificate store
    DatabasePath      = "C:\ProgramData\OpenVPN-MGMT\database\clients.db"
    LogPath           = "C:\ProgramData\OpenVPN-MGMT\logs"
    BackupPath        = "C:\ProgramData\OpenVPN-MGMT\backups"
    OpenVPNUrl        = "https://openvpn.net/downloads/openvpn-latest-stable.msi"
    MinPowerShellVer  = "7.4"
    RequiredModules   = @('PSSQLite')
}
```

### Server Configuration File

Located at: `C:\ProgramData\OpenVPN\config\server.ovpn`

Key directives:
```ini
# Network
port 1194
proto udp
dev tun
server 10.8.0.0 255.255.255.0

# Security
cipher AES-256-GCM
auth SHA256
tls-version-min 1.2
tls-cipher TLS-ECDHE-RSA-WITH-AES-256-GCM-SHA384

# Certificates
ca "path/to/ca.crt"
cert "path/to/server.crt"
key "path/to/server.key"
dh "path/to/dh2048.pem"
tls-auth "path/to/ta.key" 0

# Routing
push "redirect-gateway def1"
push "dhcp-option DNS 1.1.1.1"

# Client Management
max-clients 100
client-to-client
keepalive 10 120
```

### Firewall Rules

Automatically created during installation:
- **Rule Name**: OpenVPN UDP/TCP
- **Direction**: Inbound
- **Protocol**: UDP or TCP (based on server config)
- **Port**: Configurable (default 1194)
- **Action**: Allow
- **Profile**: All (Domain, Private, Public)

---

## Troubleshooting

### Common Issues

#### PowerShell Version Error

**Problem**: 
```
This script requires PowerShell 7.4 or higher.
Current version: 5.1.19041.xxxx
```

**Solution**:
1. Download PowerShell 7.4+ from https://github.com/PowerShell/PowerShell/releases
2. Run the MSI installer
3. Use `pwsh.exe` instead of `powershell.exe`:
   ```powershell
   pwsh .\ovpn-mgmt.ps1 install
   ```

#### OpenSSL Not Found

**Problem**:
```
OpenSSL not found. Please install OpenVPN first.
```

**Solution**:
- OpenSSL is bundled with OpenVPN
- Run `pwsh .\ovpn-mgmt.ps1 install` first
- Manually add OpenSSL to PATH if needed

#### Database Locked Error

**Problem**:
```
Database file is locked
```

**Solution**:
1. Stop OpenVPN service: `pwsh .\ovpn-mgmt.ps1 server stop`
2. Close any database browser applications
3. Retry the operation
4. Restart service: `pwsh .\ovpn-mgmt.ps1 server start`

#### Certificate Generation Timeout

**Problem**:
```
OpenSSL command timeout while generating DH parameters
```

**Solution**:
- DH parameter generation takes 5-10 minutes on slower systems
- Be patient; don't interrupt the process
- On very slow systems, manually generate with:
  ```powershell
  & "C:\Program Files\OpenSSL-Win64\bin\openssl.exe" dhparam -out dh1024.pem 1024
  ```

#### Firewall Rule Creation Fails

**Problem**:
```
Failed to create firewall rule
```

**Solution**:
1. Run PowerShell as Administrator
2. Check Windows Firewall is running:
   ```powershell
   Get-Service WinRM
   ```
3. Manually create rule:
   ```powershell
   New-NetFirewallRule -DisplayName "OpenVPN UDP" `
     -Direction Inbound -Protocol UDP -LocalPort 1194 -Action Allow
   ```

#### Service Start Failure

**Problem**:
```
Failed to start OpenVPN service
```

**Solution**:
1. Check service exists:
   ```powershell
   Get-Service OpenVPNService
   ```
2. View error in Event Viewer:
   ```powershell
   Get-EventLog -LogName System -Source Service*
   ```
3. Check server config validity:
   ```powershell
   pwsh .\ovpn-mgmt.ps1 server config --show
   ```
4. Check OpenVPN logs:
   ```powershell
   pwsh .\ovpn-mgmt.ps1 server logs 100
   ```

### Logs and Diagnostics

**Management Suite Logs**:
```powershell
# View today's logs
Get-Content "C:\ProgramData\OpenVPN-MGMT\logs\ovpn-mgmt-$(Get-Date -f 'yyyy-MM-dd').log"

# Follow logs in real-time (PowerShell 7+)
Get-Content -Path "...\ovpn-mgmt-2024-01-15.log" -Wait
```

**OpenVPN Service Logs**:
```powershell
# View via management suite
pwsh .\ovpn-mgmt.ps1 server logs 200

# View log file directly
Get-Content "C:\Program Files\OpenVPN\log\openvpn.log"

# View status file
Get-Content "C:\Program Files\OpenVPN\log\openvpn-status.log"
```

**Windows Event Logs**:
```powershell
# View OpenVPN service events
Get-EventLog -LogName System -Source OpenVPNService -Newest 20

# View service start/stop events
Get-EventLog -LogName System | Where-Object {
    $_.Message -like "*OpenVPN*"
} | Select-Object TimeGenerated, Message
```

**System Status Check**:
```powershell
pwsh .\ovpn-mgmt.ps1 status
```

---

## Development

### Architecture Overview

```
Command-Line Input
       ↓
ovpn-mgmt.ps1 (Dispatcher)
       ↓
Module Selection (9 modules)
       ↓
Module Functions
       ↓
External Systems
 ├─ OpenVPN Service
 ├─ OpenSSL Binary
 ├─ SQLite Database
 ├─ Windows Firewall
 └─ File System
       ↓
Output (Console + Logs)
```

### Module Dependency Graph

```
Installer → CA → Database
   ↓         ↓      ↓
   └─────────┴──────┘
         ↓
  ServerConfig
         ↓
     Client
         ↓
   Logging/Utils
         ↓
     Backup
```

### Design Principles

1. **Modular Architecture**: Each responsibility in separate module
2. **Error Handling**: Try-catch with informative messages
3. **Logging**: All operations logged for audit trail
4. **Idempotency**: Commands safe to run multiple times
5. **Validation**: Input checking before operations
6. **Rollback Safety**: Backups before destructive operations
7. **User Feedback**: Color-coded console output + file logging
8. **Documentation**: Inline comments and help strings

### Extension Points

To add new functionality:

1. **New Server Configuration Option**:
   - Add parameter to `Get-InteractiveServerConfig`
   - Add to `New-ServerConfig` template
   - Update `server_config` table schema

2. **New Client Operation**:
   - Add function to `Client.psm1`
   - Register command in `Invoke-ClientCommand`
   - Update help text

3. **New Validation**:
   - Add function to `Logging.psm1`
   - Call during configuration

4. **New Utility Function**:
   - Add to `Utils.psm1`
   - Export via `Export-ModuleMember`
   - Document in module header

### Performance Considerations

- **Certificate Generation**: 5-10 minutes for full CA + server setup
- **DH Parameters**: Time-intensive (5-10 min, depends on system)
- **Database Operations**: Lightweight SQLite queries (<100ms typical)
- **Bulk Client Creation**: ~30 seconds per certificate
- **Backup Operations**: <1 minute for typical configurations

### Testing Checklist

Before production deployment:

- [ ] Test installation on clean Windows Server 2016+
- [ ] Verify PowerShell 7.4+ requirement enforced
- [ ] Test server start/stop lifecycle
- [ ] Create and export test client
- [ ] Verify client can connect
- [ ] Test backup/restore cycle
- [ ] Test revoke/delete client operations
- [ ] Verify firewall rules created
- [ ] Test uninstall with -KeepData
- [ ] Test complete uninstall with -Force
- [ ] Verify all logs created correctly
- [ ] Test Windows Event Viewer integration

---

## Support & Contributing

For issues, feature requests, or contributions, please refer to the project repository documentation.

### Common Support Resources

- **OpenVPN Documentation**: https://openvpn.net/community-resources/
- **PowerShell Documentation**: https://docs.microsoft.com/powershell/
- **SQLite Documentation**: https://www.sqlite.org/docs.html
- **Windows Server Networking**: https://docs.microsoft.com/windows-server/

---

## License & Legal

This project is provided as-is for managing OpenVPN on Windows Server systems. Ensure compliance with OpenVPN licensing and your organization's security policies.

**Important**: This tool requires administrator access and creates encrypted keys. Follow security best practices:
- Protect CA passphrase files
- Regular backup of PKI directory
- Limit access to OpenVPN-MGMT directory
- Enable audit logging
- Use strong certificates (4096-bit RSA)

---

**Last Updated**: October 2025  
**Platform Support**: Windows Server 2016 and later  
**PowerShell Version**: 7.4 or higher required