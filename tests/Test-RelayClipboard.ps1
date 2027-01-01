#requires -Version 7.4
param([ValidateRange(1,10)][int]$Repeat=1)
# No real public connection, user volumes, desktop credentials or TOTP service.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$root/windows/Tools.ps1"
$started=$false
$old=@{}
foreach($k in 'CID_QA_DESKTOP','CID_QA_PYTHON','GOTOOLCHAIN','GOOS','GOARCH','GOCACHE','GOPATH','PATH','DOCKER_CONTEXT','CGO_ENABLED'){
    $old[$k]=[Environment]::GetEnvironmentVariable($k)
}
Push-Location $root
try{
    Find-CidDocker
    if(docker ps -aq --filter 'name=^/cid-ux-(lab|edge)$'){throw 'Existing test desktop'}
    if($LASTEXITCODE){throw 'Engine error'}
    $started=$true
    & ./tests/Test-UX.ps1 start -Admin -RelayFixture|Out-Null
    Initialize-CidTools
    $env:CID_QA_DESKTOP='cid-ux-lab'
    $env:CID_QA_PYTHON=Get-CidPython
    $env:GOARCH='amd64';$env:GOOS='windows';$env:CGO_ENABLED='0'
    Push-Location remote/gateway
    try{
        go test -buildvcs=false -timeout 130s "-count=$Repeat" -run '^TestIsolatedClipboardDesktop$' -v .
        if($LASTEXITCODE){throw 'Loopback relay verification failed'}
    }finally{Pop-Location}
}finally{
    try{if($started){& ./tests/Test-UX.ps1 stop}}finally{
        foreach($key in $old.Keys){[Environment]::SetEnvironmentVariable($key,$old[$key])}
        Pop-Location
    }
}
