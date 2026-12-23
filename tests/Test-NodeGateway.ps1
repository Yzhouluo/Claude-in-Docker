#requires -Version 7.4
param([int]$HostPort=0,[switch]$Full,[switch]$SharedIP,[string]$Image='claude-in-docker/net:node-test')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$root/windows/Tools.ps1"
Find-CidDocker
$name='cid-proxy-qa-'+[guid]::NewGuid().ToString('N').Substring(0,10)
$dir="$root\local\qa\$name"
Protect-CidPrivate $dir
try{
    if($HostPort){
        $o=Read-CidEndpoint "socks5://127.0.0.1:$HostPort"
        $relay=Get-CidRelayProfile
        $blocked=if($relay){$relay.Domain}else{'relay.cid.invalid'}
        $cfg=New-CidNodeProfile $o Cloudflare $blocked
        Write-CidAtomic "$dir\node.json" ($cfg|ConvertTo-Json -Depth 25 -Compress)
        Write-CidAtomic "$dir\node.pin" ("host.docker.internal"+[char]10+$HostPort+[char]10)
    }else{
        foreach($f in 'node.json','node.pin'){Copy-Item -LiteralPath "$root\local\secrets\$f" -Destination $dir}
    }
    $argsNet=@('--name',$name,'--label','cid.test=node','--pull','never','--read-only','--cap-drop','ALL','--cap-add','NET_ADMIN','--device','/dev/net/tun',
        '--add-host','host.docker.internal:host-gateway','--security-opt','no-new-privileges','--tmpfs','/run:rw,noexec,nosuid,nodev,size=16m',
        '--mount',"type=bind,source=$dir\node.json,target=/run/secrets/node_config,readonly",
        '--mount',"type=bind,source=$dir\node.pin,target=/run/secrets/node_endpoint,readonly",
        '--mount',"type=bind,source=$root\net\resolv.conf,target=/etc/resolv.conf,readonly")
    $relay=Get-CidRelayProfile
    if($SharedIP){
        if($HostPort){throw 'Shared IP requires a dedicated node'}
        $endpoint=[IO.File]::ReadAllLines("$dir/node.pin")
        Assert-CidRelayPort $endpoint[0] $endpoint[0] $endpoint[1]
        $argsNet+=@('-e',"CID_RELAY_ADDRESS=$($endpoint[0])")
    }elseif($relay){$argsNet+=@('-e',"CID_RELAY_ADDRESS=$($relay.Address)")}
    $id=docker run -d @argsNet $Image
    if($LASTEXITCODE){throw 'Network fixture failed'}
    Start-Sleep 3
    docker exec $id /usr/local/bin/egress-ready
    if($LASTEXITCODE){throw 'Proxied DNS / HTTPS failed'}
    'PASS DNS and HTTPS via gateway'
    if($SharedIP){
        $probe="import socket,sys;socket.setdefaulttimeout(3);ip=sys.argv[1];assert all(socket.socket().connect_ex((ip,int(p)))!=0 for p in sys.argv[2:])"
        docker run --rm --pull never --network "container:$id" --cap-drop ALL --user 1000:1000 --entrypoint python3 claude-in-docker/desktop:local -I -c $probe $endpoint[0] $endpoint[1] 80 443 14443 17444
        if($LASTEXITCODE){throw 'Direct access to shared address'}
        'PASS desktop denied both node and relay ports'
    }
    if($HostPort){
        docker exec -u 1000:1000 $id sh -ec 'host=$(awk ''$2=="host.docker.internal" && $1 ~ /^[0-9]+\./ {print $1;exit}'' /etc/hosts); test -n "$host"; ! nc -w 2 "$host" "$1" </dev/null' sh $HostPort
        if($LASTEXITCODE){throw 'Proxy port exposed'}
        'PASS host proxy denies direct unmarked traffic'
    }
    if($Full){
        $probe=@()
        if($HostPort){$probe+=@('--tcp-only','--host-port',$HostPort)}
        $result=Get-Content "$root/tests/network.py" -Raw | docker run --rm --pull never -i --network "container:$id" --read-only --cap-drop ALL --security-opt no-new-privileges --user 1000:1000 --entrypoint python3 claude-in-docker/desktop:local -I -B - @probe
        $result|Where-Object {$_ -match '^CID_|^dns|^All transport|^http3 |^webRTC-STUN |^hostProxy '}
        if($LASTEXITCODE){throw 'TCP / UDP / DNS checks require attention'}
    }
    docker exec $id sh -ec 'nft flush set inet cid upstream; ! wget -q -T 4 -O /dev/null https://1.1.1.1/cdn-cgi/trace'
    if($LASTEXITCODE){throw 'Unexpected fallback'}
    'PASS no direct HTTPS after cutting upstream'
}finally{
    if($id -match '^[a-f0-9]{64}$' -and (docker inspect --format '{{index .Config.Labels "cid.test"}}' $id) -eq 'node'){docker rm -f $id|Out-Null}
    foreach($f in 'node.json','node.pin'){if(Test-Path "$dir\$f"){Remove-Item -LiteralPath "$dir\$f"}}
    [IO.Directory]::Delete($dir,$false)
}
