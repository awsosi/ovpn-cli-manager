################################################################################
# modules/Database/Database.psm1
# SQLite Database Management Module
################################################################################

function Initialize-Database {
    [CmdletBinding()]
    param()

    $dbPath = $Global:OVPN_CONFIG.DatabasePath
    $dbDir = Split-Path $dbPath -Parent

    # Create directory if it doesn't exist
    if (-not (Test-Path $dbDir)) {
        New-Item -Path $dbDir -ItemType Directory -Force | Out-Null
    }

    # Check if database already exists
    if (Test-Path $dbPath) {
        Write-Host "  ✓ Database already exists" -ForegroundColor Green
        return
    }

    try {
        # Create database schema
        $schema = @"
-- Clients table
CREATE TABLE IF NOT EXISTS clients (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    client_name TEXT UNIQUE NOT NULL,
    common_name TEXT UNIQUE NOT NULL,
    serial_number TEXT UNIQUE,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    expires_at DATETIME,
    revoked_at DATETIME,
    is_revoked INTEGER DEFAULT 0,
    cert_path TEXT,
    key_path TEXT,
    profile_path TEXT
);

-- Server configuration table
CREATE TABLE IF NOT EXISTS server_config (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    config_key TEXT UNIQUE NOT NULL,
    config_value TEXT,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- Audit log table
CREATE TABLE IF NOT EXISTS audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
    action TEXT NOT NULL,
    entity_type TEXT,
    entity_name TEXT,
    details TEXT,
    user TEXT
);

-- Create indexes
CREATE INDEX IF NOT EXISTS idx_clients_name ON clients(client_name);
CREATE INDEX IF NOT EXISTS idx_clients_revoked ON clients(is_revoked);
CREATE INDEX IF NOT EXISTS idx_audit_timestamp ON audit_log(timestamp);
CREATE INDEX IF NOT EXISTS idx_audit_entity ON audit_log(entity_type, entity_name);
"@

        # Check if PSSQLite module is available
        if (-not (Get-Module -Name PSSQLite -ListAvailable)) {
            Write-Warning "PSSQLite module not found. Installing..."
            Install-Module -Name PSSQLite -Force -Scope CurrentUser -ErrorAction Stop
        }

        Import-Module PSSQLite -ErrorAction Stop

        # Create database and execute schema
        Invoke-SqliteQuery -DataSource $dbPath -Query $schema

        Write-Host "  ✓ Database initialized successfully" -ForegroundColor Green
        
        # Log database creation
        Add-AuditLog -Action "DATABASE_CREATED" -EntityType "system" -EntityName "clients.db"
    }
    catch {
        throw "Failed to initialize database: $_"
    }
}

function Add-ClientToDatabase {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName,
        
        [Parameter(Mandatory = $true)]
        [string]$CommonName,
        
        [string]$SerialNumber,
        [datetime]$ExpiresAt,
        [string]$CertPath,
        [string]$KeyPath,
        [string]$ProfilePath
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = @"
INSERT INTO clients (client_name, common_name, serial_number, expires_at, cert_path, key_path, profile_path)
VALUES (@ClientName, @CommonName, @SerialNumber, @ExpiresAt, @CertPath, @KeyPath, @ProfilePath)
"@

        $params = @{
            ClientName = $ClientName
            CommonName = $CommonName
            SerialNumber = $SerialNumber
            ExpiresAt = $ExpiresAt.ToString("yyyy-MM-dd HH:mm:ss")
            CertPath = $CertPath
            KeyPath = $KeyPath
            ProfilePath = $ProfilePath
        }

        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params

        Add-AuditLog -Action "CLIENT_CREATED" -EntityType "client" -EntityName $ClientName
    }
    catch {
        throw "Failed to add client to database: $_"
    }
}

function Get-ClientFromDatabase {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = "SELECT * FROM clients WHERE client_name = @ClientName"
        $params = @{ ClientName = $ClientName }

        $result = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params

        return $result
    }
    catch {
        throw "Failed to retrieve client from database: $_"
    }
}

function Get-AllClientsFromDatabase {
    [CmdletBinding()]
    param(
        [switch]$IncludeRevoked
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        if ($IncludeRevoked) {
            $query = "SELECT * FROM clients ORDER BY created_at DESC"
        }
        else {
            $query = "SELECT * FROM clients WHERE is_revoked = 0 ORDER BY created_at DESC"
        }

        $results = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query

        return $results
    }
    catch {
        throw "Failed to retrieve clients from database: $_"
    }
}

function Set-ClientRevoked {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = @"
UPDATE clients 
SET is_revoked = 1, revoked_at = CURRENT_TIMESTAMP 
WHERE client_name = @ClientName
"@

        $params = @{ ClientName = $ClientName }

        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params

        Add-AuditLog -Action "CLIENT_REVOKED" -EntityType "client" -EntityName $ClientName
    }
    catch {
        throw "Failed to revoke client in database: $_"
    }
}

function Save-ServerConfiguration {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        foreach ($key in $Config.Keys) {
            $query = @"
INSERT OR REPLACE INTO server_config (config_key, config_value, updated_at)
VALUES (@Key, @Value, CURRENT_TIMESTAMP)
"@

            $params = @{
                Key = $key
                Value = $Config[$key] | ConvertTo-Json -Compress
            }

            Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
        }

        Add-AuditLog -Action "SERVER_CONFIG_UPDATED" -EntityType "server" -EntityName "configuration"
    }
    catch {
        throw "Failed to save server configuration: $_"
    }
}

function Get-ServerConfiguration {
    [CmdletBinding()]
    param()

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = "SELECT config_key, config_value FROM server_config"
        $results = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query

        $config = @{}
        foreach ($row in $results) {
            try {
                $config[$row.config_key] = $row.config_value | ConvertFrom-Json
            }
            catch {
                $config[$row.config_key] = $row.config_value
            }
        }

        return $config
    }
    catch {
        return $null
    }
}

function Add-AuditLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Action,
        
        [string]$EntityType,
        [string]$EntityName,
        [string]$Details
    )

    try {
        Import-Module PSSQLite -ErrorAction SilentlyContinue

        if (-not (Get-Module -Name PSSQLite)) {
            # If module not available, just return without logging
            return
        }

        $query = @"
INSERT INTO audit_log (action, entity_type, entity_name, details, user)
VALUES (@Action, @EntityType, @EntityName, @Details, @User)
"@

        $params = @{
            Action = $Action
            EntityType = $EntityType
            EntityName = $EntityName
            Details = $Details
            User = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        }

        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params -ErrorAction SilentlyContinue
    }
    catch {
        # Silently fail - audit logging should not break functionality
        Write-Verbose "Failed to write audit log: $_"
    }
}

function Get-AuditLog {
    [CmdletBinding()]
    param(
        [int]$Limit = 100,
        [string]$EntityType,
        [string]$EntityName
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = "SELECT * FROM audit_log WHERE 1=1"
        $params = @{}

        if ($EntityType) {
            $query += " AND entity_type = @EntityType"
            $params.EntityType = $EntityType
        }

        if ($EntityName) {
            $query += " AND entity_name = @EntityName"
            $params.EntityName = $EntityName
        }

        $query += " ORDER BY timestamp DESC LIMIT @Limit"
        $params.Limit = $Limit

        $results = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
        return $results
    }
    catch {
        throw "Failed to retrieve audit log: $_"
    }
}

Export-ModuleMember -Function Initialize-Database, Add-ClientToDatabase, Get-ClientFromDatabase, `
    Get-AllClientsFromDatabase, Set-ClientRevoked, Save-ServerConfiguration, `
    Get-ServerConfiguration, Add-AuditLog, Get-AuditLog