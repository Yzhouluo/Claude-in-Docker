#requires -Version 7.4
param([ValidateSet('candidate','local')][string]$Tag='candidate')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
. ./windows/Tools.ps1
Find-CidDocker
$label=[guid]::NewGuid().ToString('N').Substring(0,12)
$gate="cid-test-admin-net-$label";$box="cid-test-admin-$label"
try{
    $config=docker compose -f compose.yaml -f compose.admin.yaml config --format json|ConvertFrom-Json
    if($LASTEXITCODE){throw 'Admin compose'}
    Assert-CidAdminCaps $config.services.desktop.cap_add
    docker compose -f compose.yaml run -d --no-deps --name $gate --label "cid.test=$label" net | Out-Null
    if($LASTEXITCODE){throw 'No test edge'}
    for($i=0;$i -lt 50;$i++){
        if((docker inspect --format '{{.State.Health.Status}}' $gate) -eq 'healthy'){break}
        Start-Sleep 1
    }
    if($i -eq 50){throw 'No test connection'}
    $opts=@()
    foreach($cap in $config.services.desktop.cap_add){$opts+=@('--cap-add',$cap)}
    docker run -d --pull never --name $box --label "cid.test=$label" --network "container:$gate" --user 1000:1000 --cap-drop ALL @opts --security-opt "seccomp=$root\desktop\seccomp\chromium.json" --memory 2g --cpus 3 --mount "type=bind,src=$root\net\resolv.conf,target=/etc/resolv.conf,readonly" --entrypoint sleep "claude-in-docker/desktop:$Tag" 900|Out-Null
    if($LASTEXITCODE){throw 'No disposable desktop'}
    docker exec $box sh -ec 'test "$(id -u)" = 1000; test "$(sudo -n id -u)" = 0; sudo -n capsh --print | head -4; ping -c1 -W1 127.0.0.1; ping -c1 -W2 google.com || echo "Public ICMP filtered"; dig +short google.com | wc -l; test ! -e /var/run/docker.sock; test ! -e /run/secrets/node_config'
    if($LASTEXITCODE){throw 'Admin checks'}
    docker exec $box sudo -n python3 -c 'import pathlib; cap=int(next(x.split()[1] for x in pathlib.Path("/proc/self/status").read_text().splitlines() if x.startswith("CapBnd:")),16);assert not cap & sum(1<<n for n in (12,13,16,19,21,39)); print("PASS no NET_ADMIN, NET_RAW, SYS_MODULE, SYS_PTRACE, SYS_ADMIN, BPF")'
    if($LASTEXITCODE){throw 'Caps'}
    Get-Content -Raw ./tests/network.py|docker exec -i $box sudo -n python3 -
    if($LASTEXITCODE){throw 'Root network check failed'}
    Test-CidRelayIsolation $gate
    docker exec $box sudo -n apt-get update -o APT::Update::Error-Mode=any -o Acquire::Retries=1 -o Acquire::https::Timeout=15
    if($LASTEXITCODE){throw 'APT sources failed'}
    docker exec $box sudo -n apt-get install -y --no-install-recommends hello
    if($LASTEXITCODE){throw 'Package install failed'}
    docker exec $box hello
    if($LASTEXITCODE){throw 'Hello failed'}
}finally{
    foreach($item in $box,$gate){
        $token=docker ps -aq --filter "name=^/$item$" --filter "label=cid.test=$label"
        if($token -cmatch '^[0-9a-f]{12}$'){docker rm -f $token|Out-Null}
    }
    Pop-Location
}
