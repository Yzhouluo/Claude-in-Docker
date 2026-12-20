#requires -Version 7
param([ValidateSet('start','stop','status')][string]$Action='status',[switch]$Gpu,[switch]$Admin,[switch]$RelayFixture,[switch]$ClipboardFixture)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$state="$root\local\qa"
$labName='cid-ux-lab'
$network='cid-ux-isolated'
. "$root\windows\Tools.ps1"
Push-Location $root
try{
    Find-CidDocker
    if($Action -eq 'stop'){
        $id=docker ps -aq --filter "name=^/$labName$" --filter 'label=cid.test=ux'
        if($id -match '^[0-9a-f]{12}$'){docker rm -f $id|Out-Null}
        $edge=docker ps -aq --filter "name=^/cid-ux-edge$" --filter 'label=cid.test=ux'
        if($edge -match '^[0-9a-f]{12}$'){docker rm -f $edge|Out-Null}
        $id=docker network ls --filter "name=^$network$" --filter 'label=cid.test=ux' --format '{{.ID}}'
        if($id -match '^[0-9a-f]{12}$'){docker network rm $id|Out-Null}
        return
    }
    if($Action -eq 'start'){
        if(docker ps -aq --filter "name=^/$labName$"){throw 'Lab already exists'}
        if(Get-NetTCPConnection -State Listen -LocalPort 13301 -ErrorAction SilentlyContinue){throw 'Port in use'}
        [IO.Directory]::CreateDirectory($state)|Out-Null
        $pwdFile="$state\desktop-password"
        foreach($item in 'desktop-password','backend'){
            [IO.File]::WriteAllText("$state\$item",[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLowerInvariant())
        }
        Write-CidVerifier $pwdFile "$state\local.sha256"
        [IO.File]::WriteAllText("$state\machine-id",([guid]::NewGuid().ToString('N')+[char]10))
        Initialize-CidTools
        Push-Location remote/gateway
        try{
            $env:GOOS='linux';$env:GOARCH='amd64';$env:CGO_ENABLED='0'
            go build -trimpath -buildvcs=false -ldflags '-s -w -X main.localAuthority=127.0.0.1:13301' -o "$state\gate" .
            if($LASTEXITCODE){throw 'Lab gate'}
        }finally{$env:GOOS='windows';Pop-Location}
        $opt=@()
        $stack=Get-CidStack 'local' (!$Gpu)
        $conf=docker @stack config --format json|ConvertFrom-Json -AsHashtable
        if($LASTEXITCODE){throw 'Lab settings'}
        foreach($key in $conf.services.desktop.environment.Keys){
            if($key -match '^(SELKIES_[A-Z_0-9]+|HOME|USER|LANG|LOGNAME|TZ|NVIDIA_DRIVER_CAPABILITIES)$'){
                $opt+=@('-e',("$key="+$conf.services.desktop.environment[$key]))
            }
        }
        if(Test-CidSameDrive){$opt+=@('-e','CID_SAME_DRIVE=1')}
        $policy=@('--security-opt','no-new-privileges')
        if($Admin){
            $policy=@('-e','CID_SUDO=1')
            foreach($cap in 'AUDIT_WRITE,CHOWN,DAC_OVERRIDE,FOWNER,FSETID,SETGID,SETUID,KILL,SYS_CHROOT'.Split(',')){$policy+=@('--cap-add',$cap)}
        }
        if($Gpu){$opt+=@('--gpus','1')}
        docker network create --label 'cid.test=ux' $network|Out-Null
        if($LASTEXITCODE){throw 'Test bridge'}
        # An internal Docker Desktop network disables published ports. Use
        # the production filter with no TUN, no upstream and no worker set.
        docker run -d --name cid-ux-edge --label cid.test=ux --pull never --network $network --memory 1g -p 127.0.0.1:13301:3000 --read-only --cap-drop ALL --cap-add NET_ADMIN --security-opt no-new-privileges --entrypoint /bin/sh claude-in-docker/net:local -ec 'nft -f /etc/cid/filter.nft; exec sleep 14400'|Out-Null
        if($LASTEXITCODE){throw 'No isolated edge'}
        $drop=docker exec cid-ux-edge nft list chain inet cid egress
        if($LASTEXITCODE -or !($drop -match 'policy drop')){throw 'Lab firewall unverified'}
        # No user's volume, node, password, shared path or browser profile.
        $mounts=@('--mount',"type=bind,source=$state\local.sha256,target=/run/secrets/local_verify,readonly",
                  '--mount',"type=bind,source=$state\machine-id,target=/etc/machine-id,readonly",
                  '--mount',"type=bind,source=$state\gate,target=/usr/local/bin/cid-gate,readonly")
        if($ClipboardFixture){
            $mounts+=@('--mount',"type=bind,source=$root\desktop\root\usr\local\bin\cid-clipboard,target=/usr/local/bin/cid-clipboard,readonly")
        }
        if($RelayFixture){
            Write-CidVerifier "$state\backend" "$state\qa-relay.sha256"
            $mounts+=@('--mount',"type=bind,source=$state\qa-relay.sha256,target=/run/secrets/relay_verify,readonly",'-e','CID_RELAY_SAFE=1')
        }
        # The lab gateway above already embeds 13301. Production port validation
        # intentionally excludes this reserved test port.
        docker run --name $labName --label 'cid.test=ux' -d --pull never --network container:cid-ux-edge --init --user 1000:1000 --cap-drop ALL @policy --security-opt "seccomp=$root\desktop\seccomp\chromium.json" --memory 8g --cpus 5 --shm-size 2g @mounts @opt claude-in-docker/desktop:candidate|Out-Null
        if($LASTEXITCODE){throw 'Test GUI startup'}
        docker exec $labName touch /tmp/cid-synthetic-only
        if($LASTEXITCODE){throw 'Lab marker'}
        for($i=0;$i -lt 18;$i++){
            $code=curl.exe --noproxy '*' --silent -o NUL --connect-timeout 1 --max-time 2 -w '%{http_code}' http://127.0.0.1:13301/
            if($code -eq '401'){break}
            Start-Sleep 1
        }
        if($code -ne '401'){throw "Expected 401 on test port, received $code"}
    }
    for($j=0;$j -lt 24;$j++){
        docker exec $labName test -f /home/cid/.config/cid/appearance-v3
        if(!$LASTEXITCODE){Start-Sleep 2;break}
        Start-Sleep 1
    }
    docker inspect --format '{{.Name}} {{.State.Status}} {{.Config.User}} {{.HostConfig.NetworkMode}}' $labName
    docker exec -e DISPLAY=:0 -e DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus -e XAUTHORITY=/tmp/cid-session/Xauthority -e XDG_RUNTIME_DIR=/tmp/cid-session $labName sh -ec 'test -f /tmp/cid-synthetic-only; test -f ~/.config/cid/appearance-v3; test -s ~/.config/cid/shortcuts-v3; cid-display status; cid-quick --check; xdpyinfo|grep -E "resolution|dimensions"; ls ~/Desktop'
    if($LASTEXITCODE){throw 'Xfce or GTK launcher verification failed'}
}finally{Pop-Location}
