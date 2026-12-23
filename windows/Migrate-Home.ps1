#requires -Version 7
# Dot source after Tools.ps1 and Volumes.ps1. Only the home is replaced.
function Copy-CidLoginHome([string]$Stamp,$Previous){
    if($Stamp -cnotmatch '^\d{8}-\d{6}-[0-9a-f]{6}$'){throw 'Expected backup ID'}
    Test-CidOffline $Previous
    $folder=Join-Path $root "local/backups/$Stamp"
    $manifest=Get-Content -LiteralPath "$folder/manifest.json" -Raw|ConvertFrom-Json
    if($manifest.source.home -ne $Previous.home -or $manifest.files.home -ne (Get-FileHash -LiteralPath "$folder/home.tar.gz").Hash){throw 'Incorrect home archive'}
    $new='cid_home_'+[guid]::NewGuid().ToString('N').Substring(0,12)
    docker volume create --label cid.owner=claude-in-docker $new |Out-Null
    if($LASTEXITCODE){throw 'Cannot allocate new volume'}
    Assert-CidVolume $new
    Invoke-CidArchive $folder home $new -Restore -Image claude-in-docker/desktop:candidate
    $source="type=volume,source=$($Previous.home),target=/old,readonly"
    $target="type=volume,source=$new,target=/home/cid"
    $log=Get-Content -Raw "$root/windows/migrate_home.py"|docker run --pull never --rm -i --network none --read-only --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --mount $source --mount $target --entrypoint python3 claude-in-docker/desktop:candidate -
    if($LASTEXITCODE){throw 'Home verification failed; original volumes untouched'}
    Write-Host $log
    return [ordered]@{home=$new;workspace=$Previous.workspace}
}
function Move-CidLogin([bool]$Cpu) {
    $old=Get-CidVolumes
    $mode=Get-CidMode
    if($mode -in 'hostrun','combined'){throw 'Revoke hostrun before the migration'}
    $prior=docker image inspect --format '{{.Id}}' claude-in-docker/desktop:local
    $next=docker image inspect --format '{{.Id}}' claude-in-docker/desktop:candidate
    if(!$prior -or !$next -or $next -eq $prior){throw 'No separate upgrade image'}
    if((Get-CidImageAccount $prior) -ne 'desktop' -or (Get-CidImageAccount $next) -ne 'cid'){throw 'Unexpected login pair'}
    if((docker inspect --format '{{.Image}}' claude-in-docker-desktop-1) -ne $prior){throw 'Inconsistent current image'}
    if($mode -eq 'remote'){Assert-CidRemoteReady}
    # The historical username importer maps the home directory only. Don't
    # discard a customized root layer while translating its ownership rules.
    $legacy=Get-CidDesktop
    if(!$legacy -or (Get-CidDirtyPaths $legacy.Id).names.Count){
        throw 'Legacy desktop contains system changes. Preserve the old installation and review them before changing the login.'
    }
    docker tag $prior claude-in-docker/desktop:pre-cid
    if($LASTEXITCODE){throw 'No rollback tag'}
    docker compose -f compose.yaml stop -t 25 desktop
    if($LASTEXITCODE){throw 'Stop failed'}
    $switched=$false
    try{
        $stamp=Backup-CidData $old
        "Pre-migration backup $stamp"
        $fresh=Copy-CidLoginHome $stamp $old
        Set-CidVolumes $fresh
        $switched=$true
        Set-CidImageTag $prior previous
        Set-CidImageTag $next local
        Invoke-CidBoot $mode $Cpu
        if($mode -eq 'remote'){Assert-CidRemoteReady}
        docker exec claude-in-docker-desktop-1 sh -ec 'test "$(id -un)" = cid;test "$(id -gn)" = cid;test "$(id -u)" = 1000;test "$(id -g)" = 1000;test "$HOME" = /home/cid;test ! -e /home/desktop;test "$(xdg-user-dir DESKTOP)" = /home/cid/Desktop;test -w "$HOME";test -w /workspace/Transfer;test -x "$HOME/Desktop/cid-quick.desktop"'
        if($LASTEXITCODE){throw 'Live account or desktop check failed'}
        "Migration verified, old home retained: $($old.home)"
    }catch{
        $reason=$_
        if($switched){
            docker compose -f compose.yaml stop -t 20 desktop
            if($LASTEXITCODE){throw 'Cannot stop staged desktop for rollback'}
            Set-CidVolumes $old
        }
        Set-CidImageTag $prior local
        Invoke-CidBoot $mode (!$legacy.HostConfig.DeviceRequests)
        throw $reason
    }
}
