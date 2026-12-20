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
function Invoke-CidApps([string]$Command,[string]$Package){
    $file=Join-Path $root desktop/packages.list
    $original=[IO.File]::ReadAllText($file)
    $names=@($original -split '\r?\n'|Where-Object {$_ -and !$_.StartsWith('#')})
    switch($Command){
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
