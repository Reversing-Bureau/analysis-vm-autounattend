# First logon: tweaks, update task, Safe Mode boot.

. (Join-Path $PSScriptRoot 'common.ps1')
Start-Transcript -Path (Join-Path $FP.LogDir 'setup-transcript.log') -Append | Out-Null
Write-Log "setup: start as $env:USERNAME"

if (-not (Test-Path (Join-Path $FP.LogDir 'unattend.log')) -or
    -not (Select-String -Path (Join-Path $FP.LogDir 'unattend.log') -Pattern 'disable-defender: done' -Quiet)) {
    Write-Log 'Defender stage missing from specialize - running it now' 'WARN'
    & (Join-Path $PSScriptRoot 'disable-defender.ps1')
}

Set-ExecutionPolicy Unrestricted -Scope LocalMachine -Force -ErrorAction SilentlyContinue
Write-Log 'Execution policy: Unrestricted (LocalMachine)'

powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null   # High performance
foreach ($s in 'monitor-timeout-ac', 'standby-timeout-ac', 'hibernate-timeout-ac', 'disk-timeout-ac') {
    powercfg /change $s 0
}
powercfg /hibernate off
Write-Log 'Power settings: sleep/hibernate disabled'

Set-Reg 'HKCU:\Control Panel\Desktop' 'ScreenSaveActive' '0' 'String' | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization' 'NoLockScreen' 1 | Out-Null

$adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
Set-Reg $adv 'HideFileExt' 0 | Out-Null
Set-Reg $adv 'Hidden' 1 | Out-Null
Set-Reg $adv 'ShowSuperHidden' 1 | Out-Null

Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableSoftLanding' 1 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'AllowCortana' 0 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 1 | Out-Null
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 | Out-Null

# Unlimited autologon
Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'AutoLogonCount' -ErrorAction SilentlyContinue

Register-LogonTask -Name $FP.TaskName -Script "$($FP.Root)\4_update.ps1"

# Safe Mode boot: a temporary service runs 3_safemode.ps1 ("start" avoids the 30 s service timeout)
$svcName = 'UnattendSafeMode'
sc.exe delete $svcName 2>$null | Out-Null
$bin = "cmd.exe /c start `"`" powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$($FP.Root)\3_safemode.ps1`""
New-Service -Name $svcName -BinaryPathName $bin -StartupType Automatic -DisplayName 'Unattend Safe Mode stage' | Out-Null
New-Item -Path "HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\Minimal\$svcName" -Value 'Service' -Force | Out-Null
bcdedit.exe /set '{current}' safeboot minimal | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Log "bcdedit safeboot failed (exit $LASTEXITCODE) - Defender may stay active" 'ERROR' }
else { Write-Log 'Next boot: Safe Mode (Defender removal), then back to normal mode automatically' }

Write-Log 'setup: done - rebooting; update loop continues after the Safe Mode round trip' 'OK'
Stop-Transcript | Out-Null
Restart-Computer -Force
