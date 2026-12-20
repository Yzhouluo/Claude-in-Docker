#requires -Version 7.4
# Exercise bounded recovery without connecting to the user's desktop or Docker.
$ErrorActionPreference='Stop'
. "$PSScriptRoot/../windows/Points.ps1"
function Get-CidPointPath($Stamp){return 'test'}
function Restore-CidUserVolumes($Base,$Dir,$Stamp){$track.created++;return @{home=$track.created}}
function Remove-CidScratchVolumes($Copy){$track.cleaned+=$Copy.home}
function Stop-CidPreview($Job){if($Job){$track.stopped++}}
function Start-CidPreview($Image,$Copy,$Admin){
    $track.attempts++
    if($Copy.home -ne $track.attempts){throw 'Test reused prior volumes'}
    if($mode -eq 'security'){throw 'policy rejected'}
    if($mode -eq 'other'){throw [System.TimeoutException]::new('unrelated')}
    if($mode -eq 'persistent' -or $track.attempts -eq 1){throw [System.TimeoutException]::new('SELKIES_SOCKET_TIMEOUT')}
    return @{Id='synthetic'}
}
foreach($mode in 'transient','persistent','security','other'){
    $track=@{created=0;attempts=0;stopped=0;cleaned=0}
    $reason=''
    try{Test-CidPreview @{id='test';base='base'} @{id='image'} $false -WarningAction SilentlyContinue}catch{$reason=$_.Exception.Message}
    $want=@{transient='';persistent='SELKIES_SOCKET_TIMEOUT';security='policy rejected';other='unrelated'}[$mode]
    $attempts=if($mode -in 'security','other'){1}else{2}
    if($reason -cne $want -or $track.attempts -ne $attempts -or $track.created -ne $attempts -or
       $track.cleaned -ne (2*$attempts-1) -or $track.stopped -ne [int]($mode -eq 'transient')){
        throw "Unexpected preview behavior ($mode), $reason"
    }
    "PASS isolated video readiness: $mode"
}
