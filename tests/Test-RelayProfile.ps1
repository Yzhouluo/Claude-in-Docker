#requires -Version 7.4
# Synthetic settings only. Never enroll a domain or install a service here.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. "$root/windows/Node.ps1"
. "$root/windows/Relay.ps1"
function Assert-CidRejected([scriptblock]$Probe){
    try{& $Probe |Out-Null}catch{return}
    throw 'Expected the relay input to be rejected'
}
$box=[IO.Directory]::CreateTempSubdirectory('cid-relay-test-')
$path=Join-Path $box.FullName '.env'
$oldAddress=$env:CID_RELAY_ADDRESS
$oldName=$env:CID_RELAY_HOST
try{
    $env:CID_RELAY_ADDRESS=$null
    $env:CID_RELAY_HOST=$null
    if(Get-CidRelayProfile $box.FullName){throw 'Unconfigured instance is not local'}
    Assert-CidRejected {Get-CidRelayProfile $box.FullName -Required}
    [IO.File]::Copy("$root/.env.example",$path)
    if(Get-CidRelayProfile $box.FullName){throw 'Template cannot provision a real relay'}
    $valid="CID_RELAY_HOST=desktop-2.relay.company.net"+[char]10+"CID_RELAY_ADDRESS=9.9.9.9"+[char]10
    foreach($data in ($valid+$valid),($valid -replace '9\.9\.9\.9','10.1.1.1'),
            ($valid -replace 'company.net','example.org'),($valid -replace 'company.net','x;bad'),
            'CID_RELAY_ADDRESS=9.9.9.9','CID_RELAY_HOST=relay.company.net','export CID_RELAY_HOST=relay.company.net'){
        [IO.File]::WriteAllText($path,$data)
        Assert-CidRejected {Get-CidRelayProfile $box.FullName}
    }
    [IO.File]::WriteAllText($path,$valid)
    if((Get-CidRelayProfile $box.FullName -Required).Address -ne '9.9.9.9'){throw 'Valid fixture refused'}
    Assert-CidRelayPort 9.9.9.9 9.9.9.9 8443
    foreach($port in 80,443,14443,17444){
        Assert-CidRejected {Assert-CidRelayPort 9.9.9.9 9.9.9.9 $port}
        Assert-CidRelayPort 9.9.9.9 1.1.1.1 $port
    }
    $env:CID_RELAY_ADDRESS='1.1.1.1'
    Assert-CidRejected {Get-CidRelayProfile $box.FullName -Required}
    'PASS local defaults, strict domain and address validation, duplicate and override rejection'
}finally{
    $env:CID_RELAY_ADDRESS=$oldAddress
    $env:CID_RELAY_HOST=$oldName
    [IO.File]::Delete($path)
    $box.Delete($false)
}
