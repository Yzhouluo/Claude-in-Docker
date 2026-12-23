#requires -Version 7.4
param([ValidateSet('status','check')][string]$Action='status')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$PSScriptRoot/Tools.ps1"
$on=[bool](Get-LocalUser cid_hostrun -ErrorAction SilentlyContinue).Enabled
$relay=(Get-Service CIDRelay -ErrorAction SilentlyContinue).Status -eq 'Running'
$ready=$true
try{
    if(Get-Service CIDRelay -ErrorAction SilentlyContinue){Assert-CidSharedCredentials $root}
    if((Get-Service sshd).Status -ne 'Running'){$ready=$false}
}catch{$ready=$false}
if($Action -eq 'check'){
    if(!$on){throw 'SSH is off'}
    Find-CidDocker
    $stack=@(Get-CidOwnedStack)
    $desk=$stack|Where-Object Name -eq '/claude-in-docker-desktop-1'
    $net=$stack|Where-Object Name -eq '/claude-in-docker-net-1'
    Assert-CidRuntimePolicy $desk $net (Get-CidMode)
    docker exec -u 1000 $desk.Id hostrun --check | Out-Null
    if($LASTEXITCODE){throw 'Connection failed'}
}
"$on|$relay|$ready"
