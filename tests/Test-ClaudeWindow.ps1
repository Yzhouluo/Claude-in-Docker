#requires -Version 7
# Requires a lab started by Test-UX.ps1 start
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
$prev=[Console]::OutputEncoding
try{
. ./windows/Tools.ps1
Find-CidDocker
$desk='cid-ux-lab'
$dx=@('exec','-e','DISPLAY=:0','-e','XAUTHORITY=/tmp/cid-session/Xauthority','-e','DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus','-e','XDG_RUNTIME_DIR=/tmp/cid-session','-e','GTK_IM_MODULE=fcitx','-e','QT_IM_MODULE=fcitx','-e','XMODIFIERS=@im=fcitx',$desk)

if((docker inspect --format '{{index .Config.Labels "cid.test"}}' $desk) -ne 'ux'){throw 'Not a test fixture'}

$dx=@('exec','-i')+$dx[1..($dx.Length-1)]
[Console]::OutputEncoding=$OutputEncoding=[Text.UTF8Encoding]::new($false)
Get-Content -Raw -Encoding UTF8 tests/claude-window.py |docker @dx python3 -u -
if($LASTEXITCODE){throw 'Application window bounds failed'}
}finally{[Console]::OutputEncoding=$prev;Pop-Location}
