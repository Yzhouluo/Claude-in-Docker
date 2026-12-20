#requires -Version 7
# Disposable, authenticated Linux GUI with a real TUN and NO user profiles.
# Never publishes a port or mounts the production home, workspace or desktop credentials.
param([ValidateSet('candidate','local')][string]$Tag='candidate',[switch]$Observe,[switch]$Admin)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
. ./windows/Tools.ps1
$label=[guid]::NewGuid().ToString('N').Substring(0,12)
$net="cid-online-n-$label"
$gui="cid-online-d-$label"
$dest=Join-Path $root "local/qa/$gui"
try{
 Find-CidDocker
 [IO.Directory]::CreateDirectory($dest)|Out-Null
 Write-CidAtomic "$dest/verify" (New-CidRandomHex 32)
 Write-CidAtomic "$dest/mid" ([guid]::NewGuid().ToString('N')+[char]10)
 docker compose -f compose.yaml run -d --no-deps --name $net --label "cid.test=$label" net|Out-Null
 if($LASTEXITCODE){throw 'Network creation failed'}
 for($i=0;$i -lt 40;$i++){
    if((docker inspect --format '{{.State.Health.Status}}' $net) -eq 'healthy'){break}
    Start-Sleep 1
 }
 if($i -eq 40){throw 'Net unhealthy'}
 $opts=@('compose','-f','compose.yaml')
 if($Admin){$opts+=@('-f','compose.admin.yaml')}
 $conf=docker @opts config --format json|ConvertFrom-Json -AsHashtable
 $policy=@('--security-opt','no-new-privileges')
 if($Admin){
    Assert-CidAdminCaps $conf.services.desktop.cap_add
    $policy=@('-e','CID_SUDO=1')
    foreach($cap in $conf.services.desktop.cap_add){$policy+=@('--cap-add',$cap)}
 }
 $opt=@()
 foreach($key in $conf.services.desktop.environment.Keys){
    if($key -match '^(SELKIES_[A-Z_0-9]+|HOME|USER|LANG|LOGNAME|TZ)$'){$opt+=@('-e',("$key="+$conf.services.desktop.environment[$key]))}
 }
 $mounts=@('--mount',"type=bind,source=$dest/verify,target=/run/secrets/local_verify,readonly",
  '--mount',"type=bind,source=$dest/mid,target=/etc/machine-id,readonly",
  '--mount',"type=bind,source=$root/net/resolv.conf,target=/etc/resolv.conf,readonly")
 docker run --pull never -d --label "cid.test=$label" --name $gui --network "container:$net" --init --user 1000:1000 --cap-drop ALL @policy --security-opt "seccomp=$root\desktop\seccomp\chromium.json" --memory 4g --cpus 5 --shm-size 1500m @mounts @opt "claude-in-docker/desktop:$Tag"|Out-Null
 if($LASTEXITCODE){throw 'Test desktop creation failed'}
 for($i=0;$i -lt 30;$i++){
    docker exec $gui cid-web-ready 2>$null
    if(!$LASTEXITCODE){break}
    Start-Sleep 1
 }
 if($i -eq 30){throw 'Test desktop unavailable'}
 $dx=@('exec','-e','DISPLAY=:0','-e','XAUTHORITY=/tmp/cid-session/Xauthority','-e','DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus','-e','XDG_RUNTIME_DIR=/tmp/cid-session','-e','GTK_IM_MODULE=fcitx','-e','QT_IM_MODULE=fcitx','-e','XMODIFIERS=@im=fcitx',$gui)
 docker exec $gui touch /tmp/cid-synthetic-only
 # A real non-empty random test keyring only in the writable layer of the
 # anonymous GUI. No --password-store=basic and no change to production.
 docker @dx sh -ec 'test -f /tmp/cid-synthetic-only; head -c 32 /dev/urandom|base64|gnome-keyring-daemon --unlock --components=secrets >/dev/null; sleep 2; gnome-keyring-daemon --start --components=secrets >/dev/null; sleep 1; test -f "$HOME/.local/share/keyrings/login.keyring"'
 if($LASTEXITCODE){throw 'Isolated keyring failed'}
 function Test-CidGui($Name,$Command,$ArgsList,$Pattern){
    $launch=@('exec','-d')+$dx[1..($dx.Length-1)]
    docker @launch $Command @ArgsList
    if($LASTEXITCODE){throw "Could not launch $Name"}
    $title=''
    for($j=0;$j -lt 14;$j++){
      Start-Sleep 2
      $seen=@(docker @dx wmctrl -lx|Where-Object {$_ -match $Pattern})
      if(!$seen.Count){continue}
      $t=($seen[-1] -split '\s+',5)[4]
      if($title -ne $t){$title=$t; "$Name +$($j*2+2)s  $($title.Substring(0,[Math]::Min($title.Length,100)))"}
      if($j -gt 5 -and $title -match 'Claude|Sign in|Example Domain'){break}
    }
    if(!$seen.Count){throw "No $Name application window"}
    $win=($seen[-1] -split '\s+')[0]
    if($win -notmatch '^0x[a-f0-9]+$'){throw 'Bad test window'}
    if($Observe){
       docker @dx import -window $win -resize '1050x760>' "/tmp/$Name.png"
       if(!$LASTEXITCODE){docker cp "$gui`:/tmp/$Name.png" "$root/local/qa/$Name.png"}
    }
    docker @dx wmctrl -ic $win
    Start-Sleep 1
 }
 Test-CidGui 'web' '/usr/bin/google-chrome-stable' @('--no-first-run','--no-default-browser-check','--user-data-dir=/tmp/cid-example','--app=https://example.org/') 'google-chrome|crx_|chrome\.'
 Test-CidGui 'login' '/usr/bin/google-chrome-stable' @('--no-first-run','--no-default-browser-check','--user-data-dir=/tmp/cid-web','--app=https://claude.ai/login') 'google-chrome|crx_|chrome\.'
 Test-CidGui 'desktop' '/usr/local/bin/claude-desktop' @() 'com\.anthropic\.Claude'
}finally{
 foreach($container in $gui,$net){
    $id=docker ps -aq --filter "name=^/$container$" --filter "label=cid.test=$label"
    if($id -match '^[0-9a-f]{12}$'){docker rm -f $id|Out-Null}
 }
 if((Test-Path $dest) -and (Resolve-Path -LiteralPath $dest).Path -eq "$root\local\qa\$gui"){
    foreach($f in 'verify','mid'){[IO.File]::Delete((Join-Path $dest $f))}
    [IO.Directory]::Delete($dest)
 }
 Pop-Location
}
