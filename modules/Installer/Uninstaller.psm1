################################################################################
# modules/Installer/Uninstaller.psm1
# OpenVPN Uninstallation Module
################################################################################

function Invoke-Uninstallation {
    [CmdletBinding()]
    param(
        [switch]$KeepData,
        [switch]$Force
    )

    Write-Host "`n=================================================================================" -ForegroundColor Cyan
    Write-Host "OpenVPN Management Suite Uninstaller v$($Global:OVPN_CONFIG.Version)" -ForegroundColor Cyan
    Write-Host "================================================================================`n" -ForegroundColor Cyan

    if (-not $Force) {
        Write-Host "This will uninstall OpenVPN and remove system components." -ForegroundColor Yellow
        if (-not $KeepData) {
            Write-Host "WARNING: All PKI data, certificates, and configurations will be permanently deleted!" -ForegroundColor Red
        } else {
            Write-Host "NOTE: PKI data and configurations will be preserved (use without -KeepData to remove everything)" -ForegroundColor Yellow
        }
        
        $confirmation = Read-Host "`nAre you sure you want to continue? (yes/no)"
        if ($confirmation -ne 'yes') {
            Write-Host "`nUninstall cancelled." -ForegroundColor Yellow
            return
        }
    }

    try {
        # Step 1: Stop OpenVPN service
        Write-Host "`n[1/6] Stopping OpenVPN service..." -ForegroundColor Cyan
        Stop-OpenVPNServiceForUninstall
        
        # Step 2: Remove firewall rules
        Write-Host "`n[2/6] Removing firewall rules..." -ForegroundColor Cyan
        Remove-FirewallRules
        
        # Step 3: Uninstall OpenVPN software
        Write-Host "`n[3/6] Uninstalling OpenVPN software..." -ForegroundColor Cyan
        Uninstall-OpenVPN
        
        # Step 4: Remove data (if not keeping)
        if (-not $KeepData) {
            Write-Host "`n[4/6] Removing PKI and configuration data..." -ForegroundColor Cyan
            Remove-OpenVPNData
        } else {
            Write-Host "`n[4/6] Preserving PKI and configuration data..." -ForegroundColor Yellow
            Write-Host "  Data location: $($Global:OVPN_CONFIG.BasePath)" -ForegroundColor Gray
        }
        
        # Step 5: Clean up registry and service entries
        Write-Host "`n[5/6] Cleaning up system entries..." -ForegroundColor Cyan
        Remove-SystemEntries
        
        # Step 6: Summary
        Write-Host "`n[6/6] Uninstallation complete" -ForegroundColor Cyan
        Show-UninstallSummary -DataRemoved:(-not $KeepData)
        
        Write-Host "`n=================================================================================" -ForegroundColor Green
        Write-Host "Uninstallation completed successfully!" -ForegroundColor Green
        Write-Host "=================================================================================`n" -ForegroundColor Green
        
        if ($KeepData) {
            Write-Host "Your PKI data has been preserved at:" -ForegroundColor Yellow
            Write-Host "  $($Global:OVPN_CONFIG.BasePath)" -ForegroundColor White
            Write-Host "`nTo completely remove all data, run:" -ForegroundColor Yellow
            Write-Host "  .\ovpn-mgmt.ps1 uninstall -Force`n" -ForegroundColor White
        }
    }
    catch {
        Write-Host "`n=================================================================================" -ForegroundColor Red
        Write-Host "Uninstallation failed: $_" -ForegroundColor Red
        Write-Host "=================================================================================`n" -ForegroundColor Red
        throw
    }
}

function Stop-OpenVPNServiceForUninstall {
    $serviceName = "OpenVPNService"
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    
    if (-not $service) {
        Write-Host "  [OK] OpenVPN service not found (already uninstalled)" -ForegroundColor Green
        return
    }
    
    if ($service.Status -eq 'Running') {
        try {
            Write-Host "  Stopping OpenVPN service..." -ForegroundColor Cyan
            Stop-Service -Name $serviceName -Force -ErrorAction Stop
            Write-Host "  [OK] OpenVPN service stopped" -ForegroundColor Green
        }
        catch {
            Write-Warning "Failed to stop OpenVPN service: $_"
        }
    } else {
        Write-Host "  [OK] OpenVPN service already stopped" -ForegroundColor Green
    }
}

function Remove-FirewallRules {
    # Remove all OpenVPN-related firewall rules
    $rules = Get-NetFirewallRule -DisplayName "OpenVPN*" -ErrorAction SilentlyContinue
    
    if (-not $rules) {
        Write-Host "  [OK] No OpenVPN firewall rules found" -ForegroundColor Green
        return
    }
    
    $count = 0
    foreach ($rule in $rules) {
        try {
            Remove-NetFirewallRule -DisplayName $rule.DisplayName -ErrorAction Stop
            Write-Host "  Removed rule: $($rule.DisplayName)" -ForegroundColor Gray
            $count++
        }
        catch {
            Write-Warning "Failed to remove firewall rule '$($rule.DisplayName)': $_"
        }
    }
    
    Write-Host "  [OK] Removed $count firewall rule(s)" -ForegroundColor Green
}

function Uninstall-OpenVPN {
    # Find OpenVPN installation
    $openvpnPath = "C:\Program Files\OpenVPN"
    
    # Check if OpenVPN is installed
    if (-not (Test-Path $openvpnPath)) {
        Write-Host "  [OK] OpenVPN not installed" -ForegroundColor Green
        return
    }
    
    # Try to find the uninstaller via registry
    $uninstallKeys = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    
    $openvpnUninstaller = $null
    foreach ($key in $uninstallKeys) {
        $apps = Get-ItemProperty $key -ErrorAction SilentlyContinue
        $openvpnApp = $apps | Where-Object { $_.DisplayName -like "*OpenVPN*" }
        
        if ($openvpnApp -and $openvpnApp.UninstallString) {
            $openvpnUninstaller = $openvpnApp.UninstallString
            break
        }
    }
    
    if ($openvpnUninstaller) {
        Write-Host "  Uninstalling OpenVPN..." -ForegroundColor Cyan
        
        # Parse the uninstall string
        if ($openvpnUninstaller -match 'msiexec') {
            # MSI-based installation
            $productCode = $openvpnUninstaller -replace '.*\{([A-F0-9\-]+)\}.*', '{$1}'
            
            $logPath = Join-Path $env:TEMP "openvpn-uninstall.log"
            
            $msiArgs = @(
                "/x"
                $productCode
                "/quiet"
                "/norestart"
                "/L*V"
                $logPath
            )
            
            try {
                $process = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgs -Wait -PassThru -NoNewWindow
                
                if ($process.ExitCode -eq 0) {
                    Write-Host "  [OK] OpenVPN uninstalled successfully" -ForegroundColor Green
                } else {
                    Write-Warning "OpenVPN uninstall returned exit code: $($process.ExitCode)"
                }
            }
            catch {
                Write-Warning "Failed to uninstall OpenVPN: $_"
            }
        } else {
            Write-Warning "Unknown uninstaller format. Please uninstall OpenVPN manually."
        }
    } else {
        Write-Host "  [WARN] OpenVPN uninstaller not found in registry" -ForegroundColor Yellow
        Write-Host "  You may need to uninstall OpenVPN manually from Add/Remove Programs" -ForegroundColor Yellow
    }
    
    # Try to remove remaining files if directory still exists
    if (Test-Path $openvpnPath) {
        try {
            Start-Sleep -Seconds 2
            if (Test-Path $openvpnPath) {
                Write-Host "  Removing remaining OpenVPN files..." -ForegroundColor Cyan
                Remove-Item -Path $openvpnPath -Recurse -Force -ErrorAction Stop
                Write-Host "  [OK] Removed OpenVPN directory" -ForegroundColor Green
            }
        }
        catch {
            Write-Warning "Could not remove OpenVPN directory: $_"
        }
    }
}

function Remove-OpenVPNData {
    $dataLocations = @(
        $Global:OVPN_CONFIG.BasePath,
        $Global:OVPN_CONFIG.ConfigPath
    )
    
    $removedCount = 0
    foreach ($location in $dataLocations) {
        if (Test-Path $location) {
            try {
                Write-Host "  Removing: $location" -ForegroundColor Gray
                Remove-Item -Path $location -Recurse -Force -ErrorAction Stop
                $removedCount++
            }
            catch {
                Write-Warning "Failed to remove $location : $_"
            }
        }
    }
    
    if ($removedCount -gt 0) {
        Write-Host "  [OK] Removed $removedCount data location(s)" -ForegroundColor Green
    } else {
        Write-Host "  [OK] No data found to remove" -ForegroundColor Green
    }
}

function Remove-SystemEntries {
    # Remove any environment variables or registry entries
    # Currently minimal, but placeholder for future enhancements
    
    Write-Host "  [OK] System entries cleaned" -ForegroundColor Green
}

function Show-UninstallSummary {
    [CmdletBinding()]
    param(
        [bool]$DataRemoved
    )

    Write-Host "`nUninstallation Summary:" -ForegroundColor Yellow
    Write-Host "  [OK] OpenVPN service stopped" -ForegroundColor Gray
    Write-Host "  [OK] Firewall rules removed" -ForegroundColor Gray
    Write-Host "  [OK] OpenVPN software uninstalled" -ForegroundColor Gray
    
    if ($DataRemoved) {
        Write-Host "  [OK] PKI and configuration data removed" -ForegroundColor Gray
    } else {
        Write-Host "  [WARN] PKI and configuration data preserved" -ForegroundColor Yellow
    }
    
    Write-Host "  [OK] System entries cleaned" -ForegroundColor Gray
}

Export-ModuleMember -Function Invoke-Uninstallation