#requires -Version 7.4
# Desktop lifecycle. This is called under the operation.lock shared with the launcher.
function Get-CidActiveState {
    $path="$root\local\system\active.dpapi"
    if(![IO.File]::Exists($path)){return $null}
    $info=Read-CidRecord $path 'active'
    if($info.base -cnotmatch '^sha256:[0-9a-f]{64}$' -or $info.id -cnotmatch '^sha256:[0-9a-f]{64}$' -or
       $info.ref -cnotmatch '^claude-in-docker/personal:env-[0-9a-f]{16}$'){throw 'Unexpected personal image record'}
    return $info
}
function Get-CidExpectedDesktopImage {
    $active=Get-CidActiveState
    $base=Get-CidDigest 'claude-in-docker/desktop:local'
    if(!$active){return $base}
    if($active.base -cne $base -or (Get-CidDigest $active.ref) -cne $active.id){throw 'The installed system does not match this release. Run cid.cmd system status.'}
    return $active.id
}
function Test-CidPending {
    return [IO.File]::Exists("$root\local\system\transition.dpapi")
}
function Assert-CidReady {
    if(Test-CidPending){throw 'An interrupted update is awaiting recovery. Run cid.cmd system recover.'}
}
function Get-CidPlanToken([string]$Mode,[bool]$Cpu){
    $options=Get-CidStack $Mode $Cpu
    $hash=docker @options config --hash '*'
    if($LASTEXITCODE -or $hash.Count -ne 2){throw 'Could not fingerprint the Compose plan'}
    return (($hash|Sort-Object) -join '|')+'|'+(Get-CidDigest 'claude-in-docker/net:local')
}
function Get-CidDesktop {
    $desktop=@(Get-CidOwnedStack |Where-Object Name -eq '/claude-in-docker-desktop-1')
    if($desktop.Count -gt 1){throw 'Unexpected desktop count'}
    return $desktop[0]
}
# Keep the actual device grant when callers omit a hardware switch. A CPU-only
# installation (including a failed NVENC attempt) must never silently gain a GPU.
function Resolve-CidCpuMode {
    param([object[]]$Stack,[switch]$Cpu,[switch]$Gpu)
    if($Cpu -and $Gpu){throw 'Choose either -Cpu or -Gpu'}
    if($Cpu){return $true}
    if($Gpu){return $false}
    $current=@($Stack | Where-Object Name -ceq '/claude-in-docker-desktop-1')
    if($current.Count -gt 1){throw 'Unexpected desktop count'}
    if($current.Count -eq 1){return !$current[0].HostConfig.DeviceRequests}
    $saved=Get-CidActiveState
    $first="$root\local\system\initial.dpapi"
    if(!$saved -and [IO.File]::Exists($first)){$saved=Read-CidRecord $first 'initial'}
    if($saved){return ($saved.cpu -isnot [bool] -or $saved.cpu)}
    # Only a genuinely new installation may try a GPU by default. Old records
    # without a device choice and incomplete installations recover on CPU.
    return ($Stack.Count -gt 0 -or [IO.File]::Exists("$root\local\installed") -or [IO.File]::Exists("$root\local\setup.pending"))
}
function Assert-CidSource($Desk){
    if(!$Desk -or $Desk.Id -cnotmatch '^[0-9a-f]{64}$'){throw 'Current desktop missing. Use a verified recovery point.'}
    if($Desk.Image -cne (Get-CidExpectedDesktopImage)){throw 'Desktop does not match the selected image'}
    if($Desk.HostConfig.Privileged -or $Desk.Config.User -ne '1000:1000' -or $Desk.HostConfig.CapDrop -notcontains 'ALL' -or
       $Desk.HostConfig.PidMode -eq 'host' -or $Desk.HostConfig.IpcMode -eq 'host' -or $Desk.HostConfig.Devices){throw 'Unexpected desktop privileges'}
    $mounts=@($Desk.Mounts|Where-Object Type -eq 'volume')
    if($mounts.Count -ne 2){throw 'Desktop volume drift'}
    $names=[ordered]@{home=($mounts|Where-Object Destination -eq '/home/cid').Name; workspace=($mounts|Where-Object Destination -eq '/workspace').Name}
    foreach($v in $names.Values){Assert-CidVolume $v}
    return $names
}
function Stop-CidForCapture($Desk){
    if(!$Desk.State.Running){return}
    # Probe the frontend and package locks before closing any application.
    $probe=@'
import fcntl, subprocess, sys
files=[]
for name in ("/var/lib/dpkg/lock","/var/lib/dpkg/lock-frontend","/var/lib/apt/lists/lock","/var/cache/apt/archives/lock"):
    try:
        f=open(name,"r+b")
        fcntl.lockf(f,fcntl.LOCK_EX|fcntl.LOCK_NB)
        files.append(f)
    except FileNotFoundError:
        pass
    except OSError:
        sys.exit(1)
'@
    docker exec --user 0 $Desk.Id /usr/bin/python3 -I -S -B -c $probe
    if($LASTEXITCODE){throw 'APT or dpkg is busy. Finish installation before taking a restore point.'}
    docker stop -t 30 $Desk.Id|Out-Null
    if($LASTEXITCODE){throw 'Cannot stop the existing desktop'}
}
function Resume-CidCaptured($Desk){
    if(!$Desk.State.Running){return}
    $prior=docker inspect -f '{{.State.Status}}' $Desk.Id
    if($LASTEXITCODE){throw 'Cannot locate the prior container'}
    if($prior -eq 'running'){return}
    docker start $Desk.Id|Out-Null
    if($LASTEXITCODE){throw 'Cannot resume prior desktop. Check the gateway before starting.'}
    for($i=0;$i -lt 55;$i++){
        if((docker inspect -f '{{.State.Health.Status}}' $Desk.Id) -eq 'healthy'){return}
        Start-Sleep -Seconds 2
    }
    throw 'Prior desktop needs attention'
}
function Test-CidPersonalRef($Target){
    if($Target.ref -cnotmatch '^claude-in-docker/personal:env-[0-9a-f]{16}$' -or
       $Target.id -cne (Get-CidDigest $Target.ref) -or (Get-CidDigest $Target.base) -cne $Target.base){throw 'Personal image identity mismatch'}
    $obj=(docker image inspect $Target.id|ConvertFrom-Json)[0]
    if($obj.Config.Labels.'io.cid.base' -cne $Target.base -or $obj.Config.User -ne '1000:1000' -or
        ($obj.Config.Entrypoint -join '') -ne '/usr/local/bin/cid-start'){throw 'Refused an unexpected system image'}
}
function Set-CidDeployment($Target,[string]$Mode,[bool]$Cpu,$Volumes,[string]$Stamp){
    Test-CidPersonalRef $Target
    $desk=Get-CidDesktop
    if($desk.State.Running){
        docker stop -t 30 $desk.Id|Out-Null
        if($LASTEXITCODE){throw 'Active desktop did not stop'}
    }
    $configured=Get-CidVolumes
    if($configured.home -ne $Volumes.home -or $configured.workspace -ne $Volumes.workspace){Set-CidVolumes $Volumes}
    Set-CidImageTag $Target.base local
    $active=[ordered]@{ref=$Target.ref;id=$Target.id;base=$Target.base;stamp=$Stamp;token='';mode=$Mode;cpu=$Cpu;time=[DateTime]::UtcNow.ToString('o')}
    Save-CidRecord "$root\local\system\active.dpapi" 'active' $active
    Invoke-CidBoot $Mode $Cpu
    $current=Get-CidDesktop
    if(!$current -or $current.Image -cne $Target.id -or $current.State.Health.Status -ne 'healthy'){throw 'Activation image or health mismatch'}
    $actual=Assert-CidSource $current
    if($actual.home -ne $Volumes.home -or $actual.workspace -ne $Volumes.workspace){throw 'Volume selection changed during activation'}
    $edge=Get-CidOwnedStack|Where-Object Name -eq '/claude-in-docker-net-1'
    Assert-CidRuntimePolicy $current $edge $Mode
    if($Mode -in 'remote','combined'){Assert-CidRemoteReady|Out-Null}else{Test-CidIdentity|Out-Null}
    $active.cpu=!$current.HostConfig.DeviceRequests
    $active.token=Get-CidPlanToken $Mode $active.cpu
    $active.container=$current.Id
    Save-CidRecord "$root\local\system\active.dpapi" 'active' $active
}

function Test-CidRestorePoint($Point,[bool]$Admin){
    $dir=Get-CidPointPath $Point.id
    $target=New-CidPersonalImage $Point.base $dir $Point.id
    try{
        Test-CidPreview $Point $target $Admin
        Write-CidAtomic "$dir\verified" ([DateTime]::UtcNow.ToString('o'))
        return $target
    }catch{Remove-CidPersonalTag $target.ref;throw}
}
function Write-CidTransition($Data){
    Save-CidRecord "$root\local\system\transition.dpapi" 'transition' $Data
}
function Complete-CidTransition {
    $path="$root\local\system\transition.dpapi"
    Assert-CidPlainPath $path
    [IO.File]::Delete($path)
}
function Undo-CidActivation($Journal) {
    $point=Get-CidPoint $Journal.point -Verify
    $target=$Journal.prior
    try{Test-CidPersonalRef $target}catch{$target=Test-CidRestorePoint $point (Test-CidSudoMode $Journal.mode)}
    # Restore a fresh pair if an unsuccessful candidate could have written to
    # the original data. Never overwrite or delete the volumes involved.
    $revert=$point.source
    if($Journal.nextVolumes.home -eq $point.source.home -or $Journal.nextVolumes.workspace -eq $point.source.workspace){
        $revert=Restore-CidUserVolumes $point.base (Get-CidPointPath $point.id) $point.id
    }
    $fallbackMode=Get-CidMode
    Set-CidDeployment $target $fallbackMode $Journal.priorCpu $revert $point.id
    Complete-CidTransition
    Write-Warning "Restored pre-switch environment $($point.id). Previous volumes retained."
}
function Repair-CidTransition {
    if(!(Test-CidPending)){throw 'No pending transaction'}
    $log=Read-CidRecord "$root\local\system\transition.dpapi" 'transition'
    if($log.phase -eq 'switching'){Undo-CidActivation $log;return}
    if($log.phase -eq 'committed'){
        $desk=Get-CidDesktop
        if(!$desk -or $desk.Image -cne (Get-CidExpectedDesktopImage)){throw 'Deployment changed during recovery'}
        Complete-CidTransition
        return
    }
    if($log.phase -ne 'capturing'){throw 'Unexpected recovery phase'}
    $desk=Get-CidDesktop
    if(!$desk -or $desk.Id -cne $log.source){throw 'Original container unavailable. Keep the backup and check Docker.'}
    if($log.running){Resume-CidCaptured @{Id=$desk.Id;State=@{Running=$true}}}
    Complete-CidTransition
}
function Invoke-CidSwitch($Journal,$Target,$Volumes){
    $Journal.phase='switching'
    $Journal.next=$Target
    $Journal.nextVolumes=$Volumes
    Write-CidTransition $Journal
    try{
        Set-CidDeployment $Target $Journal.mode $Journal.cpu $Volumes $Journal.point
        if($Journal.prior.base -ne $Target.base){Set-CidImageTag $Journal.prior.base previous}
        $Journal.phase='committed'
        Write-CidTransition $Journal
    }catch{
        $reason=$_.Exception.Message
        try{Undo-CidActivation $Journal}
        catch{throw "Switch and recovery incomplete. Use cid.cmd system recover. $reason / $($_.Exception.Message)"}
        throw "Switch refused and reverted. $reason"
    }
    Complete-CidTransition
}
function Invoke-CidChange {
    param([ValidateSet('manual','rebuild','apply','preview','restore','restore-all','reconfigure')][string]$Action,
        [string]$Mode,[bool]$Cpu,[string]$Release,[string]$RestoreId)
    Assert-CidReady
    if($Action -notin 'manual','preview'){Assert-CidRelayPolicy -Required:($Mode -in 'remote','combined')}
    Initialize-CidStorage
    $desk=Get-CidDesktop
    $source=Assert-CidSource $desk
    $base=Get-CidDigest 'claude-in-docker/desktop:local'
    $previous=Get-CidActiveState
    $configured=Get-CidVolumes
    $admin=Test-CidSudoMode $Mode
    if($Mode -eq 'hostrun' -and (Get-Service CIDRelay -ErrorAction SilentlyContinue).Status -eq 'Running'){throw 'Incompatible relay and host access'}
    $restore=$null
    if($Action -in 'restore','restore-all'){
        $restore=Get-CidPoint $RestoreId -Verify
        if($restore.reason -eq 'test'){throw 'Test backups cannot be deployed'}
    }
    Confirm-CidRoom $base $source -Desktop $desk -NewBase $Release
    'Checking the offline system base'
    Initialize-CidBase $base
    if($Action -in 'apply','preview'){
        if(!$Release){throw 'Missing new base'}
        if($Release -cne $base){
            Test-CidImage $Release|Out-Null
            Initialize-CidBase $Release
        }
    }
    $journal=[ordered]@{phase='capturing';source=$desk.Id;running=[bool]$desk.State.Running;priorCpu=(!$desk.HostConfig.DeviceRequests);
        mode=$Mode;cpu=$Cpu;started=[DateTime]::UtcNow.ToString('o')}
    $prior=$null;$target=$null;$point=$null;$activated=$false
    Write-CidTransition $journal
    try{
        'Saving protected system files, home and workspace'
        Stop-CidForCapture $desk
        $point=Save-CidPoint $desk.Id $base $source $Action
        $journal.point=$point.id
        Write-CidTransition $journal
        "Backup $($point.id)"
        'Testing an independent, offline restore'
        $prior=Test-CidRestorePoint $point $admin
        $journal.prior=$prior
        $target=$prior
        $newVolumes=$configured
        if($Action -eq 'manual'){
            "Verified $($point.id)"
            return
        }
        if($restore){
            $target=Test-CidRestorePoint $restore $admin
            if($Action -eq 'restore-all'){
                $newVolumes=Restore-CidUserVolumes $restore.base (Get-CidPointPath $restore.id) $restore.id
            }else{Test-CidPreview $point $target $admin}
        }elseif($Action -in 'apply','preview' -and $Release -cne $base){
            $stats=$point.stats
            $online=($stats.added.Count+$stats.removed.Count+$stats.upgraded.Count) -gt 0
            'Migrating packages and configuration onto the new release'
            $target=New-CidPersonalImage $Release (Get-CidPointPath $point.id) $point.id -Upgrade -Online:$online
            Test-CidPreview $point $target $admin
            "Verified migration. Files $($target.report.files), deleted $($target.report.deleted), merged $($target.report.merged)"
        }
        if($Action -eq 'preview'){'Preview complete. No release changes.';return}
        'Activating verified desktop'
        Invoke-CidSwitch $journal $target $newVolumes
        $activated=$true
        "Active $($target.id)"
    }finally{
        if($journal.phase -eq 'capturing'){
            Resume-CidCaptured $desk
            Complete-CidTransition
        }
        if(!(Test-CidPending)){
            $activeNow=Get-CidActiveState
            foreach($img in @($prior,$target,$previous)){
                if($img -and $img.ref -ne $activeNow.ref){Remove-CidPersonalTag $img.ref}
            }
        }
    }
    if($activated){
        try{Remove-CidStalePoints @($point.id,$RestoreId)}catch{Write-Warning 'Could not rotate old automatic restore points. No active files changed.'}
    }
}
function Start-CidStack([string]$Mode,[bool]$Cpu=$false){
    Assert-CidReady
    if($Mode -eq 'combined'){Assert-CidSharedCredentials $root}
    Assert-CidRelayPolicy -Required:($Mode -in 'remote','combined')
    $desk=Get-CidDesktop
    if(!$PSBoundParameters.ContainsKey('Cpu')){$Cpu=Resolve-CidCpuMode -Stack @($desk)}
    $active=Get-CidActiveState
    $first="$root\local\system\initial.dpapi"
    if(!$desk){
        if($active -or [IO.File]::Exists($first)){throw 'Desktop missing. Select cid.cmd system restore with a verified recovery point.'}
        Invoke-CidBoot $Mode $Cpu
        $boot=Get-CidDesktop
        if(!$boot -or $boot.State.Health.Status -ne 'healthy'){throw 'Cannot record first installation'}
        Initialize-CidStorage
        $cpuBoot=!$boot.HostConfig.DeviceRequests
        $record=[ordered]@{container=$boot.Id;mode=$Mode;cpu=$cpuBoot;token=(Get-CidPlanToken $Mode $cpuBoot);base=$boot.Image}
        Save-CidRecord $first 'initial' $record
        return
    }
    if(!$active -and [IO.File]::Exists($first)){$active=Read-CidRecord $first 'initial'}
    if($active -and $active.container -eq $desk.Id -and $active.mode -eq $Mode -and $Mode -eq (Get-CidMode) -and
        $active.token -eq (Get-CidPlanToken $Mode $Cpu) -and $desk.Image -ceq (Get-CidExpectedDesktopImage)){
        Resume-CidDesktop
        return
    }
    Invoke-CidChange -Action reconfigure -Mode $Mode -Cpu $Cpu
}

function Get-CidDirtyPaths([string]$Id){
    if($Id -cnotmatch '^[a-f0-9]{64}$'){throw 'Unexpected desktop identifier'}
    # docker diff includes every changed ancestor, the NVIDIA runtime, apt indexes,
    # dynamically bound files and logs. Keep only an estimate of durable paths.
    $files=@(docker diff $Id 2>$null)
    if($LASTEXITCODE){throw 'Desktop differences unavailable'}
    $names=@($files|Where-Object {$_ -cmatch '^[ACD] /(etc|opt|usr|var|root|srv|home)/.+' -and
      $_ -cnotmatch '^. /(?:etc/(?:ld\.so\.cache|resolv\.conf|hostname|hosts|machine-id)$|home/cid(?:/|$)|var/(?:lib/(?:apt/(?:lists|periodic)|sudo)|cache|log|tmp)(?:/|$)|usr/(?:bin/nvidia-smi$|sbin/docker-init$|lib/(?:wsl(?:/|$)|x86_64-linux-gnu/lib(?:nv|cuda|dxcore))))' -and
      $_ -cnotmatch '^C /(?:usr/(?:lib(?:/x86_64-linux-gnu)?|bin|sbin)|var/lib(?:/apt)?)$'}|Sort-Object -CaseSensitive)
    $raw=[Text.Encoding]::UTF8.GetBytes($names -join [char]10)
    return @{names=$names;hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($raw))}
}

function Test-CidUnprotected($Desk,$Paths,$Points,$Active) {
    # Repeated edits to an already-modified path don't change the docker diff
    # entry. Check inode change times as well. Never read contents in this probe.
    $latest=@($Points|Where-Object {$_.valid -and $_.verified -and $_.container -eq $Desk.Id}|Select-Object -First 1)
    if(!$latest.Count -or !$latest[0].delta){
        if($Paths.names.Count){return $true}
        if($Active -and $Active.container -eq $Desk.Id){return $false}
        return $null
    }
    $p=$latest[0]
    if($p.delta -cne $Paths.hash){return $true}
    if(!$Paths.names.Count){return $false}
    if(!$Desk.State.Running -or $Paths.names.Count -gt 100000){return $null}
    $when=([DateTimeOffset]$p.created).ToUnixTimeMilliseconds()
    $cmd=@'
import sys,os,json
stamp=int(sys.argv[1])*1000000
for row in json.load(sys.stdin):
    if row[:2]=="D ":continue
    try:
        if os.lstat(row[2:]).st_ctime_ns>stamp:
            print(1);break
    except OSError:
        print(2);break
else:print(0)
'@
    $result=(ConvertTo-Json -Compress -InputObject $Paths.names)|docker exec -i -u 0 $Desk.Id /usr/bin/python3 -I -S -B -c $cmd $when 2>$null
    if($LASTEXITCODE -or $result -notin '0','1'){return $null}
    return $result -eq '1'
}

function Get-CidSystemOverview {
    $list=@(Get-CidPointList|Where-Object reason -ne 'test')
    $active=Get-CidActiveState
    $desk=Get-CidDesktop
    $tool="$root\local\system"
    $size=0L
    foreach($category in 'points','bases'){
        $path="$tool\$category"
        Assert-CidPlainPath $path
        if(Test-Path -LiteralPath $path){
            $size+=[long]((Get-ChildItem -LiteralPath $path -File -Recurse -Force|Measure-Object -Property Length -Sum).Sum)
        }
    }
    $dirty=-1;$unprotected=$null
    $pkgs=-1
    if($desk){
        try{
            $paths=Get-CidDirtyPaths $desk.Id
            $dirty=$paths.names.Count
            $unprotected=Test-CidUnprotected $desk $paths $list $active
        }catch{$unprotected=$null}
        if($desk.State.Running){
            $pattern='-f=${binary:Package}\t${Version}\t${db:Status-Abbrev}\n'
            $observed=@(docker exec $desk.Id /usr/bin/dpkg-query -W $pattern 2>$null)
            if(!$LASTEXITCODE -and $observed.Count){
                $defaults=@(docker run --rm --pull never --network none --read-only --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --entrypoint /usr/bin/dpkg-query claude-in-docker/desktop:local -W $pattern 2>$null)
                if(!$LASTEXITCODE -and $defaults.Count){
                    $pkgs=@(Compare-Object $defaults $observed|ForEach-Object {($_.InputObject -split "\s+")[0]}|Sort-Object -Unique).Count
                }
            }
        }
    }
    $items=@(foreach($p in $list){
        $localTime=if($p.created){([datetime]$p.created).ToLocalTime().ToString('yyyy-MM-dd HH:mm')}else{'—'}
        [ordered]@{id=$p.id;time=$localTime;valid=$p.valid;pinned=$p.pinned;verified=$p.verified;reason=$p.reason;
            gib=[math]::Round([long]$p.bytes/1GB,2);config=[int]$p.stats.config;added=$p.stats.added.Count;removed=$p.stats.removed.Count
            installedNames=$p.stats.added;removedNames=$p.stats.removed;updatedNames=$p.stats.upgraded;heldNames=$p.stats.held}
    })
    return [ordered]@{personal=[bool]$active;pending=(Test-CidPending);desktop=[bool]$desk;running=[bool]$desk.State.Running;
        gib=[math]::Round($size/1GB,2);filesSinceRebuild=$dirty;packageChanges=$pkgs;unprotected=$unprotected;points=$items}
}
function Invoke-CidSystemCommand([string]$Verb,[string]$Value,[bool]$Cpu){
    if(!$Verb){$Verb='status'}
    if($Verb -eq 'status'){
        Get-CidSystemOverview|ConvertTo-Json -Depth 8 -Compress
        return
    }
    Initialize-CidStorage
    if($Verb -eq 'recover'){Repair-CidTransition;return}
    Assert-CidReady
    $mode=Get-CidMode
    if($Verb -in 'pin','unpin','restore','restore-all','verify'){
        $point=Get-CidPoint $Value
        if($point.reason -eq 'test'){throw 'Not an installation recovery point'}
    }
    switch($Verb){
        'pin'{Set-CidPointPin $Value $true}
        'unpin'{Set-CidPointPin $Value $false}
        'verify'{
            $null=Get-CidPoint $Value -Verify
            $temp=Test-CidRestorePoint $point (Test-CidSudoMode $mode)
            Remove-CidPersonalTag $temp.ref
            "Verified $Value"
        }
        'backup'{Invoke-CidChange -Action manual -Mode $mode -Cpu $Cpu}
        'rebuild'{Invoke-CidChange -Action rebuild -Mode $mode -Cpu $Cpu}
        'preview'{Invoke-CidChange -Action preview -Mode $mode -Cpu $Cpu -Release (Get-CidDigest 'claude-in-docker/desktop:candidate')}
        {$_ -in 'restore','restore-all'}{
            if(!(Get-CidDesktop)){Restore-CidMissing $point $mode $Cpu ($Verb -eq 'restore-all');return}
            Invoke-CidChange -Action $Verb -RestoreId $Value -Mode $mode -Cpu $Cpu
        }
        default{throw 'Use system status, backup, verify, pin, unpin, preview, rebuild, restore, restore-all or recover'}
    }
}

function Restore-CidMissing($Point,[string]$Mode,[bool]$Cpu,[bool]$All){
    if(Get-CidDesktop){throw 'The desktop reappeared. Refresh before restoring.'}
    $null=Get-CidPoint $Point.id -Verify
    Restore-CidBase $Point.base
    $null=Get-CidDigest 'claude-in-docker/net:local'
    $selected=Get-CidVolumeSelection
    if(!$All){
        foreach($vol in $selected.Values){Assert-CidVolume $vol}
    }
    $target=Test-CidRestorePoint $Point (Test-CidSudoMode $Mode)
    if($All){
        $selected=Restore-CidUserVolumes $Point.base (Get-CidPointPath $Point.id) $Point.id
        Set-CidVolumes $selected -Missing
    }
    Set-CidDeployment $target $Mode $Cpu $selected $Point.id
    "Restored missing desktop $($Point.id)"
}
