# Unattended FLARE-VM install with flare-config.xml. Boxstarter handles the reboots from here on.

. (Join-Path $PSScriptRoot 'common.ps1')
if (-not (Test-NormalBoot)) { exit }
Start-Transcript -Path (Join-Path $FP.LogDir 'flare-transcript.log') -Append | Out-Null
$Host.UI.RawUI.WindowTitle = 'Unattend - FLARE-VM install'

Write-Log 'flare: start'

$desktop   = [Environment]::GetFolderPath('Desktop')
$installer = Join-Path $desktop 'install.ps1'
if (-not (Test-Path $installer)) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    (New-Object Net.WebClient).DownloadFile($FP.FlareInstallerUrl, $installer)
}
Unblock-File $installer

# install.ps1 moves the -customConfig file, so pass a copy
$cfg = Join-Path $env:TEMP 'flare-config.xml'
Copy-Item $FP.FlareConfig $cfg -Force
$pkgCount = @(([xml](Get-Content $cfg -Raw)).config.packages.package).Count
Write-Log "flare: $pkgCount package(s) selected in $($FP.FlareConfig)"

# install.ps1 skips this with -noChecks
Set-LocalUser -Name $env:USERNAME -PasswordNeverExpires $true

# installer.vm appends to failed_packages.txt; remove a stale one
$vmDir = ([xml](Get-Content $cfg -Raw)).config.envs.env | Where-Object name -eq 'VM_COMMON_DIR' | Select-Object -First 1
$vmDir = if ($vmDir) { [Environment]::ExpandEnvironmentVariables($vmDir.value) } else { Join-Path $env:ProgramData '_VM' }
Remove-Item (Join-Path $vmDir 'failed_packages.txt') -Force -ErrorAction SilentlyContinue

Set-Content (Join-Path $FP.StateDir 'flare.started') (Get-Date -Format s)

Register-LogonTask -Name $FP.FlareDoneTask -Script "$($FP.Root)\7_flare-done.ps1" -Hidden
Start-ScheduledTask -TaskName $FP.FlareDoneTask
Write-Log 'flare: handing over to FLARE-VM install.ps1 (this takes a long time and reboots several times)' 'OK'
Stop-Transcript | Out-Null

# [string[]]: a single string would be splatted as characters
[string[]]$auth = if ($FP.FlarePassword) { '-password', $FP.FlarePassword } else { '-noPassword' }
Set-Location $desktop
& powershell.exe -NoProfile -ExecutionPolicy Unrestricted -File $installer `
    @auth -noWait -noGui -noChecks -customConfig $cfg
