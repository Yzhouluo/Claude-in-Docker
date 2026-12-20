#requires -Version 7
# Runs a second, unexposed pair with no production volumes. No viewer is disconnected.
param([switch]$LeaveForDiagnostics)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$g='cid-worker-check-net'
$c='cid-worker-check-client'
$dir=Join-Path $root 'local\hostrun'
if(!(Test-Path "$dir\known_hosts") -or !(Get-LocalUser cid_hostrun).Enabled){throw 'Test worker unavailable'}
if((Get-Service CIDRelay -ErrorAction SilentlyContinue).Status -eq 'Running'){throw 'Public gateway running'}
if((docker ps -a --format '{{.Names}}')|Where-Object {$_ -in $g,$c}){throw 'Test container already exists'}
Push-Location $root
try {
 docker compose -f compose.yaml -f compose.hostrun.yaml run -d --name $g --no-deps net |Out-Null
 if($LASTEXITCODE){throw 'Worker net'}
 for($i=0;$i -lt 15;$i++){
  $status=docker inspect -f '{{.State.Health.Status}}' $g
  if($status -eq 'healthy'){break}
  Start-Sleep 2
 }
 if($status -ne 'healthy'){docker logs $g --tail 3;throw 'Worker gateway failed'}
 docker run --name $c --detach --network "container:$g" --init --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --security-opt "seccomp=$root\desktop\seccomp\chromium.json" -e HOME=/home/cid -e USER=cid -e CID_RELAY_SAFE=0 --mount "type=bind,source=$root\net\resolv.conf,target=/etc/resolv.conf,readonly" --mount "type=bind,source=$dir\known_hosts,target=/run/secrets/worker_hosts,readonly" --mount "type=bind,source=$dir\worker,target=/run/secrets/worker_key,readonly" --mount 'type=bind,source=C:\CIDWork\code,target=/workspace/code' --entrypoint /bin/sh claude-in-docker/desktop:local -ec 'mkdir -m 0700 /tmp/cid-runtime;install -m 0600 /run/secrets/worker_key /tmp/cid-runtime/worker_key;exec sleep 800'|Out-Null
 if($LASTEXITCODE){throw 'Client launch'}
 docker exec $c hostrun --check
 if($LASTEXITCODE){throw 'Worker SSH failed'}
 Get-Content -Raw tests/worker.py |docker exec -i -e "CID_TEST_ROOT=$root" $c python3 -
 if($LASTEXITCODE){throw 'Worker tests failed'}
 Get-Content -Raw tests/worker-more.py |docker exec -i -e "CID_TEST_ROOT=$root" $c python3 -
 if($LASTEXITCODE){throw 'Worker security tests failed'}
 'Worker suite PASS'
} finally {
 if(!$LeaveForDiagnostics){
    foreach($name in $c,$g){docker rm -f $name 2>$null | Out-Null}
 }
 Pop-Location
}
