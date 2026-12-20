#requires -Version 7
param([switch]$RotateBackend)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
try{
 . ./windows/Tools.ps1
 . ./windows/Volumes.ps1
 Find-CidDocker
 Assert-CidRemoteReady
 $digest=(Get-FileHash "$root\local\relay\windows\cid-relay.exe" -Algorithm SHA256).Hash
 $params=@('-NoProfile','-NonInteractive','-File',('"'+$root+'\windows\Update-RelayAdmin.ps1"'),'-ExpectedSHA256',$digest)
 if($RotateBackend){
    $params+=@('-ExpectedBackendSHA256',(Get-FileHash -LiteralPath "$root\local\secrets\relay-backend").Hash)
 }
 $process=Start-Process -WindowStyle Hidden -Verb RunAs -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $params -Wait -PassThru
 if($process.ExitCode){throw 'Relay update unsuccessful. Check service status.'}
 $state=Get-CimInstance Win32_Service -Filter "Name='CIDRelay'"
 if($state.State -ne 'Running'){throw 'Service is not running'}
 "Relay updated: $($state.Name), $($state.State), $($state.StartName)"
}finally{Pop-Location}
