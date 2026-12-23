# specialize pass (SYSTEM): copy scripts and flare-config.xml to C:\Unattend, first Defender pass.

$src = $PSScriptRoot
$dst = 'C:\Unattend'

New-Item -ItemType Directory -Path $dst -Force | Out-Null
Copy-Item -Path (Join-Path $src '*') -Destination $dst -Recurse -Force
Copy-Item (Join-Path (Split-Path $src -Parent) 'flare-config.xml') $dst -Force
# ISO files are read-only
Get-ChildItem $dst -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }

. (Join-Path $dst 'common.ps1')
Write-Log "specialize: scripts copied from $src to $dst"

& (Join-Path $dst 'disable-defender.ps1')

Write-Log 'specialize: done' 'OK'
