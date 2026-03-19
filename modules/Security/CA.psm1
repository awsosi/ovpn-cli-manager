################################################################################
# modules/Security/CA.psm1
# Certificate Authority Management
################################################################################

function Initialize-CA {
    [CmdletBinding()]
    param(
        [int]$KeyLifetime = 3650,  # 10 years default
        [switch]$Interactive
    )

    Write-Log "Initializing Certificate Authority..." -Level Info
    
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $caKey = Join-Path $caPath "ca.key"
    $caCert = Join-Path $caPath "ca.crt"
    $caSerial = Join-Path $caPath "serial"
    $caIndex = Join-Path $caPath "index.txt"
    
    # Check if CA already exists
    if ((Test-Path $caKey) -and (Test-Path $caCert)) {
        if ($Interactive) {
            $response = Read-Host "CA already exists. Regenerate? (yes/no)"
            if ($response -ne "yes") {
                Write-Log "Using existing CA" -Level Info
                return
            }
        } else {
            Write-Log "CA already exists, skipping initialization" -Level Info
            return
        }
    }
    
    # Generate CA configuration
    $hostname = Get-ServerHostname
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
    
    $caConfig = @"
$providerConfig
[ ca ]
default_ca = CA_default

[ CA_default ]
dir              = $($caPath -replace '\\','\\')
database         = `$dir/index.txt
serial           = `$dir/serial
new_certs_dir    = `$dir/issued
certificate      = `$dir/ca.crt
private_key      = `$dir/ca.key
default_md       = sha256
default_days     = 365
default_crl_days = 30
policy           = policy_anything

[ policy_anything ]
countryName            = optional
stateOrProvinceName    = optional
localityName           = optional
organizationName       = optional
organizationalUnitName = optional
commonName             = supplied
emailAddress           = optional

[ req ]
default_bits       = 4096
default_keyfile    = ca.key
default_md         = sha256
distinguished_name = req_distinguished_name
x509_extensions    = v3_ca
string_mask        = utf8only

[ req_distinguished_name ]
countryName                     = Country Name (2 letter code)
countryName_default             = US
stateOrProvinceName             = State or Province Name
stateOrProvinceName_default     = State
localityName                    = Locality Name
localityName_default            = City
organizationName                = Organization Name
organizationName_default        = OpenVPN-CA
organizationalUnitName          = Organizational Unit Name
organizationalUnitName_default  = VPN-Services
commonName                      = Common Name
commonName_default              = OpenVPN-CA-$hostname
emailAddress                    = Email Address

[ v3_ca ]
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints       = critical, CA:true
keyUsage               = critical, digitalSignature, cRLSign, keyCertSign

[ server ]
basicConstraints       = CA:FALSE
nsCertType             = server
nsComment              = "OpenVPN Server Certificate"
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid,issuer:always
extendedKeyUsage       = serverAuth
keyUsage               = digitalSignature, keyEncipherment

[ client ]
basicConstraints       = CA:FALSE
nsCertType             = client
nsComment              = "OpenVPN Client Certificate"
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid,issuer:always
extendedKeyUsage       = clientAuth
keyUsage               = digitalSignature
"@

    $configPath = Join-Path $caPath "openssl.cnf"
    $caConfig | Out-File -FilePath $configPath -Encoding utf8
    
    # Prompt for CA passphrase
    if ($Interactive) {
        $caPass = Read-Host -AsSecureString "Enter CA private key passphrase (min 8 chars)"
        $caPassConfirm = Read-Host -AsSecureString "Confirm passphrase"
        
        $plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($caPass)
        )
        $plainConfirm = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($caPassConfirm)
        )
        
        if ($plainPass -ne $plainConfirm) {
            throw "Passphrases do not match"
        }
        if ($plainPass.Length -lt 8) {
            throw "Passphrase must be at least 8 characters"
        }
    } else {
        # Generate strong random passphrase for quickstart
        $plainPass = New-RandomPassword -Length 32
        $passFile = Join-Path $caPath "ca.pass"
        $plainPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
        Write-Log "CA passphrase saved to: $passFile (KEEP SECURE!)" -Level Warning
    }
    
    # Save passphrase for OpenSSL
    $passFile = Join-Path $env:TEMP "ca.tmp"
    $plainPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
    
    try {
        # Generate CA private key (4096-bit RSA)
        Write-Log "Generating CA private key (4096-bit)..." -Level Info
        $opensslArgs = @(
            "genrsa"
            "-aes256"
            "-passout", "file:$passFile"
            "-out", $caKey
            "4096"
        )
        Invoke-OpenSSL -Arguments $opensslArgs
        
        # Generate CA certificate
        Write-Log "Generating CA certificate (${KeyLifetime} days)..." -Level Info
        $opensslArgs = @(
            "req"
            "-new"
            "-x509"
            "-days", $KeyLifetime
            "-key", $caKey
            "-passin", "file:$passFile"
            "-out", $caCert
            "-config", $configPath
            "-subj", "/C=US/ST=State/L=City/O=OpenVPN-CA/OU=VPN/CN=OpenVPN-CA-$hostname"
        )
        Invoke-OpenSSL -Arguments $opensslArgs
        
        # Initialize CA database files
        New-Item -Path $caIndex -ItemType File -Force | Out-Null
        "01" | Out-File -FilePath $caSerial -Encoding utf8 -NoNewline
        
        Write-Log "Certificate Authority initialized successfully" -Level Success
        
        # Display CA certificate info
        $certInfo = Get-CertificateInfo -CertPath $caCert
        Write-Log "CA Subject: $($certInfo.Subject)" -Level Info
        Write-Log "CA Valid Until: $($certInfo.NotAfter)" -Level Info
    }
    finally {
        if (Test-Path $passFile) {
            Remove-Item $passFile -Force
        }
    }
}

function New-ServerCertificate {
    [CmdletBinding()]
    param(
        [switch]$Quickstart
    )

    Write-Log "Generating server certificate..." -Level Info
    
    $serverPath = Join-Path $Global:OVPN_CONFIG.CertPath "server"
    $serverKey = Join-Path $serverPath "server.key"
    $serverCsr = Join-Path $serverPath "server.csr"
    $serverCert = Join-Path $serverPath "server.crt"
    $dhParam = Join-Path $serverPath "dh2048.pem"
    $tlsAuth = Join-Path $serverPath "ta.key"
    
    $hostname = Get-ServerHostname
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $configPath = Join-Path $caPath "openssl.cnf"
    
    # Generate server private key (no passphrase for service)
    Write-Log "Generating server private key..." -Level Info
    $opensslArgs = @(
        "genrsa"
        "-out", $serverKey
        "4096"
    )
    Invoke-OpenSSL -Arguments $opensslArgs
    
    # Generate certificate signing request
    Write-Log "Generating certificate signing request..." -Level Info
    $opensslArgs = @(
        "req"
        "-new"
        "-key", $serverKey
        "-out", $serverCsr
        "-config", $configPath
        "-subj", "/C=US/ST=State/L=City/O=OpenVPN-Server/OU=VPN/CN=server-$hostname"
    )
    Invoke-OpenSSL -Arguments $opensslArgs
    
    # Sign server certificate with CA
    Write-Log "Signing server certificate with CA..." -Level Info
    $caPass = Get-CAPassphrase
    $passFile = Join-Path $env:TEMP "ca.tmp"
    $caPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
    
    try {
        $keyLifetime = if ($Quickstart) { 3650 } else { 825 }  # 10y vs 2.25y
        
        $opensslArgs = @(
            "x509"
            "-req"
            "-in", $serverCsr
            "-CA", (Join-Path $caPath "ca.crt")
            "-CAkey", (Join-Path $caPath "ca.key")
            "-CAserial", (Join-Path $caPath "serial")
            "-passin", "file:$passFile"
            "-out", $serverCert
            "-days", $keyLifetime
            "-extensions", "server"
            "-extfile", $configPath
        )
        Invoke-OpenSSL -Arguments $opensslArgs
        
        Write-Log "Server certificate generated and signed" -Level Success
    }
    finally {
        if (Test-Path $passFile) {
            Remove-Item $passFile -Force
        }
    }
    
    # Generate Diffie-Hellman parameters
    Write-Log "Generating Diffie-Hellman parameters (2048-bit, may take several minutes)..." -Level Info
    $opensslArgs = @(
        "dhparam"
        "-out", $dhParam
        "2048"
    )
    Invoke-OpenSSL -Arguments $opensslArgs
    Write-Log "DH parameters generated" -Level Success
    
    # Generate TLS-Auth key
    Write-Log "Generating TLS-Auth key..." -Level Info
    $openvpnPath = "C:\Program Files\OpenVPN\bin\openvpn.exe"
    & $openvpnPath --genkey secret $tlsAuth
    Write-Log "TLS-Auth key generated" -Level Success
    
    # Generate initial CRL
    Initialize-CRL
}

function Ensure-TLSAuthKey {
    [CmdletBinding()]
    param(
        [string]$PreferredPath
    )

    $defaultPath = if ($PreferredPath) { $PreferredPath } else { Join-Path $Global:OVPN_CONFIG.CertPath "server\ta.key" }
    if (Test-Path $defaultPath) {
        return $defaultPath
    }

    $candidatePath = $null
    $serverConfigPath = Join-Path $Global:OVPN_CONFIG.ConfigPath "server.ovpn"
    if (Test-Path $serverConfigPath) {
        $line = Get-Content $serverConfigPath | Where-Object { $_ -match '^\s*tls-auth\s+' } | Select-Object -First 1
        if ($line) {
            $candidatePath = $line -replace '^\s*tls-auth\s+', ''
            $candidatePath = $candidatePath -replace '\s+\d+\s*$', ''
            $candidatePath = $candidatePath.Trim().Trim('"')
            if ($candidatePath -and (Test-Path $candidatePath)) {
                return $candidatePath
            }
        }
    }

    if (-not $candidatePath) {
        $configKeyPath = Join-Path $Global:OVPN_CONFIG.ConfigPath "ta.key"
        if (Test-Path $configKeyPath) {
            return $configKeyPath
        }
    }

    $targetPath = if ($candidatePath) { $candidatePath } else { $defaultPath }
    $targetDir = Split-Path $targetPath -Parent
    if (-not (Test-Path $targetDir)) {
        New-Item -Path $targetDir -ItemType Directory -Force | Out-Null
    }

    $openvpnPaths = @(
        "C:\Program Files\OpenVPN\bin\openvpn.exe",
        "C:\Program Files (x86)\OpenVPN\bin\openvpn.exe"
    )
    $openvpn = $openvpnPaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $openvpn) {
        $cmd = Get-Command openvpn.exe -ErrorAction SilentlyContinue
        if ($cmd) { $openvpn = $cmd.Source }
    }
    if (-not $openvpn) {
        throw "OpenVPN executable not found. Install OpenVPN or provide a TLS-Auth key at: $targetPath"
    }

    $result = & $openvpn --genkey secret $targetPath 2>&1
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $targetPath)) {
        throw "Failed to generate TLS-Auth key at '$targetPath': $result"
    }

    Write-Log "TLS-Auth key generated: $targetPath" -Level Success
    return $targetPath
}

function Initialize-CRL {
    [CmdletBinding()]
    param()

    Write-Log "Initializing Certificate Revocation List..." -Level Info
    
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $crlPath = Join-Path $Global:OVPN_CONFIG.CertPath "crl"
    $crlFile = Join-Path $crlPath "crl.pem"
    $configPath = Join-Path $caPath "openssl.cnf"
    
    $caPass = Get-CAPassphrase
    $passFile = Join-Path $env:TEMP "ca.tmp"
    $caPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
    
    try {
        $opensslArgs = @(
            "ca"
            "-config", $configPath
            "-gencrl"
            "-passin", "file:$passFile"
            "-out", $crlFile
        )
        Invoke-OpenSSL -Arguments $opensslArgs
        
        Write-Log "CRL initialized: $crlFile" -Level Success
    }
    finally {
        if (Test-Path $passFile) {
            Remove-Item $passFile -Force
        }
    }
}

function Update-CRL {
    [CmdletBinding()]
    param(
        [string]$ClientName,
        [string]$SerialNumber
    )

    Write-Log "Updating Certificate Revocation List..." -Level Info
    
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $crlPath = Join-Path $Global:OVPN_CONFIG.CertPath "crl"
    $crlFile = Join-Path $crlPath "crl.pem"
    $configPath = Join-Path $caPath "openssl.cnf"
    $clientCert = Join-Path $Global:OVPN_CONFIG.CertPath "clients\$ClientName\$ClientName.crt"
    
    # Ensure CRL directory exists
    if (-not (Test-Path $crlPath)) {
        New-Item -Path $crlPath -ItemType Directory -Force | Out-Null
    }
    
    $caPass = Get-CAPassphrase
    $passFile = Join-Path $env:TEMP "ca.tmp"
    $caPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
    
    try {
        # Revoke the certificate using OpenSSL
        if (Test-Path $clientCert) {
            Write-Log "Revoking certificate: $clientCert" -Level Info
            $revokeArgs = @(
                "ca"
                "-config", $configPath
                "-revoke", $clientCert
                "-passin", "file:$passFile"
            )
            Invoke-OpenSSL -Arguments $revokeArgs
        }
        
        # Generate new CRL
        Write-Log "Generating CRL file..." -Level Info
        $gencrlArgs = @(
            "ca"
            "-config", $configPath
            "-gencrl"
            "-passin", "file:$passFile"
            "-out", $crlFile
        )
        Invoke-OpenSSL -Arguments $gencrlArgs
        
        # Copy CRL to OpenVPN config directory for server access
        $serverCrlPath = Join-Path $Global:OVPN_CONFIG.ConfigPath "crl.pem"
        Copy-Item -Path $crlFile -Destination $serverCrlPath -Force
        
        Write-Log "CRL updated successfully: $crlFile" -Level Success
        Write-Log "CRL deployed to server: $serverCrlPath" -Level Success
    }
    catch {
        Write-Log "Failed to update CRL: $_" -Level Error
        throw
    }
    finally {
        if (Test-Path $passFile) {
            Remove-Item $passFile -Force
        }
    }
}

function New-CRL {
    <#
    .SYNOPSIS
    Regenerates Certificate Revocation List from current database state
    
    .DESCRIPTION
    Generates fresh CRL based on all revoked certificates in database.
    Safe to run at any time - creates empty CRL if no certificates revoked.
    #>
    [CmdletBinding()]
    param()

    Write-Host "`n=== Certificate Revocation List Generation ===" -ForegroundColor Cyan
    Write-Host "Regenerating CRL from database..." -ForegroundColor Yellow
    
    try {
        Import-Module PSSQLite -ErrorAction Stop
        
        # Ensure openssl.cnf exists
        $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
        $configPath = Join-Path $caPath "openssl.cnf"
        
        if (-not (Test-Path $configPath)) {
            Write-Host "OpenSSL configuration missing, regenerating..." -ForegroundColor Yellow
            Restore-OpenSSLConfig
        }
        
        # Get all revoked clients
        $revokedClients = Invoke-SqliteQuery -DataSource $Global:OVPN_CONFIG.DatabasePath `
            -Query "SELECT client_name, serial_number FROM clients WHERE is_revoked = 1;"
        
        if ($revokedClients) {
            Write-Host "Found $($revokedClients.Count) revoked certificate(s)" -ForegroundColor Yellow
            
            # Revoke each certificate in OpenSSL CA
            foreach ($client in $revokedClients) {
                $clientName = $client.client_name
                $clientCert = Join-Path $Global:OVPN_CONFIG.CertPath "clients\$clientName\$clientName.crt"
                
                if (Test-Path $clientCert) {
                    Write-Host "  Processing: $clientName" -ForegroundColor Gray
                    
                    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
                    $configPath = Join-Path $caPath "openssl.cnf"
                    
                    $caPass = Get-CAPassphrase
                    $passFile = Join-Path $env:TEMP "ca.tmp"
                    $caPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
                    
                    try {
                        # Try to revoke (may already be revoked, that's OK)
                        $revokeArgs = @(
                            "ca"
                            "-config", $configPath
                            "-revoke", $clientCert
                            "-passin", "file:$passFile"
                        )
                        Invoke-OpenSSL -Arguments $revokeArgs 2>&1
                        # Ignore "already revoked" errors
                    }
                    catch {
                        # Certificate might already be in index.txt as revoked, continue
                    }
                    finally {
                        if (Test-Path $passFile) {
                            Remove-Item $passFile -Force
                        }
                    }
                }
            }
        }
        else {
            Write-Host "No revoked certificates found - generating empty CRL" -ForegroundColor Gray
        }
        
        # Generate the CRL file
        $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
        $crlPath = Join-Path $Global:OVPN_CONFIG.CertPath "crl"
        $crlFile = Join-Path $crlPath "crl.pem"
        $configPath = Join-Path $caPath "openssl.cnf"
        
        # Ensure CRL directory exists
        if (-not (Test-Path $crlPath)) {
            New-Item -Path $crlPath -ItemType Directory -Force | Out-Null
        }
        
        $caPass = Get-CAPassphrase
        $passFile = Join-Path $env:TEMP "ca.tmp"
        $caPass | Out-File -FilePath $passFile -Encoding utf8 -NoNewline
        
        try {
            $gencrlArgs = @(
                "ca"
                "-config", $configPath
                "-gencrl"
                "-passin", "file:$passFile"
                "-out", $crlFile
            )
            Invoke-OpenSSL -Arguments $gencrlArgs
            
            # Deploy to server config directory
            $serverCrlPath = Join-Path $Global:OVPN_CONFIG.ConfigPath "crl.pem"
            Copy-Item -Path $crlFile -Destination $serverCrlPath -Force
            
            Write-Host "`n[SUCCESS] CRL generated successfully" -ForegroundColor Green
            Write-Host "  CRL Location: $crlFile" -ForegroundColor Gray
            Write-Host "  Server CRL: $serverCrlPath" -ForegroundColor Gray
            
            if ($revokedClients) {
                Write-Host "  Revoked Count: $($revokedClients.Count)" -ForegroundColor Gray
            }
        }
        finally {
            if (Test-Path $passFile) {
                Remove-Item $passFile -Force
            }
        }
    }
    catch {
        Write-Host "[ERROR] Failed to generate CRL: $_" -ForegroundColor Red
        throw
    }
}

function Get-CAPassphrase {
    [CmdletBinding()]
    param()

    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $passFile = Join-Path $caPath "ca.pass"
    
    if (Test-Path $passFile) {
        $rawContent = Get-Content $passFile -Raw
        $rawContent = if ($null -ne $rawContent) { $rawContent.Trim() } else { "" }

        if (-not $rawContent) {
            throw "CA passphrase file is empty: $passFile"
        }

        # Prefer DPAPI-encrypted format; fall back to plaintext if legacy file
        try {
            $securePassword = $rawContent | ConvertTo-SecureString -ErrorAction Stop
            $plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
                [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
            )
            if ($plainPass) {
                return $plainPass
            }
        }
        catch {
            # Likely stored as plaintext from older versions
            if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
                Write-Log "CA passphrase appears to be stored in plaintext. Using as-is." -Level Warning
            }
        }

        return $rawContent
    }
    
    # Prompt interactively
    $caPass = Read-Host -AsSecureString "Enter CA passphrase"
    $plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($caPass)
    )
    return $plainPass
}


function Restore-OpenSSLConfig {
    <#
    .SYNOPSIS
    Regenerates openssl.cnf configuration file if missing
    #>
    [CmdletBinding()]
    param()

    Write-Log "Restoring OpenSSL configuration..." -Level Info
    
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $hostname = if (Get-Command Get-ServerHostname -ErrorAction SilentlyContinue) { 
        Get-ServerHostname 
    } else { 
        $env:COMPUTERNAME 
    }
    
    if (-not (Test-Path $caPath)) {
        New-Item -Path $caPath -ItemType Directory -Force | Out-Null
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
    
    $caConfig = @"
$providerConfig
[ ca ]
default_ca = CA_default

[ CA_default ]
dir              = $($caPath -replace '\\','\\\\')
database         = `$dir/index.txt
serial           = `$dir/serial
new_certs_dir    = `$dir/issued
certificate      = `$dir/ca.crt
private_key      = `$dir/ca.key
default_md       = sha256
default_days     = 365
default_crl_days = 30
policy           = policy_anything

[ policy_anything ]
countryName            = optional
stateOrProvinceName    = optional
localityName           = optional
organizationName       = optional
organizationalUnitName = optional
commonName             = supplied
emailAddress           = optional

[ req ]
default_bits       = 4096
default_keyfile    = ca.key
default_md         = sha256
distinguished_name = req_distinguished_name
x509_extensions    = v3_ca
string_mask        = utf8only

[ req_distinguished_name ]
countryName                     = Country Name (2 letter code)
countryName_default             = US
stateOrProvinceName             = State or Province Name
stateOrProvinceName_default     = State
localityName                    = Locality Name
localityName_default            = City
organizationName                = Organization Name
organizationName_default        = OpenVPN-CA
organizationalUnitName          = Organizational Unit Name
organizationalUnitName_default  = VPN-Services
commonName                      = Common Name
commonName_default              = OpenVPN-CA-$hostname
emailAddress                    = Email Address

[ v3_ca ]
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints       = critical, CA:true
keyUsage               = critical, digitalSignature, cRLSign, keyCertSign

[ server ]
basicConstraints       = CA:FALSE
nsCertType             = server
nsComment              = "OpenVPN Server Certificate"
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid,issuer:always
extendedKeyUsage       = serverAuth
keyUsage               = digitalSignature, keyEncipherment

[ client ]
basicConstraints       = CA:FALSE
nsCertType             = client
nsComment              = "OpenVPN Client Certificate"
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid,issuer:always
extendedKeyUsage       = clientAuth
keyUsage               = digitalSignature
"@

    $configPath = Join-Path $caPath "openssl.cnf"
    $caConfig | Out-File -FilePath $configPath -Encoding utf8
    
    Write-Log "OpenSSL configuration restored: $configPath" -Level Success
}
function Invoke-OpenSSL {
    [CmdletBinding()]
    param(
        [string[]]$Arguments
    )

    if (-not $Global:OPENSSL_PATH) {
        throw "OpenSSL not found. Please install OpenVPN first."
    }
    
    Write-Log "OpenSSL: $($Arguments -join ' ')" -Level Debug
    
    $result = & $Global:OPENSSL_PATH $Arguments 2>&1
    
    if ($LASTEXITCODE -ne 0) {
        throw "OpenSSL command failed: $result"
    }
    
    return $result
}

function Get-CertificateInfo {
    [CmdletBinding()]
    param(
        [string]$CertPath
    )

    $opensslArgs = @(
        "x509"
        "-in", $CertPath
        "-noout"
        "-subject"
        "-dates"
    )
    
    $output = Invoke-OpenSSL -Arguments $opensslArgs
    
    $info = @{
        Subject = ($output | Where-Object { $_ -match "subject=" }) -replace "subject=", ""
        NotBefore = ($output | Where-Object { $_ -match "notBefore=" }) -replace "notBefore=", ""
        NotAfter = ($output | Where-Object { $_ -match "notAfter=" }) -replace "notAfter=", ""
    }
    
    return [PSCustomObject]$info
}

Export-ModuleMember -Function Initialize-CA, New-ServerCertificate, Ensure-TLSAuthKey, Initialize-CRL, Update-CRL, New-CRL, Get-CAPassphrase, Restore-OpenSSLConfig, Invoke-OpenSSL, Get-CertificateInfo
