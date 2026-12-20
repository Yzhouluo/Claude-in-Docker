#requires -Version 7.4
# End-to-end persistence test. Only disposable volumes, no published ports or production login.
param([switch]$Keep)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
. ./windows/Tools.ps1
. ./windows/Volumes.ps1
. ./windows/State.ps1
. ./windows/Points.ps1
Find-CidDocker
Initialize-CidStorage
$clean=Get-CidDigest 'claude-in-docker/desktop:local'
$tag=[guid]::NewGuid().ToString('N').Substring(0,12)
$refs=@()
$volumes=@()
$edge=$null;$gui=$null;$point=$null;$seed=$null
function Check-Fixture([string]$Id,[switch]$Updated){
    docker exec $Id sh -ec '
      test "$(id -u)" = 1000; test "$(sudo -n id -u)" = 0
      command -v hello; hello; command -v figlet; apt-mark showhold | grep -wx hello
      ! command -v tree
      grep -q "^private=1$" /etc/example-cid.ini
      grep -q "user profile" /etc/issue
      test "$(stat -c %a /opt/profile/tool)" = 750; test -L /usr/local/bin/personal-tool
      test "$(sudo -n cat /workspace/admin-item)" = private
      test "$(stat -c %u:%a /workspace/admin-item)" = 0:600
      test "$(cat /home/cid/.local/user-note)" = text; test -e /workspace/user-note
      test ! -e /etc/issue.net; test ! -e /tmp/session-only'
    if($LASTEXITCODE){throw 'Desktop persistence assertion failed'}
    if($Updated){
        docker exec $Id sh -ec 'grep -q "new release" /etc/issue; test -e /etc/cid-version-fixture'
        if($LASTEXITCODE){throw 'Upstream change missing'}
    }
}
try{
    "Case $tag"
    Initialize-CidBase $clean
    $source=New-CidVolumes
    $volumes+=,$source
    $edge=New-CidStateNetwork
    $gui=Start-CidPreview $clean $source $true $edge.Name
    docker exec $gui.Id sh -ec '
      sudo -n apt-get update -qq -o APT::Update::Error-Mode=any
      sudo -n env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends hello figlet >/dev/null
      sudo -n apt-mark hold hello; sudo -n apt-get remove -y -qq tree >/dev/null
      printf "private=1\n" | sudo -n tee /etc/example-cid.ini >/dev/null
      printf "user profile\n" | sudo -n tee -a /etc/issue >/dev/null
      sudo -n rm /etc/issue.net; sudo -n mkdir -p /opt/profile
      printf "#!/bin/sh\necho test\n" | sudo -n tee /opt/profile/tool >/dev/null
      sudo -n chmod 750 /opt/profile/tool; sudo -n ln -s /opt/profile/tool /usr/local/bin/personal-tool
      echo private | sudo -n tee /workspace/admin-item >/dev/null
      sudo -n chmod 600 /workspace/admin-item; mkdir -p ~/.local; echo text >~/.local/user-note; echo ok >/workspace/user-note
      hello; command -v figlet; sudo -n dpkg --audit'
    if($LASTEXITCODE){throw 'Fixture setup failed'}
    docker restart -t 25 $gui.Id|Out-Null
    if($LASTEXITCODE){throw 'Restart failed'}
    for($i=0;$i -lt 40;$i++){docker exec $gui.Id cid-web-ready 2>$null;if(!$LASTEXITCODE){break};Start-Sleep 1}
    if($i -eq 40){throw 'Desktop unavailable after restart'}
    Check-Fixture $gui.Id
    'PASS same-container restart'
    docker exec $gui.Id touch /tmp/session-only
    docker stop -t 25 $gui.Id|Out-Null
    if($LASTEXITCODE){throw 'Cannot stop test desktop'}
    Confirm-CidRoom $clean $source
    $point=Save-CidPoint $gui.Id $clean $source 'test'
    "Saved test recovery set $($point.id)"
    Stop-CidPreview $gui;$gui=$null
    Remove-CidStage $edge.Id;$edge=$null
    $dir=Get-CidPointPath $point.id
    $null=Get-CidPoint $point.id -Verify
    $exact=New-CidPersonalImage $clean $dir $point.id
    $refs+=$exact.ref
    $clone=Restore-CidUserVolumes $clean $dir $point.id
    $volumes+=,$clone
    $gui=Start-CidPreview $exact.id $clone $true
    Check-Fixture $gui.Id
    Stop-CidPreview $gui;$gui=$null
    'PASS offline recreation, packages, hold, removal, config, /opt, root metadata and user data'
    $seed=New-CidStage $clean
    docker exec -u 0 $seed sh -ec 'sed -i "1i new release" /etc/issue; touch /etc/cid-version-fixture'
    if($LASTEXITCODE){throw 'Cannot simulate new release'}
    docker stop -t 3 $seed|Out-Null
    $ref="claude-in-docker/personal:env-"+[guid]::NewGuid().ToString('N').Substring(0,16)
    $updated=docker commit --change 'ENTRYPOINT ["/usr/local/bin/cid-start"]' --change 'CMD []' $seed $ref
    if($LASTEXITCODE){throw 'Cannot seal test release'}
    $refs+=$ref
    Remove-CidStage $seed;$seed=$null
    $next=New-CidPersonalImage $updated $dir $point.id -Upgrade -Online
    $refs+=$next.ref
    $gui=Start-CidPreview $next.id $clone $true
    Check-Fixture $gui.Id -Updated
    "PASS release migration, independently regenerated APT state, preserved changes, merged=$($next.report.merged)"
    Stop-CidPreview $gui;$gui=$null
    $gui=Start-CidPreview $exact.id $clone $true
    Check-Fixture $gui.Id
    docker exec $gui.Id test ! -e /etc/cid-version-fixture
    if($LASTEXITCODE){throw 'Rollback kept new release files'}
    'PASS rollback to prior release with retained data'
    Stop-CidPreview $gui;$gui=$null
}finally{
    Stop-CidPreview $gui
    if($edge){Remove-CidStage $edge.Id}
    if($seed){Remove-CidStage $seed}
    foreach($vol in $volumes){Remove-CidScratchVolumes $vol}
    [array]::Reverse($refs)
    foreach($ref in $refs){Remove-CidPersonalTag $ref}
    if($point -and $point.reason -eq 'test' -and !$Keep){
        $dir=Get-CidPointPath $point.id
        Assert-CidPlainPath $dir
        foreach($f in 'system.bin','home.bin','workspace.bin','point.dpapi'){[IO.File]::Delete("$dir\$f")}
        [IO.Directory]::Delete($dir)
    }
    Pop-Location
}
