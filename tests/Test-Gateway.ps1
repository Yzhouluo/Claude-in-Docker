#requires -Version 7.4
# Validate both platform builds without an active browser, user profile or network.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$root/windows/Tools.ps1"
Find-CidDocker
$previous=@{}
foreach($k in 'GOARCH','GOCACHE','GOPATH','GOTOOLCHAIN','GOOS','CGO_ENABLED','Path'){$previous[$k]=[Environment]::GetEnvironmentVariable($k)}
$bin=Join-Path $root ('local\gateway-test-'+[guid]::NewGuid().ToString('N'))
Push-Location "$root/remote/gateway"
try{
    Initialize-CidTools
    $env:GOARCH='amd64';$env:CGO_ENABLED='0';$env:GOOS='windows'
    go mod verify
    if($LASTEXITCODE){throw 'Module verification failed'}
    go test -count=1 -timeout 40s ./...
    if($LASTEXITCODE){throw 'Windows relay tests failed'}
    $env:GOOS='linux'
    go test -c -trimpath -o $bin .
    if($LASTEXITCODE){throw 'Linux tests build failed'}
    docker run --rm --pull never --network none --read-only --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,nosuid,nodev,noexec --mount "type=bind,src=$bin,dst=/test,readonly" --entrypoint /test claude-in-docker/desktop:local '-test.timeout=40s' '-test.v'
    if($LASTEXITCODE){throw 'Linux gateway tests failed'}
}finally{
    if([IO.File]::Exists($bin)){[IO.File]::Delete($bin)}
    foreach($item in $previous.Keys){[Environment]::SetEnvironmentVariable($item,$previous[$item])}
    Pop-Location
}
