#requires -Version 7.4
# No secrets on the command line or in responses. All changes share the lifecycle lock.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
function Get-NodeKind($o){return Get-CidProtocol $o}
function Get-NodeId($o,$ip){
    $value=($o|ConvertTo-Json -Compress -Depth 15)+"/$ip"
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($value))).Substring(0,24)
}
function Invoke-NodeManager($request){
    $dir="$root\local\secrets"
    $file="$dir\nodes.dpapi"
    $role='nodes/v1'
    $cfg=[IO.File]::ReadAllText("$dir\node.json")|ConvertFrom-Json -AsHashtable
    $pin=[IO.File]::ReadAllLines("$dir\node.pin")
    if($pin.Count -lt 2 -or $pin[1] -ne [string]$cfg.outbounds[0].server_port){throw 'Incomplete configuration'}
    $ip=$pin[0]
    $current=ConvertTo-CidEndpoint $cfg.outbounds[0]
    $current.server=$ip
    $active=Get-NodeId $current $ip
    $entries=if(Test-Path $file){Read-CidRecord $file $role}else{[ordered]@{}}
    if(!$entries.Contains($active)){$entries[$active]=@{label='原有节点';endpoint=$current;ip=$ip}}
    $pair=@(Get-CidOwnedStack)
    if($pair.Count -ne 2){throw 'Stack not installed'}
    $edge=$pair|Where-Object Name -eq '/claude-in-docker-net-1'
    $desk=$pair|Where-Object Name -eq '/claude-in-docker-desktop-1'
    Assert-CidRuntimePolicy $desk $edge (Get-CidMode)
    $offline=@($pair|Where-Object {$_.State.Running -or $_.State.Restarting -or $_.State.Paused}).Count -eq 0
    if($request.action -eq 'list'){
        $items=@(foreach($key in $entries.Keys){
            $entry=$entries[$key]
            @{id=$key;name=[string]$entry.label;kind=(Get-NodeKind $entry.endpoint);active=($active -ceq $key);port=[int]$entry.endpoint.server_port}
        })
        return @{items=$items;offline=$offline}
    }
    if(!$offline){return @{error='请先在控制台停止桌面。'}}
    if($request.action -eq 'delete'){
        if(!$entries.Contains($request.id) -or $request.id -eq $active){throw 'Protected node'}
        $entries.Remove($request.id)
        Save-CidRecord $file $role $entries
        return @{ok=$true}
    }
    if($request.action -eq 'use'){
        $entry=$entries[$request.id]
        if(!$entry){throw 'Unknown profile'}
        $o=ConvertTo-CidEndpoint $entry.endpoint
        $ip=$entry.ip
    }elseif($request.action -eq 'add'){
        if($entries.Count -ge 32){return @{error='最多保存 32 个节点，请先移除不用的节点。'}}
        $label=([string]$request.label).Trim()
        if($label -notmatch '^[\p{L}\p{N} _.-]{1,24}$'){return @{error='名称请使用 1 到 24 个汉字、字母、数字或 . _ -。'}}
        if($request.mode -eq 'link' -and $request.uri -match '^(?:https?://|hysteria2?://|hy2://|tuic://)'){return @{error='请使用单个 TCP 节点链接，不支持订阅地址或 UDP 隧道。'}}
        if($request.uri -match '[?&]type=(ws|grpc|httpupgrade|xhttp)(&|#|$)'){return @{error='暂不支持此传输方式，请使用 TCP 节点。'}}
        try{$o=Read-CidEndpoint $request.uri}catch{return @{error='节点格式或参数无效，请核对协议、端口和认证信息。'}}
        $hostMode=$o.server -ceq 'host.docker.internal'
        if(($request.mode -eq 'host') -ne $hostMode -or ($request.mode -eq 'socks' -and $o.type -ne 'socks') -or
          ($request.mode -notin 'host','socks','link')){return @{error='代理类型不匹配。本机端口请选择 Windows 代理。'}}
        $ip=([string]$request.ip).Trim()
        if($hostMode){$ip=$o.server}
        elseif(Test-CidIPv4 $o.server){
            if($ip -and $ip -ne $o.server){return @{error='固定地址与链接中的 IP 不一致。'}}
            $ip=$o.server
        }elseif(!$ip -and $request.resolve -eq $true){
            try{$ip=Resolve-CidPin $o.server}catch{return @{error='加密解析失败，请填写可信的公网 IPv4。'}}
        }
    }else{throw 'Unknown operation'}
    $relay=Get-CidRelayProfile
    if($relay){try{Assert-CidRelayPort $relay.Address $ip $o.server_port}catch{return @{error='同 IP 时请避开转发端口 80、443、14443、17444。'}}}
    if($o.server -ceq 'host.docker.internal'){
        if($ip -cne $o.server -or $o.server_port -eq (Get-CidLocalPort)){throw 'Host mismatch'}
        if($edge.Config.Labels.'io.cid.host-socks' -ne '1'){return @{error='请先更新 CǐD，再使用 Windows 代理。'}}
    }elseif(!(Test-CidIPv4 $ip)){return @{error='请填写公网 IPv4，或选择自动解析域名。'}}
    $o.server=$ip
    $key=Get-NodeId $o $ip
    if($request.action -eq 'add'){
        if($entries.Contains($key)){return @{error='已保存此节点，可在列表中直接选择。'}}
        $entries[$key]=@{label=$label;endpoint=$o;ip=$ip}
    }
    $dns=if($cfg.dns.servers[1].server -eq '9.9.9.9'){'Quad9'}else{'Cloudflare'}
    # Persist the old endpoint first, so a failed startup never loses the previous choice.
    $blocked=if($relay){$relay.Domain}else{'relay.cid.invalid'}
    $rendered=New-CidNodeProfile $o $dns $blocked|ConvertTo-Json -Depth 25 -Compress
    Test-CidNodeConfig local $rendered $ip
    Save-CidRecord $file $role $entries
    $latest=@(Get-CidOwnedStack)
    if($latest.Count -ne 2 -or @($latest|Where-Object {$_.State.Running -or $_.State.Restarting}).Count){throw 'Concurrent start'}
    Set-CidNodeFiles $dir $rendered $ip $o.server_port
    return @{ok=$true}
}
if($MyInvocation.InvocationName -eq '.'){return}
$lock=$null
try{
    $line=[Console]::ReadLine()
    if(!$line -or $line.Length -gt 60000){throw 'Invalid request'}
    $request=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($line))|ConvertFrom-Json -AsHashtable
    Find-CidDocker
    $lock=[IO.File]::Open("$root\local\operation.lock",'OpenOrCreate','ReadWrite','None')
    Assert-CidReady
    Invoke-NodeManager $request|ConvertTo-Json -Depth 5 -Compress
}catch{'{"error":"操作未完成。请检查 Docker、节点配置及是否正在维护。"}'}
finally{if($lock){$lock.Dispose()}}
