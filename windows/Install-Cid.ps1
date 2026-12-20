#requires -RunAsAdministrator
param([Parameter(Mandatory)][ValidatePattern('^S-1-5-21-[0-9-]+$')][string]$OwnerSid)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(!(Test-Path -LiteralPath "$root\cid.ps1" -PathType Leaf) -or !(Test-Path -LiteralPath "$root\local\secrets" -PathType Container)){throw 'Unexpected installation'}
foreach($p in $root,"$root\windows","$root\local","$root\local\secrets"){
    if((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked installation path refused'}
}
$dir="$root\local\relay\windows"
$dest='C:\ProgramData\CIDRelay'
$log="$root\local\relay\install.log"
if((Get-LocalUser -Name cid_hostrun -ErrorAction SilentlyContinue).Enabled){throw 'Disable the worker before deploying remote mode'}
function Invoke-CidServiceControl([string[]]$Params){
    & "$env:SystemRoot\System32\sc.exe" @Params | Out-Null
    if($LASTEXITCODE){throw "Service operation failed $($Params[0])"}
}
function Grant-CidServiceAccess([string[]]$Params){
    & "$env:SystemRoot\System32\icacls.exe" @Params | Out-Null
    if($LASTEXITCODE){throw 'Service ACL failure'}
}
try{
 if((Get-Service CIDRelay -ErrorAction SilentlyContinue) -or (Test-Path $dest)){throw 'Existing service or directory'}
 if((Get-NetTCPConnection -State Listen -LocalPort 13443,13480 -ErrorAction SilentlyContinue)){throw 'Local relay port in use'}
 New-Item -ItemType Directory -Path $dest | Out-Null
 Grant-CidServiceAccess @($dest,'/inheritance:r','/grant:r','*S-1-5-18:(OI)(CI)F','*S-1-5-32-544:(OI)(CI)F')
 foreach($name in 'cid-relay.exe','frpc.exe','frpc.toml','tunnel.key','tunnel.pem','peer-ca.pem','totp-secret','password.sha256','recovery.sha256','relay-backend'){
    Copy-Item -LiteralPath "$dir\$name" -Destination "$dest\$name"
    if((Get-FileHash -LiteralPath "$dir\$name").Hash -ne (Get-FileHash -LiteralPath "$dest\$name").Hash){throw 'Service copy mismatch'}
 }
 New-Item -ItemType Directory -Path "$dest\state" |Out-Null
 foreach($name in 'acme-account.pem','desktop-tls.pem'){
    Copy-Item -LiteralPath "$dir\state\$name" -Destination "$dest\state\$name"
 }
 Get-ChildItem "$dir\state" -File |Where-Object {$_.Name -match '^(totp-[0-9]{14}|used-[0-9a-f]{64})$'}|ForEach-Object {Copy-Item -LiteralPath $_.FullName -Destination "$dest\state"}
 Invoke-CidServiceControl @('create','CIDRelay','binPath=',"$dest\cid-relay.exe",'start=','demand','obj=','NT AUTHORITY\LocalService','DisplayName=','CID private desktop relay')
 Invoke-CidServiceControl @('sidtype','CIDRelay','restricted')
 $serviceSid=([Security.Principal.NTAccount]'NT SERVICE\CIDRelay').Translate([Security.Principal.SecurityIdentifier]).Value
 Grant-CidServiceAccess @($dest,'/grant:r',('*'+$serviceSid+':(OI)(CI)RX'))
 Grant-CidServiceAccess @("$dest\state",'/grant:r',('*'+$serviceSid+':(OI)(CI)M'))
 Add-Content $log 'SERVICE INSTALLED'
 # The optional local SSH worker has its own installation and test command.
 if((Get-LocalUser -Name cid_hostrun -ErrorAction SilentlyContinue).Enabled){throw 'Worker remains active'}
 Start-Service CIDRelay
 Start-Sleep -Seconds 5
 if((Get-Service CIDRelay).Status -ne 'Running'){throw 'Relay did not start'}
 Invoke-CidServiceControl @('config','CIDRelay','start=','delayed-auto')
 Add-Content $log 'SERVICE RUNNING'
}catch{
 Add-Content $log ("FAILED service line "+$_.InvocationInfo.ScriptLineNumber+" "+$_.Exception.Message)
 exit 1
}
