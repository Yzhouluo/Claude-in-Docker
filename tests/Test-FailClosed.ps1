#requires -Version 7
param([string]$Image='claude-in-docker/desktop:local')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
$id=[Guid]::NewGuid().ToString('N').Substring(0,10)
$gate="cid-fault-g-$id"
$client="cid-fault-c-$id"
$probe=@"
import socket, ssl, sys
url = sys.argv[1]
success = False
try:
 with socket.create_connection((url,443),3) as s:
  with ssl.create_default_context().wrap_socket(s,server_hostname=url) as tls:
   tls.sendall(('HEAD / HTTP/1.1\r\nHost: '+url+'\r\nConnection: close\r\n\r\n').encode())
   success = tls.recv(64).startswith(b'HTTP/')
except OSError:
 pass
if success != (sys.argv[2]=='pass'): sys.exit('Unexpected connection state')
"@
function Confirm-CidLink($target,$want){
    docker exec $client python3 -c $probe $target $want
    if($LASTEXITCODE){throw "Unexpected $target. Expected $want"}
    "OK $target $want"
}
function Wait-CidGateway {
    for($n=0;$n -lt 10;$n++){
        if((docker inspect -f '{{.State.Health.Status}}' $gate) -eq 'healthy'){return}
        Start-Sleep 2
    }
    throw 'Isolated gateway did not become ready'
}
try {
    docker compose -f compose.yaml run --detach --no-deps --name $gate net | Out-Null
    if($LASTEXITCODE){throw 'Probe gateway failed'}
    Wait-CidGateway
    docker run --detach --name $client --network "container:$gate" --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --mount "type=bind,source=$root\net\resolv.conf,target=/etc/resolv.conf,readonly" --entrypoint sleep $Image 240 | Out-Null
    if($LASTEXITCODE){throw 'Probe client failed'}
    'Control TLS and proxied DNS'
    Confirm-CidLink 1.1.1.1 pass
    Confirm-CidLink example.org pass
    'Simulating node loss with live tunnel'
    docker exec $gate nft flush set inet cid upstream
    if($LASTEXITCODE){throw 'Node loss simulation failed'}
    Confirm-CidLink 1.1.1.1 block
    Confirm-CidLink example.org block
    'Simulating loss of TUN and route change'
    docker exec $gate ip link set tun0 down
    if($LASTEXITCODE){throw 'Interface simulation failed'}
    Confirm-CidLink 1.1.1.1 block
    $hits=docker exec $gate nft list chain inet cid egress | Select-String 'counter packets [1-9][0-9]* bytes [0-9]+ reject'
    if(!$hits){throw 'No host firewall drop observed'}
    'Observed nonzero nftables reject count'
    docker stop -t 3 $gate | Out-Null
    if($LASTEXITCODE){throw 'Stop simulation failed'}
    Confirm-CidLink 1.1.1.1 block
    'Gateway stopped, independent client could not escape'
} finally {
    foreach($name in $client,$gate){
        if($name -match '^cid-fault-[cg]-[a-f0-9]{10}$'){docker rm -f $name 2>$null | Out-Null}
    }
    Pop-Location
}
