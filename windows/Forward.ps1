#requires -Version 7.4
param([ValidateSet('status','save')]$Action='status',[string]$Domain,[string]$Address)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
$service=Get-Service CIDRelay -ErrorAction SilentlyContinue
$p=Get-CidRelayProfile
if($Action -eq 'status'){
    $state=if(!$service){'new'}elseif($service.Status -eq 'Running'){'on'}else{'off'}
    "$state|$($p.Domain)|$($p.Address)"
    return
}
$guard=[IO.File]::Open("$root/local/operation.lock",'OpenOrCreate','ReadWrite','None')
try{
    Assert-CidReady
    if($service -or (Test-Path local/relay/windows/relay.host) -or (Get-CidMode) -ne 'local'){throw 'Already paired or SSH active'}
    Find-CidDocker
    $pair=@(Get-CidOwnedStack)
    if($pair.Count -ne 2 -or @($pair|Where-Object {$_.State.Status -ne 'exited'}).Count){throw 'Stop both containers first'}
    $desk=$pair|Where-Object Name -eq '/claude-in-docker-desktop-1'
    $edge=$pair|Where-Object Name -eq '/claude-in-docker-net-1'
    Assert-CidRuntimePolicy $desk $edge local
    $dir="$root/local/secrets"
    $ip=[IO.File]::ReadAllLines("$dir/node.pin")[0]
    $envPath="$root/.env"
    $old=[IO.File]::ReadAllText($envPath)
    $before=[IO.File]::ReadAllText("$dir/node.json")
    $cfg=$before|ConvertFrom-Json -AsHashtable
    $o=ConvertTo-CidEndpoint $cfg.outbounds[0]
    $next=Set-CidRelayValues $old $Domain $Address $ip $o.server_port
    $o.server=$ip
    $dns=if($cfg.dns.servers[1].server -eq '9.9.9.9'){'Quad9'}else{'Cloudflare'}
    $after=New-CidNodeProfile $o $dns $Domain|ConvertTo-Json -Depth 25 -Compress
    Test-CidNodeConfig local $after $ip
    try{
        Write-CidAtomic "$dir/node.json" $after
        Write-CidAtomic $envPath $next
        Assert-CidRelayPolicy -Required
        Start-CidStack local
    }catch{
        if(!(Test-CidPending)){
            Write-CidAtomic $envPath $old
            Write-CidAtomic "$dir/node.json" $before
        }
        throw
    }
}finally{$guard.Dispose()}
