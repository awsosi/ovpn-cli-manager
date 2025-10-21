# OpenVPN Management Suite for Windows Server 2025

[![PowerShell](https://img.shields.io/badge/PowerShell-7.4%2B-blue.svg)](https://github.com/PowerShell/PowerShell)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Windows Server](https://img.shields.io/badge/Windows%20Server-2025-orange.svg)](https://www.microsoft.com/windows-server)

**A production-ready, CLI-only solution for installing, configuring, and managing OpenVPN Server on Windows Server 2025 with integrated Certificate Authority and client management.**

## Features

✅ **Automated Installation** - One-command setup with all prerequisites  
✅ **Integrated Certificate Authority** - Built-in CA with secure key management  
✅ **Client Certificate Management** - Create, revoke, and manage client certificates  
✅ **Secure by Default** - AES-256-GCM, TLS 1.2+, password-protected keys  
✅ **Database-Backed** - SQLite database for client tracking and audit logs  
✅ **Windows Service Integration** - Native Windows Service management  
✅ **Firewall Management** - Automatic Windows Firewall configuration  
✅ **Backup & Restore** - Complete system backup capabilities  
✅ **Quickstart Mode** - Rapid setup for development/testing  
✅ **Comprehensive Logging** - Rotating logs with multiple verbosity levels  
✅ **Audit Trail** - Complete audit log of all operations  

## Requirements

- **Operating System:** Windows Server 2025 (build 26100+) or Windows Server 2022
- **PowerShell:** PowerShell Core 7.4 or higher
- **Administrator Privileges:** Required for installation and service management
- **Internet Connection:** Required during installation for downloading OpenVPN

## Quick Start

### Installation

```powershell
# Standard installation (production)
.\ovpn-mgmt.ps1 install

# Quick installation (testing/development)
.\ovpn-mgmt.ps1 install --quickstart
```

### Configure Server

```powershell
# Interactive configuration
.\ovpn-mgmt.ps1 server config

# Or specify all parameters
.\ovpn-mgmt.ps1 server config --port 1194 --protocol udp --subnet 10.8.0.0 --dns 1.1.1.1,1.0.0.1
```

### Start Server

```powershell
.\ovpn-mgmt.ps1 server start
.\ovpn-mgmt.ps1 server status
```

### Create Client

```powershell
# Create client certificate
.\ovpn-mgmt.ps1 client create john-laptop

# Export profile for distribution
.\ovpn-mgmt.ps1 client export john-laptop

# The .ovpn file will be in: C:\Users\YourUser\Downloads\john-laptop.ovpn
```

### Manage Clients

```powershell
# List all active clients
.\ovpn-mgmt.ps1 client list

# List including revoked clients
.\ovpn-mgmt.ps1 client list --all

# Show detailed client information
.\ovpn-mgmt.ps1 client show john-laptop

# Revoke a client certificate
.\ovpn-mgmt.ps1 client revoke john-laptop
```

### Backup & Maintenance

```powershell
# Create backup
.\ovpn-mgmt.ps1 backup create

# List backups
.\ovpn-mgmt.ps1 backup list

# View system status
.\ovpn-mgmt.ps1 status

# View server logs
.\ovpn-mgmt.ps1 server logs --lines 100
```

## Command Reference

### Installation Commands

| Command | Description |
|---------|-------------|
| `install` | Install and initialize OpenVPN server |
| `install --quickstart` | Quick install with minimal prompts |
| `install --force` | Force reinstall OpenVPN |
| `uninstall` | Uninstall OpenVPN (interactive) |
| `uninstall -KeepData` | Uninstall but preserve PKI/config |
| `uninstall -Force` | Complete uninstall without prompts |

### Server Commands

| Command | Description |
|---------|-------------|
| `server config` | Configure server (interactive) |
| `server config --show` | Display current configuration |
| `server config [OPTIONS]` | Configure with specific options |
| `server start` | Start OpenVPN service |
| `server stop` | Stop OpenVPN service |
| `server restart` | Restart OpenVPN service |
| `server status` | Show service and connection status |
| `server logs [--lines N]` | Display recent log entries |

### Client Commands

| Command | Description |
|---------|-------------|
| `client create <name>` | Create new client certificate |
| `client create <name> --quickstart` | Create with auto-generated password |
| `client revoke <name>` | Revoke client certificate |
| `client list` | List active clients |
| `client list --all` | List all clients including revoked |
| `client export <name>` | Export .ovpn profile to Downloads |
| `client show <name>` | Show detailed client information |

### Security Commands

| Command | Description |
|---------|-------------|
| `security renew-ca` | Renew CA certificate (WARNING: invalidates all clients) |
| `security update-crl` | Manually update Certificate Revocation List |
| `security audit` | View audit log |

### Backup Commands

| Command | Description |
|---------|-------------|
| `backup create` | Create full system backup |
| `backup list` | List available backups |
| `backup restore <name>` | Restore from backup |

### Utility Commands

| Command | Description |
|---------|-------------|
| `status` | Show complete system status |
| `help [topic]` | Display help information |

## Configuration Options

### Server Configuration Parameters

```powershell
--port <number>           # Server port (default: 1194)
--protocol <udp|tcp>      # Protocol (default: udp)
--subnet <ip>             # VPN subnet (default: 10.8.0.0)
--netmask <mask>          # Subnet mask (default: 255.255.255.0)
--dns <ip1,ip2>           # DNS servers (default: 1.1.1.1,1.0.0.1)
--push-route <network>    # Additional routes to push to clients
--log-level <0-11>        # OpenVPN log verbosity (default: 3)
--max-clients <number>    # Maximum concurrent clients (default: 100)
```

### Security Configuration

#### Default Mode (Production)
- **CA Key Lifetime:** 10 years (3650 days)
- **Server Certificate:** 2.25 years (825 days)
- **Client Certificates:** 1 year (365 days)
- **Key Encryption:** Password-protected (interactive prompts)
- **Minimum Password Length:** 8 characters

#### Quickstart Mode (Testing)
- **CA Key Lifetime:** 10 years (3650 days)
- **Server Certificate:** 10 years (3650 days)
- **Client Certificates:** 10 years (3650 days)
- **Key Encryption:** Auto-generated 32-character passwords (saved to files)
- **No Interactive Prompts:** Fully automated

#### Cryptographic Standards
- **RSA Key Size:** 4096 bits
- **CA Key Encryption:** AES-256
- **Client Key Encryption:** AES-256
- **VPN Cipher:** AES-256-GCM
- **HMAC Authentication:** SHA256
- **TLS Version:** 1.2 minimum
- **DH Parameters:** 2048 bits
- **TLS-Auth:** Enabled (additional HMAC signature)

## Directory Structure

```
C:\ProgramData\OpenVPN-MGMT\
├── pki\                              # Public Key Infrastructure
│   ├── ca\                          # Certificate Authority
│   │   ├── ca.key                   # CA private key (encrypted)
│   │   ├── ca.crt                   # CA certificate
│   │   ├── ca.pass                  # CA passphrase (quickstart mode)
│   │   ├── openssl.cnf              # OpenSSL configuration
│   │   ├── serial                   # Certificate serial number tracker
│   │   └── index.txt                # CA database
│   ├── server\                      # Server certificates
│   │   ├── server.key               # Server private key
│   │   ├── server.crt               # Server certificate
│   │   ├── dh2048.pem              # Diffie-Hellman parameters
│   │   └── ta.key                   # TLS-Auth key
│   ├── clients\                     # Client certificates
│   │   ├── client-name\
│   │   │   ├── client-name.key      # Client private key (encrypted)
│   │   │   ├── client-name.crt      # Client certificate
│   │   │   ├── client-name.csr      # Certificate signing request
│   │   │   ├── client-name.ovpn     # OpenVPN profile
│   │   │   └── password.txt         # Password file (quickstart mode)
│   └── crl\                         # Certificate Revocation
│       └── crl.pem                  # Certificate Revocation List
├── database\
│   └── clients.db                   # SQLite database
├── logs\
│   └── ovpn-mgmt-YYYYMMDD.log      # Daily log files
└── backups\
    └── backup-YYYYMMDD-HHMMSS.zip  # System backups

C:\ProgramData\OpenVPN\config\
└── server.ovpn                      # OpenVPN server configuration
```

## Architecture

### Module Overview

```
openvpn-mgmt-windows-suite/
│
├── ovpn-mgmt.ps1                    # Main entry point and command router
│
├── modules/
│   ├── Installer/                   # Installation and prerequisites
│   │   └── Installer.psm1
│   │
│   ├── ServerConfig/                # Server configuration management
│   │   └── ServerConfig.psm1
│   │
│   ├── ClientManagement/            # Client certificate lifecycle
│   │   └── ClientManagement.psm1
│   │
│   ├── Security/                    # CA, CRL, and cryptographic operations
│   │   ├── CA.psm1
│   │   └── CRL.psm1
│   │
│   ├── Database/                    # SQLite operations
│   │   └── Database.psm1
│   │
│   └── Utils/                       # Utilities
│       ├── Logging.psm1            # Logging with rotation
│       ├── Validation.psm1         # Input validation
│       ├── Network.psm1            # Network utilities
│       └── Backup.psm1             # Backup operations
```

## Database Schema

### Tables

**clients** - Client certificate tracking
```sql
CREATE TABLE clients (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    client_name TEXT UNIQUE NOT NULL,
    common_name TEXT UNIQUE NOT NULL,
    serial_number TEXT UNIQUE NOT NULL,
    status TEXT NOT NULL DEFAULT 'active',
    created_date TEXT NOT NULL,
    expiry_date TEXT NOT NULL,
    revoked_date TEXT,
    key_lifetime INTEGER NOT NULL,
    notes TEXT
);
```

**server_config** - Server configuration
```sql
CREATE TABLE server_config (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    hostname TEXT NOT NULL,
    port INTEGER NOT NULL,
    protocol TEXT NOT NULL,
    subnet TEXT NOT NULL,
    netmask TEXT NOT NULL,
    dns_servers TEXT NOT NULL,
    max_clients INTEGER NOT NULL,
    log_level INTEGER NOT NULL,
    push_routes TEXT,
    updated_date TEXT NOT NULL
);
```

**audit_log** - Audit trail
```sql
CREATE TABLE audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp TEXT NOT NULL,
    action TEXT NOT NULL,
    entity_type TEXT NOT NULL,
    entity_name TEXT NOT NULL,
    details TEXT,
    user TEXT NOT NULL
);
```

## Client Profile (.ovpn) Template

```conf
##############################################
# OpenVPN Client Configuration
# Client: {CLIENT_NAME}
# Generated: {TIMESTAMP}
##############################################

client
dev tun
proto {PROTOCOL}
remote {SERVER_HOST} {SERVER_PORT}
resolv-retry infinite
nobind
persist-key
persist-tun

# Security
cipher AES-256-GCM
auth SHA256
key-direction 1
remote-cert-tls server

# Compression
compress lz4-v2
push "compress lz4-v2"

# Logging
verb 3
mute 20

# Windows-specific
windows-driver wintun

<ca>
{CA_CERTIFICATE}
</ca>

<cert>
{CLIENT_CERTIFICATE}
</cert>

<key>
{CLIENT_PRIVATE_KEY}
</key>

<tls-auth>
{TLS_AUTH_KEY}
</tls-auth>
```

## Server Configuration Template

```conf
##############################################
# OpenVPN Server Configuration
# Server: {HOSTNAME}
# Generated: {TIMESTAMP}
##############################################

# Network Settings
port {PORT}
proto {PROTOCOL}
dev tun
topology subnet

# IP Pool
server {SUBNET} {NETMASK}
ifconfig-pool-persist ipp.txt

# DNS
push "dhcp-option DNS {DNS1}"
push "dhcp-option DNS {DNS2}"

# Client Settings
client-to-client
keepalive 10 120
max-clients {MAX_CLIENTS}

# Certificates and Keys
ca "C:\ProgramData\OpenVPN-MGMT\pki\ca\ca.crt"
cert "C:\ProgramData\OpenVPN-MGMT\pki\server\server.crt"
key "C:\ProgramData\OpenVPN-MGMT\pki\server\server.key"
dh "C:\ProgramData\OpenVPN-MGMT\pki\server\dh2048.pem"

# TLS Security
tls-auth "C:\ProgramData\OpenVPN-MGMT\pki\server\ta.key" 0
tls-version-min 1.2

# Cipher and Authentication
cipher AES-256-GCM
auth SHA256
tls-cipher TLS-ECDHE-RSA-WITH-AES-256-GCM-SHA384

# Certificate Revocation
crl-verify "C:\ProgramData\OpenVPN-MGMT\pki\crl\crl.pem"

# Compression
compress lz4-v2
push "compress lz4-v2"

# Privileges
user "NT AUTHORITY\NETWORK SERVICE"

# Logging
verb {LOG_LEVEL}
status openvpn-status.log
log-append openvpn.log
mute 20

# Performance
sndbuf 393216
rcvbuf 393216
push "sndbuf 393216"
push "rcvbuf 393216"
fast-io

# Prevent DNS leaks on client
push "block-outside-dns"
push "register-dns"

# Scripting
script-security 2

# Windows-specific
windows-driver wintun
```

## Usage Examples

### Example 1: Basic Setup

```powershell
# Install with defaults
.\ovpn-mgmt.ps1 install

# Configure server
.\ovpn-mgmt.ps1 server config --port 1194 --protocol udp

# Start server
.\ovpn-mgmt.ps1 server start

# Create clients
.\ovpn-mgmt.ps1 client create alice-laptop
.\ovpn-mgmt.ps1 client create bob-desktop
.\ovpn-mgmt.ps1 client create charlie-phone

# List clients
.\ovpn-mgmt.ps1 client list
```

### Example 2: Custom Configuration

```powershell
# Install
.\ovpn-mgmt.ps1 install

# Configure with custom settings
.\ovpn-mgmt.ps1 server config `
    --port 443 `
    --protocol tcp `
    --subnet 10.9.0.0 `
    --netmask 255.255.255.0 `
    --dns 8.8.8.8,8.8.4.4 `
    --max-clients 50 `
    --log-level 4

# Start server
.\ovpn-mgmt.ps1 server start
```

### Example 3: Client Management Workflow

```powershell
# Create client
.\ovpn-mgmt.ps1 client create employee-laptop

# Export profile
.\ovpn-mgmt.ps1 client export employee-laptop
# Profile saved to: C:\Users\Admin\Downloads\employee-laptop.ovpn

# Later, if device is compromised
.\ovpn-mgmt.ps1 client revoke employee-laptop

# Verify revocation
.\ovpn-mgmt.ps1 client list --all

# Create replacement
.\ovpn-mgmt.ps1 client create employee-laptop-new
```

### Example 4: Maintenance Operations

```powershell
# Create scheduled backup
.\ovpn-mgmt.ps1 backup create

# Check system status
.\ovpn-mgmt.ps1 status

# View recent activity
.\ovpn-mgmt.ps1 server logs --lines 50

# Update CRL after revocations
.\ovpn-mgmt.ps1 security update-crl

# Restart server to apply changes
.\ovpn-mgmt.ps1 server restart
```

### Example 5: Quickstart Mode (Testing)

```powershell
# Rapid setup for testing
.\ovpn-mgmt.ps1 install --quickstart

# Auto-configure
.\ovpn-mgmt.ps1 server config

# Start
.\ovpn-mgmt.ps1 server start

# Create test clients (auto-generated passwords)
.\ovpn-mgmt.ps1 client create test-client1 --quickstart
.\ovpn-mgmt.ps1 client create test-client2 --quickstart

# Passwords saved in: C:\ProgramData\OpenVPN-MGMT\pki\clients\*/password.txt
```

## Troubleshooting

### Common Issues

#### Issue: OpenVPN service won't start
```powershell
# Check configuration syntax
.\ovpn-mgmt.ps1 server config --show

# View detailed logs
.\ovpn-mgmt.ps1 server logs --lines 100

# Verify certificates
Get-ChildItem C:\ProgramData\OpenVPN-MGMT\pki\server\
```

#### Issue: Client cannot connect
```powershell
# Check if client is revoked
.\ovpn-mgmt.ps1 client show client-name

# Verify firewall rules
Get-NetFirewallRule -DisplayName "OpenVPN*"

# Check server status
.\ovpn-mgmt.ps1 server status

# Review connection logs
.\ovpn-mgmt.ps1 server logs
```

#### Issue: Certificate expiration
```powershell
# Check certificate expiry
.\ovpn-mgmt.ps1 status

# Renew server certificate (requires CA password)
.\ovpn-mgmt.ps1 security renew-ca

# Recreate all client certificates
# Note: This invalidates existing certificates
```

#### Issue: Lost CA password
```powershell
# If quickstart mode was used, password is in:
Get-Content C:\ProgramData\OpenVPN-MGMT\pki\ca\ca.pass

# Otherwise, CA must be regenerated (destroys all certificates)
.\ovpn-mgmt.ps1 security renew-ca
```

### Debug Mode

Enable verbose logging:
```powershell
# Set debug level
$VerbosePreference = "Continue"
$DebugPreference = "Continue"

# Run command
.\ovpn-mgmt.ps1 client create test-client
```

### Log Locations

- **Management Suite Logs:** `C:\ProgramData\OpenVPN-MGMT\logs\`
- **OpenVPN Server Logs:** `C:\ProgramData\OpenVPN\config\openvpn.log`
- **Windows Event Log:** Application log, source "OpenVPN"

## Security Best Practices

### Production Deployment

1. **Use Default Mode** (not quickstart) for production
2. **Strong Passphrases** - Use 16+ character passwords
3. **Regular Certificate Rotation** - Renew client certs annually
4. **Enable CRL Checking** - Always enabled by default
5. **Firewall Configuration** - Limit OpenVPN port access to known IPs
6. **Regular Backups** - Schedule weekly backups
7. **Audit Log Review** - Regularly review `security audit` output
8. **Key Storage** - Secure CA passphrase in enterprise password vault
9. **Certificate Monitoring** - Monitor expiry dates via `status` command
10. **Revocation Process** - Immediately revoke compromised certificates

### Network Security

```powershell
# Restrict OpenVPN access to specific IPs
New-NetFirewallRule -DisplayName "OpenVPN - Restricted" `
    -Direction Inbound `
    -Protocol UDP `
    -LocalPort 1194 `
    -RemoteAddress 203.0.113.0/24 `
    -Action Allow

# Block all other access
New-NetFirewallRule -DisplayName "OpenVPN - Block Others" `
    -Direction Inbound `
    -Protocol UDP `
    -LocalPort 1194 `
    -Action Block
```

### Automated Backup Schedule

```powershell
# Create scheduled task for daily backups
$action = New-ScheduledTaskAction `
    -Execute 'pwsh.exe' `
    -Argument '-File "C:\path\to\ovpn-mgmt.ps1" backup create'

$trigger = New-ScheduledTaskTrigger -Daily -At 2am

Register-ScheduledTask `
    -TaskName "OpenVPN-Daily-Backup" `
    -Action $action `
    -Trigger $trigger `
    -User "SYSTEM" `
    -RunLevel Highest
```

## Performance Tuning

### Recommended Settings for Different Scales

#### Small Deployment (1-10 clients)
```powershell
--max-clients 20
--log-level 3
# Default buffer sizes are sufficient
```

#### Medium Deployment (10-50 clients)
```powershell
--max-clients 75
--log-level 2
# Increase server resources (CPU/RAM)
```

#### Large Deployment (50-100 clients)
```powershell
--max-clients 150
--log-level 1
# Consider clustering or load balancing
# Monitor server performance
```

## Testing

### Run Unit Tests
```powershell
# Install Pester if not already installed
Install-Module -Name Pester -Force -Scope CurrentUser

# Run all tests
Invoke-Pester -Path .\tests\ -Output Detailed

# Run specific module tests
Invoke-Pester -Path .\modules\ClientManagement\ClientManagement.Tests.ps1
```

### Integration Testing
```powershell
# Run full integration test suite
Invoke-Pester -Path .\tests\Integration.Tests.ps1 -Output Detailed
```

## Contributing

Contributions are welcome! Please follow these guidelines:

1. Fork the repository
2. Create a feature branch
3. Write tests for new functionality
4. Ensure all tests pass
5. Submit a pull request

## License

MIT License - See LICENSE file for details

## Support

- **Documentation:** `.\ovpn-mgmt.ps1 help`
- **Issues:** GitHub Issues
- **Security Issues:** Report privately to security@example.com

## Changelog

### Version 1.0.0 (2025-01-09)
- Initial release
- Complete installation automation
- Integrated Certificate Authority
- Client certificate management
- Windows Service integration
- Backup and restore functionality
- SQLite database backend
- Comprehensive audit logging

## Acknowledgments

- OpenVPN Community Edition
- PowerShell Team
- PSSQLite Module Contributors

---

**Made with ❤️ for Windows Server administrators**