#requires -Version 7
. "$PSScriptRoot/Build-Tools.ps1"
. "$PSScriptRoot/Identity.ps1"
. "$PSScriptRoot/Node.ps1"
. "$PSScriptRoot/Relay.ps1"
. "$PSScriptRoot/SharedAccess.ps1"
. "$PSScriptRoot/Runtime.ps1"
. "$PSScriptRoot/Volumes.ps1"
. "$PSScriptRoot/State.ps1"
. "$PSScriptRoot/Points.ps1"
. "$PSScriptRoot/Transitions.ps1"
function Find-CidDocker {
    foreach($dir in "$env:LOCALAPPDATA\Programs\DockerDesktop\resources\bin","$env:ProgramFiles\Docker\Docker\resources\bin"){
        if(Test-Path -LiteralPath "$dir\docker.exe"){$env:Path="$dir;$env:Path";break}
    }
    if(!(Get-Command docker.exe -ErrorAction SilentlyContinue)){throw 'Install Docker Desktop with the WSL 2 Linux engine'}
    $env:DOCKER_CONTEXT='desktop-linux'
    $uri=docker.exe context inspect desktop-linux --format '{{.Endpoints.docker.Host}}' 2>$null
    if($LASTEXITCODE -or $uri -notmatch '^npipe:/+\\?\.(/|\\)pipe(/|\\)dockerDesktopLinuxEngine$'){throw 'Use the local Docker Desktop Linux named pipe'}
    if((docker version --format '{{.Server.Os}}/{{.Server.Arch}}' 2>$null) -ne 'linux/amd64'){throw 'Start the local Docker Desktop Linux engine'}
}
function Initialize-CidTools{
    [IO.Directory]::CreateDirectory("$root\local\tools")|Out-Null
    $go=Join-Path $root 'local/tools/go/bin/go.exe'
    if(!(Test-Path -LiteralPath $go)){
        $zip=Join-Path $root local/tools/go.zip
        curl.exe --proto '=https' --proto-redir '=https' --max-time 900 --retry 2 -fsSL -o $zip 'https://go.dev/dl/go1.27.5.windows-amd64.zip'
        if($LASTEXITCODE -or (Get-FileHash $zip).Hash -ne 'd32fac0b088b92c35df5c230fd5e8a71f3b68c5196c5c53dd349cbcb989e1847'){throw 'Go download verification failed'}
        Expand-Archive -LiteralPath $zip -DestinationPath "$root\local\tools" -Force
    }
    $env:Path="$(Split-Path $go);$env:Path"
    $env:GOCACHE=Join-Path $root local/gocache
    $env:GOPATH=Join-Path $root local/go
    $env:GOTOOLCHAIN='local'
}
function Get-CidPython{
    if($env:CID_PYTHON){
        if(![IO.Path]::IsPathFullyQualified($env:CID_PYTHON) -or !(Test-Path -LiteralPath $env:CID_PYTHON -PathType Leaf)){throw 'Expected absolute path to python.exe'}
        return $env:CID_PYTHON
    }
    return (Get-Command python.exe -ErrorAction Stop).Source
}
function Build-CidServices([switch]$RelayOnly) {
    Initialize-CidTools
    if(!$RelayOnly){Build-CidLinuxTools}
    [IO.Directory]::CreateDirectory("$root\local\relay\windows") | Out-Null
    Push-Location remote/gateway
    try{
        $env:GOOS='windows';$env:GOARCH='amd64';$env:CGO_ENABLED='0'
        go mod verify
        if($LASTEXITCODE){throw 'Go module verification'}
        go test -count=1 -timeout 45s .
        if($LASTEXITCODE){throw 'Gateway tests'}
        $profile=Get-CidRelayProfile -Required:$RelayOnly
        $flags='-s -w -X main.localAuthority=127.0.0.1:'+(Get-CidLocalPort)
        if($profile){
            Assert-CidRelayPolicy -Required
            $flags+=' -X main.fqdn='+$profile.Domain
        }
        go build -trimpath -buildvcs=false -ldflags $flags -o ../../local/relay/windows/cid-relay.exe .
        if($LASTEXITCODE){throw 'Windows relay build'}
        if(Test-Path "$root\local\secrets\totp-secret"){
            go run ./cmd/enroll "$root\local\secrets"
            if($LASTEXITCODE){throw 'Offline QR failed'}
        }
        if($RelayOnly){return}
        $env:GOOS='linux'
        go build -trimpath -buildvcs=false -ldflags='-s -w' -o ../../desktop/out/cid-gate .
        if($LASTEXITCODE){throw 'Desktop gate build'}
    } finally { $env:GOOS='windows'; Pop-Location }
}
function Get-CidStack([string]$Mode,[bool]$Cpu=$false) {
    $null=Get-CidLocalPort
    $files=@('compose','-f','compose.yaml')
    $env:CID_SAME_DRIVE=[string][int](Test-CidSameDrive)
    if(Test-CidSudoMode $Mode){$files+=@('-f','compose.admin.yaml')}
    if(!$Cpu){$files+=@('-f','compose.gpu.yaml')}
    switch($Mode){
        'combined' {$files+=@('-f','compose.hostrun.yaml','-f','compose.remote.yaml','-f','compose.coexist.yaml')}
        'hostrun' {$files+=@('-f','compose.hostrun.yaml')}
        'remote' {$files+=@('-f','compose.remote.yaml')}
        'local' {}
        default {throw 'Unknown deployment mode'}
    }
    if($Mode -in 'combined','hostrun'){
        $access=Get-CidWorkMode
        if($access -ne 'off'){
            $env:CID_WORK_READONLY=if($access -eq 'ro'){'true'}else{'false'}
            $files+=@('-f','compose.work.yaml')
        }
    }
    $personal=Get-CidActiveState
    if($personal){
        $env:CID_PERSONAL_IMAGE=$personal.ref
        $files+=@('-f','compose.system.yaml')
    }
    return $files
}
function Get-CidMode {
    $worker=Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue
    $relay=Get-Service CIDRelay -ErrorAction SilentlyContinue
    if($worker.Enabled){
        if($relay.Status -eq 'Running'){return 'combined'}
        return 'hostrun'
    }
    if($relay.Status -eq 'Running'){return 'remote'}
    return 'local'
}
function Invoke-CidBoot([string]$Mode,[bool]$Cpu=$false) {
    # Only existing pre-migration images use the old home path.
    $env:CID_LINUX_USER=Get-CidImageAccount
    Assert-CidRelayPolicy -Required:($Mode -in 'remote','combined')
    if($Mode -eq 'combined'){Assert-CidSharedCredentials $root}
    $opts=Get-CidStack $Mode $Cpu
    $scheme=docker image inspect --format '{{index .Config.Labels "io.cid.verifiers"}}' claude-in-docker/desktop:local
    if($LASTEXITCODE){throw 'Build the local desktop first'}
    if($scheme -eq '2'){Initialize-CidIdentity}
    else{$opts+=@('-f','compose.legacy.yaml')}
    if($Mode -eq 'remote' -and (Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue).Enabled){throw 'Revoke the worker account first'}
    if($Mode -eq 'hostrun' -and (Get-NetTCPConnection -State Listen -LocalPort 13443 -ErrorAction SilentlyContinue)){throw 'Turn off remote access first'}
    docker @opts config --quiet
    if($LASTEXITCODE){throw 'Compose validation failed'}
    docker @opts up --no-build -d --wait --wait-timeout 95
    if($LASTEXITCODE -and !$Cpu){
        $healthy=docker inspect --format '{{.State.Health.Status}}' claude-in-docker-net-1
        if($healthy -ne 'healthy'){throw 'Gateway offline. No direct fallback is allowed.'}
        Write-Warning 'No healthy GPU desktop. Retrying with a CPU-only desktop.'
        $opts=Get-CidStack $Mode $true
        if($scheme -ne '2'){$opts+=@('-f','compose.legacy.yaml')}
        docker @opts up --no-build -d --wait --wait-timeout 95
    }
    if($LASTEXITCODE){throw 'Start failed'}
    # Match programs that ignore TZ, including system timezone discovery.
    docker exec -u 0 claude-in-docker-desktop-1 /bin/sh -ec 'case "$TZ" in ""|/*|*..*|*[!a-zA-Z0-9_+/-]*) exit 1;; esac; test -f "/usr/share/zoneinfo/$TZ"; ln -sfnT "/usr/share/zoneinfo/$TZ" /etc/localtime; printf "%s\n" "$TZ" > /etc/.cid-zone-$$; mv -fT /etc/.cid-zone-$$ /etc/timezone'
    if($LASTEXITCODE){throw 'Cannot synchronize Debian timezone'}
}
function Get-CidAdmin([string]$Action){
    if($Action -notin 'start','stop'){throw 'Unexpected service action'}
    $process=Start-Process -WindowStyle Hidden -Verb RunAs -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList @('-NoProfile','-NonInteractive','-File',('"'+$root+'\windows\Control-Relay.ps1"'),'-Action',$Action) -PassThru -Wait
    if($process.ExitCode){throw 'Service operation failed'}
}
function Assert-CidRemoteReady {
    $shared=(Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue).Enabled
    $access=if($shared){Assert-CidSharedCredentials $root;'combined'}else{'remote'}
    $desk=(docker inspect claude-in-docker-desktop-1 |ConvertFrom-Json)[0]
    $net=(docker inspect claude-in-docker-net-1 |ConvertFrom-Json)[0]
    if(!$desk -or !$net -or $desk.State.Health.Status -ne 'healthy' -or $net.State.Health.Status -ne 'healthy'){throw 'Desktop/net unhealthy'}
    Assert-CidRelayPolicy -Required
    $profile=Get-CidRelayProfile -Required
    if($net.Config.Env -cnotcontains "CID_RELAY_ADDRESS=$($profile.Address)"){throw 'Incorrect remote isolation address'}
    Assert-CidRuntimePolicy $desk $net $access
    foreach($m in $desk.Mounts) {
        if($m.Type -eq 'volume'){Assert-CidVolume $m.Name}
    }
    if($shared){
        docker exec -u 1000 claude-in-docker-desktop-1 sh -ec 'test -r /run/secrets/worker_hosts; test -r /tmp/cid-runtime/worker_key; test ! -S /var/run/docker.sock'
        if($LASTEXITCODE){throw 'SSH mounts missing'}
        $wk=docker exec claude-in-docker-net-1 nft -n list set inet cid worker
        if($LASTEXITCODE -or !($wk -match '192[.]168[.]65[.]254\s+[.]\s+22')){throw 'SSH route missing'}
    }else{
    docker exec claude-in-docker-desktop-1 sh -ec 'test ! -f /run/secrets/worker_key;test ! -f /tmp/cid-runtime/worker_key; test ! -S /var/run/docker.sock'
    if($LASTEXITCODE){throw 'Worker credentials still mounted'}
    $wk=docker exec claude-in-docker-net-1 nft -n list set inet cid worker
    if($LASTEXITCODE -or ($wk -match 'elements')){throw 'Worker route active'}
    }
    Test-CidIdentity
    "Remote safety checks passed"
}
