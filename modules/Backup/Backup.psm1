################################################################################
# modules/Backup/Backup.psm1
# Backup and Restore Functionality
################################################################################

function Invoke-Backup {
    [CmdletBinding()]
    param(
        [string]$Description = "Manual backup"
    )

    Write-Host "`nCreating backup..." -ForegroundColor Cyan
    
    $backupDir = $Global:OVPN_CONFIG.BackupPath
    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $backupName = "backup-$timestamp"
    $backupPath = Join-Path $backupDir $backupName
    
    try {
        # Create backup directory
        New-Item -Path $backupPath -ItemType Directory -Force | Out-Null
        
        # Backup PKI
        $pkiBackup = Join-Path $backupPath "pki"
        Copy-Item -Path $Global:OVPN_CONFIG.CertPath -Destination $pkiBackup -Recurse -Force
        Write-Host "  [OK] PKI backed up" -ForegroundColor Green
        
        # Backup database
        $dbPath = $Global:OVPN_CONFIG.DatabasePath
        if (Test-Path $dbPath) {
            $dbBackup = Join-Path $backupPath "database"
            New-Item -Path $dbBackup -ItemType Directory -Force | Out-Null
            Copy-Item -Path $dbPath -Destination $dbBackup -Force
            Write-Host "  [OK] Database backed up" -ForegroundColor Green
        }
        
        # Backup server config
        $serverConfig = Join-Path $Global:OVPN_CONFIG.ConfigPath "server.ovpn"
        if (Test-Path $serverConfig) {
            $configBackup = Join-Path $backupPath "config"
            New-Item -Path $configBackup -ItemType Directory -Force | Out-Null
            Copy-Item -Path $serverConfig -Destination $configBackup -Force
            Write-Host "  [OK] Server config backed up" -ForegroundColor Green
        }
        
        # Backup profiles
        $profilesPath = Join-Path $Global:OVPN_CONFIG.BasePath "profiles"
        if (Test-Path $profilesPath) {
            $profilesBackup = Join-Path $backupPath "profiles"
            Copy-Item -Path $profilesPath -Destination $profilesBackup -Recurse -Force
            Write-Host "  [OK] Client profiles backed up" -ForegroundColor Green
        }
        
        # Create backup manifest
        $manifest = @{
            Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Description = $Description
            Version = $Global:OVPN_CONFIG.Version
            BackupPath = $backupPath
        }
        
        $manifestJson = $manifest | ConvertTo-Json
        $manifestPath = Join-Path $backupPath "manifest.json"
        $manifestJson | Out-File -FilePath $manifestPath -Encoding UTF8
        
        Write-Host "`n[SUCCESS] Backup created: $backupPath" -ForegroundColor Green
        Write-Host "Description: $Description" -ForegroundColor Gray
        
        # Keep only last 10 backups
        Limit-BackupCount -MaxBackups 10
        
        return $backupPath
    }
    catch {
        Write-Host "[ERROR] Backup failed: $_" -ForegroundColor Red
        throw
    }
}

function Limit-BackupCount {
    [CmdletBinding()]
    param(
        [int]$MaxBackups = 10
    )

    $backupDir = $Global:OVPN_CONFIG.BackupPath
    $backups = Get-ChildItem -Path $backupDir -Directory | 
               Where-Object { $_.Name -match '^backup-\d{8}-\d{6}$' } |
               Sort-Object Name -Descending
    
    if ($backups.Count -gt $MaxBackups) {
        $toRemove = $backups | Select-Object -Skip $MaxBackups
        foreach ($backup in $toRemove) {
            Remove-Item -Path $backup.FullName -Recurse -Force
            Write-Host "  [INFO] Removed old backup: $($backup.Name)" -ForegroundColor Gray
        }
    }
}

function Show-Backups {
    [CmdletBinding()]
    param()

    $backupDir = $Global:OVPN_CONFIG.BackupPath
    
    if (-not (Test-Path $backupDir)) {
        Write-Host "`nNo backups found." -ForegroundColor Yellow
        return
    }
    
    $backups = Get-ChildItem -Path $backupDir -Directory | 
               Where-Object { $_.Name -match '^backup-\d{8}-\d{6}$' } |
               Sort-Object Name -Descending
    
    if ($backups.Count -eq 0) {
        Write-Host "`nNo backups found." -ForegroundColor Yellow
        return
    }
    
    Write-Host "`n$('='*80)" -ForegroundColor Cyan
    Write-Host "AVAILABLE BACKUPS" -ForegroundColor Cyan
    Write-Host "$('='*80)" -ForegroundColor Cyan
    Write-Host ("{0,-25} {1,-20} {2,-20}" -f "Backup Name", "Date", "Size") -ForegroundColor Yellow
    Write-Host "$('-'*80)" -ForegroundColor Gray
    
    foreach ($backup in $backups) {
        $manifestPath = Join-Path $backup.FullName "manifest.json"
        $description = ""
        
        if (Test-Path $manifestPath) {
            try {
                $manifest = Get-Content $manifestPath | ConvertFrom-Json
                $description = $manifest.Description
            }
            catch {
                $description = "N/A"
            }
        }
        
        $size = (Get-ChildItem -Path $backup.FullName -Recurse | Measure-Object -Property Length -Sum).Sum
        $sizeMB = [math]::Round($size / 1MB, 2)
        
        Write-Host ("{0,-25} {1,-20} {2,-10}" -f $backup.Name, $backup.CreationTime.ToString("yyyy-MM-dd HH:mm"), "$sizeMB MB")
        if ($description) {
            Write-Host ("  Description: {0}" -f $description) -ForegroundColor Gray
        }
    }
    
    Write-Host "$('='*80)`n" -ForegroundColor Cyan
}

Export-ModuleMember -Function Invoke-Backup, Show-Backups, Limit-BackupCount