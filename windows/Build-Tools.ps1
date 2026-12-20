#requires -Version 7
# Host interoperability only. These short-lived helpers never join the runtime project.
function Get-CidMirror {
    $mirror='https://deb.debian.org'
    if(Test-Path -LiteralPath "$root\.env"){
        foreach($line in [IO.File]::ReadAllLines("$root\.env")){
            if($line -match '^CID_MIRROR=(.+)$'){$mirror=$Matches[1]}
        }
    }
    if($mirror -notin 'https://deb.debian.org','https://mirrors.ustc.edu.cn','https://mirrors.tuna.tsinghua.edu.cn'){throw 'Unsupported Debian mirror'}
    return $mirror
}
function Initialize-CidToolbox {
    $file="$root\windows\installer\toolbox\Dockerfile"
    $spec=(Get-FileHash -LiteralPath $file).Hash.ToLowerInvariant()
    $tag="claude-in-docker/toolbox:$($spec.Substring(0,16))"
    if(!(docker image ls --quiet $tag)){
        $log="$root\local\logs\toolbox.log"
        [IO.Directory]::CreateDirectory((Split-Path $log))|Out-Null
        docker build --progress plain --build-arg "DEBIAN_MIRROR=$(Get-CidMirror)" --tag $tag (Split-Path $file) 2>&1|Tee-Object -FilePath $log|Select-Object -Last 6|Out-Host
        if($LASTEXITCODE){throw 'Builder unavailable. See local/logs/toolbox.log'}
    }
    return $tag
}
function Invoke-CidToolbox([string[]]$Mounts,[string[]]$Command){
    $tag=Initialize-CidToolbox
    docker run --pull never --rm --label cid.test=builder --network none --read-only --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,nosuid,nodev,size=192m @Mounts $tag @Command
    if($LASTEXITCODE){throw 'Linux build or signature verification failed'}
}
function Build-CidLinuxTools {
    [IO.Directory]::CreateDirectory("$root\desktop\out")|Out-Null
    $mounts=@('--mount',"type=bind,src=$root\desktop\input,dst=/build/input,readonly",
       '--mount',"type=bind,src=$root\desktop\gpu,dst=/build/gpu,readonly",
       '--mount',"type=bind,src=$root\desktop\out,dst=/build/out")
    Invoke-CidToolbox $mounts @('sh','-ec','sh /build/gpu/build.sh; sh /build/input/build.sh')
}
