#requires -Version 7.4
# A second two-container installation. Only public build inputs and the
# operator's existing read-only network profile are used. No personal volumes,
# relay service, login verifier, desktop password or host directories are shared.
param([switch]$Quick,[ValidatePattern('^(candidate|setup-[a-f0-9]{12})$')][string]$CandidateTag='candidate')
$ErrorActionPreference='Stop'
$source=Split-Path $PSScriptRoot
$root=$source
$tag='cid-drill-'+[guid]::NewGuid().ToString('N').Substring(0,12)
$trial="$source\local\system\test\$tag"
$port=13306
$images=@{}
Push-Location $source
. ./windows/Tools.ps1
Find-CidDocker
Initialize-CidStorage
Assert-CidPlainPath $trial
if(Test-Path -LiteralPath $trial){throw 'Existing drill directory'}
if(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue){throw 'Drill port unavailable'}
if(docker ps -aq --filter "label=com.docker.compose.project=$tag"){throw 'Existing drill stack'}
$live=Get-CidDesktop
$oldId=$live.Id
$oldPair=Get-CidVolumeSelection
foreach($name in 'desktop:local','net:local','desktop:candidate'){
    # Use a separately built setup image without replacing the operator's candidate.
    $ref=if($name -eq 'desktop:candidate'){"desktop:$CandidateTag"}else{$name}
    $images[$name]=Get-CidDigest "claude-in-docker/$ref"
}
function Check-Drill([bool]$Ok,[string]$What){
    if(!$Ok){throw "Failed drill: $What"}
    "PASS $What"
}
$utf=[Text.UTF8Encoding]::new($false)
Protect-CidPrivate $trial
$derivedReady=$false
try{
    foreach($item in $images.Keys){
        docker tag $images[$item] "$tag/$item"
        if($LASTEXITCODE){throw 'Image alias failed'}
    }
    $files=@('compose.yaml','compose.admin.yaml','compose.system.yaml','compose.gpu.yaml','compose.remote.yaml',
      'net/resolv.conf','desktop/seccomp/chromium.json','desktop/packages.list','windows/system.py','windows/Vault.cs')
    foreach($mod in 'Tools','Build-Tools','Apps','Runtime','Identity','Node','Relay','State','Vault','Points','Transitions','Volumes'){
        $files+="windows/$mod.ps1"
    }
    foreach($file in $files){
        $dst=Join-Path $trial $file
        [IO.Directory]::CreateDirectory((Split-Path $dst))|Out-Null
        $text=[IO.File]::ReadAllText("$source\$file").Replace([string][char]13,'')
        # The drill copies the scripts, changing only deployment-specific names
        # and loopback address. Never tag, mount or recreate a real project.
        $text=$text.Replace('claude-in-docker',$tag)
        if($file -eq 'compose.yaml'){
            $text=$text.Replace('127.0.0.1:${CID_LOCAL_PORT:-13300}:3000','127.0.0.1:13306:3000')
            $text=$text.Replace("    ipam:\n      config:\n        - subnet: 172.30.245.0/28".Replace('\n',[string][char]10),'')
            $text=$text.Replace('./local/secrets/node.',($source.Replace('\','/')+'/local/secrets/node.'))
            if($text.Contains('172.30.245.0') -or $text.Contains('127.0.0.1:${CID_LOCAL_PORT:-13300}:')){throw 'Unsafe drill network'}
        }
        if($file -eq 'windows/Runtime.ps1'){
            $text=$text.Replace('HostPort -ne [string](Get-CidLocalPort)',"HostPort -ne '13306'")
            $text=$text.Replace('"http://127.0.0.1:$(Get-CidLocalPort)/"',"-H 'Host: 127.0.0.1:13300' http://127.0.0.1:13306/")
        }
        [IO.File]::WriteAllText($dst,$text,$utf)
    }
    $script:cidDrillOrigin=$source
    $sourceRelay=Get-CidRelayProfile $source
    if($sourceRelay){Assert-CidRelayPolicy -Base $source -Required}
    $root=$trial
    Set-Location -LiteralPath $trial
    . ./windows/Tools.ps1
    . ./windows/Apps.ps1
    $drillMode='remote'
    function Get-CidMode {return $drillMode}
    # This isolated drill simulates remote mode with no Windows relay service.
    # Recheck the read-only node in its own source tree, never copy the node.
    function Assert-CidRelayPolicy([switch]$Required){
        if($sourceRelay){
            & { . "$script:cidDrillOrigin/windows/Relay.ps1"; Assert-CidRelayPolicy -Base $script:cidDrillOrigin -Required }
        }
    }
    function Get-CidRelayProfile([switch]$Required){
        if($sourceRelay){return $sourceRelay}
        [pscustomobject]@{Address='';Domain=''}
    }
    Initialize-CidStorage
    Protect-CidPrivate "$trial\local\secrets"
    foreach($n in 'desktop-password','relay-backend'){Write-CidAtomic "$trial\local\secrets\$n" (New-CidRandomHex 24)}
    Write-CidAtomic "$trial\local\admin.enabled" 'cid-sudo-v1'
    $fresh=New-CidVolumes
    if($fresh.home -in $oldPair.Values -or $fresh.workspace -in $oldPair.Values){throw 'Volume collision'}
    $nl=[char]10
    $fixtureEnv="CID_HOME_VOL=$($fresh.home)$nl"+"CID_WORK_VOL=$($fresh.workspace)$nl"
    if($sourceRelay){$fixtureEnv+="CID_RELAY_ADDRESS=$($sourceRelay.Address)$nl"}
    Write-CidAtomic "$trial\.env" $fixtureEnv
    Initialize-CidIdentity
    $plan=Get-CidStack $drillMode $true
    $cfg=docker @plan config --format json|ConvertFrom-Json
    if($LASTEXITCODE -or $cfg.name -cne $tag -or $cfg.volumes.home.name -cne $fresh.home -or
       $cfg.volumes.workspace.name -cne $fresh.workspace -or $cfg.services.desktop.image -cne "$tag/desktop:local" -or
       $cfg.services.net.ports[0].published -ne '13306' -or $cfg.services.net.ports[0].host_ip -ne '127.0.0.1'){throw 'Unsafe drill settings'}
    $derivedReady=$true
    foreach($digest in ($images['desktop:local'],$images['desktop:candidate']|Sort-Object -Unique)){
        $folder=Get-CidBaseFolder $digest
        Protect-CidPrivate $folder
        foreach($part in 'image.bin','catalog.bin'){
            $cached="$source\local\system\bases\$($digest.Substring(7))\$part"
            if([IO.File]::Exists($cached)){[IO.File]::Copy($cached,"$folder\$part",$false)}
        }
    }
    "Running $tag"
    Start-CidStack $drillMode $true
    Assert-CidRemoteReady
    $desk=Get-CidDesktop
    Check-Drill ($desk.Id -ne $oldId -and $desk.Name -ceq "/$tag-desktop-1") 'independent deployment'
    Start-CidStack $drillMode
    Check-Drill ((Get-CidDesktop).Id -eq $desk.Id) 'first installation restarts without recreation'
    docker exec $desk.Id sh -ec '
      sudo -n apt-get -qq -o APT::Update::Error-Mode=any update
      sudo -n env DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -qq -y hello >/dev/null
      echo hello |sudo -n tee /etc/cid-example.ini >/dev/null
      echo before > /workspace/history;echo original > ~/.cid-test
      echo locked |sudo -n tee /workspace/root-note >/dev/null
      sudo -n chmod 600 /workspace/root-note;hello'
    Check-Drill (!$LASTEXITCODE) 'sudo apt install, /etc, root and user files'
    Invoke-CidSystemCommand backup '' $true
    $first=@(Get-CidPointList)[0]
    Check-Drill ($first.pinned -and $first.verified -and $first.stats.added -contains 'hello' -and (Get-CidDesktop).Id -eq $desk.Id) 'verified, pinned backup and same-container resume'
    $paths=Get-CidDirtyPaths $desk.Id
    Check-Drill ($paths.names -contains 'A /etc/cid-example.ini') 'system change paths tracked'
    docker exec $desk.Id sh -ec 'echo hello |sudo -n tee /etc/cid-example.ini >/dev/null'
    Check-Drill (!$LASTEXITCODE -and (Test-CidUnprotected $desk $paths @($first) $null)) 'repeated modification to a tracked file is detected'
    Invoke-CidSystemCommand rebuild '' $true
    $next=Get-CidDesktop
    Check-Drill ($next.Id -ne $desk.Id -and $next.Image -eq (Get-CidExpectedDesktopImage)) 'same-release rebuild from personal image'
    Start-CidStack $drillMode
    Check-Drill ((Get-CidDesktop).Id -eq $next.Id) 'ordinary start must not rebuild'
    if(!$Quick){
        Invoke-CidSystemCommand preview '' $true
        Check-Drill ((Get-CidDesktop).Id -eq $next.Id) 'migration preview returned to original container'
    }
    Install-CidCandidate candidate (Resolve-CidCpuMode -Stack @(Get-CidOwnedStack))
    $current=Get-CidDesktop
    $active=Get-CidActiveState
    Check-Drill ($active.cpu -and !$current.HostConfig.DeviceRequests) 'CPU-only remains CPU-only during upgrade'
    Check-Drill ($active.base -ceq $images['desktop:candidate'] -and $current.Id -ne $next.Id) 'new release activated'
    docker exec $current.Id sh -ec '
      hello;grep -qx hello /etc/cid-example.ini;test "$(cat /workspace/history)" = before
      test "$(stat -c %a:%u /workspace/root-note)" = 600:0
      test -S /tmp/cid-runtime/clipboard.sock
      echo after >/workspace/history
      echo current >~/.cid-test; sudo -n rm /etc/cid-example.ini'
    Check-Drill (!$LASTEXITCODE) 'migrated program, configuration, ownership, clipboard'
    $firstId=$first.id
    Invoke-CidSystemCommand restore $firstId $true
    $restored=Get-CidDesktop
    docker exec $restored.Id sh -ec '
      hello;grep -qx hello /etc/cid-example.ini
      test "$(cat /workspace/history)" = after;test "$(cat ~/.cid-test)" = current'
    Check-Drill (!$LASTEXITCODE) 'system-only rollback preserves new work'
    if(!$Quick){
        Invoke-CidSystemCommand restore-all $firstId (Resolve-CidCpuMode -Stack @(Get-CidOwnedStack))
        $all=Get-CidDesktop
        docker exec $all.Id sh -ec '
          hello;grep -qx hello /etc/cid-example.ini
          test "$(cat /workspace/history)" = before;test "$(cat ~/.cid-test)" = original'
        Check-Drill (!$LASTEXITCODE -and (Get-CidVolumes).home -ne $fresh.home) 'full recovery selects fresh paired volumes'
        if((Get-CidPointList).Count -ne 3){throw 'Expected one pinned and two recent verified sets'}
        Invoke-CidSystemCommand unpin $firstId $true
        Check-Drill (!(@(Get-CidPointList|Where-Object id -eq $firstId)[0].pinned)) 'explicit unpin'
        Invoke-CidSystemCommand pin $firstId $true
        [IO.File]::Delete("$trial\local\admin.enabled")
        $drillMode='local'
        Start-CidStack $drillMode $true
        $freshDesk=Get-CidDesktop
        docker exec $freshDesk.Id sh -ec 'grep -q "^NoNewPrivs:.*1" /proc/self/status;test ! -f /run/secrets/relay_verify; ! sudo -n id 2>/dev/null; hello'
        Check-Drill (!$LASTEXITCODE -and $freshDesk.Config.Env -notcontains 'CID_SUDO=1') 'remote to local with privileges reduced'
        $drillMode='remote'
        Write-CidAtomic "$trial\local\admin.enabled" 'cid-sudo-v1'
        Start-CidStack $drillMode $true
        Assert-CidRemoteReady
        $missing=Get-CidDesktop
        if($missing.Id -eq $oldId -or $missing.Name -cne "/$tag-desktop-1"){throw 'Unexpected test target'}
        docker stop -t 25 $missing.Id|Out-Null
        if($LASTEXITCODE){throw 'Cannot stop test desktop'}
        docker rm $missing.Id|Out-Null
        if($LASTEXITCODE){throw 'Cannot remove test desktop'}
        Invoke-CidSystemCommand restore-all $firstId (Resolve-CidCpuMode -Stack @(Get-CidOwnedStack))
        $replaced=Get-CidDesktop
        Check-Drill (!$replaced.HostConfig.DeviceRequests) 'CPU-only after missing desktop recovery'
        docker exec $replaced.Id sh -ec 'test "$(sudo -n id -u)" = 0;test "$(cat /workspace/history)" = before;hello'
        Check-Drill (!$LASTEXITCODE) 'missing desktop recovery from encrypted backup'
    }
    Check-Drill (!(Test-CidPending)) 'transaction log committed'
    $summary=Get-CidSystemOverview
    Check-Drill ($summary.personal -and $summary.points.Count -ge 2 -and $summary.running) 'personal status summary'
}finally{
    Set-Location -LiteralPath $source
    if($tag -cnotmatch '^cid-drill-[0-9a-f]{12}$' -or (Resolve-Path -LiteralPath $trial).Path -cne "$source\local\system\test\$tag"){throw 'Unexpected cleanup path'}
    if($derivedReady){
        docker compose --project-directory $trial -p $tag -f "$trial\compose.yaml" down --timeout 25
        if($LASTEXITCODE){throw 'Cannot stop test installation'}
    }
    foreach($label in @(docker volume ls -q --filter "label=cid.owner=$tag")){
        if($label -cnotmatch '^cid_(home|workspace)_[a-f0-9]{12}$' -or $label -in $oldPair.Values){throw 'Unexpected volume'}
        docker volume rm $label|Out-Null
        if($LASTEXITCODE){throw 'Volume still active'}
    }
    foreach($ref in @(docker image ls --format '{{.Repository}}:{{.Tag}}' --filter "reference=$tag/*")){
        if($ref -cnotmatch "^$tag/(?:personal|desktop|net):[a-z0-9-]+$"){throw 'Unexpected drill image tag'}
        docker image rm --no-prune $ref|Out-Null
        if($LASTEXITCODE){throw 'Drill tag still in use'}
    }
    $root=$source
    . ./windows/Tools.ps1
    Assert-CidPlainPath $trial
    if(@(Get-ChildItem -Force -LiteralPath $trial -Recurse -Attributes ReparsePoint).Count){throw 'Refusing to remove linked test data'}
    Remove-Item -LiteralPath $trial -Recurse -Force
    if((Get-CidDesktop).Id -ne $oldId){throw 'Production container changed during drill'}
    if((Get-CidDigest 'claude-in-docker/desktop:local') -cne $images['desktop:local']){throw 'Production tag changed during drill'}
    Pop-Location
    'Verified production desktop identity and removed isolated drill'
}
