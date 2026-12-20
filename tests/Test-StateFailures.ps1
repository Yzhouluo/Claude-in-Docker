#requires -Version 7.4
# All live I/O is confined to new, labelled helpers and detached data volumes.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
. ./windows/Tools.ps1
Find-CidDocker
Initialize-CidStorage
$base=Get-CidDigest 'claude-in-docker/desktop:candidate'
$vol=$null;$job=$null
function Expect-CidRefusal([scriptblock]$Op,[string]$Phrase){
    try{& $Op}catch{
        if($_.Exception.Message -notlike "*$Phrase*"){throw}
        "PASS rejection: $Phrase"
        return
    }
    throw "Did not block: $Phrase"
}
try{
    $vol=New-CidVolumes
    Expect-CidRefusal {Confirm-CidRoom $base $vol ([long]::MaxValue)} 'Insufficient disk space'
    $job=New-CidStage $base
    docker exec -d -u 0 $job python3 -I -S -c 'import fcntl,time;f=open("/var/lib/dpkg/lock-frontend","a");fcntl.lockf(f,fcntl.LOCK_EX);open("/run/locked","w").close();time.sleep(4)'
    for($i=0;$i -lt 40;$i++){
        docker exec $job test -e /run/locked
        if(!$LASTEXITCODE){break}
        Start-Sleep -Milliseconds 100
    }
    if($LASTEXITCODE){throw 'Cannot assert apt lock'}
    Expect-CidRefusal {Stop-CidForCapture @{Id=$job;State=@{Running=$true}}} 'dpkg is busy'
    if((docker inspect -f '{{.State.Running}}' $job) -ne 'true'){throw 'Busy desktop was stopped'}
    docker exec -u 0 $job python3 -I -S -c 'import fcntl;f=open("/var/lib/dpkg/lock-frontend","a");fcntl.lockf(f,fcntl.LOCK_EX)'
    if($LASTEXITCODE){throw 'Package lock not released'}
    docker exec -u 0 $job touch /run/cid-test-refusal
    Get-Content tests/state_cases.py -Raw|docker exec -u 0 -i $job /usr/bin/python3 -I -S -B -
    if($LASTEXITCODE){throw 'Linux rejection tests failed'}
}finally{
    if($job){Remove-CidStage $job}
    if($vol){Remove-CidScratchVolumes $vol}
    Pop-Location
}

# Exercise the real encrypted journal with simulated deployment endpoints,
# including a failure after the new image may have touched the user's data.
& {
    $testRoot=Join-Path $root ('local\system\test\tx-'+[guid]::NewGuid().ToString('N'))
    Assert-CidPlainPath $testRoot
    $root=$testRoot
    $dir="$root\local\system"
    [IO.Directory]::CreateDirectory($dir)|Out-Null
    $record=[ordered]@{attempts=0;restored=$false;resumed=$false}
    function Get-CidDesktop {return @{Id='original';Image='old'}}
    function Get-CidExpectedDesktopImage {return 'old'}
    function Resume-CidCaptured($Desk){if($Desk.Id -ne 'original'){throw 'Unexpected desktop'};$record.resumed=$true}
    function Get-CidMode {return 'remote'}
    function Get-CidPoint([string]$Stamp,[switch]$Verify){
        if(!$Verify -or $Stamp -ne '20261001-010101-abcdef'){throw 'Unexpected point'}
        return @{id=$Stamp;source=@{home='user';workspace='work'};base='old'}
    }
    function Test-CidPersonalRef($Item){if($Item.id -ne 'verified'){throw 'Not an old image'}}
    function Restore-CidUserVolumes($Base,$Dir,$Stamp){$record.restored=$true;return @{home='copy';workspace='copy2'}}
    function Set-CidDeployment($Target,$Mode,$Cpu,$Volumes,$Stamp){
        $record.attempts++
        if($Target.id -eq 'broken'){throw 'simulated health failure'}
        if($Target.id -ne 'verified' -or $Volumes.home -ne 'copy' -or $Mode -ne 'remote'){throw 'Unexpected rollback'}
    }
    try{
        $event=[ordered]@{phase='capturing';source='original';running=$true}
        Write-CidTransition $event
        Expect-CidRefusal {Assert-CidReady} 'interrupted'
        Repair-CidTransition
        if(!$record.resumed -or (Test-CidPending)){throw 'Capture resumption failed'}
        $event.point='20261001-010101-abcdef'
        $event.mode='remote'
        $event.prior=@{id='verified';base='old'}
        Expect-CidRefusal {Invoke-CidSwitch $event @{id='broken';base='new'} @{home='user';workspace='work'}} 'Switch refused and reverted'
        if(!$record.restored -or $record.attempts -ne 2 -or (Test-CidPending)){throw 'Did not restore paired data'}
        $record.restored=$false
        $event.phase='switching'
        Write-CidTransition $event
        Repair-CidTransition
        if(!$record.restored -or $record.attempts -ne 3 -or (Test-CidPending)){throw 'Switch recovery failed'}
        $event.phase='committed'
        Write-CidTransition $event
        Repair-CidTransition
        if((Test-CidPending) -or $record.attempts -ne 3){throw 'Reapplied completed transaction'}
        'PASS interrupted capture, switch, commit and failure after writing to a user volume'
    }finally{
        if([IO.Path]::GetFullPath($testRoot) -cne $testRoot -or !$testRoot.StartsWith((Split-Path $PSScriptRoot)+'\local\system\test\tx-')){throw 'Not test storage'}
        [IO.File]::Delete("$dir\transition.dpapi")
        [IO.Directory]::Delete($dir)
        [IO.Directory]::Delete("$root\local")
        [IO.Directory]::Delete($root)
    }
}
