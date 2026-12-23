# Disables Defender and SmartScreen (idempotent). Manual use: turn off Tamper Protection first.
param([switch]$SafeMode)

. (Join-Path $PSScriptRoot 'common.ps1')
Write-Log "disable-defender: start (SafeMode=$SafeMode)"

# Tamper Protection off (4); only works in Safe Mode
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows Defender\Features' 'TamperProtection' 4 | Out-Null

$pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'
Set-Reg $pol 'DisableAntiSpyware'           1 | Out-Null
Set-Reg $pol 'DisableRoutinelyTakingAction' 1 | Out-Null
Set-Reg $pol 'ServiceKeepAlive'             0 | Out-Null
Set-Reg "$pol\Real-Time Protection" 'DisableRealtimeMonitoring'  1 | Out-Null
Set-Reg "$pol\Real-Time Protection" 'DisableBehaviorMonitoring'  1 | Out-Null
Set-Reg "$pol\Real-Time Protection" 'DisableOnAccessProtection'  1 | Out-Null
Set-Reg "$pol\Real-Time Protection" 'DisableScanOnRealtimeEnable' 1 | Out-Null
Set-Reg "$pol\Real-Time Protection" 'DisableIOAVProtection'      1 | Out-Null
Set-Reg "$pol\Spynet" 'SpynetReporting'      0 | Out-Null
Set-Reg "$pol\Spynet" 'SubmitSamplesConsent' 2 | Out-Null
Set-Reg "$pol\Signature Updates" 'DisableUpdateOnStartupWithoutEngine' 1 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications' 'DisableNotifications' 1 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\MRT' 'DontOfferThroughWUAU' 1 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\MRT' 'DontReportInfectionInformation' 1 | Out-Null

# Live settings, if Defender runs and Tamper Protection is off
if (-not $SafeMode -and (Get-Command Set-MpPreference -ErrorAction SilentlyContinue)) {
    try {
        Set-MpPreference -DisableRealtimeMonitoring $true -DisableBehaviorMonitoring $true `
            -DisableIOAVProtection $true -DisableScriptScanning $true -DisableBlockAtFirstSeen $true `
            -MAPSReporting Disabled -SubmitSamplesConsent NeverSend -ErrorAction Stop
        Write-Log 'Set-MpPreference applied'
    } catch {
        Write-Log "Set-MpPreference not applied (Defender not running or Tamper Protection on): $($_.Exception.Message)"
    }
}

# Services and drivers: the part that matters
$svcRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services'
foreach ($s in 'WinDefend', 'WdNisSvc', 'WdNisDrv', 'WdFilter', 'WdBoot', 'Sense') {
    if (Test-Path "$svcRoot\$s") {
        if (Set-Reg "$svcRoot\$s" 'Start' 4) { Write-Log "service $s -> disabled" }
    }
}

if (-not $SafeMode) { Get-ScheduledTask -TaskPath '\Microsoft\Windows\Windows Defender\' -ErrorAction SilentlyContinue |
    ForEach-Object {
        try { $_ | Disable-ScheduledTask -ErrorAction Stop | Out-Null; Write-Log "task $($_.TaskName) -> disabled" }
        catch { Write-Log "task $($_.TaskName) not disabled: $($_.Exception.Message)" 'WARN' }
    } }

Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen' 0 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' 'SmartScreenEnabled' 'Off' 'String' | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\MicrosoftEdge\PhishingFilter' 'EnabledV9' 0 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'SmartScreenEnabled' 0 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WTDS\Components' 'ServiceEnabled' 0 | Out-Null

Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'SecurityHealth' -ErrorAction SilentlyContinue

Write-Log 'disable-defender: done (takes full effect after reboot)' 'OK'
