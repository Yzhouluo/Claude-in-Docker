#requires -RunAsAdministrator
param([Parameter(Mandatory)][ValidateSet('start','stop')][string]$Action)
$ErrorActionPreference='Stop'
$service=Get-CimInstance Win32_Service -Filter "Name='CIDRelay'"
if($service.PathName -ne 'C:\ProgramData\CIDRelay\cid-relay.exe' -or $service.StartName -ne 'NT AUTHORITY\LocalService'){throw 'Unexpected relay identity'}
if($Action -eq 'stop'){
 Set-Service CIDRelay -StartupType Disabled
 Stop-Service CIDRelay
 (Get-Service CIDRelay).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(25))
}else{
 if((Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue).Enabled){. "$PSScriptRoot\SharedAccess.ps1";Assert-CidSharedCredentials (Split-Path $PSScriptRoot) -Installed}
 & "$env:SystemRoot\System32\sc.exe" config CIDRelay 'start=' 'delayed-auto' |Out-Null
 if($LASTEXITCODE){throw 'Service configuration'}
 Start-Service CIDRelay
 (Get-Service CIDRelay).WaitForStatus('Running',[TimeSpan]::FromSeconds(25))
}
