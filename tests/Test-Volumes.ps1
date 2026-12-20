#requires -Version 7
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
. ./windows/Volumes.ps1
$sets=@()
try {
    $production=Get-CidVolumes
    $n=New-CidVolumes
    $sets+=,$n
    docker run --rm --network none --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --mount "type=volume,src=$($n.home),dst=/home/cid" --mount "type=volume,src=$($n.workspace),dst=/workspace" --entrypoint /bin/sh claude-in-docker/desktop:local -ec 'mkdir -p /home/cid/.config /workspace/中文; echo safe > /home/cid/.config/cid-test;echo 42 > /workspace/中文/hello; chmod 600 /home/cid/.config/cid-test'
    if($LASTEXITCODE){throw 'Could not seed test volumes'}
    $stamp=Backup-CidData $n
    $new=Restore-CidData $stamp
    $sets+=,$new
    if($n.home -eq $new.home){throw 'Source overwritten'}
    docker run --rm --network none --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --mount "type=volume,src=$($new.home),dst=/home/cid" --mount "type=volume,src=$($new.workspace),dst=/workspace" --entrypoint /bin/sh claude-in-docker/desktop:local -ec 'test "$(cat /home/cid/.config/cid-test)" = safe;test "$(cat /workspace/中文/hello)" = 42;test "$(stat -c %a /home/cid/.config/cid-test)" = 600'
    if($LASTEXITCODE){throw 'Restore content differs'}
    $dir=Join-Path $root "local/backups/$stamp"
    [IO.Directory]::CreateDirectory((Join-Path $root 'local/qa'))|Out-Null
    Move-Item -LiteralPath $dir -Destination (Join-Path $root "local/qa/volume-$stamp")
    'PASS restore to independent volumes, UTF-8 content, dotfiles and permissions'
} finally {
    foreach($set in $sets){
        foreach($vol in $set.Values){
            Assert-CidVolume $vol
            if($vol -match '^cid_(home|workspace)_[0-9a-f]{12}$' -and $vol -notin $production.Values){docker volume rm $vol|Out-Null}
        }
    }
    Pop-Location
}
