# Safe Mode (SYSTEM), via the temporary service UnattendSafeMode. Defender is not loaded here.

. (Join-Path $PSScriptRoot 'common.ps1')
Write-Log 'safemode: start'

# First, so a failure cannot trap the VM in Safe Mode
bcdedit.exe /deletevalue '{current}' safeboot | Out-Null
Write-Log "safemode: safeboot flag removed (bcdedit exit $LASTEXITCODE)"

& (Join-Path $PSScriptRoot 'disable-defender.ps1') -SafeMode

Remove-Item 'HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\Minimal\UnattendSafeMode' -Recurse -Force -ErrorAction SilentlyContinue
sc.exe delete UnattendSafeMode | Out-Null
Set-Content (Join-Path $FP.StateDir 'safemode.done') (Get-Date -Format s)

Write-Log 'safemode: done - rebooting to normal mode' 'OK'
shutdown.exe /r /t 5 /f
