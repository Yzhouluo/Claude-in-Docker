#requires -Version 7
# Rebuild from Git-visible sources and public release downloads only.
# No .env, user volumes, node, home directory or enrollment files are copied.
[CmdletBinding()]
param([ValidateSet('https://deb.debian.org','https://mirrors.ustc.edu.cn','https://mirrors.tuna.tsinghua.edu.cn')][string]$Mirror='https://deb.debian.org')
$ErrorActionPreference='Stop'
$source=Split-Path $PSScriptRoot
$root=$source
Push-Location $source
$saveEnv=@{}
foreach($k in 'GOPROXY','GOCACHE','GOPATH','GOTOOLCHAIN','GOARCH','GOOS','CGO_ENABLED','Path','DOCKER_CONTEXT'){$saveEnv[$k]=[Environment]::GetEnvironmentVariable($k)}
$token=[guid]::NewGuid().ToString('N').Substring(0,12)
$testdir=Join-Path $source 'local\qa'
$stage=Join-Path $testdir "rebuild-$token"
$tags=@()
try {
    . ./windows/Tools.ps1
    Find-CidDocker
    Initialize-CidTools
    $env:GOPROXY='off'
    . ./windows/ReleaseFiles.ps1
    $paths=@(Get-CidPublicFiles -Root $source -WorkingTree)
    if(Test-Path $stage){throw 'Stage already exists'}
    [IO.Directory]::CreateDirectory($stage)|Out-Null
    [IO.Directory]::CreateDirectory("$source/local/logs")|Out-Null
    foreach($file in $paths){
        $dst=Join-Path $stage $file
        [IO.Directory]::CreateDirectory((Split-Path $dst))|Out-Null
        [IO.File]::Copy((Join-Path $source $file),$dst)
    }
    "PASS source files $($paths.Count), excluding all machine state"
    $cache=Join-Path $stage 'desktop/cache'
    [IO.Directory]::CreateDirectory($cache)|Out-Null
    [IO.Directory]::CreateDirectory("$stage\local\tools")|Out-Null
    foreach($name in 'chrome.deb','chrome.packages','chrome.rel','google.asc','desktop.deb','desktop.packages','claude.asc','Release','Release.gpg','selkies.deb','cli.version','manifest.json','claude'){
        [IO.File]::Copy("$source\desktop\cache\$name","$cache\$name")
    }
    [IO.File]::Copy("$source\local\tools\webview2.zip","$stage\local\tools\webview2.zip")
    [IO.Directory]::CreateDirectory("$stage\desktop\out")|Out-Null
    [IO.File]::Copy("$source\desktop\out\node.tar.xz","$stage\desktop\out\node.tar.xz")
    Set-Location -LiteralPath $stage
    & ./windows/Fetch-Assets.ps1 -OfflineIndex
    if($LASTEXITCODE){throw 'Publisher verification'}
    & { $root=$stage; . ./windows/Build-Tools.ps1; Build-CidLinuxTools }
    Push-Location remote/gateway
    try{
        $env:GOARCH='amd64'
        $env:CGO_ENABLED='0'
        $env:GOOS='windows'
        go mod verify
        if($LASTEXITCODE){throw 'Module verification'}
        go test -count=1 -timeout 45s ./...
        if($LASTEXITCODE){throw 'Windows gateway tests'}
        go build -trimpath -buildvcs=false -ldflags='-s -w' -o ../../local/cid-relay.exe .
        if($LASTEXITCODE){throw 'Relay build'}
        $env:GOOS='linux'
        go build -trimpath -buildvcs=false -ldflags='-s -w' -o ../../desktop/out/cid-gate .
        if($LASTEXITCODE){throw 'Gate build'}
    }finally{Pop-Location}
    foreach($file in 'desktop/out/cid-gate','desktop/out/egl/libcuda.so.1','desktop/out/libcidcommit.so'){
        if((Get-FileHash $file).Hash -ne (Get-FileHash "$source/$file").Hash){throw "Deployed input differs from clean build of $file"}
    }
    "PASS Linux gate and WSL compatibility match clean sources"
    # This check expects a credential file to exist, but only uses File.Exists.
    [IO.Directory]::CreateDirectory("$stage\local\secrets")|Out-Null
    [IO.File]::WriteAllText("$stage\local\secrets\desktop-password","synthetic")
    & ./windows/client/Build-Client.ps1 -Mode candidate
    if($LASTEXITCODE){throw 'Windows client build'}
    foreach($component in 'net','desktop'){
        $tag="claude-in-docker/$component" + ":sourcecheck-$token"
        $extra=@()
        if($component -eq 'desktop'){$extra=@('--build-arg',"DEBIAN_MIRROR=$Mirror")}
        docker build --progress plain --tag $tag @extra "./$component" 2>&1|Tee-Object -FilePath "$source/local/logs/rebuild-$component.log"|Select-Object -Last 6
        if($LASTEXITCODE){throw "Build failed $component"}
        $tags+=$tag
        $smoke=if($component -eq 'net'){'test -s /etc/cid/filter.nft; test -x /usr/local/bin/start; sing-box version | head -1'}
        else{'test "$(id -un)" = cid;test "$HOME" = /home/cid;test ! -e /home/desktop;test -x /usr/local/bin/cid-gate;test -x /usr/local/bin/cid-session-setup;test -s /usr/share/backgrounds/cid/moon.png; test -s /usr/share/backgrounds/cid/lake.png; test -s /usr/share/themes/CǐD-Light/xfwm4/close-active.svg; test -s /usr/share/themes/CǐD-Dark/gtk-3.0/gtk.css; test -s /usr/share/icons/hicolor/scalable/apps/cid-code.svg; HOME=/tmp google-chrome --version; HOME=/tmp claude --version'}
        docker run --pull never --rm --network none --read-only --tmpfs /tmp:rw,noexec,nosuid,nodev --cap-drop ALL --security-opt no-new-privileges --entrypoint /bin/sh $tag -ec $smoke
        if($LASTEXITCODE){throw "Image test $component"}
    }
    "PASS independent two-image build + Windows client and relay builds"
}finally{
    Set-Location -LiteralPath $source
    foreach($tag in $tags){
        if($tag -cmatch '^claude-in-docker/(net|desktop):sourcecheck-[0-9a-f]{12}$' -and $tag.EndsWith($token)){
            docker image rm $tag|Out-Null
        }
    }
    if(Test-Path -LiteralPath $stage){
        $absolute=(Resolve-Path -LiteralPath $stage).Path
        $target=[IO.Path]::GetFullPath((Join-Path $source "local\qa\rebuild-$token"))
        if($absolute -ne $target -or $target -notmatch '\\local\\qa\\rebuild-[0-9a-f]{12}$' -or
           ((Get-Item -LiteralPath $target).Attributes -band [IO.FileAttributes]::ReparsePoint)){
            throw 'Unexpected temporary path. Keeping build artifacts.'
        }
        Remove-Item -LiteralPath $absolute -Recurse -Force
    }
    foreach($k in $saveEnv.Keys){[Environment]::SetEnvironmentVariable($k,$saveEnv[$k])}
    Pop-Location
}
