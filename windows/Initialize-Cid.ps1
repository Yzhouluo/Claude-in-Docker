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
$dest=Join-Path $dir node.json
if((Test-Path $dest) -and !$UpdateNode){throw 'Node already initialized; use -UpdateNode explicitly'}
$cfg=New-CidNodeProfile $original $BackupDNS $blocked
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
