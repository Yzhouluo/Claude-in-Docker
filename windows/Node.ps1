#requires -Version 7
# Closed schema. A node import cannot install a new listener, arbitrary route,
# DNS rule, file path, external helper or TLS trust override.
function Test-CidIPv4([string]$Address){
    $ip=$null
    if(![Net.IPAddress]::TryParse($Address,[ref]$ip) -or $ip.AddressFamily -ne 'InterNetwork' -or $ip.ToString() -cne $Address){return $false}
    $b=$ip.GetAddressBytes()
    return ($b[0] -notin 0,10,127 -and $b[0] -lt 224 -and
        $Address -notmatch '^(192\.168|169\.254|172\.(1[6-9]|2\d|3[01])|100\.(6[4-9]|[7-9]\d|1[0-1]\d|12[0-7])|198\.(18|19)|192\.0\.0|192\.0\.2|192\.88\.99|198\.51\.100|203\.0\.113)\.')
}
function Read-CidBase64([string]$value){
    $b=$value.Replace('-','+').Replace('_','/')
    if($b -cnotmatch '^[a-zA-Z0-9+/]+={0,2}$'){throw 'Invalid Base64'}
    $b+='='*((4-$b.Length%4)%4)
    return [Text.UTF8Encoding]::new($false,$true).GetString([Convert]::FromBase64String($b))
}
function Get-CidProtocol($o){
    switch($o.type){
        'vmess' {return 'VMess TLS'}
        'shadowsocks' {return 'Shadowsocks'}
        'trojan' {return 'Trojan TLS'}
        'socks' {if($o.server -eq 'host.docker.internal'){return 'Windows SOCKS5'};return '专用 SOCKS5'}
        'vless' {if($o.tls.reality.enabled){return 'VLESS Reality'};return 'VLESS TLS'}
        default {throw 'Unknown protocol'}
    }
}
function ConvertTo-CidProxy($Original){
    $addr=[string]$Original.server
    $port=[int]$Original.server_port
    if($port -lt 1 -or $port -gt 65535){throw 'Port'}
    $out=[ordered]@{type=$Original.type;server=$addr;server_port=$port}
    if($Original.type -ceq 'socks'){
        if($Original.version -and $Original.version -cne '5'){throw 'Only SOCKS5'}
        $out.version='5'
        # No UDP ASSOCIATE to a dynamically chosen second endpoint.
        $out.network='tcp'
        if($addr -cin '127.0.0.1','localhost','host.docker.internal'){
            if($port -lt 1024 -or $port -in 2375,2376,3389,5353,5985,5986,13300,14443){throw 'Reserved port'}
            $out.server='host.docker.internal'
        }
        if([bool]$Original.username -ne [bool]$Original.password){throw 'Credentials'}
        if($Original.username){$out.username=[string]$Original.username}
    }elseif($Original.type -ceq 'shadowsocks'){
        if($Original.method -cnotin 'aes-128-gcm','aes-256-gcm','chacha20-ietf-poly1305' -or
           !$Original.password -or $Original.plugin -or $Original.plugin_opts -or $Original.transport){throw 'Shadowsocks AEAD only'}
        $out.method=[string]$Original.method
        $out.network='tcp'
    }elseif($Original.type -ceq 'trojan'){
        $sni=[string]$Original.tls.server_name
        if(!$Original.password -or $Original.tls.enabled -ne $true -or $Original.tls.insecure -or $Original.transport -or
            $sni -notmatch '^(?:[a-z0-9][a-z0-9-]{0,62}\.)+[a-z][a-z0-9-]{0,62}$'){throw 'Requires Trojan TCP TLS'}
        $out.tls=[ordered]@{enabled=$true;server_name=$sni}
    }else{throw 'Protocol'}
    if($Original.password){$out.password=[string]$Original.password}
    foreach($field in $out.username,$out.password){
        if($field -and ($field -match '[\x00-\x1f\x7f]|__CID_NODE_V4__' -or [Text.Encoding]::UTF8.GetByteCount($field) -gt 255)){throw 'Credentials'}
    }
    if($out.server -cne '__CID_NODE_V4__' -and !(Test-CidIPv4 $out.server) -and
        ($out.server.Length -gt 253 -or $out.server -notmatch '^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$')){throw 'Endpoint'}
    return $out
}
function Read-CidProxyUri([uri]$u){
    $auth=$u.UserInfo
    if($auth -match '%(?![a-f0-9]{2})'){throw 'Invalid encoding'}
    if($u.Scheme -eq 'ss'){
        if($u.Query){throw 'Plugins unavailable'}
        $method,$pass=(Read-CidBase64 ([uri]::UnescapeDataString($auth))).Split(':',2)
        return ConvertTo-CidProxy @{type='shadowsocks';server=$u.Host;server_port=$u.Port;method=$method;password=$pass}
    }
    if($u.Scheme -in 'socks','socks5'){
        if($u.Query){throw 'Unexpected options'}
        $name=$pass=''
        if($auth){
            if($auth.Contains(':')){
                $a=$auth.Split(':',2)
                $name=[uri]::UnescapeDataString($a[0]);$pass=[uri]::UnescapeDataString($a[1])
            }else{
                $b=[uri]::UnescapeDataString($auth).Replace('-','+').Replace('_','/')
                $b+='='*((4-$b.Length%4)%4)
                $decoded=[Text.UTF8Encoding]::new($false,$true).GetString([Convert]::FromBase64String($b))
                $name,$pass=$decoded.Split(':',2)
            }
            if(!$name -or !$pass){throw 'Credentials'}
        }
        return ConvertTo-CidProxy @{type='socks';server=$u.Host;server_port=$u.Port;username=$name;password=$pass}
    }
    $q=@{}
    if($u.Query){
        foreach($v in $u.Query.TrimStart('?').Split('&')){
            $key,$value=$v.Split('=',2)
            if($key -notin 'sni','security','type','allowInsecure' -or $q.ContainsKey($key) -or !$value){throw 'Invalid TLS option'}
            $q[$key]=[uri]::UnescapeDataString($value)
        }
    }
    if($q.security -notin $null,'tls' -or $q.type -notin $null,'tcp','raw' -or $q.allowInsecure -notin $null,'0','false'){throw 'Invalid TLS'}
    $sni=if($q.sni){$q.sni}else{$u.Host}
    return ConvertTo-CidProxy @{type='trojan';server=$u.Host;server_port=$u.Port;password=[uri]::UnescapeDataString($auth);tls=@{enabled=$true;server_name=$sni}}
}
function ConvertTo-CidEndpoint($Original){
    if($Original.server -in 'host.docker.internal','localhost','127.0.0.1' -and $Original.type -ne 'socks'){throw 'Host proxy must be SOCKS'}
    if($Original.type -cin 'socks','trojan','shadowsocks'){return ConvertTo-CidProxy $Original}
    $uuid=[guid]::Empty
    $addr=[string]$Original.server
    if($addr -ne '__CID_NODE_V4__' -and !(Test-CidIPv4 $addr) -and
        ($addr.Length -gt 253 -or $addr -notmatch '^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$')){throw 'Invalid endpoint'}
    if(![guid]::TryParseExact([string]$Original.uuid,'D',[ref]$uuid) -or $uuid -eq [guid]::Empty -or
        [string]$Original.server_port -notmatch '^[0-9]{1,5}$' -or [int]$Original.server_port -notin (1..65535)){throw 'Invalid port or ID'}
    $tls=$Original.tls
    if($Original.type -ceq 'vmess' -or ($Original.type -ceq 'vless' -and !$tls.reality.enabled)){
        $sni=[string]$tls.server_name
        if($tls.enabled -isnot [bool] -or !$tls.enabled -or $tls.insecure -or $Original.transport -or
           $tls.reality -or $Original.flow -or $Original.packet_encoding -or $Original.alter_id -or
           $sni -notmatch '^(?:[a-z0-9][a-z0-9-]{0,62}\.)+[a-z][a-z0-9-]{0,62}$'){throw 'TCP TLS required'}
        $o=[ordered]@{type=$Original.type;server=$addr;server_port=[int]$Original.server_port;uuid=$uuid.ToString('D');tls=[ordered]@{enabled=$true;server_name=$sni}}
        if($Original.type -eq 'vmess'){
            if($Original.security -notin $null,'','auto','aes-128-gcm','chacha20-poly1305'){throw 'VMess security'}
            $o.security=if($Original.security){$Original.security}else{'auto'}
        }
        if($tls.utls.fingerprint){
            if($tls.utls.fingerprint -cnotin 'chrome','firefox','edge','safari','ios','android','random','randomized'){throw 'Unsupported client'}
            $o.tls.utls=@{enabled=$true;fingerprint=$tls.utls.fingerprint}
        }
        return $o
    }
    if($Original.type -cne 'vless' -or $tls.enabled -isnot [bool] -or !$tls.enabled -or
       $tls.reality.enabled -isnot [bool] -or !$tls.reality.enabled -or $tls.insecure -or $Original.transport -or
       $Original.flow -notin 'xtls-rprx-vision','',$null -or $Original.packet_encoding -notin 'xudp','packetaddr','',$null){throw 'Requires VLESS TCP Reality'}
    if([string]$tls.reality.public_key -cnotmatch '^[a-zA-Z0-9_-]{43}$' -or [string]$tls.reality.short_id -notmatch '^(?:[a-f0-9]{2}){0,8}$' -or
        [string]$tls.server_name -notmatch '^(?:[a-z0-9][a-z0-9-]{0,62}\.)+[a-z][a-z0-9-]{0,62}$'){throw 'Invalid Reality fields'}
    $fp=if($tls.utls.fingerprint){[string]$tls.utls.fingerprint}else{'chrome'}
    if($fp -cnotin 'chrome','firefox','edge','safari','ios','android','random','randomized'){throw 'Unsupported client'}
    $safe=[ordered]@{type='vless';server=$addr;server_port=[int]$Original.server_port;uuid=$uuid.ToString('D');flow=[string]$Original.flow;
       tls=[ordered]@{enabled=$true;server_name=[string]$tls.server_name;utls=[ordered]@{enabled=$true;fingerprint=$fp};
            reality=[ordered]@{enabled=$true;public_key=[string]$tls.reality.public_key;short_id=[string]$tls.reality.short_id}}}
    if($Original.packet_encoding){$safe.packet_encoding=[string]$Original.packet_encoding}
    return $safe
}
function Read-CidEndpoint([string]$Content){
    try {
        if($Content.Length -gt 524288){throw 'Large input'}
        $text=$Content.Trim()
        if($text.StartsWith('{')){
            $data=$text |ConvertFrom-Json -AsHashtable -Depth 32
            $possible=if($data.type -in 'vless','trojan','socks','shadowsocks','vmess'){@($data)}else{@($data.outbounds |Where-Object {$_.type -in 'vless','trojan','socks','shadowsocks','vmess'})}
            if(@($possible).Count -ne 1){throw 'Need one endpoint'}
            return ConvertTo-CidEndpoint @($possible)[0]
        }
        $text=$text.Replace('vless\://','vless://').Replace('\.','.')
        if($text -match '[\x00-\x20\\]' -or $text.Length -gt 8192){throw 'Invalid characters'}
        if($text.StartsWith('vmess://')){
            $v=(Read-CidBase64 ($text.Substring(8).Split('#')[0]))|ConvertFrom-Json -AsHashtable -Depth 6
            if($v.insecure -or $v.net -cne 'tcp' -or $v.tls -cne 'tls' -or $v.type -notin $null,'','none' -or $v.aid -notin $null,'','0' -or $v.allowInsecure -notin $null,'','0','false'){throw 'VMess TCP TLS only'}
            $sni=if($v.sni){$v.sni}else{$v.add}
            return ConvertTo-CidEndpoint @{type='vmess';server=$v.add;server_port=$v.port;uuid=$v.id;security=$v.scy;tls=@{enabled=$true;server_name=$sni;utls=@{fingerprint=$v.fp}}}
        }
        $u=[uri]::new($text,[UriKind]::Absolute)
        if($u.Scheme -notin 'vless','socks','socks5','trojan','ss' -or $u.AbsolutePath -notin '','/' -or $u.Port -lt 1){throw 'Unsupported URI'}
        if($u.Scheme -ne 'vless'){return Read-CidProxyUri $u}
        $q=@{}
        foreach($part in $u.Query.TrimStart('?').Split('&')){
            $pair=$part.Split('=',2)
            if($pair.Length -ne 2 -or $q.ContainsKey($pair[0]) -or $pair[0] -notin 'security','flow','encryption','fp','sni','sid','pbk','type','spx','support-x25519mlkem768','headerType','packetEncoding'){throw 'Unsupported or duplicate option'}
            $q[$pair[0]]=[uri]::UnescapeDataString($pair[1])
        }
        if($q.security -cnotin 'reality','tls' -or $q.type -notin $null,'tcp','raw' -or $q.encryption -notin $null,'none' -or $q.headerType -notin $null,'none'){throw 'Unsupported transport'}
        if($q.security -eq 'tls'){
            if($q.pbk -or $q.sid -or $q.spx -or $q.flow -or $q.packetEncoding){throw 'Unexpected TLS options'}
            $sni=if($q.sni){$q.sni}else{$u.Host}
            return ConvertTo-CidEndpoint @{type='vless';server=$u.Host;server_port=$u.Port;uuid=$u.UserInfo;tls=@{enabled=$true;server_name=$sni;utls=@{fingerprint=$q.fp}}}
        }
        return ConvertTo-CidEndpoint @{type='vless';server=$u.Host;server_port=$u.Port;uuid=$u.UserInfo;flow=$q.flow;packet_encoding=$q.packetEncoding;
           tls=@{enabled=$true;server_name=$q.sni;utls=@{fingerprint=$q.fp};reality=@{enabled=$true;public_key=$q.pbk;short_id=$q.sid}}}
    }catch{throw '无法识别节点。请检查协议、加密方式和传输参数。'}
}
function Resolve-CidPin([string]$Domain){
    if(Test-CidIPv4 $Domain){return $Domain}
    if($Domain -notmatch '^(?:[a-z0-9-]+\.)+[a-z]+$'){throw 'Enter the public IPv4 manually'}
    # Called only after explicit user selection. Do not use system DNS for the node.
    $handler=[Net.Http.HttpClientHandler]::new()
    # HTTPS through the normal Windows build connection, including any
    # configured system proxy. Never send endpoint credentials or the link.
    $handler.AllowAutoRedirect=$false
    $client=[Net.Http.HttpClient]::new($handler)
    try {
        $client.Timeout=[TimeSpan]::FromSeconds(10)
        $client.DefaultRequestHeaders.Accept.ParseAdd('application/dns-json')
        $json=$client.GetStringAsync("https://1.1.1.1/dns-query?name=$Domain&type=A").GetAwaiter().GetResult()|ConvertFrom-Json
        $ips=@($json.Answer|Where-Object {$_.type -eq 1 -and (Test-CidIPv4 $_.data)}|ForEach-Object {$_.data}|Sort-Object -Unique)
        if(!$ips.Count){throw 'No public IPv4'}
        return $ips[0]
    }catch{throw '请手动填写可信的节点 IPv4，已停止自动解析。'}
    finally{$client.Dispose()}
}

function New-CidNodeProfile($Original,[ValidateSet('Cloudflare','Quad9')][string]$BackupDNS,[string]$Blocked){
    $backup=if($BackupDNS -eq 'Quad9'){
        @{type='https';tag='backup-dns';server='9.9.9.9';tls=@{enabled=$true;server_name='dns.quad9.net'};detour='dedicated'}
    }else{@{type='https';tag='backup-dns';server='1.0.0.1';detour='dedicated'}}
    # Quad9 may take more than three seconds for the first TLS + HTTP/2 request.
    $budget=if($BackupDNS -eq 'Quad9'){'8s'}else{'5s'}
    $retry=if($BackupDNS -eq 'Quad9'){'5s'}else{'3s'}
    # Copy the dial parameters only, never other proxies, listeners or routes.
    $node=ConvertTo-CidEndpoint $Original
    $node.server='__CID_NODE_V4__'
    $node.tag='dedicated'
    $node.routing_mark=1933
    $cfg=[ordered]@{
     log=@{level='error';timestamp=$true}
     dns=@{
       servers=@(@{type='https';tag='private-dns';server='1.1.1.1';detour='dedicated'},$backup)
       final='private-dns';strategy='ipv4_only';cache_capacity=4096;timeout=$budget;optimistic=@{enabled=$true;timeout='5m'}
       rules=@(
         @{domain_suffix=@('localhost','internal','local','localdomain','lan','home.arpa','invalid','onion','test','in-addr.arpa','ip6.arpa',$blocked);domain_regex=@('^[^.]+[.]?$');action='predefined';rcode='NXDOMAIN'},
         @{query_type=@('AAAA');action='predefined';rcode='NOERROR'},
         @{action='evaluate';server='private-dns';remove_client_subnet=$true;timeout='3s'},
         @{match_response=$true;ip_is_private=$true;action='reject';no_drop=$true},
         @{match_response=$true;response_rcode='NOERROR';action='respond'},
         @{match_response=$true;response_rcode='NXDOMAIN';action='respond'},
         @{action='evaluate';server='backup-dns';remove_client_subnet=$true;timeout=$retry},
         @{match_response=$true;ip_is_private=$true;action='reject';no_drop=$true},
         @{action='respond'}
       )
     }
     inbounds=@(@{type='tun';tag='apps';interface_name='tun0';address=@('172.29.254.1/30');auto_route=$true;strict_route=$true;stack='gvisor';route_exclude_address=@('127.0.0.0/8','172.16.0.0/12','192.168.65.0/24','__CID_NODE_V4__/32')})
     outbounds=@($node)
     route=@{auto_detect_interface=$true;rules=@(@{port=53;action='hijack-dns'},@{port=853;action='reject'},@{action='sniff';timeout='500ms'},@{domain=@($blocked);action='reject'},@{protocol='dns';action='hijack-dns'},@{ip_is_private=$true;action='reject'});final='dedicated'}
    }
    if($node.type -in 'socks','shadowsocks'){$cfg.route.rules+=@{network='udp';action='reject'}}
    return $cfg
}
function Set-CidNodeFiles([string]$dir,[string]$rendered,[string]$ip,[int]$port){
    $dest=Join-Path $dir node.json
    $pinFile=Join-Path $dir node.pin
    $previous=if(Test-Path $dest){[IO.File]::ReadAllText($dest)}
    try {
        Write-CidAtomic $dest $rendered
        Write-CidAtomic $pinFile ($ip+[char]10+$port+[char]10)
    }catch{
        if($previous){Write-CidAtomic $dest $previous}
        elseif([IO.File]::Exists($dest)){[IO.File]::Delete($dest)}
        throw
    }
}
function Test-CidNodeConfig([string]$Tag,[string]$Config,[string]$IP){
    if($IP -ceq 'host.docker.internal'){
        $o=($Config|ConvertFrom-Json).outbounds[0]
        if($o.type -cne 'socks' -or $o.version -cne '5' -or $o.network -cne 'tcp'){throw 'Host requires SOCKS5 TCP'}
        $IP='192.168.65.254' # Offline syntax check only. net resolves /etc/hosts at startup.
    }elseif(!(Test-CidIPv4 $IP)){throw 'Public IPv4 required'}
    if($Tag -cnotmatch '^(local|setup-[a-f0-9]{12})$' -or !$Config.Contains('__CID_NODE_V4__')){
        throw 'Invalid local node validation input'
    }
    # Only stdin carries the config. Neither the checker nor its parser errors
    # are allowed to put node credentials in the installer log.
    $Config.Replace('__CID_NODE_V4__',$IP) | docker run --pull never --rm -i --network none --read-only --cap-drop ALL --security-opt no-new-privileges --entrypoint /usr/local/bin/sing-box "claude-in-docker/net:$Tag" check -c stdin 2>$null |Out-Null
    if($LASTEXITCODE){throw 'Node configuration rejected by sing-box'}
}
