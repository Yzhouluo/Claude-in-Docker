#requires -Version 7.4
# Windows console only. No desktop listener or RPC.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
. ./windows/Apps.ps1
$dir="$root\local\hostrun"
$lock=$null
$ticket=[guid]::NewGuid().ToString('N')
$reply=@{}
function Test-CidProjectRights($Row){
    # Request directory handles for list / create without writing a test file.
    $path=$Row.path.Replace("'","''")
    $code=[IO.File]::ReadAllText("$PSScriptRoot/ProjectProbe.ps1")
    $code+="`n"+'$p='+"'$path'"+';if([Rights]::Has($p,2)){"rw"}elseif([Rights]::Has($p,1)){"ro"}else{"off"}'
    $b64=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $answer=ssh.exe -F NUL -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=yes -o HostKeyAlias=cid-windows -o UserKnownHostsFile=local/hostrun/known_hosts -o IdentitiesOnly=yes -i local/hostrun/worker cid_hostrun@127.0.0.1 "powershell.exe -NoProfile -NonInteractive -OutputFormat Text -EncodedCommand $b64" 2>$null
    if($LASTEXITCODE -or $answer -notin 'rw','ro','off'){throw 'CHECK'}
    $expected=if($Row.enabled){$Row.mode}else{'off'}
    if($answer -ne $expected){throw 'DRIFT'}
    return $answer
}
try{
    $r=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))|ConvertFrom-Json
    if($r.op -ne 'list'){
        try{$lock=[IO.File]::Open("$root\local\operation.lock",'OpenOrCreate','ReadWrite','None')}catch{throw 'BUSY'}
        $policy=Get-CidProjectPolicy $dir
        if($r.revision -ne $policy.revision){throw 'STALE'}
        $user=Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue
        if(!$user -or ![IO.File]::Exists("$dir\sid") -or $user.SID.Value -ne [IO.File]::ReadAllText("$dir\sid").Trim()){throw 'PAIR'}
        if($r.op -eq 'check'){
            $row=$policy.items|Where-Object id -eq $r.id
            if(!$user.Enabled -or !$row){throw 'PAIR'}
            $reply.checked=Test-CidProjectRights $row
        }else{
            $plan=New-CidProjectPlan $policy $r $root
            $switch=$plan.binding -and $user.Enabled
            if($switch){
                Find-CidDocker
                Assert-CidReady
                $stack=@(Get-CidOwnedStack)
                if($stack.Count -ne 2 -or @($stack|Where-Object {$_.State.Status -ne 'exited'}).Count){throw 'STOP'}
                $cpu=Resolve-CidCpuMode -Stack $stack
            }
            $r|Add-Member -Force NoteProperty owner ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
            [IO.File]::WriteAllText("$dir\$ticket.request",($r|ConvertTo-Json))
            $exe=(Get-Process -Id $PID).Path
            $null=Start-Process -WindowStyle Hidden -Verb RunAs -FilePath $exe -ArgumentList "-NoProfile -NonInteractive -File `"$root\windows\ProjectAdmin.ps1`" -Ticket $ticket" -Wait -PassThru
            $result=[IO.File]::ReadAllText("$dir\$ticket.result")
            if($result -ne 'OK'){throw $result}
            if($switch){
                try{Start-CidStack (Get-CidMode) $cpu *> "$dir\project-switch.log"}
                catch{throw 'SWITCH'}
            }
        }
    }
}catch{
    $reply.error=switch($_.Exception.Message){
        'BUSY' {'桌面正在执行其他操作，请稍后重试。'}
        'STALE' {'权限已变更，请刷新后重试。'}
        'DEFAULT' {'默认项目只能改名、调整权限或暂停。'}
        'PAIR' {'请先开启 SSH 宿主机。'}
        'STOP' {'请先在「桌面」停止容器。保存后将重新启动桌面。'}
        'SWITCH' {'权限已保存，挂载更新失败。请从控制台重新启动，勿直接启动旧容器。'}
        'PATH' {'请选择本地 NTFS 盘 Projects 下的一级文件夹。'}
        'RESERVED' {'受保护的目录不能授权。'}
        'DUPLICATE' {'项目名称或路径重复，最多可添加 64 个。'}
        'LINK' {'不支持链接、目录联接或硬链接。'}
        'CUSTOM_ACL' {'文件有独立权限，无法安全继承。请检查后重试。'}
        'DRIFT' {'实际权限与设置不符，请暂停授权并检查目录权限。'}
        'CHECK' {'未能验证访问权限。请检查 SSH 和目录状态。'}
        'RECOVERY' {'回滚失败，工作账户已停用。请检查权限备份。'}
        default {'操作未完成。请检查管理员确认、目录状态和工作账户。'}
    }
}
finally{if($lock){$lock.Dispose()}}
foreach($suffix in 'request','result'){[IO.File]::Delete("$dir\$ticket.$suffix")}
$p=Get-CidProjectPolicy $dir
$reply.items=@($p.items)
$reply.revision=$p.revision
$reply.history=@($p.history)
[Console]::WriteLine(($reply|ConvertTo-Json -Depth 6 -Compress))
