#requires -Version 7
[CmdletBinding()]
param([string]$NodeFile,[switch]$UpdateNode,[string]$NodeIP,[System.Security.SecureString]$NodeText,
      [ValidateSet('Cloudflare','Quad9')][string]$BackupDNS='Cloudflare',[switch]$DeferVolumes)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$PSScriptRoot/Identity.ps1"
. "$PSScriptRoot/Node.ps1"
. "$PSScriptRoot/Relay.ps1"
$dir=Join-Path $root 'local/secrets'
if($NodeText -and !$NodeFile){
    $original=Read-CidEndpoint ([Net.NetworkCredential]::new('',$NodeText).Password)
}elseif($NodeFile -and !$NodeText){
    if((Get-Item -LiteralPath $NodeFile).Length -gt 524288){throw 'Node file is too large'}
    $original=Read-CidEndpoint (Get-Content -LiteralPath $NodeFile -Raw)
}else{throw 'Choose either a node file or protected input'}
if(!$NodeIP){$NodeIP=$original.server}
if(!(Test-CidIPv4 $NodeIP)){throw 'Supply a trusted public IPv4 address. No bootstrap DNS is sent.'}
$relay=Get-CidRelayProfile
$blocked=if($relay){$relay.Domain}else{'relay.cid.invalid'}
if($relay -and ($NodeIP -eq $relay.Address -or $original.server -eq $relay.Domain)){throw 'Node cannot be the remote relay'}
Protect-CidPrivate $dir
$backup=if($BackupDNS -eq 'Quad9'){
    @{type='https';tag='backup-dns';server='9.9.9.9';tls=@{enabled=$true;server_name='dns.quad9.net'};detour='dedicated'}
}else{@{type='https';tag='backup-dns';server='1.0.0.1';detour='dedicated'}}
$dest=Join-Path $dir node.json
if((Test-Path $dest) -and !$UpdateNode){throw 'Node already initialized; use -UpdateNode explicitly'}
# Copy the dial parameters only, never other proxies, listeners or routes.
$node=[ordered]@{type='vless';tag='dedicated';server='__CID_NODE_V4__';server_port=[int]$original.server_port;uuid=$original.uuid;flow=$original.flow;tls=$original.tls;routing_mark=1933}
if($original.packet_encoding){$node.packet_encoding=$original.packet_encoding}
$cfg=[ordered]@{
 log=@{level='error';timestamp=$true}
 dns=@{
   servers=@(@{type='https';tag='private-dns';server='1.1.1.1';detour='dedicated'},$backup)
   final='private-dns';strategy='ipv4_only';cache_capacity=4096;timeout='5s';optimistic=@{enabled=$true;timeout='5m'}
   rules=@(
     @{domain_suffix=@('localhost','internal','local','localdomain','lan','home.arpa','invalid','onion','test','in-addr.arpa','ip6.arpa',$blocked);domain_regex=@('^[^.]+[.]?$');action='predefined';rcode='NXDOMAIN'},
     @{query_type=@('AAAA');action='predefined';rcode='NOERROR'},
     @{action='evaluate';server='private-dns';remove_client_subnet=$true;timeout='3s'},
     @{match_response=$true;ip_is_private=$true;action='reject';no_drop=$true},
     @{match_response=$true;response_rcode='NOERROR';action='respond'},
     @{match_response=$true;response_rcode='NXDOMAIN';action='respond'},
     @{action='evaluate';server='backup-dns';remove_client_subnet=$true;timeout='3s'},
     @{match_response=$true;ip_is_private=$true;action='reject';no_drop=$true},
     @{action='respond'}
   )
 }
 inbounds=@(@{type='tun';tag='apps';interface_name='tun0';address=@('172.29.254.1/30');auto_route=$true;strict_route=$true;stack='gvisor';route_exclude_address=@('127.0.0.0/8','172.16.0.0/12','192.168.65.0/24','__CID_NODE_V4__/32')})
 outbounds=@($node)
 route=@{auto_detect_interface=$true;rules=@(@{port=53;action='hijack-dns'},@{port=853;action='reject'},@{action='sniff';timeout='500ms'},@{domain=@($blocked);action='reject'},@{protocol='dns';action='hijack-dns'},@{ip_is_private=$true;action='reject'});final='dedicated'}
}
$rendered=$cfg|ConvertTo-Json -Depth 25 -Compress
# Validate using sing-box before publishing. Never include parser output in logs.
if(docker image ls -q claude-in-docker/net:local){
    Test-CidNodeConfig 'local' $rendered $NodeIP
}
$pinFile=Join-Path $dir node.pin
$previous=if(Test-Path $dest){[IO.File]::ReadAllText($dest)}
try{
    Write-CidAtomic $dest $rendered
    Write-CidAtomic $pinFile ($NodeIP+[char]10+$original.server_port+[char]10)
}catch{
    if($previous){Write-CidAtomic $dest $previous}
    elseif([IO.File]::Exists($dest)){[IO.File]::Delete($dest)}
    throw
}
foreach($item in 'desktop-password','relay-backend'){
    $file=Join-Path $dir $item
    $size=if($item -eq 'desktop-password'){24}else{32}
    if(!(Test-Path $file)){Write-CidAtomic $file (New-CidRandomHex $size)}
}
Initialize-CidIdentity
# An update must not create legacy volumes beside the active private pair.
if($DeferVolumes -or $UpdateNode){return}
foreach($vol in 'cid_home_v1','cid_workspace_v1'){
    $existing=docker volume ls --filter "name=^$vol$" --format '{{.Name}}'
    if($LASTEXITCODE){throw 'Docker not available'}
    if($existing -notcontains $vol){docker volume create --label cid.owner=claude-in-docker $vol | Out-Null}
    if((docker volume inspect --format '{{index .Labels "cid.owner"}}' $vol) -ne 'claude-in-docker'){throw "Unexpected volume owner for $vol"}
}
'Private node settings and independent volumes are ready.'
