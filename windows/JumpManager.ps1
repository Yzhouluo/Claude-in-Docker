#requires -Version 7.4
param([ValidatePattern('^[a-f0-9]{32}\z')][string]$Ticket)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$dir="$root\local\hostrun"
Set-Location -LiteralPath $root
. "$PSScriptRoot\JumpHosts.ps1"
if($Ticket){
    foreach($path in $root,"$root\local",$dir,"$dir\$Ticket.request"){
        if((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'LINK'}
    }
    try{
        $owner=[Security.Principal.WindowsIdentity]::GetCurrent()
        $request=[IO.File]::ReadAllText("$dir\$Ticket.request")|ConvertFrom-Json
        if($request.owner -ne $owner.User.Value -or !([Security.Principal.WindowsPrincipal]$owner).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'IDENTITY'}
        Invoke-CidJumpUpdate $dir $request
        $result='OK'
    }catch{
        $result=$_.Exception.Message
        [IO.File]::AppendAllText("$dir\jump-errors.log",($_|Out-String)+$_.ScriptStackTrace+[Environment]::NewLine)
    }
    [IO.File]::WriteAllText("$dir\$Ticket.result",$result)
    exit
}
function Test-CidJump($Row){
    Assert-CidJump $Row
    if(!$Row.enabled){throw 'PAUSED'}
    # Run as the worker, never via the owner's SSH agent. No passwords or commands.
    $target="$($Row.user)@$($Row.ip)"
    $line="ssh.exe -F NUL -o BatchMode=yes -o PreferredAuthentications=none -o ConnectTimeout=5 -o StrictHostKeyChecking=yes -o UpdateHostKeys=no -p $($Row.port) $target exit"
    $answer=& "$env:WINDIR\System32\OpenSSH\ssh.exe" -T -F NUL -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=yes -o HostKeyAlias=cid-windows -o UserKnownHostsFile=local/hostrun/known_hosts -o IdentitiesOnly=yes -o IdentityAgent=none -i local/hostrun/worker cid_hostrun@127.0.0.1 $line 2>&1 |Out-String
    if($answer -match 'cid_hostrun@127\.0\.0\.1: Permission denied'){throw 'PAIR'}
    if($answer -match 'Host key verification failed|HOST IDENTIFICATION HAS CHANGED'){throw 'KEY'}
    if($answer -notmatch 'Permission denied \([a-zA-Z0-9,._-]+\)' -and $LASTEXITCODE){throw 'CHECK'}
}
$reply=@{}
$lock=$null
$jobId=[guid]::NewGuid().ToString('N')
try{
    $r=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))|ConvertFrom-Json
    if($r.op -ne 'list'){
        try{$lock=[IO.File]::Open("$root\local\operation.lock",'OpenOrCreate','ReadWrite','None')}catch{throw 'BUSY'}
        $old=Get-CidJumps $dir
        if($r.revision -ne $old.revision){throw 'STALE'}
        if(!(Get-LocalUser cid_hostrun).Enabled){throw 'PAIR'}
        if($r.op -eq 'check'){
            $row=$old.items|Where-Object id -eq $r.id
            if(!$row){throw 'STALE'}
            Test-CidJump $row
        }else{
            $null=New-CidJumpPlan $old $r
            $r|Add-Member -Force NoteProperty owner ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
            [IO.File]::WriteAllText("$dir\$jobId.request",($r|ConvertTo-Json))
            $exe=(Get-Process -Id $PID).Path
            $argsList='-NoProfile -NonInteractive -File "'+$PSCommandPath+'" -Ticket '+$jobId
            $null=Start-Process -WindowStyle Hidden -Verb RunAs -FilePath $exe -ArgumentList $argsList -PassThru -Wait
            $result=[IO.File]::ReadAllText("$dir\$jobId.result")
            if($result -ne 'OK'){throw $result}
        }
    }
}catch{
    $reply.error=switch($_.Exception.Message){
        'BUSY' {'有其他操作正在进行，请稍后重试。'}
        'STALE' {'列表已更新，请刷新。'}
        'PAIR' {'请先开启 SSH 宿主机。'}
        'TRUST' {'请先在本机 Windows 终端用相同地址和端口连接，核对并信任主机公钥。'}
        'KEY' {'主机公钥不匹配。请核对目标身份，勿直接重新授权。'}
        'EXISTING' {'工作账户已有独立主机记录，已保留原文件。'}
        'RESERVED' {'不能授权宿主机、回环或保留地址。'}
        'INPUT' {'请检查 IPv4 地址、端口和用户名。'}
        'DUPLICATE' {'这个地址和端口已添加。'}
        'LIMIT' {'最多添加 32 台主机。'}
        'CHECK' {'未到达登录验证，请检查网络、SSH 服务和授权。'}
        'RECOVERY' {'恢复未完成。工作账户已停用，请检查本机授权记录。'}
        default {'操作未完成。请检查管理员确认和 SSH 配置。'}
    }
}finally{
    if($lock){$lock.Dispose()}
    foreach($ext in 'request','result'){[IO.File]::Delete("$dir\$jobId.$ext")}
}
$p=Get-CidJumps $dir
$reply.items=@($p.items|Select-Object id,ip,port,user,enabled)
$reply.revision=$p.revision
[Console]::WriteLine(($reply|ConvertTo-Json -Depth 5 -Compress))
