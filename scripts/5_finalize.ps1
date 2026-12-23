# Disable Windows Update, verify Defender, start FLARE-VM.

. (Join-Path $PSScriptRoot 'common.ps1')
Start-Transcript -Path (Join-Path $FP.LogDir 'finalize-transcript.log') -Append | Out-Null
$Host.UI.RawUI.WindowTitle = 'Unattend - finalize'
Write-Log 'finalize: start'

Unregister-ScheduledTask -TaskName $FP.TaskName -Confirm:$false -ErrorAction SilentlyContinue

$wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
Set-Reg "$wu\AU" 'NoAutoUpdate' 1 | Out-Null
Set-Reg "$wu\AU" 'AUOptions' 1 | Out-Null
Set-Reg $wu 'ExcludeWUDriversInQualityUpdate' 1 | Out-Null
Set-Reg $wu 'DisableOSUpgrade' 1 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore' 'AutoDownload' 2 | Out-Null
foreach ($s in 'wuauserv', 'UsoSvc', 'DoSvc') {
    try {
        Stop-Service $s -Force -ErrorAction Stop
        Set-Service $s -StartupType Disabled -ErrorAction Stop
        Write-Log "service $s -> stopped + disabled"
    } catch {
        if (Set-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\$s" 'Start' 4) { Write-Log "service $s -> disabled (registry)" }
    }
}
Get-ScheduledTask -TaskPath '\Microsoft\Windows\WindowsUpdate\' -ErrorAction SilentlyContinue |
    Disable-ScheduledTask -ErrorAction SilentlyContinue | Out-Null
Write-Log 'Windows Update disabled' 'OK'

& (Join-Path $PSScriptRoot 'disable-defender.ps1')
$defOk = $true
$svc = Get-Service WinDefend -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -eq 'Running') { $defOk = $false }
try {
    $mp = Get-MpComputerStatus -ErrorAction Stop
    if ($mp.RealTimeProtectionEnabled -or $mp.IsTamperProtected) { $defOk = $false }
    Write-Log "Defender status: RealTime=$($mp.RealTimeProtectionEnabled) Tamper=$($mp.IsTamperProtected)"
} catch {
    Write-Log 'Defender status: not queryable (service not running) - good'
}

if ($defOk) {
    Write-Log 'finalize: done - Defender disabled, starting FLARE-VM' 'OK'
    Stop-Transcript | Out-Null
    & (Join-Path $PSScriptRoot '6_flare.ps1')
    exit
}

# Defender would quarantine the tools: stop here
Write-Log 'Defender still ACTIVE - FLARE-VM not started, see FLARE-NEXT-STEPS.txt' 'ERROR'
$notes = Join-Path ([Environment]::GetFolderPath('Desktop')) 'FLARE-NEXT-STEPS.txt'
@"
Defender is still ACTIVE, so FLARE-VM was not installed.

1. Windows Security > Virus & threat protection > Manage settings > Tamper Protection: Off
2. Elevated PowerShell: C:\Unattend\disable-defender.ps1
3. Reboot and check: Get-Service WinDefend (must be Stopped)
4. Elevated PowerShell: C:\Unattend\6_flare.ps1

Logs: C:\Unattend\logs
"@ | Set-Content -Path $notes -Encoding UTF8
Stop-Transcript | Out-Null
Start-Process notepad.exe $notes
