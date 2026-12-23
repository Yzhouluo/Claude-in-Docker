#requires -Version 7
[CmdletBinding()]
param(
 [ValidateSet('help','status','doctor','check','init','node','build','start','stop','open','desktop','console','credentials','apps','backup','restore','rollback','hostrun','remote','display','migrate','system')]
 [string]$Action='status',[string]$Verb='',[string]$Value='',
 [switch]$Cpu,[switch]$Gpu,[switch]$OfflineIndex,[switch]$Apply,[string]$NodeFile,[string]$NodeIP,[string]$Proxy=$env:CID_FETCH_PROXY,
 [ValidateSet('Cloudflare','Quad9')][string]$BackupDNS='Cloudflare'
)
$ErrorActionPreference='Stop'
if($Cpu -and $Gpu){throw 'Choose either -Cpu or -Gpu'}
$root=$PSScriptRoot
$oldPath=$env:Path
$oldCtx=$env:DOCKER_CONTEXT
$oldLogin=$env:CID_LINUX_USER
$guard=$null
Push-Location $root
try{
    . ./windows/Tools.ps1
    . ./windows/Volumes.ps1
    . ./windows/Apps.ps1
    . ./windows/Migrate-Home.ps1
    if($Action -eq 'help'){
        'Claude-in-Docker · CǐD'
        'cid.cmd status | doctor | check | start [-Cpu | -Gpu] | stop | open | desktop | console | credentials'
        'cid.cmd init -NodeFile <sing-box.json> -NodeIP <pin> | node update -NodeFile ... -NodeIP ...'
        'cid.cmd build [-OfflineIndex] | apps list | apps versions | apps refresh | apps add <pkg> | apps remove <pkg>'
        'cid.cmd apps upgrade [chrome|desktop|cli|selkies|nodejs|all] | apps apply | rollback image'
        'cid.cmd system status | backup | preview | rebuild | recover'
        'cid.cmd system verify|pin|unpin|restore|restore-all <id>'
        'cid.cmd backup | restore <id> | rollback data    (restore includes user data)'
        'cid.cmd hostrun pair|revoke | remote prepare|enable|disable | display larger|standard|light|dark|stock|restore|status'
        'cid.cmd migrate    (only for a previous desktop account and a verified cid candidate)'
        return
    }
    if($Action -in 'credentials','open','desktop','console'){
        $launch=@{FilePath=(Join-Path $root 'dist\windows\CǐD.exe')}
        if($Action -eq 'credentials'){$launch.ArgumentList='--access'}
        if($Action -eq 'desktop'){$launch.ArgumentList='--desktop'}
        if($Action -eq 'console'){$launch.ArgumentList='--console'}
        Start-Process @launch
        return
    }
    if($Action -notin 'status','doctor','check' -and !($Action -eq 'system' -and $Verb -eq 'status')){
        [IO.Directory]::CreateDirectory("$root\local")|Out-Null
        $guard=[IO.File]::Open("$root\local\operation.lock",'OpenOrCreate','ReadWrite','None')
    }
    if($Action -notin 'system','status','doctor','check','stop' -and !($Action -eq 'remote' -and $Verb -eq 'disable') -and !($Action -eq 'hostrun' -and $Verb -eq 'revoke')){Assert-CidReady}
    # Shutdown must fail closed, including when Docker Desktop is unavailable.
    if($Action -eq 'remote' -and $Verb -eq 'disable'){
        if(!(Get-Service CIDRelay -ErrorAction SilentlyContinue)){'No relay service installed. Remote access is off.';return}
        if((Get-Service CIDRelay).StartType -ne 'Disabled' -or (Get-Service CIDRelay).Status -ne 'Stopped'){Get-CidAdmin stop}
        'Remote relay disabled. Existing desktop left running.'
        return
    }
    if($Action -eq 'hostrun' -and $Verb -eq 'revoke'){
        & ./windows/Prepare-Worker.ps1 -Action revoke
    }
    Find-CidDocker
    # A checkout of the public source must never manage another directory's stack.
    $owned=@(Get-CidOwnedStack)
    if($Action -in 'start','migrate','hostrun','remote','rollback','restore' -or $Apply -or
       ($Action -eq 'apps' -and $Verb -in 'apply','refresh') -or
       ($Action -eq 'system' -and $Verb -in 'rebuild','preview','restore','restore-all')){
        $Cpu=Resolve-CidCpuMode -Stack $owned -Cpu:$Cpu -Gpu:$Gpu
    }
    if($Action -eq 'init' -and $owned.Count){throw 'Use node update on an installed instance'}
    if($Action -in 'status','doctor','check'){
        $mode=Get-CidMode
        "Claude-in-Docker · CǐD     Mode: $mode"
        docker compose -f compose.yaml ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
        if($LASTEXITCODE){throw 'Status unavailable'}
        if($Action -eq 'status'){return}
        & ./tests/Test-Plan.ps1
        if($Action -eq 'doctor'){
            docker version --format 'Engine {{.Server.Version}} · {{.Server.Os}}/{{.Server.Arch}}'
            docker compose version
            Get-CidVolumes
            Get-Command curl.exe,pwsh.exe,ssh.exe,wsl.exe -ErrorAction SilentlyContinue |Select-Object Name,Version
            foreach($file in 'dist/windows/CǐD.exe','desktop/out/cid-gate','local/secrets/node.pin','local/secrets/desktop-password'){
                if(!(Test-Path $file)){Write-Warning "Missing $file"}
            }
            return
        }
        if($mode -in 'remote','combined'){Assert-CidRemoteReady}
        if($mode -eq 'local'){Test-CidIdentity}
        if($mode -eq 'hostrun'){Test-CidIdentity;docker exec -u 1000 claude-in-docker-desktop-1 hostrun --check;if($LASTEXITCODE){throw 'SSH check failed'}}
        $anon=curl.exe --noproxy '*' --silent -o NUL --max-time 7 -w '%{http_code}' "http://127.0.0.1:$(Get-CidLocalPort)/"
        if($LASTEXITCODE -or $anon -ne '401'){throw "Local gate response: $anon"}
        $probe=@()
        if($mode -in 'hostrun','combined'){$probe+='--paired-ssh'}
        $outbound=([IO.File]::ReadAllText("$root/local/secrets/node.json")|ConvertFrom-Json).outbounds[0]
        if($outbound.type -eq 'socks'){
            $probe+=@('--tcp-only')
            if([IO.File]::ReadAllLines("$root/local/secrets/node.pin")[0] -ceq 'host.docker.internal'){
                $probe+=@('--host-port',[int]$outbound.server_port)
                'CID_HOST_SOCKS'
            }
        }
        Get-Content -Raw tests/network.py|docker exec -i claude-in-docker-desktop-1 python3 - @probe
        if($LASTEXITCODE){throw 'Network verification failed'}
        Test-CidRelayIsolation 'claude-in-docker-net-1'
        return
    }
    switch($Action){
        {$_ -in 'init','node'} {
            if($Action -eq 'init'){Protect-CidPrivate "$root\local"}
            if(!$NodeFile){throw 'Provide -NodeFile. Never pass a node link or credentials in arguments.'}
            if($Action -eq 'node'){
                if($Verb -ne 'update'){throw 'Use node update after stopping the desktop'}
                Test-CidOffline (Get-CidVolumes)
            }
            & ./windows/Initialize-Cid.ps1 -NodeFile $NodeFile -NodeIP $NodeIP -UpdateNode:($Action -eq 'node') -BackupDNS $BackupDNS
            if(!(Test-Path .env)){Copy-Item .env.example .env}
            $cfg=[IO.File]::ReadAllText("$root\.env")
            if($Action -eq 'init' -and $cfg -notmatch '(?m)^CID_(LOCAL_PORT|HOME_VOL)='){
                Write-CidAtomic "$root\.env" ($cfg.TrimEnd()+[char]10+"CID_LOCAL_PORT=$(New-CidLocalPort)"+[char]10)
            }
            "Local: http://127.0.0.1:$(Get-CidLocalPort)/"
            if($Action -eq 'node'){
                # Force a fresh read of bind-mounted pins after replacement.
                docker compose -f compose.yaml stop net
                if($LASTEXITCODE){throw 'Stop the gateway before starting with the new pin'}
            }
        }
        'build' {
            & ./windows/Fetch-Assets.ps1 -OfflineIndex:$OfflineIndex -Proxy $Proxy
            Build-CidServices
            docker compose -f compose.yaml build net
            if($LASTEXITCODE){throw 'Network build failed'}
            New-CidCandidate
            if(!(docker image ls -q claude-in-docker/desktop:local)){
                docker tag claude-in-docker/desktop:candidate claude-in-docker/desktop:local
                if($LASTEXITCODE){throw 'Initial image tag failed'}
            }
            if($Apply){Install-CidCandidate 'candidate' $Cpu}
        }
        'apps' {Invoke-CidApps $Verb $Value}
        'start' {
            $mode=Get-CidMode
            Start-CidStack $mode $Cpu
            if($mode -in 'remote','combined'){Assert-CidRemoteReady}
        }
        'stop' {
            docker compose -f compose.yaml stop -t 25 desktop net
            if($LASTEXITCODE){throw 'Stop failed'}
        }
        'system' {Invoke-CidSystemCommand $Verb $Value $Cpu}
        'backup' {Invoke-CidSystemCommand backup '' $Cpu}
        'restore' {
            if(Test-Path -LiteralPath (Get-CidPointPath $Verb)){Invoke-CidSystemCommand restore-all $Verb $Cpu;return}
            Test-CidOffline (Get-CidVolumes)
            $fresh=Restore-CidData $Verb
            Set-CidVolumes $fresh
            'New volumes selected. Run start to use them. Previous volumes retained.'
        }
        'rollback' {
            if($Verb -eq 'data'){
                $previous=Get-Content local/previous-volumes.json -Raw|ConvertFrom-Json -AsHashtable
                Set-CidVolumes $previous
            }elseif($Verb -eq 'image'){Install-CidCandidate 'previous' $Cpu}
            else{throw 'Use rollback data or rollback image'}
        }
        'remote' {
            if($Verb -eq 'prepare'){
                if(Get-Service CIDRelay -ErrorAction SilentlyContinue){throw 'Relay already installed. Use Update-Relay.ps1 for maintenance.'}
                if((Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue).Enabled){throw 'Run hostrun revoke first'}
                Assert-CidRelayPolicy -Required
                $settings=Get-CidRelayProfile -Required
                $relayDir="$root\local\relay\windows"
                foreach($file in 'frpc.exe','frpc.toml','totp-secret','relay.host','password.sha256','recovery.sha256','tunnel.key','tunnel.pem','peer-ca.pem','relay-backend'){
                    if(!(Test-Path -LiteralPath "$relayDir\$file" -PathType Leaf)){throw 'Run the relay provisioning steps first.'}
                }
                if([IO.File]::ReadAllText("$relayDir\relay.host").Trim() -cne $settings.Domain -or
                    [IO.File]::ReadAllLines("$relayDir\frpc.toml")[0] -cne ('serverAddr = "'+$settings.Address+'"')){
                    throw 'The relay enrollment does not match .env'
                }
                Build-CidServices -RelayOnly
                Start-CidStack remote $Cpu
                Assert-CidRemoteReady
                Test-CidRelayIsolation 'claude-in-docker-net-1'
                'Remote-safe desktop ready. No external service has been started.'
                return
            }
            if($Verb -ne 'enable'){throw 'Use remote prepare, remote enable or remote disable'}
            if(!(Get-Service CIDRelay -ErrorAction SilentlyContinue)){throw 'Install the separately provisioned CIDRelay first'}
            $target=if((Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue).Enabled){'combined'}else{'remote'}
            Start-CidStack $target $Cpu
            Assert-CidRemoteReady
            Test-CidRelayIsolation 'claude-in-docker-net-1'
            if((Get-Service CIDRelay).Status -ne 'Running'){Get-CidAdmin start}
        }
        'hostrun' {
            if($Verb -eq 'pair'){
                if((Get-CidMode) -eq 'remote'){Assert-CidRemoteReady;Assert-CidSharedCredentials $root}
                & ./windows/Prepare-Worker.ps1 -Action pair
                try{
                    Start-CidStack (Get-CidMode) $Cpu
                    docker exec -u 1000 claude-in-docker-desktop-1 hostrun --check
                    if($LASTEXITCODE){throw 'Host SSH check failed'}
                }
                catch{
                    $failure=$_
                    & ./windows/Prepare-Worker.ps1 -Action revoke
                    try{Start-CidStack (Get-CidMode) $Cpu}
                    catch{docker stop claude-in-docker-desktop-1 | Out-Null;throw}
                    throw $failure
                }
            }elseif($Verb -eq 'revoke'){
                Start-CidStack (Get-CidMode) $Cpu
            }else{throw 'Use hostrun pair or hostrun revoke'}
        }
        'migrate' {
            if($Verb -or $Value){throw 'Use cid.cmd migrate'}
            if((Get-CidImageAccount) -eq 'cid'){'Already using cid. No data changes.';return}
            Move-CidLogin $Cpu
        }
        'display' {
            if($Verb -notin 'larger','standard','light','dark','stock','restore','status'){throw 'Unknown display mode'}
            docker exec -e DISPLAY=:0 -e XAUTHORITY=/tmp/cid-session/Xauthority -e DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus -e XDG_RUNTIME_DIR=/tmp/cid-session claude-in-docker-desktop-1 cid-display $Verb
            if($LASTEXITCODE){throw 'Unable to change display settings'}
        }
    }
}finally{
    if($guard){$guard.Dispose()}
    $env:CID_LINUX_USER=$oldLogin
    $env:DOCKER_CONTEXT=$oldCtx
    $env:Path=$oldPath
    Pop-Location
}
