################################################################################
# modules/Client/Client.psm1
# Client Certificate and Profile Management
################################################################################

function Invoke-ClientCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('create', 'revoke', 'list', 'export', 'show')]
        [string]$SubCommand,
        
        [string[]]$Arguments,
        [switch]$Quickstart
    )

    switch ($SubCommand.ToLower()) {
        'create' {
            if ($Arguments.Count -lt 1) {
                throw "Client name required. Usage: client create <client-name>"
            }
            New-ClientCertificate -ClientName $Arguments[0] -Quickstart:$Quickstart
        }
        'revoke' {
            if ($Arguments.Count -lt 1) {
                throw "Client name required. Usage: client revoke <client-name>"
            }
            Revoke-ClientCertificate -ClientName $Arguments[0]
        }
        'list' {
            Get-ClientList -IncludeRevoked:($Arguments -contains '--all')
        }
        'export' {
            if ($Arguments.Count -lt 1) {
                throw "Client name required. Usage: client export <client-name>"
            }
            Export-ClientProfile -ClientName $Arguments[0]
        }
        'show' {
            if ($Arguments.Count -lt 1) {
                throw "Client name required. Usage: client show <client-name>"
            }
            Show-ClientDetails -ClientName $Arguments[0]
        }
    }
}

function New-ClientCertificate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9\-_]{0,62}$')]
        [string]$ClientName,
        
        [switch]$Quickstart
    )

    Write-Log "Creating client certificate for: $ClientName" -Level Info
    
    # Validate client name
    if (-not (Test-ClientNameValid -ClientName $ClientName)) {
        throw "Invalid client name. Use alphanumeric characters, hyphens, and underscores only (1-63 chars)."
    }
    
    # Check if client already exists in database
    try {
        Import-Module PSSQLite -ErrorAction Stop
        $existing = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath `
            -Query "SELECT * FROM clients WHERE client_name = @name;" `
            -SqlParameters @{ name = $ClientName }
        
        if ($existing) {
            throw "Client '$ClientName' already exists. Use 'client revoke' first to recreate."
        }
    } catch {
        if ($_.Exception.Message -notmatch "already exists") {
            Write-Log "Warning: Unable to check database: $_" -Level Warning
        } else {
            throw
        }
    }
    
    $clientPath = Join-Path $Global:OVPN_CONFIG.CertPath "clients"
    $clientKey = Join-Path $clientPath "$ClientName.key"
    $clientCsr = Join-Path $clientPath "$ClientName.csr"
    $clientCert = Join-Path $clientPath "$ClientName.crt"
    $caKey = Join-Path $Global:OVPN_CONFIG.CertPath "ca\ca.key"
    $caCert = Join-Path $Global:OVPN_CONFIG.CertPath "ca\ca.crt"

    # Ensure directory exists
    if (-not (Test-Path $clientPath)) {
        New-Item -Path $clientPath -ItemType Directory -Force | Out-Null
    }

    # Check if client cert files already exist
    if (Test-Path $clientCert) {
        throw "Client certificate files already exist for: $ClientName"
    }

    Write-Host "`nGenerating client certificate for: $ClientName" -ForegroundColor Cyan

    # Set validity period
    $validityDays = if ($Quickstart) { 3650 } else { 365 }  # 10 years vs 1 year

    # Generate client private key
    Write-Host "  [1/4] Creating client private key..." -ForegroundColor Cyan
    $keyArgs = @(
        "genrsa"
        "-out", $clientKey
        "4096"
    )

    $result = & $Global:OPENSSL_PATH $keyArgs 2>&1

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate client private key: $result"
    }

    # Generate certificate signing request
    Write-Host "  [2/4] Creating certificate signing request..." -ForegroundColor Cyan
    $commonName = "client-$ClientName-$(Get-Date -Format 'yyyyMMddHHmmss')"
    $csrArgs = @(
        "req"
        "-new"
        "-key", $clientKey
        "-out", $clientCsr
        "-subj", "/C=US/ST=State/L=City/O=OpenVPN-Client/CN=$commonName"
    )

    $result = & $Global:OPENSSL_PATH $csrArgs 2>&1

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to generate CSR: $result"
    }

    # Sign the certificate with CA
    Write-Host "  [3/4] Signing certificate with CA..." -ForegroundColor Cyan
    $signArgs = @(
        "x509"
        "-req"
        "-in", $clientCsr
        "-CA", $caCert
        "-CAkey", $caKey
        "-CAcreateserial"
        "-out", $clientCert
        "-days", $validityDays
    )

    $result = & $Global:OPENSSL_PATH $signArgs 2>&1

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to sign certificate: $result"
    }

    # Get serial number
    $serialArgs = @("x509", "-in", $clientCert, "-noout", "-serial")
    $serialOutput = & $Global:OPENSSL_PATH $serialArgs 2>&1
    $serialNumber = ($serialOutput -replace "serial=", "").Trim()

    # Add to database
    Write-Host "  [4/4] Adding to database..." -ForegroundColor Cyan
    try {
        $expiresAt = (Get-Date).AddDays($validityDays).ToString("yyyy-MM-dd HH:mm:ss")
        
        $query = @"
INSERT INTO clients (client_name, common_name, serial_number, expires_at, cert_path, key_path, is_revoked)
VALUES (@ClientName, @CommonName, @SerialNumber, @ExpiresAt, @CertPath, @KeyPath, 0);
"@

        $params = @{
            ClientName = $ClientName
            CommonName = $commonName
            SerialNumber = $serialNumber
            ExpiresAt = $expiresAt
            CertPath = $clientCert
            KeyPath = $clientKey
        }

        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
    } catch {
        Write-Log "Warning: Failed to add client to database: $_" -Level Warning
    }

    # Generate client profile
    Export-ClientProfile -ClientName $ClientName

    Write-Host "`n[SUCCESS] Client certificate created successfully!" -ForegroundColor Green
    Write-Host "Profile saved to: $(Join-Path $Global:OVPN_CONFIG.BasePath "profiles\$ClientName.ovpn")" -ForegroundColor Gray
}

function Export-ClientProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    $profilesPath = Join-Path $Global:OVPN_CONFIG.BasePath "profiles"
    if (-not (Test-Path $profilesPath)) {
        New-Item -Path $profilesPath -ItemType Directory -Force | Out-Null
    }

    $profilePath = Join-Path $profilesPath "$ClientName.ovpn"
    
    $caCert = Join-Path $Global:OVPN_CONFIG.CertPath "ca\ca.crt"
    $clientCert = Join-Path $Global:OVPN_CONFIG.CertPath "clients\$ClientName.crt"
    $clientKey = Join-Path $Global:OVPN_CONFIG.CertPath "clients\$ClientName.key"
    $tlsAuth = Join-Path $Global:OVPN_CONFIG.CertPath "server\ta.key"

    # Verify all required files exist
    $missingFiles = @()
    if (-not (Test-Path $caCert)) { $missingFiles += "CA certificate" }
    if (-not (Test-Path $clientCert)) { $missingFiles += "Client certificate" }
    if (-not (Test-Path $clientKey)) { $missingFiles += "Client key" }
    if (-not (Test-Path $tlsAuth)) { $missingFiles += "TLS-Auth key" }
    
    if ($missingFiles.Count -gt 0) {
        throw "Missing required files: $($missingFiles -join ', '). Please run installation first or regenerate server certificates."
    }

    # Get server configuration
    $serverConfig = Get-ServerConfiguration
    if (-not $serverConfig) {
        Write-Log "Warning: Server configuration not found in database. Using defaults." -Level Warning
        $serverHost = Get-ServerHostname
        $serverPort = 1194
        $serverProto = "udp"
        $splitTunnel = $true
    } else {
        $serverHost = $serverConfig.Hostname
        $serverPort = $serverConfig.Port
        $serverProto = $serverConfig.Protocol
        $splitTunnel = $serverConfig.SplitTunnel
    }

    # Read certificate contents
    $caCertContent = Get-Content $caCert -Raw
    $clientCertContent = Get-Content $clientCert -Raw
    $clientKeyContent = Get-Content $clientKey -Raw
    $tlsAuthContent = Get-Content $tlsAuth -Raw

    # Build routing configuration based on split tunnel setting
    $routingDirective = if ($splitTunnel) {
        "# Split tunnel: Only VPN subnet traffic routed through VPN"
    } else {
        @"
# Full tunnel: All traffic routed through VPN
redirect-gateway def1 bypass-dhcp
"@
    }

    # Create profile
    $profileContent = @"
##############################################
# OpenVPN Client Configuration
# Client: $ClientName
# Server: $serverHost
# Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
# Mode: $(if ($splitTunnel) { 'Split Tunnel' } else { 'Full Tunnel' })
##############################################

client
dev tun
proto $serverProto
remote $serverHost $serverPort
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server

$routingDirective

# Security
cipher AES-256-GCM
auth SHA256
key-direction 1

# Compression
comp-lzo

# Logging
verb 3
mute 20

# Windows-specific
windows-driver wintun
block-outside-dns

<ca>
$caCertContent
</ca>

<cert>
$clientCertContent
</cert>

<key>
$clientKeyContent
</key>

<tls-auth>
$tlsAuthContent
</tls-auth>
"@

    $profileContent | Out-File -FilePath $profilePath -Encoding utf8
    
    # Update database with profile path
    try {
        $query = "UPDATE clients SET profile_path = @ProfilePath WHERE client_name = @ClientName;"
        $params = @{
            ProfilePath = $profilePath
            ClientName = $ClientName
        }
        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query -SqlParameters $params
    } catch {
        Write-Log "Warning: Failed to update profile path in database: $_" -Level Warning
    }

    Write-Log "Client profile exported: $profilePath" -Level Success
    Write-Host $profilePath -ForegroundColor Green
}

function Get-ClientList {
    [CmdletBinding()]
    param(
        [switch]$IncludeRevoked
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop
        
        $query = if ($IncludeRevoked) {
            "SELECT * FROM clients ORDER BY created_at DESC;"
        } else {
            "SELECT * FROM clients WHERE is_revoked = 0 ORDER BY created_at DESC;"
        }
        
        $clients = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath -Query $query
        
        if (-not $clients) {
            Write-Host "`nNo clients found." -ForegroundColor Yellow
            return
        }
        
        Write-Host "`n$('='*100)" -ForegroundColor Cyan
        Write-Host "CLIENT LIST" -ForegroundColor Cyan
        Write-Host "$('='*100)" -ForegroundColor Cyan
        Write-Host ("{0,-20} {1,-40} {2,-20} {3,-10}" -f "Client Name", "Common Name", "Created", "Status") -ForegroundColor Yellow
        Write-Host "$('-'*100)" -ForegroundColor Gray
        
        foreach ($client in $clients) {
            $status = if ($client.is_revoked) { "REVOKED" } else { "Active" }
            $statusColor = if ($client.is_revoked) { 'Red' } else { 'Green' }
            
            Write-Host ("{0,-20} {1,-40} {2,-20} " -f $client.client_name, $client.common_name, $client.created_at) -NoNewline
            Write-Host ("{0,-10}" -f $status) -ForegroundColor $statusColor
        }
        
        Write-Host "$('='*100)`n" -ForegroundColor Cyan
    }
    catch {
        throw "Failed to list clients: $_"
    }
}

function Revoke-ClientCertificate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    Write-Log "Revoking client certificate: $ClientName" -Level Info
    
    try {
        Import-Module PSSQLite -ErrorAction Stop
        
        # Check if client exists
        $client = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath `
            -Query "SELECT * FROM clients WHERE client_name = @name;" `
            -SqlParameters @{ name = $ClientName }
        
        if (-not $client) {
            throw "Client '$ClientName' not found"
        }
        
        if ($client.is_revoked) {
            Write-Log "Client '$ClientName' is already revoked" -Level Warning
            return
        }
        
        # Update database
        $query = @"
UPDATE clients 
SET is_revoked = 1, revoked_at = datetime('now') 
WHERE client_name = @name;
"@
        
        Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath `
            -Query $query -SqlParameters @{ name = $ClientName }
        
        Write-Log "Client '$ClientName' revoked successfully" -Level Success
    }
    catch {
        throw "Failed to revoke client: $_"
    }
}

function Show-ClientDetails {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    try {
        Import-Module PSSQLite -ErrorAction Stop
        
        $client = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath `
            -Query "SELECT * FROM clients WHERE client_name = @name;" `
            -SqlParameters @{ name = $ClientName }
        
        if (-not $client) {
            Write-Host "`nClient '$ClientName' not found" -ForegroundColor Red
            return
        }
        
        Write-Host "`n$('='*60)" -ForegroundColor Cyan
        Write-Host "CLIENT DETAILS: $ClientName" -ForegroundColor Cyan
        Write-Host "$('='*60)" -ForegroundColor Cyan
        Write-Host "Client Name    : $($client.client_name)"
        Write-Host "Common Name    : $($client.common_name)"
        Write-Host "Serial Number  : $($client.serial_number)"
        Write-Host "Created        : $($client.created_at)"
        Write-Host "Expires        : $($client.expires_at)"
        Write-Host "Status         : " -NoNewline
        
        if ($client.is_revoked) {
            Write-Host "REVOKED" -ForegroundColor Red
            Write-Host "Revoked At     : $($client.revoked_at)"
        } else {
            Write-Host "Active" -ForegroundColor Green
        }
        
        Write-Host "Certificate    : $($client.cert_path)"
        Write-Host "Private Key    : $($client.key_path)"
        Write-Host "Profile        : $($client.profile_path)"
        Write-Host "$('='*60)`n" -ForegroundColor Cyan
    }
    catch {
        throw "Failed to show client details: $_"
    }
}

# Export all functions
Export-ModuleMember -Function @(
    'Invoke-ClientCommand',
    'New-ClientCertificate',
    'Export-ClientProfile',
    'Get-ClientList',
    'Revoke-ClientCertificate',
    'Show-ClientDetails'
)