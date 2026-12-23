# Hidden, at every logon: message box once FLARE-VM has finished.
# Done = fresh failed_packages.txt + "Install Complete!" in log.txt (both written by installer.vm at the end).

. (Join-Path $PSScriptRoot 'common.ps1')
if (-not (Test-NormalBoot)) { exit }

$startFile = Join-Path $FP.StateDir 'flare.started'
if (-not (Test-Path $startFile)) { exit }
$started = [datetime](Get-Content $startFile -Raw).Trim()
Write-Log "flare-done: watching (install started $started)"

function Get-VmCommonDir {
    $d = [Environment]::GetEnvironmentVariable('VM_COMMON_DIR', 'Machine')
    if (-not $d) { $d = Join-Path $env:ProgramData '_VM' }
    $d
}

function Show-Box([string]$Text, [int]$Icon) {
    # 0x40000 = topmost
    (New-Object -ComObject WScript.Shell).Popup($Text, 0, 'FLARE-VM installation', $Icon + 0x40000) | Out-Null
}

$timeout = $started.AddHours($FP.FlareTimeoutHours)
$quiet = 0
while ($true) {
    $dir    = Get-VmCommonDir
    $failed = Join-Path $dir 'failed_packages.txt'
    $log    = Join-Path $dir 'log.txt'

    $done = (Test-Path $failed) -and ((Get-Item $failed).LastWriteTime -ge $started) -and
            (Test-Path $log) -and (Select-String -Path $log -Pattern 'Install Complete!' -SimpleMatch -Quiet)

    if ($done) {
        # Wait for Chocolatey to be idle twice in a row
        if (Get-Process choco -ErrorAction SilentlyContinue) { $quiet = 0 } else { $quiet++ }
        if ($quiet -ge 2) { break }
    } elseif ((Get-Date) -gt $timeout) {
        Write-Log "flare-done: no completion after $($FP.FlareTimeoutHours) h" 'ERROR'
        Unregister-ScheduledTask -TaskName $FP.FlareDoneTask -Confirm:$false -ErrorAction SilentlyContinue
        Show-Box ("FLARE-VM has NOT signalled completion after $($FP.FlareTimeoutHours) hours.`n`n" +
                  "Check:`n  $log`n  C:\ProgramData\chocolatey\logs\chocolatey.log`n" +
                  "  $env:LOCALAPPDATA\Boxstarter\boxstarter.log") 0x30
        exit
    }
    Start-Sleep -Seconds 30
}

$failedList = @(Get-Content $failed -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
Unregister-ScheduledTask -TaskName $FP.FlareDoneTask -Confirm:$false -ErrorAction SilentlyContinue
Set-Content (Join-Path $FP.StateDir 'flare.done') (Get-Date -Format s)

if ($failedList.Count -eq 0) {
    Write-Log 'flare-done: FLARE-VM installation complete, no failed packages' 'OK'
    Show-Box ("FLARE-VM installation is complete.`n`nAll packages installed successfully.`n`n" +
              "You can now further customize the installation and use the VM.`n" +
              "Disconnect the network or attach the adapter to an internal network before analyzing malware.") 0x40
} else {
    Write-Log "flare-done: complete, $($failedList.Count) failed package(s): $($failedList -join ', ')" 'WARN'
    Show-Box ("FLARE-VM installation is complete, but $($failedList.Count) package(s) failed:`n`n  " +
              ($failedList -join "`n  ") + "`n`nDetails: $log`n`n" +
              "You can retry them with 'choco install <name> -y', further customize the installation and use the VM.`n" +
              "Disconnect the network or attach the adapter to an internal network before analyzing malware.") 0x30
}
