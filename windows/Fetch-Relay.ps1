#requires -Version 7
# Download for provisioning an optional remote relay. Never starts a service.
[CmdletBinding()]
param([switch]$Offline)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$ver='0.72.1'
$hash='a84999c49c57a6a984b294b569b4432529a526d3772e213da21eb8a2802f4e25'
$zip=Join-Path $root 'local\tools\frp.zip'
$exe=Join-Path $root 'local\relay\windows\frpc.exe'
foreach($file in $zip,$exe){[IO.Directory]::CreateDirectory((Split-Path $file)) |Out-Null}
if(!(Test-Path -LiteralPath $zip)){
 if($Offline){throw 'Missing local/tools/frp.zip'}
 $name="frp_$($ver)_windows_amd64.zip"
 $url="https://github.com/fatedier/frp/releases/download/v$ver/$name"
 curl.exe --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 12 --retry 2 --max-time 300 -o "$zip.part" $url
 if($LASTEXITCODE -or (Get-FileHash "$zip.part").Hash -ne $hash){throw 'Windows FRP download did not verify'}
 Move-Item -LiteralPath "$zip.part" -Destination $zip
}
if((Get-FileHash -LiteralPath $zip).Hash -ne $hash){throw 'Unrecognized FRP archive'}
$archive=[IO.Compression.ZipFile]::OpenRead($zip)
try{
 $item=$archive.GetEntry("frp_$($ver)_windows_amd64/frpc.exe")
 if(!$item){throw 'No frpc executable in this archive'}
 $s=$item.Open()
 try{$expect=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($s))}finally{$s.Dispose()}
 if(!(Test-Path -LiteralPath $exe)){
  [IO.Compression.ZipFileExtensions]::ExtractToFile($item,$exe,$false)
 }
 if((Get-FileHash -LiteralPath $exe).Hash -ne $expect){throw 'Different existing frpc. Existing file preserved.'}
}finally{$archive.Dispose()}
if((& $exe --version) -ne $ver -or $LASTEXITCODE){throw 'Unexpected client version'}
"Verified frpc $ver (Windows amd64)"
