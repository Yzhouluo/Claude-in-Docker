#requires -Version 7.4
# Operations on offline desktop copies, never bind the backup store or the Docker pipe.
. "$PSScriptRoot/Vault.ps1"
function Initialize-CidStorage {
    Initialize-CidVault
    $store="$root\local\system"
    foreach($path in $store,"$store\bases","$store\points","$store\test"){
        Assert-CidPlainPath $path
        if(!(Test-Path -LiteralPath $path) -or $path -eq $store){Protect-CidPrivate $path}
    }
}
function Get-CidDigest([string]$Ref){
    if($Ref -cnotmatch '^sha256:[a-f0-9]{64}$|^claude-in-docker/(desktop|personal|net):[a-z0-9.-]+$'){throw 'Unexpected image reference'}
    $id=docker image inspect --format '{{.Id}}' $Ref
    if($LASTEXITCODE -or $id -cnotmatch '^sha256:[a-f0-9]{64}$'){throw "Image unavailable: $Ref"}
    return $id
}
function Get-CidBaseFolder([string]$Base){
    if($Base -cnotmatch '^sha256:[a-f0-9]{64}$'){throw 'Unexpected base ID'}
    $path="$root\local\system\bases\"+$Base.Substring(7)
    Assert-CidPlainPath $path
    return $path
}

function Restore-CidBase([string]$Base) {
    $path=Get-CidBaseFolder $Base
    $actual=docker image inspect --format '{{.Id}}' $Base 2>$null
    if($LASTEXITCODE -or $actual -cne $Base){
        $null=Import-CidBlob "$path\image.bin" ($Base.Substring(7)+'/image') @('image','load','--quiet')
        if((Get-CidDigest $Base) -cne $Base){throw 'Unexpected image after offline import'}
    }
}
function New-CidStateNetwork {
    $tag=[guid]::NewGuid().ToString('N').Substring(0,12)
    $name="cid-state-net-$tag"
    $id=docker compose -f compose.yaml run -d --no-deps --name $name --label "cid.temporary=$tag" net
    if($LASTEXITCODE -or $id -cnotmatch '^[0-9a-f]{64}$'){throw 'Cannot start the isolated migration gateway'}
    try{
        for($i=0;$i -lt 60;$i++){
            if((docker inspect -f '{{.State.Health.Status}}' $id) -eq 'healthy'){
                $obj=(docker inspect $id|ConvertFrom-Json)[0]
                if($obj.HostConfig.PortBindings.PSObject.Properties.Name -or !$obj.HostConfig.ReadonlyRootfs -or $obj.Config.Env -notcontains 'CID_HOSTRUN=0'){throw 'Unsafe migration network'}
                return [ordered]@{Name=$name;Id=$id}
            }
            Start-Sleep -Seconds 1
        }
        throw 'Isolated proxy unavailable. No direct fallback.'
    }catch{Remove-CidStage $id;throw}
}
function New-CidPersonalImage([string]$Base,[string]$Dir,[string]$Stamp,[switch]$Upgrade,[switch]$Online){
    Restore-CidBase $Base
    $netJob=$null;$stageId=$null
    $ref='claude-in-docker/personal:env-'+[guid]::NewGuid().ToString('N').Substring(0,16)
    try{
        if($Upgrade -and $Online){$netJob=New-CidStateNetwork}
        $stageId=New-CidStage $Base $netJob.Name
        $op=if($Upgrade){'upgrade'}else{'exact'}
        $report=Import-CidBlob "$Dir\system.bin" "$Stamp/system" (Get-CidScriptArgs $stageId $op)
        $info=$report|ConvertFrom-Json -AsHashtable
        if($info.mode -cne $op){throw 'Incomplete environment replay'}
        docker stop -t 3 $stageId|Out-Null
        if($LASTEXITCODE){throw 'Staging stop failed'}
        $digest=docker commit --change 'ENTRYPOINT ["/usr/local/bin/cid-start"]' --change 'CMD []' --change "LABEL io.cid.base=$Base" --change 'LABEL cid.temporary=""' $stageId $ref
        if($LASTEXITCODE -or $digest -cnotmatch '^sha256:[a-f0-9]{64}$'){throw 'Failed to freeze restored system'}
        $out=(docker image inspect $digest|ConvertFrom-Json)[0]
        $clean=(docker image inspect $Base|ConvertFrom-Json)[0]
        if($out.Config.User -ne '1000:1000' -or ($out.Config.Entrypoint -join '') -ne '/usr/local/bin/cid-start' -or $out.Config.Labels.'io.cid.base' -cne $Base -or
           $out.Config.Cmd.Count -or (Compare-Object $clean.Config.Env $out.Config.Env)){throw 'Unsafe state image configuration'}
        return [ordered]@{id=$digest;ref=$ref;base=$Base;report=$info}
    }finally{
        if($stageId){Remove-CidStage $stageId}
        if($netJob){Remove-CidStage $netJob.Id}
    }
}
function Save-CidUserVolumes($Volumes,[string]$Base,[string]$Dir,[string]$Stamp){
    Test-CidOffline $Volumes
    foreach($item in 'home','workspace'){
        $options=@('run','--rm','--pull','never','--network','none','--read-only','--user','0:0','--cap-drop','ALL','--cap-add','DAC_OVERRIDE',
            '--security-opt','no-new-privileges','--mount',"type=volume,src=$($Volumes[$item]),dst=/data,readonly,volume-nocopy",
            '--entrypoint','/usr/bin/tar',$Base,'--acls','--xattrs','--numeric-owner','--sparse','-C','/data','-czf','-','.')
        $null=Export-CidBlob "$Dir\$item.bin" "$Stamp/$item" $options
    }
}
function Restore-CidUserVolumes([string]$Base,[string]$Dir,[string]$Stamp){
    Restore-CidBase $Base
    $vol=New-CidVolumes
    try{
        foreach($item in 'home','workspace'){
            $options=@('run','--rm','-i','--pull','never','--network','none','--read-only','--user','0:0','--cap-drop','ALL','--cap-add','CHOWN',
                '--cap-add','DAC_OVERRIDE','--cap-add','FOWNER','--cap-add','FSETID','--security-opt','no-new-privileges',
                '--mount',"type=volume,src=$($vol[$item]),dst=/data,volume-nocopy",'--entrypoint','/usr/bin/tar',$Base,
                '--acls','--xattrs','--numeric-owner','--same-owner','--same-permissions','-C','/data','-xzf','-')
            $null=Import-CidBlob "$Dir\$item.bin" "$Stamp/$item" $options
        }
        return $vol
    }catch{Remove-CidScratchVolumes $vol;throw}
}
function Remove-CidScratchVolumes($Volumes){
    # Only fresh, detached copies, never a configured or mounted data volume.
    $active=Get-CidVolumeSelection
    foreach($name in $Volumes.Values){
        if($name -cnotmatch '^cid_(home|workspace)_[a-f0-9]{12}$' -or $name -in $active.Values){throw 'Cannot remove persistent data'}
        Assert-CidVolume $name
        $users=docker ps -aq --filter "volume=$name"
        if($LASTEXITCODE -or $users){throw 'Temporary volume still in use'}
        docker volume rm $name|Out-Null
        if($LASTEXITCODE){throw 'Cannot retire temporary volume'}
    }
}

function New-CidStage([string]$Image,[string]$Edge,[switch]$ReadOnly){
    if($Image -cnotmatch '^sha256:[a-f0-9]{64}$'){throw 'Unexpected staging image'}
    $opts=@('--network','none')
    if($Edge){
        if($Edge -cnotmatch '^cid-state-net-[0-9a-f]{12}$' -or $ReadOnly){throw 'Unexpected migration network'}
        $opts=@('--network',"container:$Edge",'--mount',"type=bind,src=$root\net\resolv.conf,dst=/etc/resolv.conf,readonly")
    }
    $opts+=@('--cap-drop','ALL','--cap-add','DAC_OVERRIDE')
    if($ReadOnly){$opts+='--read-only'}
    else{foreach($cap in 'CHOWN','FOWNER','FSETID','SETUID','SETGID','KILL','AUDIT_WRITE','SYS_CHROOT'){$opts+=@('--cap-add',$cap)}}
    $tag=[guid]::NewGuid().ToString('N').Substring(0,12)
    $id=docker run -d --pull never --label "cid.temporary=$tag" --name "cid-state-$tag" @opts --tmpfs /run:rw,nosuid,nodev,noexec,size=512m --tmpfs /tmp:rw,nosuid,nodev,size=512m --memory 3g --cpus 4 --pids-limit 512 --security-opt no-new-privileges --user 1000:1000 --entrypoint /usr/bin/sleep $Image 7200
    if($LASTEXITCODE -or $id -cnotmatch '^[a-f0-9]{64}$'){throw 'Cannot start the offline state helper'}
    try{
        $src=[IO.File]::ReadAllText("$PSScriptRoot/system.py").Replace([string][char]13,'')
        $src|docker exec -u 0 -i $id /bin/sh -ec 'umask 077; cat >/run/cid-state.py'
        if($LASTEXITCODE){throw 'Cannot initialize the state helper'}
        return $id
    }catch{Remove-CidStage $id;throw}
}
function Remove-CidStage([string]$Id){
    if(!$Id){return}
    if($Id -cnotmatch '^[0-9a-f]{64}$'){throw 'Invalid temporary ID'}
    $name=docker inspect -f '{{.Name}}:{{index .Config.Labels "cid.temporary"}}' $Id 2>$null
    if(!$LASTEXITCODE -and $name -cmatch '^/cid-state-(?:net-|preview-)?([a-f0-9]{12}):\1$'){
        docker rm -f $Id|Out-Null
        if($LASTEXITCODE){Write-Warning "Could not retire temporary container $Id"}
    }
}
function Get-CidScriptArgs([string]$Id,[string]$Op){
    if($Id -cnotmatch '^[0-9a-f]{64}$' -or $Op -notin 'catalog','snapshot','exact','upgrade','preview','busy'){throw 'Invalid staging request'}
    return @('exec','-i','-u','0:0',$Id,'/usr/bin/python3','-I','-S','-B','/run/cid-state.py',$Op)
}
function Initialize-CidBase([string]$Base,[switch]$CheckOnly){
    $path=Get-CidBaseFolder $Base
    if((Get-CidDigest $Base) -ne $Base){throw 'Base ID changed'}
    if(!(Test-Path -LiteralPath $path)){Protect-CidPrivate $path}
    $key=$Base.Substring(7)
    if(!(Test-Path "$path\catalog.bin")){
        $id=New-CidStage $Base -ReadOnly
        try{
            $null=Export-CidBlob "$path\catalog.bin" "$key/catalog" (Get-CidScriptArgs $id catalog)
        }finally{Remove-CidStage $id}
    }
    if(!$CheckOnly){
        if(!(Test-Path "$path\image.bin")){
            $null=Export-CidBlob "$path\image.bin" "$key/image" @('image','save',$Base)
        }else{$null=Import-CidBlob "$path\image.bin" "$key/image"}
    }
}
function Save-CidSystemLayer([string]$Container,[string]$Base,[string]$Dir,[string]$Stamp){
    $path=Get-CidBaseFolder $Base
    if($Container -cnotmatch '^[0-9a-f]{64}$' -or (docker inspect -f '{{.State.Status}}' $Container) -ne 'exited'){throw 'Snapshot requires a stopped desktop'}
    # The raw image is only used as an offline source. It is never run with its
    # inherited entrypoint, never used for deployment, and never exported.
    $raw=docker commit $Container
    if($LASTEXITCODE -or $raw -cnotmatch '^sha256:[0-9a-f]{64}$'){throw 'Cannot freeze the desktop filesystem'}
    $id=$null
    try{
        $id=New-CidStage $raw -ReadOnly
        $null=Import-CidBlob "$path\catalog.bin" ($Base.Substring(7)+'/catalog') @('exec','-u','0','-i',$id,'/bin/sh','-ec','umask 077; cat >/run/baseline.gz')
        $null=Export-CidBlob "$Dir\system.bin" "$Stamp/system" (Get-CidScriptArgs $id snapshot)
        $info=docker exec -u 0 $id cat /run/state.json
        if($LASTEXITCODE -or !$info -or $info.Length -gt 2MB){throw 'Missing environment inventory'}
        return ($info|ConvertFrom-Json -AsHashtable)
    }finally{
        Remove-CidStage $id
        docker image rm --no-prune $raw 2>$null|Out-Null
        if($LASTEXITCODE){Write-Warning 'Temporary snapshot cleanup incomplete'}
    }
}
