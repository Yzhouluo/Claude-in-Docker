#requires -Version 7.4
# Versioned, private recovery sets. The base is shared by points of one release.
function Get-CidPointPath([string]$Stamp){
    if($Stamp -cnotmatch '^\d{8}-\d{6}-[a-f0-9]{6}$'){throw 'Invalid recovery ID'}
    $path="$root\local\system\points\$Stamp"
    Assert-CidPlainPath $path
    return $path
}
function Get-CidPoint([string]$Stamp,[switch]$Verify){
    $dir=Get-CidPointPath $Stamp
    $point=Read-CidRecord "$dir\point.dpapi" "$Stamp/point"
    if($point.version -ne 2 -or $point.id -cne $Stamp){throw 'Invalid recovery set'}
    $baseFolder=Get-CidBaseFolder $point.base
    foreach($role in 'system','home','workspace','image'){
        $folder=$dir;$key=$Stamp
        if($role -eq 'image'){$folder=$baseFolder;$key=$point.base.Substring(7)}
        $file="$folder\$role.bin"
        Assert-CidPlainPath $file
        if(![IO.File]::Exists($file) -or ([IO.FileInfo]$file).Length -ne $point.sizes[$role]){throw "Incomplete archive: $Stamp/$role"}
        if($Verify){$null=Import-CidBlob $file "$key/$role"}
    }
    return $point
}
function Get-CidPointList {
    $folder="$root\local\system\points"
    Assert-CidPlainPath $folder
    if(!(Test-Path -LiteralPath $folder)){return}
    foreach($stamp in (Get-ChildItem -Directory -LiteralPath $folder|Sort-Object Name -Descending).Name){
        if($stamp -cnotmatch '^\d{8}-\d{6}-[a-f0-9]{6}$'){continue}
        try{
            $point=Get-CidPoint $stamp
            $size=$point.sizes
            [ordered]@{id=$stamp;created=$point.created;reason=$point.reason;container=$point.container;delta=$point.delta;valid=$true;pinned=[IO.File]::Exists("$folder\$stamp\pin")
              verified=[IO.File]::Exists("$folder\$stamp\verified");base=$point.base;bytes=($size.home+$size.workspace+$size.system);stats=$point.stats}
        }catch{[ordered]@{id=$stamp;valid=$false;pinned=$true;verified=$false;reason='incomplete'}}
    }
}
function Set-CidPointPin([string]$Stamp,[bool]$Pin){
    $null=Get-CidPoint $Stamp
    $path=(Get-CidPointPath $Stamp)+'\pin'
    Assert-CidPlainPath $path
    if($Pin){Write-CidAtomic $path 'keep'}else{[IO.File]::Delete($path)}
}
function Confirm-CidRoom([string]$Base,$Volumes,[long]$MinBytes=0,$Desktop=$null,[string]$NewBase){
    $path=Get-CidBaseFolder $Base
    foreach($v in $Volumes.Values){Assert-CidVolume $v}
    $out=docker run --pull never --rm --read-only --user 0:0 --cap-drop ALL --cap-add DAC_OVERRIDE --security-opt no-new-privileges --network none --mount "type=volume,src=$($Volumes.home),dst=/data1,readonly,volume-nocopy" --mount "type=volume,src=$($Volumes.workspace),dst=/data2,readonly,volume-nocopy" --entrypoint /bin/sh $Base -ec 'du -sb /data1 /data2 | cut -f1; df -B1 --output=avail /data1 | tail -1'
    if($LASTEXITCODE -or $out.Count -ne 3){throw 'Cannot measure storage requirements'}
    $volBytes=[long]$out[0]+[long]$out[1]
    $linuxFree=[long]$out[2]
    $systemBytes=0L
    if($Desktop){
        if($Desktop.Id -cnotmatch '^[a-f0-9]{64}$'){throw 'Unexpected desktop'}
        $rw=docker container inspect --size -f '{{.SizeRw}}' $Desktop.Id
        $imageBytes=docker image inspect -f '{{.Size}}' $Desktop.Image
        $baseBytes=docker image inspect -f '{{.Size}}' $Base
        if($LASTEXITCODE -or "$rw" -notmatch '^\d+$' -or "$imageBytes" -notmatch '^\d+$' -or "$baseBytes" -notmatch '^\d+$'){
            throw 'Cannot measure system space'
        }
        $systemBytes=[long]$rw+[Math]::Max(0L,([long]$imageBytes-[long]$baseBytes))
    }
    $backupNeed=2GB+$volBytes+$systemBytes
    foreach($image in @($Base,$NewBase|Where-Object {$_}|Sort-Object -Unique)){
        $folder=Get-CidBaseFolder $image
        if(![IO.File]::Exists("$folder\image.bin")){
            $bytes=docker image inspect -f '{{.Size}}' $image
            if($LASTEXITCODE -or "$bytes" -notmatch '^\d+$'){throw 'Cannot measure offline image size'}
            $backupNeed+=[Math]::Max(4GB,[long]$bytes)
        }
    }
    $dockerNeed=2GB+2*$volBytes+3*$systemBytes
    $winDrive=[IO.Path]::GetPathRoot($root)
    $dataDrive=Get-CidDockerDrive
    $need=[long]$backupNeed
    if(!$dataDrive -or $dataDrive -eq $winDrive){$need+=$dockerNeed}
    $need=[Math]::Max($MinBytes,[long]$need)
    $hostFree=[IO.DriveInfo]::new($winDrive).AvailableFreeSpace
    if($hostFree -lt $need -or $linuxFree -lt $dockerNeed -or
       ($dataDrive -and [IO.DriveInfo]::new($dataDrive).AvailableFreeSpace -lt $dockerNeed)){
        throw 'Insufficient disk space for a safe recovery point. No restore points removed.'
    }
}
function Save-CidPoint([string]$Container,[string]$Base,$Volumes,[string]$Reason){
    Test-CidOffline $Volumes
    $stamp=(Get-Date -AsUTC -Format 'yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,6)
    $dir=Get-CidPointPath $stamp
    Protect-CidPrivate $dir
    $baseFolder=Get-CidBaseFolder $Base
    $info=Save-CidSystemLayer $Container $Base $dir $stamp
    Save-CidUserVolumes $Volumes $Base $dir $stamp
    $sizes=[ordered]@{image=([IO.FileInfo]"$baseFolder\image.bin").Length}
    foreach($role in 'system','home','workspace'){$sizes[$role]=([IO.FileInfo]"$dir\$role.bin").Length}
    $manifest=[ordered]@{version=2;id=$stamp;created=[DateTime]::UtcNow.ToString('o');reason=$Reason;
       base=$Base;container=$Container;source=$Volumes;stats=$info;sizes=$sizes;delta=(Get-CidDirtyPaths $Container).hash;
       packages=[IO.File]::ReadAllText("$root\desktop\packages.list")}
    Save-CidRecord "$dir\point.dpapi" "$stamp/point" $manifest
    if($Reason -eq 'manual'){Set-CidPointPin $stamp $true}
    return Get-CidPoint $stamp
}
function Remove-CidStalePoints([string[]]$Keep) {
    $all=@(Get-CidPointList)
    if(@($all|Where-Object {!$_.valid}).Count){return}
    $verified=@($all|Where-Object verified)
    if($verified.Count -lt 3){return}
    $recent=@($verified|Select-Object -First 2)
    foreach($p in $recent){$null=Get-CidPoint $p.id -Verify}
    $keepIds=@($Keep)+@($recent.id)
    foreach($p in $verified){
        if($p.pinned -or $p.id -in $keepIds){continue}
        $dir=Get-CidPointPath $p.id
        if((Resolve-Path -LiteralPath $dir).Path -ne "$root\local\system\points\$($p.id)"){throw 'Unexpected managed recovery path'}
        $files=@('point.dpapi','home.bin','workspace.bin','system.bin','verified')
        $list=@(Get-ChildItem -LiteralPath $dir -Force)
        if($list.Count -ne $files.Count -or @($list|Where-Object {$_.PSIsContainer -or $_.Name -notin $files -or $_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count){continue}
        foreach($file in $files){[IO.File]::Delete("$dir\$file")}
        [IO.Directory]::Delete($dir)
    }
}
function Remove-CidPersonalTag([string]$Ref){
    if($Ref -cnotmatch '^claude-in-docker/personal:env-[0-9a-f]{16}$'){throw 'Not a personal candidate'}
    $id=docker image inspect --format '{{.Id}}' $Ref 2>$null
    if($LASTEXITCODE){return}
    $users=docker ps -aq --filter "ancestor=$id"
    if(!$LASTEXITCODE -and !$users){docker image rm --no-prune $Ref 2>$null|Out-Null}
}

function Start-CidPreview([string]$Image,$Volumes,[bool]$Admin=$false,[string]$Edge=''){
    if($Image -cnotmatch '^sha256:[0-9a-f]{64}$'){throw 'Preview requires an immutable image'}
    if($Edge -and $Edge -cnotmatch '^cid-state-net-[a-f0-9]{12}$'){throw 'Unexpected preview network'}
    $production=Get-CidVolumeSelection
    foreach($value in $Volumes.Values){
        Assert-CidVolume $value
        if($value -in $production.Values){throw 'Preview requires disposable user data'}
    }
    Test-CidOffline $Volumes
    $tag=[guid]::NewGuid().ToString('N').Substring(0,12)
    $dir="$root\local\system\test\preview-$tag"
    Protect-CidPrivate $dir
    $id=$null
    try{
        Write-CidAtomic "$dir\verify" (New-CidRandomHex 32)
        Write-CidAtomic "$dir\machine" ([guid]::NewGuid().ToString('N')+[char]10)
        $policy=@('--security-opt','no-new-privileges')
        if($Admin){
            $policy=@('-e','CID_SUDO=1')
            foreach($cap in 'AUDIT_WRITE','CHOWN','DAC_OVERRIDE','FOWNER','FSETID','KILL','SETGID','SETUID','SYS_CHROOT'){
                $policy+=@('--cap-add',$cap)
            }
        }
        $network=@('--network','none','--hostname','cid-preview','--add-host','cid-preview:127.0.0.1')
        if($Edge){$network=@('--network',"container:$Edge",'--mount',"type=bind,src=$root\net\resolv.conf,dst=/etc/resolv.conf,readonly")}
        $settings=(docker compose -f compose.yaml config --format json|ConvertFrom-Json -AsHashtable).services.desktop.environment
        if($LASTEXITCODE){throw 'Cannot read desktop settings'}
        $vars=@()
        foreach($key in $settings.Keys){
            if($key -cmatch '^(SELKIES_[A-Z_0-9]+|HOME|USER|LANG|LOGNAME|TZ)$'){$vars+=@('-e',("$key="+$settings[$key]))}
        }
        $mounts=@('--mount',"type=bind,src=$dir\verify,dst=/run/secrets/local_verify,readonly",
           '--mount',"type=bind,src=$dir\machine,dst=/etc/machine-id,readonly",
           '--mount',"type=volume,src=$($Volumes.home),dst=/home/cid",
           '--mount',"type=volume,src=$($Volumes.workspace),dst=/workspace")
        $id=docker run -d --pull never --name "cid-state-preview-$tag" --label "cid.temporary=$tag" @network --init --user 1000:1000 --cap-drop ALL @policy --security-opt "seccomp=$root\desktop\seccomp\chromium.json" --memory 4g --cpus 4 --shm-size 1536m @mounts @vars $Image
        if($LASTEXITCODE -or $id -cnotmatch '^[0-9a-f]{64}$'){throw 'Cannot start disposable desktop'}
        for($i=0;$i -lt 48;$i++){
            docker exec $id cid-web-ready 2>$null|Out-Null
            if(!$LASTEXITCODE){break}
            Start-Sleep 1
        }
        if($i -eq 48){
            docker exec $id sh -ec 'pgrep -x xfce4-session >/dev/null; pgrep -x selkies >/dev/null; test -S /tmp/cid-runtime/cid-ime.sock; test ! -S /tmp/cid-runtime/selkies.sock; if test -x /usr/local/bin/cid-clipboard; then test -S /tmp/cid-runtime/clipboard.sock; fi' 2>$null|Out-Null
            if(!$LASTEXITCODE){throw [System.TimeoutException]::new('SELKIES_SOCKET_TIMEOUT')}
            throw 'Desktop preview failed before activation'
        }
        docker exec $id sh -ec 'test "$(id -u)" = 1000; test ! -e /run/secrets/node_config; test ! -e /run/secrets/relay_verify; test ! -e /var/run/docker.sock; test -w /workspace; test -w "$HOME"; test -S /tmp/cid-runtime/cid-ime.sock; if test "$CID_SUDO" = 1; then test "$(sudo -n id -u)" = 0; else grep -q "^NoNewPrivs:.*1" /proc/self/status; fi; google-chrome-stable --version >/dev/null; claude --version >/dev/null; test -x /usr/bin/claude-desktop'
        if($LASTEXITCODE){throw 'Application or privilege check failed in isolated desktop'}
        return [ordered]@{Id=$id;Tag=$tag}
    }catch{
        Stop-CidPreview @{Id=$id;Tag=$tag}
        throw
    }
}
function Stop-CidPreview($Job){
    if(!$Job){return}
    if($Job.Id){Remove-CidStage $Job.Id}
    if($Job.Tag -cnotmatch '^[0-9a-f]{12}$'){throw 'Invalid preview'}
    $dir="$root\local\system\test\preview-$($Job.Tag)"
    Assert-CidPlainPath $dir
    if([IO.Directory]::Exists($dir)){
        [IO.File]::Delete("$dir\machine")
        [IO.File]::Delete("$dir\verify")
        [IO.Directory]::Delete($dir)
    }
}
function Test-CidPreview($Point,$Target,[bool]$Admin){
    $dir=Get-CidPointPath $Point.id
    # An intermittent video service startup can leave Xfce and IME running
    # without a Selkies socket. Retry just that case once on pristine volumes.
    for($attempt=0;$attempt -lt 2;$attempt++){
        $fresh=Restore-CidUserVolumes $Point.base $dir $Point.id
        $job=$null
        try{
            $job=Start-CidPreview $Target.id $fresh $Admin
            return
        }catch [System.TimeoutException] {
            if($attempt -gt 0 -or $_.Exception.Message -cne 'SELKIES_SOCKET_TIMEOUT'){throw}
            Write-Warning 'Preview video service did not become ready. Retrying once on a fresh offline copy.'
        }finally{
            try{Stop-CidPreview $job}finally{Remove-CidScratchVolumes $fresh}
        }
    }
}
