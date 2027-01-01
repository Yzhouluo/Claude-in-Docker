#requires -Version 7
. "$PSScriptRoot/Projects.ps1"
function Get-CidLocalPort([string]$Base=(Split-Path $PSScriptRoot)) {
    $path=Join-Path $Base '.env'
    $port='13300' # Existing installations predate the per-install setting.
    if([IO.File]::Exists($path)){
        $lines=@([IO.File]::ReadAllLines($path) | Where-Object {$_ -match '^\s*(export\s+)?CID_LOCAL_PORT\b'})
        if($lines.Count){
            if($lines.Count -ne 1 -or $lines[0] -cnotmatch '^CID_LOCAL_PORT=(13300|[23][0-9]{4}|4[0-8][0-9]{3})$'){throw 'UNSAFE_BINDING'}
            $port=$lines[0].Substring('CID_LOCAL_PORT='.Length)
        }
    }
    if($env:CID_LOCAL_PORT -and $env:CID_LOCAL_PORT -cne $port){throw 'UNSAFE_BINDING'}
    return [int]$port
}
function Test-CidFreePort([int]$Port) {
    $probe=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$Port)
    try{$probe.ExclusiveAddressUse=$true;$probe.Start();return $true}
    catch [Net.Sockets.SocketException]{return $false}
    finally{$probe.Stop()}
}
function New-CidLocalPort {
    for($i=0;$i -lt 64;$i++){
        $candidate=[Security.Cryptography.RandomNumberGenerator]::GetInt32(20000,49000)
        if(Test-CidFreePort $candidate){return $candidate}
    }
    throw 'UNSAFE_BINDING'
}
function Wait-CidDocker {
    $null=Get-CidLocalPort
    $bins=@("$env:LOCALAPPDATA\Programs\DockerDesktop\resources\bin","$env:ProgramFiles\Docker\Docker\resources\bin")
    foreach($bin in $bins){if(Test-Path -LiteralPath "$bin\docker.exe"){$env:Path="$bin;$env:Path";break}}
    if(!(Get-Command docker.exe -ErrorAction SilentlyContinue)){throw 'DOCKER_MISSING'}
    $env:DOCKER_CONTEXT='desktop-linux'
    function Test-CidEngine {
        $uri=docker.exe context inspect desktop-linux --format '{{.Endpoints.docker.Host}}' 2>$null
        if($uri -and $uri -notmatch '^npipe:/+\\?\.(/|\\)pipe(/|\\)dockerDesktopLinuxEngine$'){throw 'DOCKER_CONTEXT'}
        if(!$uri){return $false}
        return ((docker.exe version --format '{{.Server.Os}}/{{.Server.Arch}}' 2>$null) -eq 'linux/amd64')
    }
    if(Test-CidEngine){return}
    $app=@("$env:LOCALAPPDATA\Programs\DockerDesktop\Docker Desktop.exe","$env:ProgramFiles\Docker\Docker\Docker Desktop.exe")|Where-Object {Test-Path -LiteralPath $_}|Select-Object -First 1
    if(!$app){throw 'DOCKER_MISSING'}
    if(!(Get-Process -Name 'Docker Desktop' -ErrorAction SilentlyContinue)){Start-Process -WindowStyle Hidden -FilePath $app}
    for($i=0;$i -lt 50;$i++){
        Start-Sleep 2
        if(Test-CidEngine){return}
    }
    throw 'DOCKER_OFFLINE'
}
function Test-CidSudoMode([string]$Mode){
    if($Mode -notin 'remote','local','hostrun' -or !$root){return $false}
    $file=Join-Path $root 'local/admin.enabled'
    if(![IO.File]::Exists($file)){return $false}
    $grant=[IO.File]::ReadAllText($file).Trim()
    # Existing installations never gain sudo with a Windows workspace implicitly.
    if($Mode -eq 'hostrun'){return $grant -ceq 'cid-sudo-ssh-v1'}
    return $grant -cin 'cid-sudo-v1','cid-sudo-ssh-v1'
}
function Get-CidDockerDrive {
    # Only use 9p block counts when the Docker VHD and project share a drive.
    try{
        $base="$env:LOCALAPPDATA\Docker\wsl"
        $cfg="$env:APPDATA\Docker\settings-store.json"
        if(Test-Path -LiteralPath $cfg){
            $opts=Get-Content -Raw -LiteralPath $cfg|ConvertFrom-Json
            if($opts.DataFolder){$base=$opts.DataFolder}elseif($opts.DiskImageLocation){$base=$opts.DiskImageLocation}
        }
        if($base -notmatch '^[a-z]:\\'){return $null}
        foreach($f in "$base\disk\docker_data.vhdx","$base\docker_data.vhdx","$base\wsl\disk\docker_data.vhdx","$base\data\ext4.vhdx",$base){
            if(![IO.File]::Exists($f) -or !$f.EndsWith('.vhdx')){continue}
            foreach($path in $f,$root){
                for($a=Get-Item -LiteralPath $path;$a;$a=if($a.PSIsContainer){$a.Parent}else{$a.Directory}){
                    if($a.Attributes -band [IO.FileAttributes]::ReparsePoint){return $null}
                }
            }
            return [IO.Path]::GetPathRoot($f)
        }
    }catch{}
    return $null
}
function Test-CidSameDrive {
    return [IO.Path]::GetPathRoot($root) -eq (Get-CidDockerDrive)
}
function Assert-CidAdminCaps($Values){
    $actual=@($Values|Where-Object {$_}|ForEach-Object {$_ -replace '^CAP_',''}|Sort-Object)
    $expected=@('AUDIT_WRITE','CHOWN','DAC_OVERRIDE','FOWNER','FSETID','KILL','SETGID','SETUID','SYS_CHROOT')
    if(($actual -join ',') -cne ($expected -join ',')){throw 'UNSAFE_BINDING'}
}
function Get-CidOwnedStack {
    $found=@(docker.exe ps -a --filter 'label=com.docker.compose.project=claude-in-docker' --format '{{.Names}}')
    if($LASTEXITCODE){throw 'DOCKER_OFFLINE'}
    if(!$found.Count){return @()}
    # Ignore the short-lived, labelled test tasks. Never take over a similarly
    # named service or change containers belonging to another installation.
    $services=@('claude-in-docker-net-1','claude-in-docker-desktop-1')
    $list=@($found|Where-Object {$_ -in $services})
    if(!$list.Count){return @()}
    $active=docker inspect @list |ConvertFrom-Json
    if($LASTEXITCODE -or !$active){throw 'STACK_CONFLICT'}
    foreach($s in $active){
        $wd=$s.Config.Labels.'com.docker.compose.project.working_dir'
        if(!$wd -or [IO.Path]::GetFullPath($wd).TrimEnd('\') -ne [IO.Path]::GetFullPath($root).TrimEnd('\')){throw 'STACK_CONFLICT'}
    }
    return $active
}
function Assert-CidLoopback($Net){
    $bindings=@($Net.HostConfig.PortBindings.'3000/tcp')
    if($bindings.Count -ne 1 -or $bindings[0].HostIp -ne '127.0.0.1' -or $bindings[0].HostPort -ne [string](Get-CidLocalPort) -or
       @($Net.HostConfig.PortBindings.PSObject.Properties).Count -ne 1){throw 'UNSAFE_BINDING'}
}
function Assert-CidRuntimePolicy($Desk,$Net,[string]$Mode){
    if(!$Desk -or !$Net -or !$Net.Id){throw 'UNSAFE_BINDING'}
    Assert-CidLoopback $Net
    $port=Get-CidLocalPort
    $ports=@($Desk.Config.Env | Where-Object {$_ -cmatch '^CID_LOCAL_PORT='})
    if($ports.Count -gt 1 -or ($ports.Count -eq 1 -and $ports[0] -cne "CID_LOCAL_PORT=$port") -or (!$ports.Count -and $port -ne 13300)){
        throw 'UNSAFE_BINDING'
    }
    $admin=$Desk.Config.Env -contains 'CID_SUDO=1'
    if($admin){
        if(!(Test-CidSudoMode $Mode)){throw 'UNSAFE_BINDING'}
        Assert-CidAdminCaps $Desk.HostConfig.CapAdd
        if(!($Desk.HostConfig.SecurityOpt -match '^seccomp=')){throw 'UNSAFE_BINDING'}
    }elseif($Desk.HostConfig.CapAdd){throw 'UNSAFE_BINDING'}
    foreach($s in $Desk,$Net){
        $h=$s.HostConfig
        if($h.Privileged -or $h.CapDrop -notcontains 'ALL' -or ((!$admin -or $s.Id -eq $Net.Id) -and $h.SecurityOpt -notcontains 'no-new-privileges:true') -or
           $h.PidMode -eq 'host' -or $h.IpcMode -eq 'host' -or $h.SecurityOpt -contains 'seccomp=unconfined'){throw 'UNSAFE_BINDING'}
    }
    $g=$Net.HostConfig
    $d=$Desk.HostConfig
    if(!$g.ReadonlyRootfs -or $g.CapAdd.Count -ne 1 -or $g.CapAdd[0] -notin 'CAP_NET_ADMIN','NET_ADMIN' -or
        $g.Devices.Count -ne 1 -or $g.Devices[0].PathOnHost -ne '/dev/net/tun' -or $g.Devices[0].PathInContainer -ne '/dev/net/tun' -or
        $g.NetworkMode -ne 'claude-in-docker_egress' -or $d.NetworkMode -ne "container:$($Net.Id)" -or
        $d.Devices -or $Desk.Config.User -ne '1000:1000'){throw 'UNSAFE_BINDING'}
    $worker=$Mode -in 'hostrun','combined'
    $shared=$Desk.Config.Env -contains 'CID_SSH_RELAY=1'
    $relay=$Desk.Config.Env -contains 'CID_RELAY_SAFE=1'
    # Stopping just the Windows service intentionally leaves the existing
    # remote-safe desktop in place until the next restart.
    if($Mode -notin 'local','remote','hostrun','combined' -or ($shared -ne ($worker -and $relay)) -or ($Mode -in 'remote','combined' -and !$relay) -or
       $Net.Config.Env -notcontains ('CID_HOSTRUN='+[int]$worker)){throw 'MODE_MISMATCH'}
    $netBinds=@('/etc/resolv.conf','/run/secrets/node_config','/run/secrets/node_endpoint')
    if($Net.Mounts.Count -ne $netBinds.Count){throw 'UNSAFE_BINDING'}
    foreach($m in $Net.Mounts){
        if($m.RW -or $m.Type -ne 'bind' -or $m.Destination -notin $netBinds){throw 'UNSAFE_BINDING'}
    }
    $binds=@('/etc/resolv.conf','/etc/machine-id','/run/secrets/local_verify')
    if($worker){
        $binds+=@('/run/secrets/worker_key','/run/secrets/worker_hosts')
        $workMode=Get-CidWorkMode
        if($workMode -ne 'off'){$binds+='/workspace/code'}
    }
    if($relay){$binds+='/run/secrets/relay_verify'}
    if($Desk.Mounts.Count -ne $binds.Count+2){throw 'UNSAFE_BINDING'}
    foreach($m in $Desk.Mounts){
        if($m.Type -eq 'volume'){
            if(($m.Destination -eq '/home/cid' -and $m.Name -cmatch '^cid_home_(v1|[a-f0-9]{12})$') -or
               ($m.Destination -eq '/workspace' -and $m.Name -cmatch '^cid_workspace_(v1|[a-f0-9]{12})$')){continue}
            throw 'UNSAFE_BINDING'
        }
        if($m.Type -ne 'bind' -or $m.Destination -notin $binds -or ($m.RW -and $m.Destination -ne '/workspace/code')){throw 'UNSAFE_BINDING'}
        if($m.Destination -eq '/workspace/code' -and [bool]$m.RW -ne ($workMode -eq 'rw')){throw 'UNSAFE_BINDING'}
        if($m.Destination -eq '/workspace/code' -and $m.Source.Replace('\','/') -notmatch '^(C:|/run/desktop/mnt/host/c|/host_mnt/c)/CIDWork/code$'){throw 'UNSAFE_BINDING'}
    }
}
function Resume-CidDesktop {
    Assert-CidReady
    $active=@(Get-CidOwnedStack)
    if($active.Count -ne 2){throw 'SETUP_REQUIRED'}
    $net=$active|Where-Object {$_.Name -eq '/claude-in-docker-net-1'}
    $desk=$active|Where-Object {$_.Name -eq '/claude-in-docker-desktop-1'}
    $mode=Get-CidMode
    Assert-CidRelayPolicy -Required:($mode -in 'remote','combined')
    if($mode -eq 'combined'){Assert-CidSharedCredentials $root}
    $relayPolicy=Get-CidRelayProfile
    if($relayPolicy -and $net.Config.Env -cnotcontains "CID_RELAY_ADDRESS=$($relayPolicy.Address)"){throw 'UNSAFE_BINDING'}
    Assert-CidRuntimePolicy $desk $net $mode
    if($desk.Image -cne (Get-CidExpectedDesktopImage)){throw 'UNSAFE_BINDING'}
    foreach($s in $net,$desk) {
        if(!$s.State.Running){
            docker start $s.Id|Out-Null
            if($LASTEXITCODE){throw 'START_FAILED'}
        }
        if(!$s.State.Running -or $s.State.Health.Status -ne 'healthy'){
            for($i=0;$i -lt 48;$i++){
                $health=docker inspect --format '{{.State.Health.Status}}' $s.Id
                if($health -eq 'healthy'){break}
                Start-Sleep 2
            }
            if($health -ne 'healthy'){throw 'START_FAILED'}
        }
    }
    $code=curl.exe --noproxy '*' --silent -o NUL --max-time 7 -w '%{http_code}' "http://127.0.0.1:$(Get-CidLocalPort)/"
    if($LASTEXITCODE -or $code -ne '401'){throw 'UNSAFE_BINDING'}
}
