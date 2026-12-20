#requires -Version 7.4
# Two isolated X servers by default. -LiveClipboard deliberately replaces the
# system clipboard and requires the tester to keep the lab window in focus.
[CmdletBinding()]
param([switch]$LiveClipboard,[switch]$Gpu,[switch]$NativeFixture)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$root/windows/Tools.ps1"
Push-Location $root
$started=$false
try{
    Find-CidDocker
    $existing=@(docker ps -aq --filter 'name=^/cid-ux-(lab|edge)$')
    if($LASTEXITCODE -or $existing.Count){throw 'Finish any existing UX test first'}
    if($LiveClipboard){
        Write-Warning 'This opt-in test replaces the Windows clipboard. Keep the lab window in focus.'
    }
    $started=$true
    & ./tests/Test-UX.ps1 start -Admin -ClipboardFixture -Gpu:$Gpu |Out-Null
    if($LiveClipboard -or $NativeFixture){& ./windows/client/Build-Client.ps1 -Mode lab}
    $dx=@('exec','-u','cid','-e','DISPLAY=:0','-e','XAUTHORITY=/tmp/cid-session/Xauthority',
        '-e','DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus','-e','XDG_RUNTIME_DIR=/tmp/cid-session',
        '-e','GTK_IM_MODULE=fcitx','-e','QT_IM_MODULE=fcitx','-e','XMODIFIERS=@im=fcitx','-e','XDG_CURRENT_DESKTOP=XFCE','cid-ux-lab')
    if((docker inspect --format '{{index .Config.Labels "cid.test"}}' cid-ux-lab) -cne 'ux'){throw 'No disposable lab'}
    docker cp tests/clipboard_target.py cid-ux-lab:/tmp/clip-target.py
    if($LASTEXITCODE){throw 'Cannot install fixture'}
    docker cp tests/clipboard.cjs cid-ux-lab:/tmp/test-clipboard.cjs
    if($LASTEXITCODE){throw 'Cannot install browser test'}
    docker @dx sh -ec 'test -e /tmp/cid-synthetic-only; echo text > /tmp/clip-mode; test -d /workspace || sudo mkdir -m 777 /workspace; python3 /tmp/clip-target.py >/tmp/clip-test.log 2>&1 &'
    if($LASTEXITCODE){throw 'No test desktop'}
    Start-Sleep 1
    $io=@('exec','-i')+$dx[1..($dx.Count-1)]
    Get-Content -Raw local/qa/desktop-password | docker @io node /tmp/test-clipboard.cjs
    if($LASTEXITCODE){throw 'Browser clipboard failed'}
    if($LiveClipboard -or $NativeFixture){
        $log="$root\local\qa\clipboard-test.log"
        $start=[DateTime]::UtcNow.AddSeconds(-1)
        $arguments=@('--clipboard-test')
        $expected='isolated DataObject'
        if($LiveClipboard){$arguments+='--use-test-clipboard';$expected='Windows clipboard'}
        $proc=Start-Process -FilePath "$root\dist\lab\CǐD.exe" -ArgumentList $arguments -PassThru -WindowStyle Normal
        if(!$proc.WaitForExit(160000)){throw 'Client test timed out'}
        if($proc.ExitCode -ne 0 -or !(Test-Path -LiteralPath $log) -or (Get-Item -LiteralPath $log).LastWriteTimeUtc -lt $start -or
           !(Select-String -LiteralPath $log -Pattern ("^PASS all native shortcuts and rejection without key; "+$expected+'$'))){
            throw 'Windows test failed. See local/qa/clipboard-test.log'
        }
        Get-Content -LiteralPath $log|Where-Object {$_ -match '^PASS '}
    }
}finally{
    try{if($started){& ./tests/Test-UX.ps1 stop}}finally{Pop-Location}
}
