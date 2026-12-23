#requires -Version 7.4
# Isolated manager store, synthetic endpoints, actual offline sing-box checker.
$ErrorActionPreference='Stop'
$source=Split-Path $PSScriptRoot
. "$source/windows/NodeManager.ps1"
Find-CidDocker
$root=Join-Path $source ('local\qa\profile-'+[guid]::NewGuid().ToString('N'))
$store="$root\local\secrets"
Protect-CidPrivate $store
Push-Location $source
try{
    function Get-CidOwnedStack {
        @(@{Name='/claude-in-docker-desktop-1';State=@{Running=$false}},
          @{Name='/claude-in-docker-net-1';State=@{Running=$false};Config=@{Labels=@{'io.cid.host-socks'='1'}}})
    }
    function Assert-CidRuntimePolicy {}
    function Get-CidMode {'local'}
    function Check($ok,$msg){if(!$ok){throw $msg}}
    function Apply-Profile($req){
        $reply=Invoke-NodeManager $req
        Check ($reply.ok -eq $true) ("Profile "+$req.action+' '+$reply.error)
        $view=Invoke-NodeManager @{action='list'}
        Check ($view.offline -and @($view.items|Where-Object active).Count -eq 1) 'Active selection'
        Check (($view|ConvertTo-Json -Depth 8) -notmatch 'fixtureSecret|1\.1\.1\.1|127\.0\.0\.1') 'Sensitive response'
        return $view
    }
    $entry=Read-CidEndpoint 'socks5://1.1.1.1:1080'
    Write-CidAtomic "$store\node.json" ((New-CidNodeProfile $entry Quad9 'relay.cid.invalid')|ConvertTo-Json -Depth 24 -Compress)
    Write-CidAtomic "$store\node.pin" ("1.1.1.1"+[char]10+"1080"+[char]10)
    $first=(Invoke-NodeManager @{action='list'}).items[0].id
    $a=Apply-Profile @{action='add';mode='host';label='Windows';uri='socks5://127.0.0.1:10808'}
    Check ($a.items.Count -eq 2 -and ($a.items|Where-Object active).kind -eq 'Windows SOCKS5') 'Host'
    $hostID=($a.items|Where-Object active).id
    $b=Apply-Profile @{action='add';mode='socks';label='专用';uri=('socks://user:'+'fixtureSecret%40@8.8.8.8:1080')}
    Check ($b.items.Count -eq 3) 'SOCKS'
    $c=Apply-Profile @{action='add';mode='link';label='TLS';uri=('trojan://'+'fixtureSecret@demo.example:443?security=tls');ip='9.9.9.9'}
    Check ($c.items.Count -eq 4) 'TLS'
    $d=Apply-Profile @{action='use';id=$first}
    Check (($d.items|Where-Object active).id -eq $first) 'Rollback'
    $e=Apply-Profile @{action='delete';id=$hostID}
    Check ($e.items.Count -eq 3) 'Removal'
    $cfg=Get-Content "$store\node.json" -Raw|ConvertFrom-Json
    Check ($cfg.dns.servers[1].server -eq '9.9.9.9' -and $cfg.outbounds.Count -eq 1 -and $cfg.outbounds[0].routing_mark -eq 1933) 'DNS and mark'
    $id=[guid]::NewGuid().ToString()
    $ss='ss://'+[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('aes-256-gcm:fixtureSecret')).TrimEnd('=')+'@1.1.1.1:8833#demo'
    $v=@{net='tcp';tls='tls';add='node.example';port=443;id=$id;aid='0';scy='auto'}
    $vm='vmess://'+[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($v|ConvertTo-Json -Compress)))
    $vl='vless://'+$id+'@node.example:443?security=tls&type=tcp'
    foreach($case in @(@($ss,'Shadowsocks'),@($vm,'VMess TLS'),@($vl,'VLESS TLS'))){
        $o=Read-CidEndpoint $case[0]
        $again=Read-CidEndpoint ($o|ConvertTo-Json -Depth 10)
        Check ((Get-CidProtocol $again) -eq $case[1]) 'Protocol roundtrip'
        $view=Apply-Profile @{action='add';mode='link';label='test';uri=$case[0];ip='1.1.1.1'}
        Check (($view.items|Where-Object active).kind -eq $case[1]) 'Selected protocol'
    }
    $null=Apply-Profile @{action='use';id=$first}
    $before=(Get-FileHash "$store\node.json").Hash
    foreach($bad in ($ss.Split('#')[0]+'?plugin=test'),($vl+'&allowInsecure=1'),($vm+'??'),($vl.Replace('tcp','ws')),'socks5://10.0.0.1:1080','socks://localhost:2375',('socks5://'+'user@8.8.8.8:1080'),'socks://1.1.1.1:1234?direct=1',('trojan://'+'dummy@site.example:443?allowInsecure=1'),'http://site.example:80'){
        $failed=$false
        try{$null=Read-CidEndpoint $bad}catch{$failed=$true}
        Check $failed 'Unexpected accepted endpoint'
    }
    $blocked=$false
    try{$null=Invoke-NodeManager @{action='delete';id=$first}}catch{$blocked=$true}
    Check ($blocked -and (Get-FileHash "$store\node.json").Hash -eq $before) 'Active deletion'
    'PASS synthetic profile add/switch/delete, DPAPI, previous choice, Quad9, validation, redaction'
}finally{
    Pop-Location
    foreach($name in 'nodes.dpapi','node.pin','node.json'){
        if(Test-Path -LiteralPath "$store\$name"){Remove-Item -LiteralPath "$store\$name"}
    }
    foreach($folder in $store,"$root\local",$root){[IO.Directory]::Delete($folder,$false)}
}
