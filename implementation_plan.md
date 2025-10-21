# OpenVPN Management Suite - Implementation Plan

## Project Overview
Complete CLI-based solution for OpenVPN Server management on Windows Server 2025 with integrated CA and client certificate management.

---

## Phase 1: Core Installation (Priority: Critical)

### 1.1 Installation Command
**Command:** `ovpn-mgmt.ps1 install [--quickstart] [--force]`

**Actions:**
1. Verify Windows Server 2025 (build 26100+)
2. Check PowerShell version (7.4+)
3. Install required PowerShell modules (PSSQLite, Pester)
4. Enable Windows features (.NET Framework)
5. Download latest OpenVPN Server MSI
6. Silent install OpenVPN with logging
7. Create directory structure with secure ACLs
8. Initialize SQLite database with schema
9. Initialize Certificate Authority (CA)
10. Generate server certificates and keys
11. Generate DH parameters (2048-bit)
12. Generate TLS-Auth key
13. Initialize Certificate Revocation List (CRL)
14. Create default server configuration
15. Configure Windows Firewall rules

**Parameters:**
- `--quickstart`: Skip prompts, use 10-year key lifetimes, auto-generate passwords
- `--force`: Overwrite existing OpenVPN installation

**Success Criteria:**
- OpenVPN installed and verified
- CA created with 4096-bit key
- Server certificates generated
- Database initialized
- Default configuration created

---

## Phase 2: Server Configuration (Priority: High)

### 2.1 Configure Server
**Command:** `ovpn-mgmt.ps1 server config [OPTIONS]`

**Options:**
- `--port <number>`: UDP/TCP port (default: 1194)
- `--protocol <udp|tcp>`: Protocol (default: udp)
- `--subnet <ip>`: VPN subnet (default: 10.8.0.0)
- `--netmask <mask>`: Subnet mask (default: 255.255.255.0)
- `--dns <ip1,ip2>`: DNS servers (default: 1.1.1.1,1.0.0.1)
- `--push-route <network>`: Additional routes to push
- `--log-level <0-11>`: Verbosity (default: 3)
- `--max-clients <number>`: Max concurrent clients (default: 100)
- `--show`: Display current configuration

**Actions:**
1. Validate all input parameters
2. Generate server.ovpn configuration file
3. Apply secure defaults (AES-256-GCM, SHA256, TLS 1.2+)
4. Configure Windows Firewall for selected port/protocol
5. Save configuration to database
6. Create/update Windows Service registration

**Configuration Security Defaults:**
- Cipher: AES-256-GCM
- Auth: SHA256
- TLS minimum version: 1.2
- TLS-Auth enabled (key direction 0)
- CRL verification enabled
- Compression: lz4-v2 (negotiated)
- DNS leak protection enabled

### 2.2 Server Control
**Commands:**
- `ovpn-mgmt.ps1 server start`: Start OpenVPN service
- `ovpn-mgmt.ps1 server stop`: Stop OpenVPN service
- `ovpn-mgmt.ps1 server restart`: Restart OpenVPN service
- `ovpn-mgmt.ps1 server status`: Show service and connection status
- `ovpn-mgmt.ps1 server logs [--lines N]`: Display recent logs

**Actions:**
1. Interact with Windows Service Manager
2. Parse openvpn-status.log for connection info
3. Display formatted logs with color coding
4. Show connected clients count

---

## Phase 3: Client Management (Priority: Critical)

### 3.1 Create Client Certificate
**Command:** `ovpn-mgmt.ps1 client create <client-name> [--quickstart]`

**Actions:**
1. Validate client name (alphanumeric, hyphens, underscores, max 63 chars)
2. Check for existing client with same name
3. Generate 4096-bit RSA private key
4. Create Certificate Signing Request (CSR) with unique CN
5. Sign certificate with CA
6. Encrypt private key with password (interactive or auto-generated)
7. Get certificate serial number
8. Register client in database
9. Generate .ovpn profile with embedded certificates
10. Log audit trail

**Client Naming Convention:**
- Format: `[a-zA-Z0-9][a-zA-Z0-9\-_]{0,62}`
- Examples: `john-laptop`, `office-desktop`, `mobile01`

**Certificate Common Name:**
- Format: `<client-name>-<timestamp>`
- Example: `john-laptop-20250109123456`
- Ensures uniqueness across regenerations

**Key Lifetimes:**
- Standard mode: 365 days (1 year)
- Quickstart mode: 3650 days (10 years)

### 3.2 Revoke Client Certificate
**Command:** `ovpn-mgmt.ps1 client revoke <client-name>`

**Actions:**
1. Verify client exists in database
2. Check if already revoked
3. Revoke certificate via OpenSSL CA
4. Update Certificate Revocation List (CRL)
5. Copy updated CRL to server config directory
6. Mark client as revoked in database
7. Log revocation with timestamp
8. Add audit trail entry

**Important:** Server must be restarted or will reload CRL on next client connection attempt.

### 3.3 List Clients
**Command:** `ovpn-mgmt.ps1 client list [--all]`

**Actions:**
1. Query database for clients
2. Filter by status (default: active only)
3. Display formatted table with:
   - Client name
   - Common name
   - Status (ACTIVE/REVOKED)
   - Created date
   - Expiry date
4. Show total count

**Output Format:**
```
================================================================================
CLIENT CERTIFICATES
================================================================================

Client Name          Common Name                    Status    Created              Expires
john-laptop          john-laptop-20250109123456    ACTIVE    2025-01-09 12:34:56  2026-01-09 12:34:56
office-desktop       office-desktop-20250109130000 ACTIVE    2025-01-09 13:00:00  2026-01-09 13:00:00
mobile01             mobile01-20250108090000       REVOKED   2025-01-08 09:00:00  2026-01-08 09:00:00

Total: 3 client(s)
================================================================================
```

### 3.4 Export Client Profile
**Command:** `ovpn-mgmt.ps1 client export <client-name>`

**Actions:**
1. Verify client exists and is not revoked
2. Locate .ovpn profile file
3. Copy to user's Downloads folder
4. Display export path

### 3.5 Show Client Details
**Command:** `ovpn-mgmt.ps1 client show <client-name>`

**Actions:**
1. Query database for client record
2. Read certificate information
3. Display formatted details:
   - Common name
   - Status
   - Serial number
   - Created date
   - Expiry date
   - Certificate validity

---

## Phase 4: Security & Maintenance (Priority: High)

### 4.1 Security Commands
**Command:** `ovpn-mgmt.ps1 security <subcommand>`

**Subcommands:**

#### 4.1.1 Renew CA Certificate
**Command:** `ovpn-mgmt.ps1 security renew-ca`

**Actions:**
1. Backup existing CA
2. Prompt for confirmation (critical operation)
3. Generate new CA key and certificate
4. Re-sign all active server certificates
5. Update database
6. Log operation

**Warning:** This invalidates all existing client certificates.

#### 4.1.2 Update CRL
**Command:** `ovpn-mgmt.ps1 security update-crl`

**Actions:**
1. Regenerate CRL from CA database
2. Copy to server config directory
3. Log update timestamp

#### 4.1.3 Audit Log
**Command:** `ovpn-mgmt.ps1 security audit [--limit N] [--entity <name>]`

**Actions:**
1. Query audit_log table
2. Filter by entity if specified
3. Display chronological audit trail

### 4.2 Backup & Restore
**Command:** `ovpn-mgmt.ps1 backup <subcommand>`

**Subcommands:**

#### 4.2.1 Create Backup
**Command:** `ovpn-mgmt.ps1 backup create`

**Actions:**
1. Create timestamped backup directory
2. Backup entire PKI directory tree
3. Backup SQLite database
4. Backup server configuration
5. Create manifest file
6. Compress to ZIP archive
7. Delete temporary directory
8. Log backup creation

**Backup Contents:**
- `pki/` - All certificates, keys, CA files
- `database/` - SQLite database
- `config/` - Server configuration
- `manifest.json` - Backup metadata

#### 4.2.2 List Backups
**Command:** `ovpn-mgmt.ps1 backup list`

**Actions:**
1. Scan backup directory
2. Display all backup archives with size and date

#### 4.2.3 Restore Backup
**Command:** `ovpn-mgmt.ps1 backup restore <backup-name>`

**Actions:**
1. Stop OpenVPN service
2. Extract backup archive
3. Verify manifest
4. Restore PKI files
5. Restore database
6. Restore configuration
7. Restart OpenVPN service
8. Log restoration

---

## Phase 5: Status & Monitoring (Priority: Medium)

### 5.1 System Status
**Command:** `ovpn-mgmt.ps1 status`

**Actions:**
1. Display OpenVPN service status
2. Show server configuration summary
3. Count active/revoked clients
4. Check certificate expiry dates
5. Display connected clients count
6. Show disk space usage
7. Verify CRL age

**Sample Output:**
```
================================================================================
OPENVPN MANAGEMENT SUITE - SYSTEM STATUS
================================================================================
Version              : 1.0.0
Hostname             : vpn.example.com
Server Status        : RUNNING
Uptime               : 3 days, 14 hours
Configuration        : Port 1194/UDP, Subnet 10.8.0.0/24

Certificate Authority
  Status             : Valid
  Expires            : 2035-01-09 12:00:00
  
Server Certificate
  Status             : Valid
  Expires            : 2027-01-09 12:00:00

Clients
  Total              : 15
  Active             : 12
  Revoked            : 3
  Currently Connected: 7

CRL Last Updated     : 2025-01-09 15:30:00
Disk Usage           : 245 MB / 100 GB available

================================================================================
```

---

## Phase 6: Testing (Priority: High)

### 6.1 Unit Tests (Pester Framework)
**Test Files:**
- `modules/Installer/Installer.Tests.ps1`
- `modules/ServerConfig/ServerConfig.Tests.ps1`
- `modules/ClientManagement/ClientManagement.Tests.ps1`
- `modules/Security/Security.Tests.ps1`
- `modules/Database/Database.Tests.ps1`
- `modules/Utils/Utils.Tests.ps1`

**Test Coverage:**
- Input validation
- Certificate generation
- Database operations
- Configuration parsing
- Error handling
- Idempotency checks

### 6.2 Integration Tests
**Test File:** `tests/Integration.Tests.ps1`

**Test Scenarios:**
1. Full installation workflow
2. Create multiple clients
3. Revoke and recreate client
4. Server start/stop/restart
5. Backup and restore
6. Configuration changes
7. CRL updates

**Test Command:** `Invoke-Pester -Path tests/ -Output Detailed`

---

## Phase 7: Documentation (Priority: Medium)

### 7.1 Documentation Files
- `README.md` - Project overview, quick start
- `docs/INSTALLATION.md` - Detailed installation guide
- `docs/USAGE.md` - Command reference with examples
- `docs/SECURITY.md` - Security best practices
- `docs/API.md` - Module API documentation
- `docs/TROUBLESHOOTING.md` - Common issues and solutions

### 7.2 Help System
**Command:** `ovpn-mgmt.ps1 help [topic]`

**Topics:**
- `install` - Installation instructions
- `server` - Server management
- `client` - Client management
- `security` - Security operations
- `backup` - Backup and restore

---

## Phase 8: Uninstallation (Priority: Medium)

### 8.1 Uninstall Command
**Command:** `ovpn-mgmt.ps1 uninstall [-KeepData] [-Force]`

**Actions:**
1. Prompt for confirmation (unless -Force)
2. Stop OpenVPN service
3. Remove Windows Firewall rules
4. Uninstall OpenVPN software via MSI
5. Optionally remove PKI and configuration data
6. Clean up system registry entries
7. Display summary of removed components
8. Log uninstallation to audit trail

**Parameters:**
- `-KeepData`: Preserve PKI, database, and configuration files
- `-Force`: Skip confirmation prompts

**What Gets Removed:**

Always Removed:
- OpenVPN service (stopped and unregistered)
- Windows Firewall rules
- OpenVPN application files
- System registry entries

Optionally Removed (without -KeepData):
- Certificate Authority files
- Server certificates and keys
- All client certificates and keys
- SQLite database
- Server configuration
- Client profiles
- Audit logs
- Backups (optional)

**Success Criteria:**
- OpenVPN service stopped
- Software uninstalled
- Firewall rules removed
- Data removed or preserved based on flags
- User notified of uninstall status

**Uninstall Modes:**

#### Interactive Mode (Default)
```powershell
.\ovpn-mgmt.ps1 uninstall
```
Prompts user for:
- Confirmation to proceed
- Whether to keep or remove data
- Summary before execution

#### Keep Data Mode (Recommended for Temporary Removal)
```powershell
.\ovpn-mgmt.ps1 uninstall -KeepData
```
- Uninstalls software
- Preserves all PKI and configuration
- Allows easy reinstallation without recreating certificates

#### Complete Removal Mode
```powershell
.\ovpn-mgmt.ps1 uninstall -Force
```
- No prompts
- Removes everything
- Cannot be undone

**Best Practices:**
1. Always create a backup before uninstalling
2. Use `-KeepData` if you plan to reinstall
3. Export important client profiles before complete removal
4. Document which clients were active for later recreation

---

## File Structure Summary

```
openvpn-mgmt-windows-suite/
├── ovpn-mgmt.ps1                    # Main entry point
├── modules/                          # PowerShell modules
│   ├── Installer/
│   │   ├── Installer.psm1
│   │   └── Installer.Tests.ps1
│   ├── ServerConfig/
│   │   ├── ServerConfig.psm1
│   │   └── ServerConfig.Tests.ps1
│   ├── ClientManagement/
│   │   ├── ClientManagement.psm1
│   │   └── ClientManagement.Tests.ps1
│   ├── Security/
│   │   ├── CA.psm1
│   │   ├── CRL.psm1
│   │   └── Security.Tests.ps1
│   ├── Database/
│   │   ├── Database.psm1
│   │   └── Database.Tests.ps1
│   └── Utils/
│       ├── Logging.psm1
│       ├── Validation.psm1
│       ├── Network.psm1
│       └── Utils.Tests.ps1
├── templates/
│   ├── server.conf.template
│   └── client.ovpn.template
├── tests/
│   └── Integration.Tests.ps1
└── docs/
    ├── INSTALLATION.md
    ├── USAGE.md
    ├── SECURITY.md
    └── API.md
```

---

## Deployment Steps

### Step 1: Initial Setup
```powershell
# Clone or extract project
cd openvpn-mgmt-windows-suite

# Run installation
.\ovpn-mgmt.ps1 install --quickstart
```

### Step 2: Configure Server
```powershell
# Configure with defaults
.\ovpn-mgmt.ps1 server config

# Or specify custom settings
.\ovpn-mgmt.ps1 server config --port 443 --protocol tcp --dns 8.8.8.8,8.8.4.4
```

### Step 3: Start Server
```powershell
# Start the service
.\ovpn-mgmt.ps1 server start

# Check status
.\ovpn-mgmt.ps1 server status
```

### Step 4: Create Clients
```powershell
# Create first client
.\ovpn-mgmt.ps1 client create john-laptop

# Export profile
.\ovpn-mgmt.ps1 client export john-laptop

# Distribute the .ovpn file to the user
```

### Step 5: Ongoing Maintenance
```powershell
# View connected clients
.\ovpn-mgmt.ps1 server status

# Check logs
.\ovpn-mgmt.ps1 server logs

# Create backup
.\ovpn-mgmt.ps1 backup create

# Revoke compromised client
.\ovpn-mgmt.ps1 client revoke old-laptop
```

---

## Security Considerations

### Default Mode (Production)
- CA key lifetime: 10 years
- Server cert lifetime: 2.25 years (825 days)
- Client cert lifetime: 1 year (365 days)
- Interactive password prompts
- Strong passphrases required (min 8 chars)
- Regular CRL updates recommended

### Quickstart Mode (Testing/Development)
- CA key lifetime: 10 years
- Server cert lifetime: 10 years
- Client cert lifetime: 10 years
- Auto-generated passwords (saved to files)
- Minimal prompts for rapid setup
- **WARNING:** Use only for testing environments

### Encryption Standards
- RSA key size: 4096 bits
- CA key encryption: AES-256
- Client key encryption: AES-256
- VPN cipher: AES-256-GCM
- HMAC: SHA256
- TLS version: 1.2 minimum
- DH parameters: 2048 bits

---

## Complete Command Reference

| Category | Command | Description |
|----------|---------|-------------|
| **Installation** | `install [--quickstart] [--force]` | Install and initialize |
| **Server** | `server config [OPTIONS]` | Configure server |
| | `server start` | Start OpenVPN service |
| | `server stop` | Stop OpenVPN service |
| | `server restart` | Restart OpenVPN service |
| | `server status` | Show service status |
| | `server logs [--lines N]` | Display logs |
| **Client** | `client create <name> [--quickstart]` | Create client certificate |
| | `client revoke <name>` | Revoke certificate |
| | `client list [--all]` | List clients |
| | `client export <name>` | Export .ovpn profile |
| | `client show <name>` | Show client details |
| **Security** | `security renew-ca` | Renew CA certificate |
| | `security update-crl` | Update CRL |
| | `security audit [OPTIONS]` | View audit log |
| **Backup** | `backup create` | Create system backup |
| | `backup restore <name>` | Restore from backup |
| | `backup list` | List backups |
| **Status** | `status` | Show system status |
| **Help** | `help [topic]` | Display help |

---

## Next Steps

1. **Complete module implementation** - Finish all function bodies
2. **Create unit tests** - Implement Pester tests for all modules
3. **Write integration tests** - End-to-end workflow testing
4. **Generate documentation** - Complete all docs/ files
5. **Security audit** - Review cryptographic implementations
6. **Performance testing** - Test with 100+ concurrent clients
7. **Create installer package** - Bundle as MSI or ZIP
8. **CI/CD pipeline** - Automated testing and releases