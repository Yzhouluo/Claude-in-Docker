#requires -Version 7
# Administrative data functions. Backups and restored data never enter a build context.
function Assert-CidVolume([string]$Name) {
    if($Name -notmatch '^cid_(home|workspace)_(v1|[a-f0-9]{12})$'){throw 'Unexpected data volume name'}
    $owner=docker volume inspect --format '{{index .Labels "cid.owner"}}' $Name
    if($LASTEXITCODE -or $owner -ne 'claude-in-docker'){throw "Unmanaged volume $Name"}
}
function New-CidVolumes {
    $suffix=[guid]::NewGuid().ToString('N').Substring(0,12)
    $names=[ordered]@{home="cid_home_$suffix";workspace="cid_workspace_$suffix"}
    foreach($vol in $names.Values){
        docker volume create --label cid.owner=claude-in-docker $vol |Out-Null
        if($LASTEXITCODE){throw 'Unable to allocate volume'}
        Assert-CidVolume $vol
    }
    return $names
}
function Get-CidVolumeSelection{
    $cfg=docker compose -f compose.yaml config --format json | ConvertFrom-Json
    if($LASTEXITCODE){throw 'Compose unavailable'}
    $names=[ordered]@{home=$cfg.volumes.home.name;workspace=$cfg.volumes.workspace.name}
    if($names.home -cnotmatch '^cid_home_(v1|[a-f0-9]{12})$' -or $names.workspace -cnotmatch '^cid_workspace_(v1|[a-f0-9]{12})$'){throw 'Unexpected volume selection'}
    return $names
}
function Get-CidVolumes{
    $names=Get-CidVolumeSelection
    foreach($n in $names.Values){Assert-CidVolume $n}
    return $names
}
function Test-CidOffline($Names) {
    foreach($v in $Names.Values){
        Assert-CidVolume $v
        $running=docker ps --filter "volume=$v" --format '{{.Names}}'
        if($LASTEXITCODE -or $running){throw "Volume in use. Save your work and run cid.ps1 stop before data operations."}
    }
}
function Get-CidImageAccount([string]$Image='claude-in-docker/desktop:local'){
    if($Image -notmatch '^claude-in-docker/desktop:(local|candidate|previous|pre-cid)$|^sha256:[0-9a-f]{64}$'){throw 'Unexpected image'}
    $account=docker run --pull never --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --entrypoint /usr/bin/getent $Image passwd 1000
    if($LASTEXITCODE -or $account -cnotmatch '^(cid|desktop):[^:]*:1000:1000:[^:]*:/home/\1:/bin/bash$'){throw 'Unsupported desktop account'}
    return $Matches[1]
}
function Invoke-CidArchive([string]$Path,[string]$Which,[string]$Volume,[switch]$Restore,[string]$Image="claude-in-docker/desktop:local") {
    $target=if($Which -eq 'home'){$userName=Get-CidImageAccount $Image;"/home/$userName"}else{'/workspace'}
    $vm="type=volume,src=$Volume,dst=$target"
    $bm="type=bind,source=$Path,target=/archive"
    if($Restore){
        $bm+=',readonly'
        $script='set -eu;cd "$1"; tar --no-same-owner --no-same-permissions -xzf "/archive/$2.tar.gz"; test -w .'
    }else{
        $vm+=',readonly'
        $script='set -eu;cd "$1";umask 077;tar -czf "/archive/$2.tar.gz" .;tar -tzf "/archive/$2.tar.gz" >/dev/null'
    }
    docker run --rm --network none --user 1000:1000 --read-only --cap-drop ALL --security-opt no-new-privileges --mount $vm --mount $bm --entrypoint /bin/sh $Image -ec $script sh $target $Which
    if($LASTEXITCODE){throw "Volume operation failed on $Which"}
}
function Backup-CidData($Names){
    Test-CidOffline $Names
    $stamp=(Get-Date -AsUTC -Format 'yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,6)
    $dir=Join-Path $root "local/backups/$stamp"
    [IO.Directory]::CreateDirectory($dir)|Out-Null
    $manifest=[ordered]@{format=1;created=[DateTime]::UtcNow.ToString('o');source=$Names;files=@{}}
    foreach($which in @('home','workspace')){
        Invoke-CidArchive $dir $which $Names[$which]
        $manifest.files[$which]=(Get-FileHash -LiteralPath "$dir/$which.tar.gz").Hash
    }
    Copy-Item desktop/packages.list -Destination $dir
    $manifest.files.packages=(Get-FileHash "$dir/packages.list").Hash
    $manifest.image=docker image inspect claude-in-docker/desktop:local --format '{{.Id}}'
    $manifest | ConvertTo-Json -Depth 8 | Set-Content "$dir/manifest.json" -Encoding utf8NoBOM
    return $stamp
}
function Restore-CidData([string]$Stamp){
    if($Stamp -cnotmatch '^\d{8}-\d{6}-[0-9a-f]{6}$'){throw 'Supply a backup ID'}
    $dir=Join-Path $root "local/backups/$Stamp"
    if((Get-Item -LiteralPath $dir).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked archive path refused'}
    $manifest=Get-Content "$dir/manifest.json" -Raw | ConvertFrom-Json -AsHashtable
    if($manifest.format -ne 1){throw 'Unsupported backup format'}
    foreach($which in @('home','workspace','packages')){
        $file=if($which -eq 'packages'){'packages.list'}else{"$which.tar.gz"}
        if($manifest.files[$which] -ne (Get-FileHash -LiteralPath "$dir/$file").Hash){throw 'Archive checksum mismatch'}
    }
    $names=New-CidVolumes
    foreach($which in @('home','workspace')){Invoke-CidArchive $dir $which $names[$which] -Restore}
    return $names
}
function Set-CidVolumes($Names,[switch]$Missing){
    Test-CidOffline $Names
    if($Missing){
        if(Get-CidDesktop){throw 'Cannot recover missing volumes while a desktop exists'}
        $previous=Get-CidVolumeSelection
    }else{
        $previous=Get-CidVolumes
        Test-CidOffline $previous
    }
    $previous|ConvertTo-Json|Set-Content ./local/previous-volumes.json -Encoding utf8NoBOM
    $text=@(Get-Content -LiteralPath .env|Where-Object {$_ -notmatch '^CID_(HOME|WORK)_VOL='})
    $text+=@("CID_HOME_VOL=$($Names.home)","CID_WORK_VOL=$($Names.workspace)")
    [IO.File]::WriteAllLines((Join-Path $root '.env.next'),[string[]]$text,[Text.UTF8Encoding]::new($false))
    Move-Item .env.next -Destination .env -Force
}
