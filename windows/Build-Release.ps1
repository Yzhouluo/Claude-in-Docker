#requires -Version 7.4
# Publish a specific reviewed commit. Build the launcher in its extracted
# snapshot, never from an ignored EXE, untracked file or a running installation.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot/ReleaseFiles.ps1"
Push-Location $root
$stage=$null
try{
    $commit=git rev-parse --verify HEAD
    if($LASTEXITCODE -or $commit -cnotmatch '^[0-9a-f]{40,64}$'){throw 'Commit required'}
    $paths=[string[]]@(Get-CidPublicFiles -Root $root)
    $markers=@(Get-CidPrivateMarkers $root)
    $required=@('LICENSE','README.md','SECURITY.md','CHANGELOG.md','REFERENCES.md','.env.example',
        'compose.yaml','compose.admin.yaml','compose.system.yaml','compose.work.yaml','compose.hostrun.yaml',
        'windows/Projects.ps1','windows/ProjectAdmin.ps1','windows/ProjectManager.ps1','windows/ProjectProbe.ps1',
        'windows/WorkerNetwork.cs','windows/JumpManager.ps1','windows/JumpHosts.ps1','windows/client/JumpHosts.cs','windows/client/Projects.cs','windows/client/NativeSidebar.js',
        'desktop/root/usr/local/bin/hostrun','desktop/root/usr/share/cid/Windows-SSH.txt',
        'tests/Test-JumpHosts.ps1','tests/Test-Projects.ps1','tests/Test-ProjectAccess.ps1','tests/Test-ProjectChanges.ps1',
        'tests/Test-Clipboard.ps1','tests/clipboard_target.py','tests/Test-Admin.ps1','tests/Test-RelayClipboard.ps1','tests/clipboard_probe.py','windows/Relay.ps1','windows/Vault.cs','windows/Vault.ps1',
        'windows/State.ps1','windows/Points.ps1','windows/Transitions.ps1','windows/system.py',
        'windows/client/ClientSession.cs','windows/client/Maintenance.cs','windows/client/TrayTest.cs',
        'desktop/root/usr/local/bin/cid-updates','tests/maintenance.py',
        'windows/client/ConsoleStyle.cs','windows/client/Nodes.cs','windows/NodeManager.ps1',
        'tests/Test-ConsoleLayout.ps1','tests/Test-NodeManager.ps1','tests/Test-NodeGateway.ps1',
        'windows/client/Backups.cs','windows/client/ClipboardBridge.cs','remote/gateway/clipboard.js',
        'remote/gateway/clipboard_linux.go','desktop/root/usr/local/bin/cid-clipboard','Setup.cmd',
        'windows/TimeZone.ps1','windows/zones.txt','windows/ZonePicker.cs','windows/zone-names.txt','windows/CLDR-LICENSE.txt','windows/installer/Setup.cs','windows/Setup.ps1','windows/README.md','cid.cmd',
        'tests/Test-Plan.ps1','tests/verify_release.py','CONTRIBUTING.md','docs/verification.md','desktop/root/usr/local/bin/zenity','desktop/seccomp/LICENSE')
    foreach($name in $required){if($paths -cnotcontains $name){throw "Missing entry point $name"}}
    $stage=[IO.Directory]::CreateTempSubdirectory('cid-public-')
    $snapshot=Join-Path $stage.FullName 'source.zip'
    $tree=Join-Path $stage.FullName 'tree'
    git archive --format=zip -o $snapshot $commit
    if($LASTEXITCODE){throw 'Cannot extract the reviewed revision'}
    [IO.Compression.ZipFile]::ExtractToDirectory($snapshot,$tree)
    $entries=@{}
    foreach($name in $paths){
        $path=Join-Path $tree $name
        $info=Get-Item -LiteralPath $path -Force
        if($info.Length -gt 24MB -or $info.PSIsContainer -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected commit entry'}
        Assert-CidPublicBytes $name ([IO.File]::ReadAllBytes($path)) $markers
        $entries[$name]=(Get-FileHash -LiteralPath $path).Hash
    }
    if([IO.File]::ReadAllText("$tree/desktop/Dockerfile") -cnotmatch 'io\.cid\.release="([0-9]+\.[0-9]+\.[0-9]+)"'){throw 'Missing release label'}
    $version=$Matches[1]
    foreach($name in 'windows/client/Client.cs','windows/client/client.manifest','windows/installer/Setup.cs'){
        if(![IO.File]::ReadAllText((Join-Path $tree $name)).Contains('"' + $version + '.0"')){throw "Version mismatch in $name"}
    }
    $notes=Join-Path $tree "docs/releases/v$version.md"
    if(!(Test-Path -LiteralPath $notes -PathType Leaf)){throw 'Missing release notes'}
    foreach($p in "$root/dist","$root/dist/release","$root/dist/release/v$version"){
        if([IO.File]::Exists($p) -or ((Test-Path -LiteralPath $p) -and ((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint))){throw 'Unsafe release directory'}
    }
    $out=Join-Path $root "dist/release/v$version"
    [IO.Directory]::CreateDirectory($out)|Out-Null
    Push-Location -LiteralPath $tree
    try{
        & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 /win32icon:assets\cid.ico /win32manifest:windows\client\client.manifest /out:CID-Setup.exe /reference:System.dll /reference:System.Core.dll /reference:System.Drawing.dll /reference:System.Windows.Forms.dll /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll windows\installer\Setup.cs windows\ZonePicker.cs /resource:windows\zone-names.txt,zones
        if($LASTEXITCODE){throw 'Bootstrap build failed'}
    }finally{Pop-Location}
    $bootstrap=Join-Path $tree 'CID-Setup.exe'
    if((Get-Item -LiteralPath $bootstrap).VersionInfo.FileVersion -ne "$version.0"){throw 'Setup version mismatch'}
    Assert-CidPublicBytes 'CID-Setup.exe' ([IO.File]::ReadAllBytes($bootstrap)) $markers
    $entries['CID-Setup.exe']=(Get-FileHash -LiteralPath $bootstrap).Hash
    $checksums=@()
    $outputFiles=@()
    foreach($kind in 'source','Windows-x64'){
        $files=@($paths)
        if($kind -eq 'Windows-x64'){$files+='CID-Setup.exe'}
        $zip="Claude-in-Docker-v$version-$kind.zip"
        $partial=Join-Path $stage.FullName $zip
        $archive=[IO.Compression.ZipFile]::Open($partial,[IO.Compression.ZipArchiveMode]::Create)
        try{
            foreach($name in $files){
                $entry=$archive.CreateEntry($name,[IO.Compression.CompressionLevel]::Optimal)
                $entry.LastWriteTime=[DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
                $data=[IO.File]::OpenRead((Join-Path $tree $name))
                try{
                    $target=$entry.Open()
                    try{$data.CopyTo($target)}finally{$target.Dispose()}
                }finally{$data.Dispose()}
            }
        }finally{$archive.Dispose()}
        $archive=[IO.Compression.ZipFile]::OpenRead($partial)
        try{
            $seen=@{}
            if($archive.Entries.Count -ne $files.Count){throw 'Archive is incomplete'}
            foreach($item in $archive.Entries){
                if($seen.ContainsKey($item.FullName) -or $files -cnotcontains $item.FullName){throw 'Unexpected ZIP entry'}
                $seen[$item.FullName]=$true
                $stream=$item.Open()
                try{$hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream))}
                finally{$stream.Dispose()}
                if($hash -cne $entries[$item.FullName]){throw 'Packaged item differs from commit'}
            }
        }finally{$archive.Dispose()}
        $digest=(Get-FileHash -LiteralPath $partial).Hash.ToLowerInvariant()
        $checksums+="$digest  $zip"
        $outputFiles+=$zip
        "$zip  $($files.Count) files  $digest"
    }
    $staging=$stage.FullName
    [IO.File]::WriteAllText("$staging/SHA256SUMS",($checksums -join [char]10)+[char]10,[Text.Encoding]::ASCII)
    [IO.File]::Copy($notes,"$staging/RELEASE.md")
    [IO.File]::WriteAllText("$staging/COMMIT.txt",$commit+[char]10,[Text.Encoding]::ASCII)
    if((git rev-parse --verify HEAD) -cne $commit){throw 'Revision changed during packaging'}
    foreach($file in ($outputFiles+@('SHA256SUMS','RELEASE.md','COMMIT.txt'))){
        $dest=Join-Path $out $file
        if((Test-Path -LiteralPath $dest) -and ((Get-Item -LiteralPath $dest -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Refusing linked destination'}
        $temp=Join-Path $out ([guid]::NewGuid().ToString('N')+'.part')
        try{
            [IO.File]::Copy((Join-Path $staging $file),$temp,$false)
            [IO.File]::Move($temp,$dest,$true)
        }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
    }
    "Ready $out ($commit)"
}finally{
    if($stage -and $stage.Exists){
        $tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
        $actual=(Resolve-Path -LiteralPath $stage.FullName).Path
        if($actual -cne $stage.FullName -or $stage.Parent.FullName.TrimEnd('\') -ine $tempRoot -or $stage.Name -notmatch '^cid-public-[a-z0-9]+([.][a-z0-9]+)?$' -or
           ($stage.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
           @(Get-ChildItem -LiteralPath $actual -Force -Recurse -Attributes ReparsePoint).Count){throw 'Unexpected temporary path, keeping snapshot'}
        Remove-Item -LiteralPath $actual -Recurse -Force
    }
    Pop-Location
}
