#requires -Version 7
# Faults live only in the isolated gateway's tmpfs. Never modify the actual pin.
param([switch]$Alternate)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
try{
    . ./windows/Tools.ps1
    Find-CidDocker
    $script=@"
set -eu
umask 077
test -f /run/secrets/node_config
# Request an unsupported resource at the DoH endpoint. Auth, path and fallback
# are tested through the actual tunnel. Optional Quad9 is confined to this lab.
if [ "@BACKUP@" = quad9 ]; then
  sed 's|"server":"1\.0\.0\.1"|"server":"9.9.9.9","tls":{"enabled":true,"server_name":"dns.quad9.net"}|' /run/secrets/node_config >/run/cid-input
  grep -q '"server":"9.9.9.9"' /run/cid-input
  grep -q '"server_name":"dns.quad9.net"' /run/cid-input
else
  cp /run/secrets/node_config /run/cid-input
fi
sed 's|"tag":"private-dns"|"tag":"private-dns","path":"/cid-non-dns-test"|' /run/cid-input > /run/cid-stage
if [ "@COUNT@" = both ]; then
  sed 's|"tag":"backup-dns"|"tag":"backup-dns","path":"/cid-non-dns-test"|' /run/cid-stage >/run/cid-bad
else
  cp /run/cid-stage /run/cid-bad
fi
grep -q '"path":"/cid-non-dns-test"' /run/cid-bad
sed 's|/run/secrets/node_config|/run/cid-bad|g' /usr/local/bin/start >/run/fault
exec /bin/sh /run/fault
"@
    foreach($mode in 'first','both'){
        $id=[Guid]::NewGuid().ToString('N').Substring(0,10)
        $net="cid-dns-g-$id"
        $probe="cid-dns-c-$id"
        try{
            $backup=if($Alternate){'quad9'}else{'installed'}
            $script2=$script.Replace('@COUNT@',$mode).Replace('@BACKUP@',$backup)
            docker compose -f compose.yaml run --no-deps --detach --name $net --label "cid.test=$id" --entrypoint /bin/sh net -ec $script2|Out-Null
            if($LASTEXITCODE){throw 'Unable to run DNS gateway'}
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
