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
function ConvertTo-CidEndpoint($Original){
    $uuid=[guid]::Empty
    $addr=[string]$Original.server
    if($addr -ne '__CID_NODE_V4__' -and !(Test-CidIPv4 $addr) -and
        ($addr.Length -gt 253 -or $addr -notmatch '^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$')){throw 'Invalid endpoint'}
    if(![guid]::TryParseExact([string]$Original.uuid,'D',[ref]$uuid) -or $uuid -eq [guid]::Empty -or
        [string]$Original.server_port -notmatch '^[0-9]{1,5}$' -or [int]$Original.server_port -notin (1..65535)){throw 'Invalid port or ID'}
    $tls=$Original.tls
    if($Original.type -cne 'vless' -or $tls.enabled -isnot [bool] -or !$tls.enabled -or
       $tls.reality.enabled -isnot [bool] -or !$tls.reality.enabled -or $tls.insecure -or $Original.transport -or
       $Original.flow -notin 'xtls-rprx-vision','',$null -or $Original.packet_encoding -notin 'xudp','packetaddr','',$null){throw 'Requires VLESS TCP Reality'}
    if([string]$tls.reality.public_key -cnotmatch '^[a-zA-Z0-9_-]{43}$' -or [string]$tls.reality.short_id -notmatch '^(?:[a-f0-9]{2}){0,8}$' -or
        [string]$tls.server_name -notmatch '^(?:[a-z0-9][a-z0-9-]{0,62}\.)+[a-z][a-z0-9-]{0,62}$'){throw 'Invalid Reality fields'}
    $fp=if($tls.utls.fingerprint){[string]$tls.utls.fingerprint}else{'chrome'}
    if($fp -cnotin 'chrome','firefox','edge','safari','ios','android','random','randomized'){throw 'Unsupported client'}
    $safe=[ordered]@{type='vless';server=$addr;server_port=[int]$Original.server_port;uuid=$uuid.ToString('D');flow=[string]$Original.flow;
       tls=[ordered]@{enabled=$true;server_name=[string]$tls.server_name;utls=@{enabled=$true;fingerprint=$fp};
            reality=@{enabled=$true;public_key=[string]$tls.reality.public_key;short_id=[string]$tls.reality.short_id}}}
    if($Original.packet_encoding){$safe.packet_encoding=[string]$Original.packet_encoding}
    return $safe
}
function Read-CidEndpoint([string]$Content){
    try {
        if($Content.Length -gt 524288){throw 'Large input'}
        $text=$Content.Trim()
        if($text.StartsWith('{')){
            $data=$text |ConvertFrom-Json -AsHashtable -Depth 32
            $possible=if($data.type -eq 'vless'){@($data)}else{@($data.outbounds |Where-Object {$_.type -eq 'vless'})}
            if(@($possible).Count -ne 1){throw 'Need one endpoint'}
            return ConvertTo-CidEndpoint @($possible)[0]
        }
        $text=$text.Replace('vless\://','vless://').Replace('\.','.')
        if($text -match '[\x00-\x20\\]' -or $text.Length -gt 8192){throw 'Invalid characters'}
        $u=[uri]::new($text,[UriKind]::Absolute)
        if($u.Scheme -ne 'vless' -or $u.AbsolutePath -notin '','/' -or $u.Port -lt 1){throw 'Not VLESS'}
        $q=@{}
        foreach($part in $u.Query.TrimStart('?').Split('&')){
            $pair=$part.Split('=',2)
            if($pair.Length -ne 2 -or $q.ContainsKey($pair[0]) -or $pair[0] -notin 'security','flow','encryption','fp','sni','sid','pbk','type','spx','support-x25519mlkem768','headerType','packetEncoding'){throw 'Unsupported or duplicate option'}
            $q[$pair[0]]=[uri]::UnescapeDataString($pair[1])
        }
        if($q.security -cne 'reality' -or $q.type -notin $null,'tcp','raw' -or $q.encryption -notin $null,'none' -or $q.headerType -notin $null,'none'){throw 'Unsupported transport'}
        return ConvertTo-CidEndpoint @{type='vless';server=$u.Host;server_port=$u.Port;uuid=$u.UserInfo;flow=$q.flow;packet_encoding=$q.packetEncoding;
           tls=@{enabled=$true;server_name=$q.sni;utls=@{fingerprint=$q.fp};reality=@{enabled=$true;public_key=$q.pbk;short_id=$q.sid}}}
    }catch{throw '无法识别节点。请提供一个 VLESS TCP Reality 链接或单节点 sing-box JSON，并核对地址、端口、SNI 和 Reality 参数。'}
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
function Test-CidNodeConfig([string]$Tag,[string]$Config,[string]$IP){
    if($Tag -cnotmatch '^(local|setup-[a-f0-9]{12})$' -or !(Test-CidIPv4 $IP) -or !$Config.Contains('__CID_NODE_V4__')){
        throw 'Invalid local node validation input'
    }
    # Only stdin carries the config. Neither the checker nor its parser errors
    # are allowed to put node credentials in the installer log.
    $Config.Replace('__CID_NODE_V4__',$IP) | docker run --pull never --rm -i --network none --read-only --cap-drop ALL --security-opt no-new-privileges --entrypoint /usr/local/bin/sing-box "claude-in-docker/net:$Tag" check -c stdin 2>$null |Out-Null
    if($LASTEXITCODE){throw 'Node configuration rejected by sing-box'}
}
