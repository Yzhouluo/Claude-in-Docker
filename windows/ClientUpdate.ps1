#requires -Version 7.4
param([ValidateSet('check','prepare','apply')][string]$Action='check',
      [ValidatePattern('^\d+[.]\d+[.]\d+$')][string]$Version,
      [ValidatePattern('^[a-f0-9]{32}$')][string]$Job,
      [int]$ClientPid)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$dist=Join-Path $root dist
$current=Join-Path $dist windows
$exe=Join-Path $current 'CǐD.exe'
$repo='Yzhouluo/Claude-in-Docker'
function Get-CidClientRelease {
    $release=Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -MaximumRedirection 0 -TimeoutSec 20 -Headers @{'User-Agent'='CiD-Desktop'}
    if($release.draft -or $release.prerelease -or $release.tag_name -cnotmatch '^v(\d+\.\d+\.\d+)$'){throw 'Unexpected release'}
    $v=$Matches[1]
    $name="Claude-in-Docker-v$v-Windows-x64.zip"
    $asset=@($release.assets|Where-Object name -CEQ $name)
    $uri="https://github.com/$repo/releases/download/v$v/$name"
    if($asset.Count -ne 1 -or $asset[0].browser_download_url -cne $uri -or $asset[0].digest -cnotmatch '^sha256:([0-9a-f]{64})$'){throw 'Missing verified Windows bundle'}
    [pscustomobject]@{version=$v;url=$uri;hash=$Matches[1]}
}
function Get-CidClientVersion($file){
    $v=[version](Get-Item -LiteralPath $file).VersionInfo.FileVersion
    $v.ToString(3)
}
function Test-CidClientFolder($folder){
    if((Get-Item -LiteralPath $folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked update directory'}
    $allowed=@('CǐD.exe','Microsoft.Web.WebView2.Core.dll','Microsoft.Web.WebView2.WinForms.dll','WebView2Loader.dll','LICENSE.txt','NOTICE.txt')
    $items=@(Get-ChildItem -LiteralPath $folder -Force)
    if($items.Count -ne $allowed.Count){throw 'Incomplete client'}
    foreach($f in $items){
        if($f.Name -cnotin $allowed -or $f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected file'}
    }
    if((Get-CidClientVersion "$folder/CǐD.exe") -ne $Version){throw 'Client version mismatch'}
}
if($Action -eq 'check'){
    $r=Get-CidClientRelease
    $r.version
    return
}
if(!$Version -or [version]$Version -le [version](Get-CidClientVersion $exe)){throw 'Update no longer applicable'}
foreach($path in $dist,$current,"$root/local"){
    if((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked installation'}
}
if($Action -eq 'prepare'){
    $r=Get-CidClientRelease
    if($Version -cne $r.version){throw 'Release changed'}
    $Job=[guid]::NewGuid().ToString('N')
    $stage=Join-Path "$root\local" "client-$Job"
    $null=New-Item -ItemType Directory -Path $stage
    $zip="$stage/package.zip"
    try{
        curl.exe --proto '=https' --proto-redir '=https' --max-filesize 67108864 --max-time 150 --retry 1 -fsSL -o $zip $r.url
        if($LASTEXITCODE -or (Get-FileHash -LiteralPath $zip).Hash -ne $r.hash){throw 'Invalid package'}
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,$stage)
        $null=New-Item -ItemType Directory -Path "$stage/local/secrets" -Force
        # Build self-test checks only existence. Never copy the live password.
        [IO.File]::WriteAllText("$stage/local/secrets/desktop-password",'')
        if(Test-Path "$root/local/tools/webview2.zip"){
            $null=New-Item -ItemType Directory -Path "$stage/local/tools"
            Copy-Item -LiteralPath "$root/local/tools/webview2.zip" -Destination "$stage/local/tools/"
        }
        & "$stage/windows/client/Build-Client.ps1" -Mode candidate |Out-Null
        Test-CidClientFolder "$stage/dist/candidate"
        [IO.Directory]::Move("$stage/dist/candidate","$dist/client-$Job")
        $Job
    }finally{
        $resolved=(Resolve-Path -LiteralPath $stage).Path
        if($resolved -ceq $stage -and (Split-Path $resolved) -eq "$root\local" -and (Split-Path $resolved -Leaf) -ceq "client-$Job" -and
           !((Get-Item -LiteralPath $resolved).Attributes -band [IO.FileAttributes]::ReparsePoint) -and
           !(Get-ChildItem -LiteralPath $resolved -Recurse -Force -Attributes ReparsePoint)){
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
    return
}
if(!$Job -or $ClientPid -le 0){throw 'Update job missing'}
$next=Join-Path $dist "client-$Job"
$old=Join-Path $dist "previous-$Job"
$client=Get-Process -Id $ClientPid -ErrorAction SilentlyContinue
if($client -and ($client.Path -ne $exe -or !$client.WaitForExit(60000))){throw 'Client still running'}
try{
    Test-CidClientFolder $next
    [IO.Directory]::Move($current,$old)
    try{
        [IO.Directory]::Move($next,$current)
        $self=Start-Process -FilePath $exe -ArgumentList '--self-test' -WindowStyle Hidden -PassThru -Wait
        if($self.ExitCode){throw 'Installed self-test failed'}
    }catch{
        if([IO.Directory]::Exists($current)){[IO.Directory]::Move($current,$next)}
        [IO.Directory]::Move($old,$current)
        throw
    }
}finally{
    Start-Process -FilePath $exe -WorkingDirectory $current
}
