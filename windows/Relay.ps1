#requires -Version 7.4
# The address goes only to net. The desktop application does not receive
# either the public domain or the relay's address in its environment.
function Get-CidRelayProfile([string]$Base=$root,[switch]$Required){
    $path=Join-Path $Base '.env'
    $settings=@{}
    if([IO.File]::Exists($path)){
        foreach($line in [IO.File]::ReadAllLines($path)){
            if($line -notmatch '^\s*(?:export\s+)?CID_RELAY_(HOST|ADDRESS)\b'){continue}
            if($line -cnotmatch '\ACID_RELAY_(HOST|ADDRESS)=([a-z0-9.-]*)\z' -or $settings.ContainsKey($Matches[1])){
                throw 'Use exactly one unquoted lowercase value per CID_RELAY setting in .env'
            }
            $settings[$Matches[1]]=$Matches[2]
        }
    }
    foreach($key in 'HOST','ADDRESS'){
        $override=[Environment]::GetEnvironmentVariable("CID_RELAY_$key")
        if($null -ne $override -and $override -cne [string]$settings[$key]){throw 'A relay environment override conflicts with .env'}
    }
    $domain=[string]$settings.HOST
    $ip=[string]$settings.ADDRESS
    if(!$ip -and !$domain -and !$Required){return}
    Assert-CidRelayAddress $domain $ip
    [pscustomobject]@{Domain=$domain;Address=$ip}
}
function Assert-CidRelayPort([string]$Address,[string]$NodeIP,[int]$Port){
    if($Address -eq $NodeIP -and ($Port -notin (1..65535) -or $Port -in 80,443,14443,17444)){throw 'Relay port conflict'}
}
function Set-CidRelayValues([string]$Text,[string]$Domain,[string]$Address,[string]$NodeIP,[int]$Port){
    Assert-CidRelayAddress $Domain $Address
    Assert-CidRelayPort $Address $NodeIP $Port
    $clean=$Text -creplace '(?m)^CID_RELAY_(HOST|ADDRESS)=.*\n?', ''
    return $clean.TrimEnd()+[char]10+"CID_RELAY_HOST=$Domain"+[char]10+"CID_RELAY_ADDRESS=$Address"+[char]10
}
function Assert-CidRelayAddress($domain,$ip){
    if(!(Test-CidIPv4 $ip) -or $domain.Length -gt 253 -or
        $domain -cnotmatch '\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z' -or
        $domain -match '(^|\.)(localhost|local|internal|invalid|test|onion|example|example\.(com|net|org))$'){
        throw 'Set CID_RELAY_HOST and CID_RELAY_ADDRESS together in .env using your actual DNS name and a public IPv4'
    }
}
function Assert-CidRelayPolicy([string]$Base=$root,[switch]$Required){
    $profile=Get-CidRelayProfile $Base -Required:$Required
    if(!$profile){return}
    $dir=Join-Path $Base 'local/secrets'
    $node=[IO.File]::ReadAllText("$dir/node.json")|ConvertFrom-Json
    $endpoint=[IO.File]::ReadAllLines("$dir/node.pin")[0]
    Assert-CidRelayPort $profile.Address $endpoint $node.outbounds[0].server_port
    $dns=@($node.dns.rules |Where-Object {$_.action -eq 'predefined' -and $_.rcode -eq 'NXDOMAIN' -and $_.domain_suffix -ccontains $profile.Domain})
    $routes=@($node.route.rules |Where-Object {$_.action -eq 'reject' -and $_.domain -ccontains $profile.Domain})
    if(!$dns.Count -or !$routes.Count){throw 'Relay isolation missing. Stop the desktop and run cid.cmd node update with the original node file.'}
}
function Test-CidRelayIsolation([string]$Container){
    $profile=Get-CidRelayProfile
    if(!$profile){'SKIP relay-only checks (local installation)';return}
    Assert-CidRelayPolicy -Required
    $service=(docker inspect $Container|ConvertFrom-Json)[0]
    if($LASTEXITCODE -or $service.Config.Env -cnotcontains "CID_RELAY_ADDRESS=$($profile.Address)"){throw 'Unexpected relay firewall setting'}
    $table=docker exec $Container nft -j list set inet cid relay 2>$null |ConvertFrom-Json
    if($LASTEXITCODE){throw 'Cannot read the network firewall set'}
    $sets=@($table.nftables |Where-Object {$_.set.name -ceq 'relay' -and $_.set.table -ceq 'cid' -and $_.set.family -ceq 'inet'})
    if($sets.Count -ne 1 -or $sets[0].set.elem -cnotcontains $profile.Address){throw 'Missing relay firewall element'}
    # Only the stateless probe joins net. No Windows mount, user profile or
    # interactive desktop receives the values, even temporarily.
    $code=[IO.File]::ReadAllText("$root/tests/network.py")
    $check="relay_target=('$($profile.Domain)','$($profile.Address)')"+[char]10+$code
    $check | docker run --rm --pull never -i --network "container:$Container" --read-only --cap-drop ALL --security-opt no-new-privileges --user 1000:1000 --entrypoint python3 claude-in-docker/desktop:local -I -B -
    if($LASTEXITCODE){throw 'Relay isolation probe failed'}
}
