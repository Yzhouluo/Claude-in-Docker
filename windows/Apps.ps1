#requires -Version 7
function Test-CidImage([string]$Image){
    if($Image -notmatch '^claude-in-docker/desktop:(candidate|previous|local)$|^sha256:[0-9a-f]{64}$'){throw 'Unknown desktop image'}
    $sh='set -eu; test "$(id -u)" = 1000; test -x /usr/local/bin/cid-gate; test -x /usr/bin/claude-desktop; selkies --version; google-chrome-stable --version; claude --version; while IFS= read -r pkg; do case "$pkg" in ""|\#*) continue;; esac; dpkg-query -W "$pkg"; done </etc/cid/packages.list; if test -f /usr/share/cid/theme/build.py;then test -s /usr/share/themes/CǐD-Light/xfwm4/close-active.svg; test -s /usr/share/themes/CǐD-Dark/gtk-3.0/gtk.css; test -s /usr/share/icons/hicolor/scalable/apps/cid-code.svg; fi'
    docker run --pull never --rm --network none --read-only --tmpfs /tmp:rw,noexec,nosuid,nodev -e HOME=/tmp --cap-drop ALL --security-opt no-new-privileges --entrypoint /bin/sh $Image -ec $sh
    if($LASTEXITCODE){throw "Desktop smoke test failed for $Image"}
}
function New-CidCandidate([string]$BuildTag='candidate') {
    if($BuildTag -notmatch '^(candidate|setup-[a-f0-9]{12})$'){throw 'Unexpected build target'}
    $mirror=(docker compose -f compose.yaml config --format json|ConvertFrom-Json).services.desktop.build.args.DEBIAN_MIRROR
    if($LASTEXITCODE -or !$mirror){throw 'Invalid build configuration'}
    $log=Join-Path $root local/logs/build-candidate.log
    [IO.Directory]::CreateDirectory((Split-Path $log))|Out-Null
    docker build --progress plain --build-arg "DEBIAN_MIRROR=$mirror" --tag "claude-in-docker/desktop:$BuildTag" ./desktop 2>&1 |Tee-Object -FilePath $log|Select-Object -Last 9
    if($LASTEXITCODE){throw "Candidate build failed. See $log"}
    $built=docker image inspect --format '{{.Id}}' "claude-in-docker/desktop:$BuildTag"
    Test-CidImage $built
    docker run --pull never --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --entrypoint /bin/sh $built -ec 'for cfg in /etc/cid/ssh_config /etc/ssh/ssh_config.d/10-cid.conf; do test "$(stat -c %u:%g:%a "$cfg")" = 0:0:644; done;'
    if($LASTEXITCODE){throw 'Unexpected SSH configuration permissions in candidate'}
    if($BuildTag -eq 'candidate'){'Candidate verified. Use apps apply to save the current data, switch images and restart.'}
}
function Set-CidImageTag([string]$Digest,[string]$Tag){
    if($Digest -notmatch '^sha256:[0-9a-f]{64}$' -or $Tag -notin 'local','previous'){throw 'Unexpected tag'}
    docker image tag $Digest "claude-in-docker/desktop:$Tag"
    if($LASTEXITCODE){throw 'Tag failed'}
}
function Install-CidCandidate([string]$Tag,[bool]$Cpu){
    if($Tag -notin 'candidate','previous'){throw 'Unexpected release'}
    $mode=Get-CidMode
    $new=Get-CidDigest "claude-in-docker/desktop:$Tag"
    if(!(Get-CidDesktop)){
        if(Get-CidActiveState){throw 'Use system restore before applying a new release'}
        Test-CidImage $new
        Set-CidImageTag $new local
        Start-CidStack $mode $Cpu
        return
    }
    Invoke-CidChange -Action apply -Mode $mode -Cpu $Cpu -Release $new
}
function Get-CidAppVersions {
    $desk=Get-CidDesktop
    if(!$desk -or $desk.State.Health.Status -ne 'healthy'){throw 'Start the desktop to check versions'}
    $rows=Get-Content -Raw ./desktop/root/usr/local/bin/cid-updates | docker exec --user 1000:1000 -i $desk.Id /usr/bin/python3 -I - --json
    if($LASTEXITCODE){throw 'Version check failed'}
    $rows=$rows|ConvertFrom-Json
    if($rows.Count -ne 3 -or ($rows.key -join ',') -cne 'desktop,cli,chrome'){throw 'Invalid version report'}
    return $rows
}
function Update-CidApplications([bool]$Cpu) {
    $before=@(Get-CidAppVersions)
    if('error' -in $before.state -or 'ahead' -in $before.state){throw 'Unconfirmed stable versions'}
    if('update' -notin $before.state){'CID_ALREADY_CURRENT';return}
    'CID_STAGE download'
    & ./windows/Fetch-Assets.ps1 -Only all -Proxy $Proxy
    # Refuse stale mirrors and changed release indexes. Do not pass guest data to a command.
    foreach($item in $before){
        $version=(Get-Content -Raw -LiteralPath ("./desktop/cache/"+$item.key+".version")).Trim()
        if($item.latest -cne $version){throw 'Stable versions changed'}
    }
    'CID_STAGE build'
    New-CidCandidate
    $digest=Get-CidDigest 'claude-in-docker/desktop:candidate'
    $probe='set -eu; dpkg-query -W claude-desktop google-chrome-stable; claude --version'
    $versions=@(docker run --pull never --rm --read-only --network none --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,nodev -e HOME=/tmp --entrypoint /bin/sh $digest -ec $probe)
    if($LASTEXITCODE -or $versions.Count -ne 3 -or ($versions[0] -split '\s+')[-1] -cne $before[0].latest -or
       ($versions[1] -split '\s+')[-1] -cne $before[2].latest -or ($versions[2] -split '\s+')[0] -cne $before[1].latest){
        throw 'Unexpected candidate versions'
    }
    'CID_STAGE switch'
    Invoke-CidChange -Action apply -Mode (Get-CidMode) -Cpu $Cpu -Release $digest
    'CID_UPDATED'
}
function Invoke-CidApps([string]$Command,[string]$Package){
    $file=Join-Path $root desktop/packages.list
    $original=[IO.File]::ReadAllText($file)
    $names=@($original -split '\r?\n'|Where-Object {$_ -and !$_.StartsWith('#')})
    switch($Command){
        'versions' { @(Get-CidAppVersions)|ConvertTo-Json -Compress;return }
        'refresh' { Update-CidApplications $Cpu;return }
        'list' {
            'Additional Debian packages'
            $names
            'Currently running'
            docker exec claude-in-docker-desktop-1 sh -ec 'dpkg-query -W google-chrome-stable claude-desktop selkies xfce4;claude --version'
            if($LASTEXITCODE){Write-Warning 'Start the desktop to see installed versions'}
            return
        }
        'apply' {Install-CidCandidate 'candidate' $Cpu;return}
        'upgrade' {
            if(!$Package){$Package='all'}
            if($Package -notin @('chrome','desktop','cli','selkies','nodejs','all')){throw 'Choose chrome, desktop, cli, selkies, nodejs or all'}
            & ./windows/Fetch-Assets.ps1 -Only $Package -Proxy $Proxy -OfflineIndex:$OfflineIndex
            New-CidCandidate
        }
        {$_ -in 'add','remove'} {
            if($Package -cnotmatch '\A[a-z0-9][a-z0-9+.-]{0,99}[a-z0-9]\z'){throw 'Provide one Debian package name. Options and version expressions are not allowed.'}
            if($Command -eq 'add' -and $Package -in $names){throw 'Package already listed'}
            if($Command -eq 'remove' -and $Package -in @('sudo','iputils-ping','libcap2-bin','orchis-gtk-theme','librsvg2-common','papirus-icon-theme','python3-gi','gir1.2-gtk-3.0','gvfs','xz-utils','zenity')){throw "Required by CǐD: $Package"}
            if($Command -eq 'remove' -and $Package -notin $names){throw 'Only packages added to packages.list can be removed'}
            $updated=if($Command -eq 'add'){$original.TrimEnd()+[char]10+$Package+[char]10}
                else{((@($original -split '\r?\n'|Where-Object {$_ -cne $Package})) -join [char]10).TrimEnd()+[char]10}
            try{
                [IO.File]::WriteAllText($file,$updated,[Text.UTF8Encoding]::new($false))
                New-CidCandidate
            } catch{
                [IO.File]::WriteAllText($file,$original,[Text.UTF8Encoding]::new($false));throw
            }
        }
        default {throw 'Use apps list, add, remove, upgrade, or apply'}
    }
    if($Apply){Install-CidCandidate 'candidate' $Cpu}
}
