#requires -Version 7.4
param([Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
      [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$Sha256)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$zip="$root/dist/release/v$Version/Claude-in-Docker-v$Version-Windows-x64.zip"
if((Get-FileHash -LiteralPath $zip).Hash -ne $Sha256){throw 'Windows release hash mismatch'}
$out="$root\dist\standalone\v$Version"
[IO.Directory]::CreateDirectory($out)|Out-Null
if((Get-Item $out).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected output link'}
$meta="$out\Bundle.cs"
$exe="$out/Setup.exe"
[IO.File]::WriteAllText($meta,@"
[assembly:System.Reflection.AssemblyVersion("$Version.0")]
[assembly:System.Reflection.AssemblyFileVersion("$Version.0")]
internal static class Bundle {
    internal const string Version="$Version";
    internal const string Digest="$($Sha256.ToUpperInvariant())";
}
"@)
try{
    & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 "/win32icon:$root/assets/cid.ico" "/win32manifest:$PSScriptRoot/client/client.manifest" "/out:$exe" "/resource:$zip,Windows.zip" /reference:System.dll /reference:System.Core.dll /reference:System.Windows.Forms.dll /reference:Microsoft.CSharp.dll /reference:System.IO.Compression.dll "$PSScriptRoot\installer\Standalone.cs" $meta
    if($LASTEXITCODE){throw 'Standalone compilation failed'}
}finally{Remove-Item -LiteralPath $meta}
$hash=(Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$exe.sha256","$hash  Setup.exe"+[char]10)
Get-Item -LiteralPath $exe|Select-Object FullName,Length
