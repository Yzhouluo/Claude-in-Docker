$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
. ./windows/Keyring.ps1
Find-CidDocker
$id=docker inspect --format '{{if eq (index .Config.Labels "cid.test") "ux"}}{{.Id}}{{end}}' cid-ux-lab
if(!$id){throw 'No UX lab'}
$base="$root/local/qa"
$dir="$base/ring-"+(Get-Content -LiteralPath "$base/machine-id" -Raw).Trim()
if($dir -cnotmatch '/ring-[a-f0-9]{32}$'){throw 'Unexpected lab identity'}
Protect-CidPrivate $dir
Copy-Item -LiteralPath "$base/machine-id" -Destination $dir -Force
$initial=Invoke-CidRingCommand $id status
"Before $initial"
if((Sync-CidKeyring $id $dir -Enroll) -ne 'open'){throw 'Enroll'}
$task=@('exec','-u','cid','-e','XDG_RUNTIME_DIR=/tmp/cid-session','-e','DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus',$id)
docker @task sh -ec 'echo probe | timeout 6 secret-tool store --label=probe check cid; test "$(timeout 5 secret-tool lookup check cid)" = probe'
if($LASTEXITCODE){throw 'Unable to store probe'}
"PASS independent test item"
docker restart -t 20 $id|Out-Null
if($LASTEXITCODE){throw 'Lab restart'}
for($i=0;$i -lt 25;$i++){
    Start-Sleep 1
    docker @task test -S /tmp/cid-session/keyring/control
    if(!$LASTEXITCODE){break}
}
if((Invoke-CidRingCommand $id status) -ne 'locked'){throw 'Keyring is not locked after restart'}
if((Sync-CidKeyring $id $dir) -ne 'open'){throw 'Auto unlock'}
docker @task sh -ec 'test "$(timeout 5 secret-tool lookup check cid)" = probe'
if($LASTEXITCODE){throw 'Probe mismatch'}
if((Sync-CidKeyring $id $dir) -ne 'open'){throw 'Repeat check'}
'PASS locked on restart, DPAPI unlock, test item recovered, idempotent reconnect'
