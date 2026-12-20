#requires -Version 7
# No network, home/work volumes, real profile, keys or real user input.
[CmdletBinding()]
param([ValidateSet('candidate','local')][string]$Tag='candidate')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$token=[guid]::NewGuid().ToString('N').Substring(0,12)
$lab="cid-profile-$token"
$image="claude-in-docker/desktop:$Tag"
$dx=@('exec','-e','DISPLAY=:0','-e','XAUTHORITY=/tmp/cid-session/Xauthority','-e','DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus','-e','XDG_RUNTIME_DIR=/tmp/cid-session','-e','GTK_IM_MODULE=fcitx','-e','XDG_CURRENT_DESKTOP=XFCE',$lab)
$launch=@('exec','-d')+$dx[1..($dx.Length-1)]
function Wait-CidProfileTest([string]$Condition){
    for($i=0;$i -lt 65;$i++){
        docker @dx sh -ec $Condition 2>$null | Out-Null
        if(!$LASTEXITCODE){return}
        Start-Sleep -Milliseconds 250
    }
    throw "Condition not met: $Condition"
}
function Start-CidProfileTest {
    docker @launch sh -ec 'exec /usr/bin/google-chrome-stable --no-first-run --no-default-browser-check --password-store=basic --disable-background-networking about:blank >/tmp/test.log 2>&1'
    if($LASTEXITCODE){throw 'Cannot start Chrome'}
    Wait-CidProfileTest 'test -L ~/.config/google-chrome/SingletonLock && wmctrl -lx|grep -qi google-chrome.Google-chrome'
}
Push-Location $root
try{
    . ./windows/Tools.ps1
    Find-CidDocker
    $check='cid-web-ready && test -f ~/.config/cid/appearance-v3'
    $boot='umask 077; python3 -c "import secrets;print(secrets.token_hex(32),end=\"\")" >/run/secrets/local_verify; exec /usr/local/bin/cid-start'
    $id=docker run -d --name $lab --label "cid.test=$token" --hostname "cid-$token" --pull never --network none --init --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --security-opt "seccomp=$root\desktop\seccomp\chromium.json" --memory 3000m --cpus 4 --shm-size 1g --tmpfs '/run/secrets:rw,noexec,nosuid,nodev,uid=1000,mode=0700' --tmpfs '/tmp:rw,nosuid,nodev,mode=1777' -e LANG=en_US.UTF-8 -e SELKIES_SCALING_DPI=192 -e SELKIES_MODE=websockets -e SELKIES_USE_CPU=true -e SELKIES_ENABLE_BASIC_AUTH=false --entrypoint /bin/bash $image -ec $boot
    if($LASTEXITCODE -or $id -notmatch '^[a-f0-9]{64}$'){throw 'Test instance not created'}
    Wait-CidProfileTest $check
    docker @dx sh -ec 'command -v zenity; test -x /usr/local/bin/cid-stop-browsers; mkdir /tmp/conflict; ln -s oldcid-host-8131 /tmp/conflict/SingletonLock; ln -s /tmp/com.google.Chrome.fake01/SingletonSocket /tmp/conflict/SingletonSocket; xrandr --newmode cid-1366 85.5 1366 1390 1414 1526 768 771 776 796; xrandr --addmode screen cid-1366; xrandr --output screen --mode cid-1366 --dpi 192'
    if($LASTEXITCODE){throw 'Missing native dialog or X mode'}
    Start-Sleep 1
    docker @launch sh -ec 'exec /usr/bin/google-chrome-stable --user-data-dir=/tmp/conflict --password-store=basic --no-first-run --no-default-browser-check about:blank >/tmp/dialog.log 2>&1'
    Wait-CidProfileTest 'pgrep -x zenity >/dev/null && wmctrl -lx | grep -iq zenity'
    Start-Sleep -Milliseconds 700
    $line=docker @dx wmctrl -lxG|Where-Object {$_ -match 'zenity'}|Select-Object -First 1
    $fields=$line -split '\s+'
    $win=$fields[0];$x,$y,$w,$h=[int[]]$fields[2..5]
    "Native dialog at 1366x768, 192 DPI: x=$x y=$y w=$w h=$h"
    if($win -notmatch '^0x[0-9a-f]+$' -or $w -lt 365 -or $h -lt 165 -or $x -lt 0 -or $y -lt 0 -or $x+$w -gt 1366 -or $y+$h -gt 768){docker @dx pgrep -a -x zenity;throw 'Profile dialog does not fit'}
    docker @dx import -window root /workspace/dialog.png
    if($LASTEXITCODE){throw 'No capture'}
    [IO.Directory]::CreateDirectory("$root/local/reports/acceptance-next")|Out-Null
    docker cp "$($lab):/workspace/dialog.png" "$root/local/reports/acceptance-next/chrome-dialog.png"
    if($LASTEXITCODE){throw 'Copy failed'}
    docker @dx wmctrl -i -c $win
    Wait-CidProfileTest '! pgrep -x zenity >/dev/null && test "$(readlink /tmp/conflict/SingletonLock)" = oldcid-host-8131'
    'PASS close preserves foreign lock'
    # Model a leftover from a crash on this installation. It must remain
    # Chrome's own decision to recover it. No process holds this synthetic PID.
    docker @dx sh -ec 'test ! -d /proc/12000001; mkdir -p ~/.config/google-chrome; cd ~/.config/google-chrome; ln -s "$(hostname)-12000001" SingletonLock; ln -s /tmp/com.google.Chrome.stale1/SingletonSocket SingletonSocket'
    if($LASTEXITCODE){throw 'Cannot create the disposable stale-lock fixture'}
    Start-CidProfileTest
    $lock=docker @dx readlink /home/cid/.config/google-chrome/SingletonLock
    if($lock -notmatch "^cid-$token-\d+$" -or $lock -like '*-12000001'){throw 'Chrome did not reclaim the stale profile'}
    'PASS same-host orphan reclaimed by Chrome itself'
    Start-CidProfileTest
    Start-Sleep -Milliseconds 850
    if((docker @dx readlink /home/cid/.config/google-chrome/SingletonLock) -ne $lock){throw 'Second activation changed the profile lock'}
    'PASS launch again uses active profile'
    docker @dx sh -ec 'test -d ~/.config/google-chrome/Default; echo saved >~/.config/google-chrome/cid-test'
    if($LASTEXITCODE){throw 'No profile created'}
    Start-Sleep -Milliseconds 600
    docker stop -t 15 $id | Out-Null
    if($LASTEXITCODE -or (docker inspect -f '{{.State.ExitCode}}' $id) -ne '0'){throw 'Orderly stop failed'}
    docker start $id | Out-Null
    Wait-CidProfileTest $check
    docker @dx sh -ec 'cd ~/.config/google-chrome; test "$(cat cid-test)" = saved; test -s Default/Preferences; for file in SingletonLock SingletonSocket SingletonCookie; do test ! -L "$file"; done'
    if($LASTEXITCODE){throw 'Unexpected lock left after stop or profile data missing'}
    Start-CidProfileTest
    docker @dx sh -ec 'test "$(hostname)" = "$1"; if pgrep -x xmessage || pgrep -x zenity;then exit 1;fi' check "cid-$token"
    if($LASTEXITCODE){throw 'Unexpected prompt after restart'}
    'PASS stop, no residual lock, profile retained, normal Chrome after restart'
}finally{
    if($id -match '^[a-f0-9]{64}$' -and (docker inspect -f '{{index .Config.Labels "cid.test"}}' $id 2>$null) -eq $token){
        docker rm -f $id|Out-Null
    }
    Pop-Location
}
