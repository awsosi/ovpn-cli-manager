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
    $caConfig = @"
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
        
        # Set restrictive permissions on passphrase file
        # Allow only SYSTEM and Administrators to read
        try {
            $acl = Get-Acl $passFile
            # Disable inheritance
            $acl.SetAccessRuleProtection($true, $false)
            # Remove all existing rules
            $acl.Access | ForEach-Object { $acl.RemoveAccessRule($_) | Out-Null }
            
            # Use SIDs for international compatibility
            # S-1-5-18 = SYSTEM
            $systemSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-18")
            $systemRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $systemSid, "FullControl", "Allow"
            )
            $acl.AddAccessRule($systemRule)
            
            # S-1-5-32-544 = Administrators (BUILTIN\Administrators)
            $adminSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")
            $adminRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $adminSid, "FullControl", "Allow"
            )
            $acl.AddAccessRule($adminRule)
            
            Set-Acl -Path $passFile -AclObject $acl
            Write-Log "CA passphrase saved with restricted permissions: $passFile" -Level Warning
        }
        catch {
            Write-Log "Warning: Could not set restrictive permissions on passphrase file: $_" -Level Warning
            Write-Log "CA passphrase saved to: $passFile (KEEP SECURE!)" -Level Warning
        }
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



function New-MachineCAPassphrase {
    <#
    .SYNOPSIS
    Creates a machine-level DPAPI encrypted CA passphrase file
    
    .DESCRIPTION
    This function reads the user-level CA passphrase and creates a machine-level
    DPAPI encrypted version that can be decrypted by any account on the machine,
    including SYSTEM. This is required for scheduled tasks running as SYSTEM.
    
    .EXAMPLE
    New-MachineCAPassphrase
    #>
    [CmdletBinding()]
    param()
    
    Write-Host "`n=== Creating Machine-Level CA Passphrase ===" -ForegroundColor Cyan
    Write-Host "This enables scheduled tasks running as SYSTEM to access the CA passphrase`n" -ForegroundColor Yellow
    
    # Check if running as Administrator
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        throw "This command requires Administrator privileges"
    }
    
    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $passFile = Join-Path $caPath "ca.pass"
    $machinePassFile = Join-Path $caPath "ca.pass.machine"
    
    # Check if user-level passphrase exists
    if (-not (Test-Path $passFile)) {
        throw "User-level CA passphrase file not found at: $passFile"
    }
    
    try {
        # Get the passphrase (this will use the user-level file)
        Write-Host "Reading user-level CA passphrase..." -ForegroundColor Cyan
        $plainPass = Get-CAPassphrase
        
        # Encrypt using machine-level DPAPI
        Write-Host "Encrypting with machine-level DPAPI..." -ForegroundColor Cyan
        Add-Type -AssemblyName System.Security
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($plainPass)
        $encryptedBytes = [System.Security.Cryptography.ProtectedData]::Protect(
            $bytes,
            $null,
            [System.Security.Cryptography.DataProtectionScope]::LocalMachine
        )
        $encryptedBase64 = [Convert]::ToBase64String($encryptedBytes)
        
        # Save the machine-level encrypted passphrase
        $encryptedBase64 | Out-File -FilePath $machinePassFile -Encoding utf8 -NoNewline
        
        # Set restrictive permissions on the machine passphrase file
        Write-Host "Setting restrictive permissions..." -ForegroundColor Cyan
        try {
            $acl = Get-Acl $machinePassFile
            $acl.SetAccessRuleProtection($true, $false)
            $acl.Access | ForEach-Object { $acl.RemoveAccessRule($_) | Out-Null }
            
            # Use SIDs instead of names for international compatibility
            # S-1-5-18 = SYSTEM
            $systemSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-18")
            $systemRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $systemSid, "FullControl", "Allow"
            )
            $acl.AddAccessRule($systemRule)
            
            # S-1-5-32-544 = Administrators (BUILTIN\Administrators)
            $adminSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")
            $adminRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $adminSid, "FullControl", "Allow"
            )
            $acl.AddAccessRule($adminRule)
            
            Set-Acl -Path $machinePassFile -AclObject $acl
            Write-Host "  [OK] Permissions set (SYSTEM + Administrators only)" -ForegroundColor Green
        }
        catch {
            Write-Warning "Could not set restrictive permissions: $_"
            Write-Host "  File created but permissions may need manual adjustment" -ForegroundColor Yellow
        }
        
        Write-Host "`n[SUCCESS] Machine-level CA passphrase created!" -ForegroundColor Green
        Write-Host "`nFile Locations:" -ForegroundColor Cyan
        Write-Host "  User-level:    $passFile" -ForegroundColor Gray
        Write-Host "  Machine-level: $machinePassFile" -ForegroundColor Gray
        Write-Host "`nSecurity:" -ForegroundColor Cyan
        Write-Host "  User-level:    Encrypted with user DPAPI (your account only)" -ForegroundColor Gray
        Write-Host "  Machine-level: Encrypted with machine DPAPI (any account on this machine)" -ForegroundColor Gray
        Write-Host "`nScheduled tasks running as SYSTEM can now access the CA passphrase" -ForegroundColor Green
    }
    catch {
        Write-Host "[ERROR] Failed to create machine-level passphrase: $_" -ForegroundColor Red
        throw
    }
}

function Get-CAPassphrase {
    [CmdletBinding()]
    param()

    $caPath = Join-Path $Global:OVPN_CONFIG.CertPath "ca"
    $passFile = Join-Path $caPath "ca.pass"
    $machinePassFile = Join-Path $caPath "ca.pass.machine"
    
    # Determine if running as SYSTEM
    $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $isSystem = $currentUser -match 'SYSTEM$'
    
    # If running as SYSTEM, try machine-level DPAPI file first
    if ($isSystem -and (Test-Path $machinePassFile)) {
        try {
            Write-Verbose "Running as SYSTEM, using machine-level DPAPI file"
            $encryptedBase64 = (Get-Content $machinePassFile -Raw).Trim()
            
            # Decrypt using machine-level DPAPI
            Add-Type -AssemblyName System.Security
            $encryptedBytes = [Convert]::FromBase64String($encryptedBase64)
            $decryptedBytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
                $encryptedBytes,
                $null,
                [System.Security.Cryptography.DataProtectionScope]::LocalMachine
            )
            $plainPass = [System.Text.Encoding]::UTF8.GetString($decryptedBytes)
            return $plainPass
        }
        catch {
            Write-Warning "Failed to decrypt machine-level passphrase: $_"
            # Fall through to try other methods
        }
    }
    
    # Try user-level DPAPI file
    if (Test-Path $passFile) {
        try {
            # Read the password file
            $passwordContent = (Get-Content $passFile -Raw).Trim()
            
            # Check if it looks like DPAPI encrypted data (starts with specific pattern)
            if ($passwordContent -match '^76492d1116743f0423413b16050a5345') {
                # This is DPAPI encrypted - try to decrypt
                try {
                    $securePassword = $passwordContent | ConvertTo-SecureString -ErrorAction Stop
                    $plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
                        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
                    )
                    return $plainPass
                }
                catch {
                    # DPAPI decryption failed (likely running as different user/SYSTEM)
                    if ($isSystem) {
                        throw "Cannot decrypt user-level CA passphrase as SYSTEM. Run: pwsh .\ovpn-mgmt.ps1 ca create-machine-passphrase"
                    } else {
                        throw "Cannot decrypt CA passphrase - it was encrypted by a different user account."
                    }
                }
            }
            else {
                # Assume it's plain text
                return $passwordContent
            }
        }
        catch {
            Write-Error "Failed to read CA passphrase: $_"
            throw
        }
    }
    
    # No passphrase file found
    if ($isSystem) {
        throw "CA passphrase file not found. Machine-level passphrase must be created first."
    }
    
    # Prompt interactively if file doesn't exist and not running as SYSTEM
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
    
    $caConfig = @"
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

Export-ModuleMember -Function Initialize-CA, New-ServerCertificate, Initialize-CRL, Update-CRL, New-CRL, New-MachineCAPassphrase, Get-CAPassphrase, Restore-OpenSSLConfig, Invoke-OpenSSL, Get-CertificateInfo