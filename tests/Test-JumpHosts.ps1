#requires -Version 7.4
# Policy unit tests. No changes to the firewall, accounts, or network.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$root/windows/JumpHosts.ps1"
$known='ssh-ed25519 '+('A'*68)
$label='[192.0.2.10]:2222'
if((Select-CidJumpKey $label @("$label $known")) -cne $known){throw 'missing exact key'}
foreach($line in "* $known","192.0.2.10 $known","@revoked $label $known"){
    try{Select-CidJumpKey $label @($line);throw 'unexpected key'}catch{if($_.Exception.Message -ne 'TRUST'){throw}}
}
try{Select-CidJumpKey $label @("$label $known","$label $($known.Replace('A','B'))");throw 'conflict'}catch{if($_.Exception.Message -ne 'TRUST'){throw}}
'PASS exact host and port, wildcard, revoked and conflicting host keys'
function Get-CidJumpKey($Row){return 'ssh-ed25519 '+('A'*68)}
function Assert-Refused($row){
    try{Assert-CidJump $row}catch{return}
    throw 'Unexpected grant'
}
$empty=[pscustomobject]@{revision=0;items=@()}
$r=[pscustomobject]@{op='add';ip='192.0.2.123';user='alice';port='22';revision=0;id=$null}
$p=New-CidJumpPlan $empty $r
if($empty.items.Count -or $p.items.Count -ne 1 -or (Get-CidJumpEndpoints $p) -ne '192.0.2.123:22'){throw 'add'}
$blocked=@(Get-CidBlockedRanges $p)
if(($blocked -join ',') -ne '::/1,8000::/1,0.0.0.0-192.0.2.122,192.0.2.124-255.255.255.255'){throw 'address boundaries'}
$r.revision=1
try{New-CidJumpPlan $p $r;throw 'not refused'}catch{if($_.Exception.Message -ne 'DUPLICATE'){throw}}
$r.ip='192.0.2.124';$r.port='2222'
$pair=New-CidJumpPlan $p $r
if(@(Get-CidJumpEndpoints $pair).Count -ne 2 -or (Get-CidBlockedRanges $pair)[3] -ne '192.0.2.125-255.255.255.255'){throw 'adjacent addresses'}
$r.id=$p.items[0].id
foreach($op in 'edit','pause','resume','remove'){
    $r.op=$op;$r.revision=$p.revision
    $p=New-CidJumpPlan $p $r
    if($op -in 'edit','resume'){
        if((Get-CidJumpEndpoints $p) -ne '192.0.2.124:2222'){throw $op}
    }elseif(@(Get-CidJumpEndpoints $p).Count -or (Get-CidBlockedRanges $p) -ne 'Any'){throw $op}
}
if($p.items.Count){throw 'removal'}
'PASS add, edit, pause, resume, remove, duplicate, adjacent addresses and ports'
foreach($ip in 'localhost','127.0.0.1','::1','127.1','192.168.65.254','192.168.65.1','169.254.169.254','224.1.2.3','0.0.0.0','192.0.2.0/24','192.0.2.*','192.0.2.999','192.0.2.11;whoami'){
    $r.ip=$ip;Assert-Refused $r
}
$r.ip='192.0.2.1'
foreach($port in '0','-1','65536','22-99','22;whoami',('22'+[char]10)){$r.port=$port;Assert-Refused $r}
$r.port='22'
foreach($user in '-F','/tmp/id','x&exit','x;whoami','a b','a@host',('alice'+[char]10)){$r.user=$user;Assert-Refused $r}
'PASS loopback, metadata, local gateways, aliases, ranges, command arguments denied'
