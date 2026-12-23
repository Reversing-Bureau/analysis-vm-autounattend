# Windows Update loop, run at every logon until nothing is left.

. (Join-Path $PSScriptRoot 'common.ps1')
if (-not (Test-NormalBoot)) { exit }
Start-Transcript -Path (Join-Path $FP.LogDir 'update-transcript.log') -Append | Out-Null
$Host.UI.RawUI.WindowTitle = 'Unattend - Windows Update (do not close)'

$passFile = Join-Path $FP.StateDir 'update-passes.txt'
$pass = 1
if (Test-Path $passFile) { $pass = [int](Get-Content $passFile) + 1 }
Set-Content -Path $passFile -Value $pass
Write-Log "update: pass $pass of max $($FP.MaxUpdatePasses)"

function Invoke-Finalize {
    Stop-Transcript | Out-Null
    & (Join-Path $PSScriptRoot '5_finalize.ps1')
    exit
}

if ($pass -gt $FP.MaxUpdatePasses) {
    Write-Log 'Maximum number of update passes reached - some updates may keep failing. Finalizing anyway.' 'WARN'
    Invoke-Finalize
}

$session = New-Object -ComObject Microsoft.Update.Session
$session.ClientApplicationID = 'Unattend'
$searcher = $session.CreateUpdateSearcher()

# Retry: the network may not be up yet
$result = $null
for ($try = 1; $try -le 5 -and -not $result; $try++) {
    try {
        Write-Log "Searching for updates (attempt $try)..."
        $result = $searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
    } catch {
        Write-Log "Search failed: $($_.Exception.Message)" 'WARN'
        Start-Sleep -Seconds 60
    }
}
if (-not $result) {
    Write-Log 'Windows Update search failed repeatedly - check network. Rebooting to retry.' 'ERROR'
    Stop-Transcript | Out-Null
    Restart-Computer -Force
    exit
}

$toInstall = New-Object -ComObject Microsoft.Update.UpdateColl
for ($i = 0; $i -lt $result.Updates.Count; $i++) {
    $u = $result.Updates.Item($i)
    $cats = @(for ($c = 0; $c -lt $u.Categories.Count; $c++) { $u.Categories.Item($c).Name })
    $skip = ($u.Title -match $FP.SkipTitleRegex) -or (@($cats | Where-Object { $FP.SkipCategories -contains $_ }).Count -gt 0)
    if ($skip) {
        Write-Log "  skip + hide: $($u.Title)"
        try { $u.IsHidden = $true } catch {}
        continue
    }
    if (-not $u.EulaAccepted) { $u.AcceptEula() }
    Write-Log "  queue: $($u.Title)"
    [void]$toInstall.Add($u)
}

if ($toInstall.Count -eq 0) {
    Write-Log 'No (more) applicable updates - system is up to date.' 'OK'
    Invoke-Finalize
}

try {
    Write-Log "Downloading $($toInstall.Count) update(s)..."
    $dl = $session.CreateUpdateDownloader()
    $dl.Updates = $toInstall
    [void]$dl.Download()

    Write-Log 'Installing...'
    $inst = $session.CreateUpdateInstaller()
    $inst.Updates = $toInstall
    $res = $inst.Install()

    $codes = @{ 0 = 'NotStarted'; 1 = 'InProgress'; 2 = 'Succeeded'; 3 = 'SucceededWithErrors'; 4 = 'Failed'; 5 = 'Aborted' }
    for ($i = 0; $i -lt $toInstall.Count; $i++) {
        $r = $res.GetUpdateResult($i)
        $lvl = if ($r.ResultCode -in 2, 3) { 'OK' } else { 'WARN' }
        Write-Log ("  {0}: {1}" -f $codes[[int]$r.ResultCode], $toInstall.Item($i).Title) $lvl
    }
    $reboot = $res.RebootRequired
} catch {
    Write-Log "Download/installation error: $($_.Exception.Message)" 'ERROR'
    $reboot = $true
}

Write-Log "Rebooting (RebootRequired=$reboot) - the loop continues after logon." 'OK'
Stop-Transcript | Out-Null
Restart-Computer -Force
