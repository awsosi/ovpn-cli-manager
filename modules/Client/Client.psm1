################################################################################
# modules/Client/Client.psm1
# Client Certificate and Profile Management
################################################################################

function Invoke-ClientCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('create', 'revoke', 'list', 'export', 'show', 'delete')]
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
        'delete' {
            if ($Arguments.Count -lt 1) {
                throw "Client name required. Usage: client delete <client-name>"
            }
            Remove-ClientCertificate -ClientName $Arguments[0]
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

    Write-Host "`nCreating client certificate for: $ClientName" -ForegroundColor Cyan
    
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
            throw "Client '$ClientName' already exists. Use 'client delete $ClientName' first if you want to recreate it."
        }
    } catch {
        if ($_.Exception.Message -notmatch "already exists") {
            Write-Warning "Unable to check database: $_"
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
    $caPass = Join-Path $Global:OVPN_CONFIG.CertPath "ca\ca.pass"

    # Ensure directory exists
    if (-not (Test-Path $clientPath)) {
        New-Item -Path $clientPath -ItemType Directory -Force | Out-Null
    }

    # Check if client cert files already exist
    if (Test-Path $clientCert) {
        throw "Client certificate files already exist for: $ClientName"
    }

    # Set validity period
    $validityDays = if ($Quickstart) { 3650 } else { 365 }  # 10 years vs 1 year

    # Generate client private key with password protection
    Write-Host "  [1/5] Creating client private key..." -ForegroundColor Cyan
    
    # Prompt for client key password
    $clientPassword = $null
    $clientPasswordConfirm = $null
    
    do {
        $clientPassword = Read-Host -AsSecureString "Enter password for client private key (min 4 chars)"
        $clientPasswordConfirm = Read-Host -AsSecureString "Confirm password"
        
        $plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($clientPassword)
        )
        $plainConfirm = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($clientPasswordConfirm)
        )
        
        if ($plainPass -ne $plainConfirm) {
            Write-Host "  Passwords do not match. Please try again." -ForegroundColor Red
        }
        elseif ($plainPass.Length -lt 4) {
            Write-Host "  Password must be at least 4 characters. Please try again." -ForegroundColor Red
            $plainPass = $null
        }
    } while (-not $plainPass -or $plainPass -ne $plainConfirm)
    
    # Generate encrypted private key using ProcessStartInfo to pass password via stdin
    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $Global:OPENSSL_PATH
    $processInfo.Arguments = "genrsa -aes256 -passout stdin -out `"$clientKey`" 4096"
    $processInfo.RedirectStandardInput = $true
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true
    
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $processInfo
    $process.Start() | Out-Null
    
    $process.StandardInput.WriteLine($plainPass)
    $process.StandardInput.Close()
    
    $process.WaitForExit()
    
    if ($process.ExitCode -ne 0) {
        $errorOutput = $process.StandardError.ReadToEnd()
        throw "Failed to generate client private key: $errorOutput"
    }

    # Generate certificate signing request
    Write-Host "  [2/5] Creating certificate signing request..." -ForegroundColor Cyan
    $commonName = "client-$ClientName-$(Get-Date -Format 'yyyyMMddHHmmss')"
    
    # Ensure we have an OpenSSL config (avoid default OpenVPN build path)
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $configPath = Join-Path $caPath "openssl.cnf"
    $tempConfigPath = $null
    
    if (-not (Test-Path $configPath)) {
        if (Get-Command Restore-OpenSSLConfig -ErrorAction SilentlyContinue) {
            Restore-OpenSSLConfig
        }
    }
    
    if (-not (Test-Path $configPath)) {
        $tempConfigPath = Join-Path $env:TEMP "client_req_$([Guid]::NewGuid().ToString()).cnf"
        $reqConfig = @"
[ req ]
prompt = no
distinguished_name = req_dn
string_mask = utf8only

[ req_dn ]
C = US
ST = State
L = City
O = OpenVPN-Client
OU = Client
CN = $commonName
"@
        $reqConfig | Out-File -FilePath $tempConfigPath -Encoding ASCII
    }
    
    $configToUse = if ($tempConfigPath) { $tempConfigPath } else { $configPath }
    
    # Generate CSR using password via stdin
    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $Global:OPENSSL_PATH
    $processInfo.Arguments = "req -new -key `"$clientKey`" -passin stdin -out `"$clientCsr`" -subj `"/C=US/ST=State/L=City/O=OpenVPN-Client/CN=$commonName`" -config `"$configToUse`""
    $processInfo.RedirectStandardInput = $true
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true
    
    try {
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $processInfo
        $process.Start() | Out-Null
        
        $process.StandardInput.WriteLine($plainPass)
        $process.StandardInput.Close()
        
        $process.WaitForExit()
        
        if ($process.ExitCode -ne 0) {
            $errorOutput = $process.StandardError.ReadToEnd()
            throw "Failed to generate CSR: $errorOutput"
        }
    }
    finally {
        if ($tempConfigPath -and (Test-Path $tempConfigPath)) {
            Remove-Item $tempConfigPath -Force -ErrorAction SilentlyContinue
        }
    }

    # Sign the certificate with CA
    Write-Host "  [3/5] Signing certificate with CA..." -ForegroundColor Cyan
    
    # Read CA password (supports DPAPI-encrypted or legacy plaintext)
    try {
        $password = Get-CAPlaintextPassphrase -PassFilePath $caPass
    }
    catch {
        throw "Failed to read CA password. Error: $($_.Exception.Message)"
    }
    
    # Create OpenSSL extensions config for client certificates
    $extConfigPath = Join-Path $env:TEMP "client_ext_$([Guid]::NewGuid().ToString()).cnf"
    $extConfig = @"
[ client_cert ]
basicConstraints = CA:FALSE
nsCertType = client, email
nsComment = "OpenVPN Client Certificate"
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer:always
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = clientAuth, emailProtection
"@
    $extConfig | Out-File -FilePath $extConfigPath -Encoding ASCII
    
    try {
        # Sign certificate using stdin for password with proper extensions
        $processInfo = New-Object System.Diagnostics.ProcessStartInfo
        $processInfo.FileName = $Global:OPENSSL_PATH
        $processInfo.Arguments = "x509 -req -in `"$clientCsr`" -CA `"$caCert`" -CAkey `"$caKey`" -CAcreateserial -out `"$clientCert`" -days $validityDays -passin stdin -extensions client_cert -extfile `"$extConfigPath`""
        $processInfo.RedirectStandardInput = $true
        $processInfo.RedirectStandardOutput = $true
        $processInfo.RedirectStandardError = $true
        $processInfo.UseShellExecute = $false
        $processInfo.CreateNoWindow = $true
        
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $processInfo
        $process.Start() | Out-Null
        
        # Write password to stdin (in memory only)
        $process.StandardInput.WriteLine($password)
        $process.StandardInput.Close()
        
        $process.WaitForExit()
        
        if ($process.ExitCode -ne 0) {
            $errorOutput = $process.StandardError.ReadToEnd()
            throw "Failed to sign certificate: $errorOutput"
        }
    }
    finally {
        # Clean up temp extensions file
        if (Test-Path $extConfigPath) {
            Remove-Item $extConfigPath -Force -ErrorAction SilentlyContinue
        }
    }

    # Get serial number
    Write-Host "  [4/5] Getting certificate serial number..." -ForegroundColor Cyan
    $serialArgs = @("x509", "-in", $clientCert, "-noout", "-serial")
    $serialOutput = & $Global:OPENSSL_PATH $serialArgs 2>&1
    $serialNumber = ($serialOutput -replace "serial=", "").Trim()

    # Add to database
    Write-Host "  [5/5] Adding to database..." -ForegroundColor Cyan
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
        Write-Warning "Failed to add client to database: $_"
    }

    # Generate client profile
    $profilePath = Export-ClientProfile -ClientName $ClientName

    Write-Host "`n[SUCCESS] Client certificate created successfully!" -ForegroundColor Green
    Write-Host "Profile: $profilePath" -ForegroundColor Gray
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
    $tlsAuthError = $null
    if (Get-Command Ensure-TLSAuthKey -ErrorAction SilentlyContinue) {
        try {
            $tlsAuth = Ensure-TLSAuthKey -PreferredPath $tlsAuth
        } catch {
            $tlsAuthError = $_
        }
    }

    # Verify all required files exist
    $missingFiles = @()
    if (-not (Test-Path $caCert)) { $missingFiles += "CA certificate" }
    if (-not (Test-Path $clientCert)) { $missingFiles += "Client certificate" }
    if (-not (Test-Path $clientKey)) { $missingFiles += "Client key" }
    if (-not (Test-Path $tlsAuth)) {
        if ($tlsAuthError) {
            throw $tlsAuthError
        }
        $missingFiles += "TLS-Auth key"
    }
    
    if ($missingFiles.Count -gt 0) {
        throw "Missing required files: $($missingFiles -join ', '). Please run installation first or regenerate server certificates."
    }

    # Get server configuration
    $serverConfig = Get-ServerConfiguration
    if (-not $serverConfig) {
        Write-Warning "Server configuration not found in database. Using defaults."
        $serverHost = Get-PublicIPAddress
        if (-not $serverHost) { $serverHost = Get-ServerHostname }
        $serverPort = 1194
        $serverProto = "udp"
        $splitTunnel = $true
        $compression = $false
    } else {
        $serverHost = $serverConfig.Hostname
        $serverPort = $serverConfig.Port
        $serverProto = $serverConfig.Protocol
        $splitTunnel = $serverConfig.SplitTunnel
        $compression = $serverConfig.Compression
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
$(if ($compression) { "compress lz4-v2" } else { "# Compression disabled" })

# Logging
verb 3
mute 20

# Windows-specific
windows-driver wintun
# block-outside-dns disabled by default for compatibility with OpenVPN Connect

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
        Write-Warning "Failed to update profile path in database: $_"
    }

    Write-Host "`n[SUCCESS] Client profile exported: $profilePath" -ForegroundColor Green
    return $profilePath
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

    Write-Host "`nRevoking client certificate: $ClientName" -ForegroundColor Cyan
    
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
            Write-Host "[WARN] Client '$ClientName' is already revoked" -ForegroundColor Yellow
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
        
        Write-Host "  [OK] Database updated" -ForegroundColor Green
        
        # Generate and deploy CRL
        Write-Host "  Updating Certificate Revocation List..." -ForegroundColor Cyan
        try {
            Update-CRL -ClientName $ClientName -SerialNumber $client.serial_number
            Write-Host "  [OK] CRL updated and deployed" -ForegroundColor Green
        }
        catch {
            Write-Host "  [WARN] CRL update failed: $_" -ForegroundColor Yellow
            Write-Host "  You can manually regenerate CRL with: gen-crl" -ForegroundColor Gray
        }
        
        Write-Host "`n[SUCCESS] Client '$ClientName' revoked successfully" -ForegroundColor Green
        Write-Host "Note: Restart OpenVPN server to enforce revocation" -ForegroundColor Yellow
        Write-Host "      pwsh .\ovpn-mgmt.ps1 server restart" -ForegroundColor Gray
    }
    catch {
        throw "Failed to revoke client: $_"
    }
}

function Remove-ClientCertificate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClientName
    )

    Write-Host "`nDeleting client: $ClientName" -ForegroundColor Cyan
    
    try {
        Import-Module PSSQLite -ErrorAction Stop
        
        # Check if client exists
        $client = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath `
            -Query "SELECT * FROM clients WHERE client_name = @name;" `
            -SqlParameters @{ name = $ClientName }
        
        if (-not $client) {
            throw "Client '$ClientName' not found"
        }
        
        # Check if revoked first
        if (-not $client.is_revoked) {
            throw "Client '$ClientName' must be revoked before deletion. Use: client revoke $ClientName"
        }
        
        # Delete certificate files
        $clientPath = Join-Path $Global:OVPN_CONFIG.CertPath "clients"
        $filesToDelete = @(
            (Join-Path $clientPath "$ClientName.key"),
            (Join-Path $clientPath "$ClientName.crt"),
            (Join-Path $clientPath "$ClientName.csr")
        )
        
        foreach ($file in $filesToDelete) {
            if (Test-Path $file) {
                Remove-Item $file -Force
                Write-Host "  Deleted: $(Split-Path $file -Leaf)" -ForegroundColor Gray
            }
        }
        
        # Delete profile
        $profilePath = Join-Path $Global:OVPN_CONFIG.BasePath "profiles\$ClientName.ovpn"
        if (Test-Path $profilePath) {
            Remove-Item $profilePath -Force
            Write-Host "  Deleted: $ClientName.ovpn" -ForegroundColor Gray
        }
        
        # Delete from database
        Remove-ClientFromDatabase -ClientName $ClientName
        
        Write-Host "[SUCCESS] Client '$ClientName' deleted successfully" -ForegroundColor Green
    }
    catch {
        throw "Failed to delete client: $_"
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


function Update-CRL {
    [CmdletBinding()]
    param(
        [string]$ClientName,
        [string]$SerialNumber
    )
    
    try {
        $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
        $caPass = Join-Path $caPath "ca.pass"
        $indexFile = Join-Path $caPath "index.txt"
        $serialFile = Join-Path $caPath "serial"
        $issuedDir = Join-Path $caPath "issued"
        $crlSource = Join-Path $Global:OVPN_CONFIG.CertPath "crl\crl.pem"
        $crlDest = Join-Path $Global:OVPN_CONFIG.ConfigPath "crl.pem"
        $crlDir = Split-Path $crlSource -Parent
        
        if (-not (Test-Path $crlDir)) {
            New-Item -Path $crlDir -ItemType Directory -Force | Out-Null
        }
        
        # Read CA password (supports DPAPI-encrypted or legacy plaintext)
        $password = Get-CAPlaintextPassphrase -PassFilePath $caPass
        
        # Ensure CA bookkeeping files exist
        if (-not (Test-Path $indexFile)) {
            New-Item -Path $indexFile -ItemType File -Force | Out-Null
        }
        if (-not (Test-Path $serialFile)) {
            "01" | Out-File -FilePath $serialFile -Encoding ASCII -NoNewline
        }
        if (-not (Test-Path $issuedDir)) {
            New-Item -Path $issuedDir -ItemType Directory -Force | Out-Null
        }
        
        # Add revoked cert to index.txt if serial number provided
        if ($SerialNumber) {
            $revokeDate = Get-Date -Format "yyMMddHHmmss'Z'"
            $indexEntry = "R`t$revokeDate`t$revokeDate`t$SerialNumber`tunknown`t/CN=$ClientName"
            Add-Content -Path $indexFile -Value $indexEntry
        }
        
        $providerConfig = ""
        if ($Global:OPENSSL_PATH -and (Test-Path $Global:OPENSSL_PATH)) {
            $opensslVersion = & $Global:OPENSSL_PATH version 2>$null
            if ($opensslVersion -match '^OpenSSL\s+3\.') {
                $providerConfig = @"
openssl_conf = openssl_init

[ openssl_init ]
providers = provider_sect

[ provider_sect ]
default = default_sect
base = base_sect

[ default_sect ]
activate = 1

[ base_sect ]
activate = 1
"@
            }
        }
        
        # Create minimal openssl.cnf for CRL
        $caPathEsc = $caPath -replace '\\','\\\\'
        $certPathEsc = $Global:OVPN_CONFIG.CertPath -replace '\\','\\\\'
        $crlConfig = @"
$providerConfig
[ ca ]
default_ca = CA_default

[ CA_default ]
dir = $caPathEsc
database = `$dir/index.txt
serial = `$dir/serial
new_certs_dir = `$dir/issued
certificate = `$dir/ca.crt
private_key = `$dir/ca.key
default_md = sha256
default_crl_days = 30
crl_dir = $certPathEsc\\crl
policy = policy_anything

[ policy_anything ]
countryName            = optional
stateOrProvinceName    = optional
localityName           = optional
organizationName       = optional
organizationalUnitName = optional
commonName             = supplied
emailAddress           = optional
"@
        
        $configPath = Join-Path $caPath "crl.cnf"
        $crlConfig | Out-File -FilePath $configPath -Encoding ASCII
        
        # Generate CRL
        $providerArgs = ""
        $providerPath = $null
        if ($Global:OPENSSL_PATH -and (Test-Path $Global:OPENSSL_PATH)) {
            $opensslVersion = & $Global:OPENSSL_PATH version 2>$null
            if ($opensslVersion -match '^OpenSSL\s+3\.') {
                $providerArgs = "-provider default -provider base"
                $providerPath = if (Get-Command Get-OpenSSLModulesPath -ErrorAction SilentlyContinue) {
                    Get-OpenSSLModulesPath -OpenSSLPath $Global:OPENSSL_PATH
                } else { $null }
                if ($providerPath) {
                    $providerArgs = "-provider default -provider base -provider-path `"$providerPath`""
                }
            }
        }
        
        $processInfo = New-Object System.Diagnostics.ProcessStartInfo
        $processInfo.FileName = $Global:OPENSSL_PATH
        $processInfo.Arguments = "ca $providerArgs -config `"$configPath`" -gencrl -passin stdin -out `"$crlSource`""
        $processInfo.RedirectStandardInput = $true
        $processInfo.RedirectStandardOutput = $true
        $processInfo.RedirectStandardError = $true
        $processInfo.UseShellExecute = $false
        $processInfo.CreateNoWindow = $true
        if ($providerPath) {
            $processInfo.Environment["OPENSSL_MODULES"] = $providerPath
        }
        
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $processInfo
        $process.Start() | Out-Null
        $process.StandardInput.WriteLine($password)
        $process.StandardInput.Close()
        $process.WaitForExit()
        
        # Copy CRL to server config directory
        if (Test-Path $crlSource) {
            Copy-Item -Path $crlSource -Destination $crlDest -Force
            Write-Host "    CRL deployed to: $crlDest" -ForegroundColor Gray
        }
        else {
            Write-Warning "CRL file not generated at: $crlSource"
        }
    }
    catch {
        Write-Warning "Failed to update CRL: $_"
    }
}

function Get-CAPlaintextPassphrase {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PassFilePath
    )

    if (Get-Command Get-CAPassphrase -ErrorAction SilentlyContinue) {
        try {
            return (Get-CAPassphrase)
        }
        catch {
            # fall back to manual handling below
        }
    }

    if (-not (Test-Path $PassFilePath)) {
        throw "CA passphrase file not found: $PassFilePath"
    }

    $rawContent = Get-Content $PassFilePath -Raw
    $rawContent = if ($null -ne $rawContent) { $rawContent.Trim() } else { "" }

    if (-not $rawContent) {
        throw "CA passphrase file is empty: $PassFilePath"
    }

    try {
        $securePassword = $rawContent | ConvertTo-SecureString -ErrorAction Stop
        $plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
        )
        if ($plainPass) { return $plainPass }
    }
    catch {
        # assume plaintext
    }

    return $rawContent
}

# Export all functions
Export-ModuleMember -Function @(
    'Invoke-ClientCommand',
    'New-ClientCertificate',
    'Export-ClientProfile',
    'Get-ClientList',
    'Revoke-ClientCertificate',
    'Remove-ClientCertificate',
    'Show-ClientDetails',
    'Update-CRL'
)
