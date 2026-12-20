#requires -Version 7.4
param([ValidateSet('status','start','stop','restart','enable','disable')][string]$Action='status')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
. ./windows/Keyring.ps1
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$dir="$root/local/secrets"
$lock=$null
function Get-CheckedPair{
    $pair=@(Get-CidOwnedStack)
    if($pair.Count -ne 2){throw 'SETUP_REQUIRED'}
    $desk=$pair|Where-Object Name -eq '/claude-in-docker-desktop-1'
    $edge=$pair|Where-Object Name -eq '/claude-in-docker-net-1'
    Assert-CidRuntimePolicy $desk $edge (Get-CidMode)
    return $desk,$edge
}
function Format-ServiceState($item){
    $label=if(!$item.State.Running){'已停止'}elseif($item.State.Health.Status -eq 'healthy'){'运行正常'}else{'正在启动或需检查'}
    $limit=$item.HostConfig.Memory
    if($limit){$label+='    ·    '+($limit/1GB)+' GiB 上限'}
    if($item.Config.Env -contains 'CID_SUDO=1'){$label+='    ·    免密 sudo'}
    return $label
}
try{
    if($Action -in 'start','restart','enable'){Wait-CidDocker}else{Find-CidDocker}
    if($Action -ne 'status'){Assert-CidReady}
    if($Action -ne 'status'){$lock=[IO.File]::Open("$root/local/operation.lock",'OpenOrCreate','ReadWrite','None')}
    $desk,$edge=Get-CheckedPair
    if($Action -in 'stop','restart'){
        foreach($s in $desk,$edge){
            if($s.State.Running){
                docker stop -t 25 $s.Id|Out-Null
                if($LASTEXITCODE){throw 'STOP_FAILED'}
            }
        }
    }
    if($Action -in 'start','restart','enable'){
        Resume-CidDesktop
        $desk,$edge=Get-CheckedPair
        $null=Sync-CidKeyring $desk.Id $dir -Enroll:($Action -eq 'enable')
    }elseif($Action -eq 'disable'){
        if([IO.File]::Exists("$dir/keyring.auto")){[IO.File]::Delete("$dir/keyring.auto")}
    }elseif($Action -eq 'stop'){$desk,$edge=Get-CheckedPair}
    Format-ServiceState $desk
    $netText=(Format-ServiceState $edge) -replace '    ·    1 GiB 上限',''
    $type=([IO.File]::ReadAllText("$dir/node.json")|ConvertFrom-Json).outbounds[0].type
    $kind=if([IO.File]::ReadAllLines("$dir/node.pin")[0] -ceq 'host.docker.internal'){'跟随宿主机代理'}
          elseif($type -eq 'socks'){'专用 SOCKS5'}elseif($type -eq 'trojan'){'Trojan TLS'}else{'VLESS Reality'}
    "$netText  ·  $kind"
    $managed=Test-Path -LiteralPath "$dir/keyring.auto"
    if(!$managed){'手动解锁'}
    elseif(!$desk.State.Running){'Windows 托管    ·    待启动'}
    elseif((Invoke-CidRingCommand $desk.Id status) -eq 'open'){'Windows 托管    ·    已解锁'}
    else{'Windows 托管    ·    尚未解锁'}
    $mode=Get-CidMode
    if($mode -eq 'remote'){'公网中转已启用'}elseif($mode -eq 'hostrun'){'本机 SSH 已启用'}else{'仅本机访问'}
}finally{if($lock){$lock.Dispose()}}
