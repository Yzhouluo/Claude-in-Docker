#requires -Version 7.4
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$stage=[IO.Directory]::CreateTempSubdirectory('cid-zone-')
$before=Get-Location
$override=$env:CID_TZ
try{
    $env:CID_TZ=$null
    $base=$stage.FullName
    $null=New-Item -ItemType Directory "$base/windows","$base/local"
    foreach($name in 'TimeZone.ps1','zones.txt','Identity.ps1'){
        Copy-Item -LiteralPath "$root/windows/$name" -Destination "$base/windows"
    }
    $zones=[IO.File]::ReadAllLines("$base/windows/zones.txt")
    if(($zones|Sort-Object -Unique).Count -ne 419 -or $zones[0] -cne 'Etc/UTC'){throw 'catalog'}
    $zones | docker run --rm -i --network none --read-only --entrypoint python3 claude-in-docker/desktop:local -c 'import sys,zoneinfo,datetime; z=[zoneinfo.ZoneInfo(s) for s in sys.stdin.read().splitlines()]; la=zoneinfo.ZoneInfo("America/Los_Angeles"); assert [datetime.datetime(2026,m,1,tzinfo=la).tzname() for m in (1,7)]==["PST","PDT"]'
    if($LASTEXITCODE){throw 'tzdata'}
    @(
      '. "$PSScriptRoot/Identity.ps1"'
      'function Assert-CidReady {}'
      'function Find-CidDocker {}'
      'function Get-CidOwnedStack {1..2|ForEach-Object {@{State=@{Status="exited"}}}}'
      'function Resolve-CidCpuMode($Stack){$true}'
      'function Get-CidMode {"local"}'
      'function Start-CidStack {Set-CidImageTag}'
    )|Set-Content "$base/windows/Tools.ps1"
    'function Set-CidImageTag {if($simulateError){throw "simulated"}}'|Set-Content "$base/windows/Apps.ps1"
    $script="$base/windows/TimeZone.ps1"
    $file="$base/.env"
    $simulateError=$false
    [IO.File]::WriteAllText($file,'# CID_TZ=Etc/UTC')
    if((& $script get) -cne 'Etc/UTC'){throw 'default'}
    & $script apply America/Los_Angeles
    & $script apply Asia/Shanghai
    $saved=[IO.File]::ReadAllText($file)
    if($saved -cne ('# CID_TZ=Etc/UTC'+[char]10+'CID_TZ=Asia/Shanghai'+[char]10)){throw 'write'}
    try{& $script apply '../invalid';throw 'accepted'}catch{if($_.Exception.Message -notlike 'Invalid zone*'){throw}}
    $simulateError=$true
    try{& $script apply Etc/UTC;throw 'unexpected success'}catch{if($_.Exception.Message -ne 'simulated'){throw}}
    if([IO.File]::ReadAllText($file) -cne $saved){throw 'rollback'}
    'PASS zone catalog, DST, default, updates, rejection and rollback'
}finally{
    $env:CID_TZ=$override
    Set-Location $before.Path
    if($stage.Parent.FullName -eq [IO.Path]::GetTempPath().TrimEnd('\') -and $stage.Name -like 'cid-zone-*' -and (Resolve-Path $stage.FullName).Path -ceq $stage.FullName){
        Remove-Item -LiteralPath $stage.FullName -Recurse -Force
    }
}
