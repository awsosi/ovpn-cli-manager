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
        Write-Host "  [OK] Database already exists" -ForegroundColor Green
        return
    }

    try {
        # Check if PSSQLite module is available
        if (-not (Get-Module -Name PSSQLite -ListAvailable)) {
            Write-Host "    Installing PSSQLite module..." -ForegroundColor Cyan
            Install-Module -Name PSSQLite -Force -Scope CurrentUser -ErrorAction Stop
        }

        Import-Module PSSQLite -ErrorAction Stop

        # Create database schema
        $schema = @"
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

CREATE TABLE IF NOT EXISTS server_config (
    config_key TEXT PRIMARY KEY,
    config_value TEXT,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
    action TEXT NOT NULL,
    entity_type TEXT,
    entity_name TEXT,
    details TEXT,
    user TEXT
);

CREATE INDEX IF NOT EXISTS idx_clients_name ON clients(client_name);
CREATE INDEX IF NOT EXISTS idx_clients_revoked ON clients(is_revoked);
CREATE INDEX IF NOT EXISTS idx_audit_timestamp ON audit_log(timestamp);
CREATE INDEX IF NOT EXISTS idx_audit_entity ON audit_log(entity_type, entity_name);
"@

        # Create database and execute schema
        Invoke-SqliteQuery -DataSource $dbPath -Query $schema

        Write-Host "  [OK] Database initialized successfully" -ForegroundColor Green
        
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
        throw "Failed to query client from database: $_"
    }
}

function Get-AllClientsFromDatabase {
    [CmdletBinding()]
    param(
        [switch]$IncludeRevoked
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = if ($IncludeRevoked) {
            "SELECT * FROM clients ORDER BY created_at DESC"
        } else {
            "SELECT * FROM clients WHERE is_revoked = 0 ORDER BY created_at DESC"
        }

        $result = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query
        return $result
    }
    catch {
        throw "Failed to query clients from database: $_"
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

function Remove-ClientFromDatabase {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = "DELETE FROM clients WHERE client_name = @ClientName"
        $params = @{ ClientName = $ClientName }

        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
        
        Add-AuditLog -Action "CLIENT_DELETED" -EntityType "client" -EntityName $ClientName
    }
    catch {
        throw "Failed to delete client from database: $_"
    }
}

function Add-AuditLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Action,
        
        [string]$EntityType = "",
        [string]$EntityName = "",
        [string]$Details = ""
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = @"
INSERT INTO audit_log (action, entity_type, entity_name, details, user)
VALUES (@Action, @EntityType, @EntityName, @Details, @User)
"@

        $params = @{
            Action = $Action
            EntityType = $EntityType
            EntityName = $EntityName
            Details = $Details
            User = $env:USERNAME
        }

        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
    }
    catch {
        Write-Warning "Failed to add audit log entry: $_"
    }
}

function Get-AuditLogs {
    [CmdletBinding()]
    param(
        [int]$Limit = 50
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = "SELECT * FROM audit_log ORDER BY timestamp DESC LIMIT @Limit"
        $params = @{ Limit = $Limit }

        $result = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
        return $result
    }
    catch {
        throw "Failed to query audit logs: $_"
    }
}

function Set-ServerConfig {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Key,
        
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = @"
INSERT OR REPLACE INTO server_config (config_key, config_value, updated_at)
VALUES (@Key, @Value, CURRENT_TIMESTAMP)
"@

        $params = @{
            Key = $Key
            Value = $Value
        }

        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
    }
    catch {
        throw "Failed to set server config: $_"
    }
}

function Get-ServerConfig {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Key
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop

        $query = "SELECT config_value FROM server_config WHERE config_key = @Key"
        $params = @{ Key = $Key }

        $result = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
        return $result.config_value
    }
    catch {
        return $null
    }
}

Export-ModuleMember -Function Initialize-Database, Add-ClientToDatabase, Get-ClientFromDatabase, Get-AllClientsFromDatabase, Set-ClientRevoked, Remove-ClientFromDatabase, Add-AuditLog, Get-AuditLogs, Set-ServerConfig, Get-ServerConfig