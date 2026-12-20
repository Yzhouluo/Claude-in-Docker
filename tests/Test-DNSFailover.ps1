#requires -Version 7
# Faults live only in the isolated gateway's tmpfs. Never modify the actual pin.
param([switch]$Alternate)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
try{
    . ./windows/Tools.ps1
    Find-CidDocker
    # Run the same policy generator as the installer. Send the private
    # configuration only over stdin to /run (tmpfs), never argv or logs.
    $original=Read-CidEndpoint ([IO.File]::ReadAllText("$root/local/secrets/node.json"))
    $relay=Get-CidRelayProfile
    $blocked=if($relay){$relay.Domain}else{'relay.cid.invalid'}
    $backup=if($Alternate){'Quad9'}else{'Cloudflare'}
    $script=@'
set -eu
umask 077
sed 's|/run/secrets/node_config|/run/cid-bad|g' /usr/local/bin/start >/run/fault
for i in $(seq 1 30); do
  if test -f /run/ready; then exec /bin/sh /run/fault; fi
  sleep 1
done
exit 2
'@
    foreach($mode in 'first','both'){
        $id=[Guid]::NewGuid().ToString('N').Substring(0,10)
        $net="cid-dns-g-$id"
        $probe="cid-dns-c-$id"
        try{
            $cfg=New-CidNodeProfile $original $backup $blocked
            $cfg.dns.servers[0].path='/cid-non-dns-test'
            if($mode -eq 'both'){$cfg.dns.servers[1].path='/cid-non-dns-test'}
            $json=$cfg|ConvertTo-Json -Depth 25 -Compress
            docker compose -f compose.yaml run --no-deps --detach --name $net --label "cid.test=$id" --entrypoint /bin/sh net -ec $script|Out-Null
            if($LASTEXITCODE){throw 'Unable to run DNS gateway'}
            $json|docker exec -i $net sh -ec 'umask 077; cat >/run/cid-bad; touch /run/ready'
            if($LASTEXITCODE){throw 'Unable to prepare isolated DNS profile'}
            for($i=0;$i -lt 12;$i++){
                docker exec $net test -e /sys/class/net/tun0 2>$null
                if(!$LASTEXITCODE){break}
                Start-Sleep 1
            }
            if($LASTEXITCODE){throw 'No lab TUN available'}
            $probeScript=@"
import socket, ssl, sys, time
with socket.create_connection(('1.1.1.1',443),timeout=10) as s:
 with ssl.create_default_context().wrap_socket(s,server_hostname='1.1.1.1') as t:
  print('Direct IP over the tunnel',t.version())
t=time.monotonic()
try:
 result=socket.getaddrinfo('example.net',443,socket.AF_INET)
 ok=len(result)>0
except socket.gaierror:
 ok=False
print('Failed DoH',sys.argv[1],'DNS available',ok,'elapsed',round(time.monotonic()-t,2),'seconds')
assert ok==(sys.argv[1]=='first')
"@
            docker run --name $probe --label "cid.test=$id" --network "container:$net" --user 1000:1000 --read-only --cap-drop ALL --security-opt no-new-privileges --mount "type=bind,source=$root\net\resolv.conf,target=/etc/resolv.conf,readonly" --entrypoint python3 claude-in-docker/desktop:local -c $probeScript $mode
            if($LASTEXITCODE){throw "DNS failover assertion $mode"}
        }finally{
            foreach($name in $probe,$net){
                $own=docker ps -aq --filter "name=^/$name$" --filter "label=cid.test=$id"
                if($own -match '^[0-9a-f]{12}$'){docker rm -f $own 2>$null|Out-Null}
            }
        }
    }
}finally{Pop-Location}
