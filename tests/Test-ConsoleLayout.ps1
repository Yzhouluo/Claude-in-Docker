#requires -Version 7
# The preview uses synthetic credentials and never changes Windows display settings.
param([ValidateSet('candidate','windows')][string]$Mode='candidate')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$exe=Join-Path $root "dist\$Mode\CǐD.exe"
if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Build the client before running layout tests.'}
$proc=Start-Process -FilePath $exe -ArgumentList '--layout-test' -WindowStyle Hidden -PassThru
if(!$proc.WaitForExit(90000)){throw 'Layout checks timed out.'}
$log=Join-Path $root 'local\qa\layout.log'
if($proc.ExitCode -or !(Test-Path -LiteralPath $log) -or (Get-Item -LiteralPath $log).Length){
    throw "Layout checks failed ($($proc.ExitCode)). Inspect local\qa\layout.log."
}
'PASS dialog bounds, text, node modes, display transitions, overflow and simulated credentials'
