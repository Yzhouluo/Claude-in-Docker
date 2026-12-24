#requires -Version 7.4
# A setup session never takes over an existing Docker project. Only local mode
# is provisioned. Remote service installation and SSH pairing are separate.
[CmdletBinding()]
param([string]$TimeZone='Etc/UTC',[string]$RelayDomain,[string]$RelayIP,[switch]$Wizard,[switch]$CheckOnly,[switch]$Cpu,[switch]$Resolve,
      [string]$NodeFile,[string]$NodeIP,[ValidateSet('Cloudflare','Quad9')][string]$BackupDNS='Cloudflare',
      [ValidateSet('default','ustc')][string]$Mirror='default',[switch]$Lab)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=$OutputEncoding=[Text.UTF8Encoding]::new($false)
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
. ./windows/Volumes.ps1
. ./windows/Apps.ps1
. ./windows/Node.ps1
$step=0
function Step([int]$Number,[string]$Message){
    $script:step=$Number
    [Console]::WriteLine("CID:$Number|$Message")
}
function Fail([int]$Code,[string]$Message){
    [Console]::WriteLine("ERROR:$Code|$Message")
    exit $Code
}
function Invoke-CidStage([scriptblock]$Task){
    # Keep raw tool output off the GUI. Do not log input or secret-generating steps.
    & $Task *>&1 | ForEach-Object {
        $line=$_.ToString()
        if($line.Length -lt 240 -and $line -match '^(PASS |Verified |Fetching |selkies |Google Chrome |[0-9.]+ \(Claude Code\)|#\d+ (DONE|CACHED))'){
           [Console]::WriteLine("INFO|$line")
        }
    }
}
$installerLock=$null
try{
    Step 1 '检查 Windows 和 Docker Desktop'
    if(![Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64'){Fail 10 '需要 x64 Windows 和 64 位 PowerShell。'}
    if($root -notmatch '^[A-Za-z]:\\' -or $root -match '[,;]' -or $root.Length -gt 105){Fail 10 '请解压至较短的本地路径，例如 C:\Projects\Claude-in-Docker。'}
    if(!(Get-Command curl.exe -ErrorAction SilentlyContinue)){Fail 10 '缺少 Windows curl.exe，请修复系统工具后重试。'}
    if($Lab){
        if($root -notmatch '\\local\\qa\\first-run-([0-9a-f]{12})$' -or !$NodeFile -or $Wizard){throw 'Invalid test path'}
        $id=$Matches[1]
        $project="cid-first-$id"
        $tag="setup-$id"
        $netTag=$tag
    }else{
        $tag='candidate'
        $netTag='local'
    }
    Wait-CidDocker
    $cv=(docker compose version --short).TrimStart('v').Split('-')[0]
    if($LASTEXITCODE -or [version]$cv -lt [version]'2.24.4'){Fail 10 '请使用带 Compose 2.24.4 或更高版本的 Docker Desktop。'}
    if($CheckOnly){& ./tests/Test-Plan.ps1|Out-Null;& ./tests/Test-Installer.ps1|Out-Null;Step 8 '环境检查通过，未写入节点或启动 CǐD。';return}
    foreach($dir in $root,"$root\local","$root\local\tools","$root\local\secrets","$root\dist","$root\dist\windows"){
        if((Test-Path -LiteralPath $dir) -and ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){Fail 10 '请在本地普通目录中安装，不要使用链接目录。'}
    }
    $pending=Join-Path $root local/setup.pending
    if([IO.File]::Exists($pending) -and [IO.File]::ReadAllText($pending).Trim() -ceq 'new-cpu'){$Cpu=$true}
    if(!$Lab){
        $owned=@(Get-CidOwnedStack)
        if($owned.Count -eq 2){
            Step 7 '检测到已安装的桌面，保留原有配置'
            $installerLock=[IO.File]::Open("$root\local\operation.lock",'OpenOrCreate','ReadWrite','None')
            Resume-CidDesktop
            $finishPending=Test-Path -LiteralPath $pending
            if($finishPending){
                Test-CidIdentity
                docker exec claude-in-docker-desktop-1 sh -ec 'cid-web-ready; test -w "$HOME"; test -w /workspace; curl --noproxy "*" -fsS --max-time 15 -o /dev/null https://example.org/'
                if($LASTEXITCODE){throw 'Readiness check failed'}
            }
            if($finishPending -or !(Test-Path -LiteralPath "$root/dist/windows/CǐD.exe")){
                Invoke-CidStage {& ./windows/client/Build-Client.ps1 -Shortcut}
            }
            if($finishPending){
                Write-CidAtomic "$root\local\installed" '2'
                [IO.File]::Delete($pending)
            }
            Step 8 '本机桌面已就绪，保留原有节点与资料。'
            return
        }
        if($owned.Count){Fail 14 '检测到不完整的旧容器。请先检查原安装目录中的 cid.cmd status。'}
        if((Get-CidMode) -ne 'local'){Fail 15 '已有公网或 SSH 协同配置，请在原安装目录检查，未接管。'}
    }
    Protect-CidPrivate "$root\local"
    $installerLock=[IO.File]::Open("$root\local\operation.lock",'OpenOrCreate','ReadWrite','None')
    [IO.Directory]::CreateDirectory("$root\local\logs")|Out-Null
    if(!(Test-Path -LiteralPath $pending) -and ((Test-Path local/secrets/node.json) -or (Test-Path .env))){Fail 14 '找到原有配置。请在原目录执行 cid.cmd doctor，避免覆盖已有数据。'}
    Step 2 '检查专用节点，准备私有目录'
    if(!(Test-Path local/secrets/node.json)){
       if($Wizard){
           $line=[Console]::ReadLine()
           if(!$line -or $line.Length -gt 800000){Fail 20 '请粘贴一个节点，或选择节点 JSON 文件。'}
           $raw=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($line))
           $line=$null
       }elseif($NodeFile){$raw=[IO.File]::ReadAllText([IO.Path]::GetFullPath($NodeFile))}
       else{Fail 20 '请选择单节点 JSON 文件。'}
       $ob=Read-CidEndpoint $raw
       if($ob.type -eq 'socks' -and $ob.server -ceq 'host.docker.internal'){$NodeIP=$ob.server}
       if(!$NodeIP -and (Test-CidIPv4 $ob.server)){$NodeIP=$ob.server}
       if(!$NodeIP -and $Resolve){$NodeIP=Resolve-CidPin $ob.server}
       if($NodeIP -cne 'host.docker.internal' -and !(Test-CidIPv4 $NodeIP)){Fail 20 '需要节点的公网 IPv4。可选择加密解析或手动输入。'}
       $nodePort=$ob.server_port
       $entry=ConvertTo-SecureString -String $raw -AsPlainText -Force
       $raw=$null;$ob=$null
       if(!(Test-Path .env)){
          $template=[IO.File]::ReadAllText("$root\.env.example")
          if($TimeZone -cnotin [IO.File]::ReadAllLines("$PSScriptRoot/zones.txt") -or $TimeZone -cnotmatch '^[A-Za-z0-9_+/-]+$'){throw 'Invalid timezone'}
          $template=$template.Replace('CID_TZ=Etc/UTC',"CID_TZ=$TimeZone")
          if($RelayDomain -or $RelayIP){
              try{$template=Set-CidRelayValues $template $RelayDomain $RelayIP $NodeIP $nodePort}
              catch{Fail 20 '请检查公网域名和中转 IPv4。同 IP 时请避开转发端口。'}
          }
          if($Mirror -eq 'ustc'){$template=$template.Replace('https://deb.debian.org','https://mirrors.ustc.edu.cn')}
          $marker=if($Cpu){'new-cpu'}else{'new'}
          Write-CidAtomic $pending $marker
          Write-CidAtomic "$root\.env" ($template.TrimEnd()+[char]10+"CID_LOCAL_PORT=$(New-CidLocalPort)"+[char]10)
       }
       try{& ./windows/Initialize-Cid.ps1 -NodeText $entry -NodeIP $NodeIP -BackupDNS $BackupDNS -DeferVolumes}
       finally{$entry.Dispose()}
    }
    Initialize-CidIdentity
    if(!(Test-Path local/secrets/node.pin)){Fail 20 '缺少节点固定地址，请重新初始化节点。'}
    if([IO.File]::ReadAllText("$root\.env") -notmatch '(?m)^CID_HOME_VOL='){
        $v=New-CidVolumes
        Write-CidAtomic "$root\.env" (([IO.File]::ReadAllText("$root\.env")).TrimEnd()+[char]10+"CID_HOME_VOL=$($v.home)"+[char]10+"CID_WORK_VOL=$($v.workspace)"+[char]10)
    }
    $vol=Get-CidVolumes
    Test-CidOffline $vol
    Step 3 '下载并验证 Chrome、Claude、Node.js 和 Selkies'
    Invoke-CidStage { & ./windows/Fetch-Assets.ps1 }
    Step 4 '构建桌面输入、认证和 Windows 组件'
    Invoke-CidStage { Build-CidServices }
    Invoke-CidStage { & ./windows/client/Build-Client.ps1 }
    Step 5 '在本机构建桌面和网络镜像'
    Invoke-CidStage {
        docker build --progress plain -t "claude-in-docker/net:$netTag" ./net 2>&1 |Tee-Object -FilePath local/logs/build-net.log|Select-Object -Last 6
        if($LASTEXITCODE){throw 'Network build failed'}
        Test-CidNodeConfig $netTag ([IO.File]::ReadAllText("$root\local\secrets\node.json")) ([IO.File]::ReadAllLines("$root\local\secrets\node.pin")[0])
        New-CidCandidate $tag
    }
    # Only a pending first install can reselect a port during a long build.
    $port=Get-CidLocalPort
    if(!(Test-CidFreePort $port)){
        $cfg=[IO.File]::ReadAllText("$root\.env")
        if($cfg -notmatch '(?m)^CID_LOCAL_PORT=' -or !(Test-Path $pending)){throw 'UNSAFE_BINDING'}
        $port=New-CidLocalPort
        Write-CidAtomic "$root\.env" ($cfg -replace '(?m)^CID_LOCAL_PORT=[0-9]+',"CID_LOCAL_PORT=$port")
        Invoke-CidStage { Build-CidServices }
    }
    Step 6 '启动网络和桌面，等待健康检查'
    if($Lab){
        $override=@"
services:
  net:
    image: claude-in-docker/net:$tag
  desktop:
    image: claude-in-docker/desktop:$tag
networks:
  egress:
    ipam: !reset {}
"@
        Write-CidAtomic "$root\local\stage.yaml" $override
        $stack=@(Get-CidStack local $Cpu)+@('-p',$project,'-f','local/stage.yaml')
        $config=docker @stack config --format json|ConvertFrom-Json
        if($config.name -ne $project -or $config.services.net.ports[0].published -ne "$port" -or $config.volumes.home.name -ne $vol.home){throw 'Isolated install check failed'}
        docker @stack up -d --no-build --wait --wait-timeout 110
        if($LASTEXITCODE){throw 'Lab start failed'}
        $desktop="$project-desktop-1"
    }else{
        if(@(Get-CidOwnedStack).Count){throw 'STACK_CONFLICT'}
        docker tag claude-in-docker/desktop:candidate claude-in-docker/desktop:local
        if($LASTEXITCODE){throw 'Local release unavailable'}
        Start-CidStack local $Cpu
        $desktop='claude-in-docker-desktop-1'
    }
    Step 7 '验证登录入口、桌面和出网路径'
    $status=curl.exe -sS --noproxy '*' --max-time 8 -o NUL -w '%{http_code}' "http://127.0.0.1:$port/"
    if($LASTEXITCODE -or $status -ne '401'){throw 'Invalid anonymous entry'}
    docker exec $desktop sh -ec 'cid-web-ready; test ! -e /run/secrets/desktop_password; test ! -e /run/secrets/relay_backend; test "$(id -u)" = 1000; test -w /workspace; test -w "$HOME"; curl --noproxy "*" -fsS --max-time 15 -o /dev/null https://example.org/'
    if($LASTEXITCODE){throw 'Readiness check failed'}
    if(!$Lab){
       Test-CidIdentity
       Invoke-CidStage { & ./windows/client/Build-Client.ps1 -Shortcut }
    }
    Write-CidAtomic "$root\local\installed" '2'
    [IO.File]::Delete($pending)
    Step 8 "本机入口 127.0.0.1:$port。请在控制台确认密钥环设置，随后打开桌面。"
}catch{
    $message=$_.Exception.Message
    if(!$Wizard){[Console]::Error.WriteLine('Failed at step '+$step+', line '+$_.InvocationInfo.ScriptLineNumber)}
    switch($message){
        'UNSAFE_BINDING' {Fail 16 '本机端口被占用或配置冲突。请检查 .env 和系统环境变量。'}
        'DOCKER_MISSING' {Fail 11 '请安装 Docker Desktop，选用 WSL 2 Linux 引擎，然后重试。'}
        'DOCKER_OFFLINE' {Fail 12 'Docker 尚未启动。请确认安装已完成、协议已接受、WSL 2 正常。'}
        'DOCKER_CONTEXT' {Fail 12 '请使用本机 Docker Desktop Linux 引擎。'}
        'STACK_CONFLICT' {Fail 14 '已有其他目录的 CǐD。请从原安装目录启动。'}
    }
    if($step -eq 2){Fail 20 '请核对节点、固定公网 IPv4、网络解析及目录权限。支持 SOCKS5、SS、VMess、VLESS 和 Trojan。'}
    if($step -eq 3){Fail 30 '下载或签名验证失败。检查 Windows 网络、Docker 镜像源和系统时间后重试。'}
    if($step -eq 4){Fail 40 '编译或客户端验证失败。请确认网络正常并安装 WebView2 Runtime。'}
    if($step -eq 5){Fail 50 '镜像构建失败。请查看 local\logs 下的构建日志，确认 Docker 空间与软件源。'}
    if($step -ge 6){Fail 60 '桌面未通过检查。请检查节点、端口和 Docker，随后在原目录重试。'}
    Fail 10 '无法完成环境检查，请确认目录可写、已安装 Docker Desktop 且使用 Linux 引擎。'
}finally{
    if($installerLock){$installerLock.Dispose()}
}
