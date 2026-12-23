#requires -RunAsAdministrator
#requires -Version 5.1
param([Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSHA256,
      [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedBackendSHA256)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(!(Test-Path -LiteralPath "$root\cid.ps1" -PathType Leaf) -or !(Test-Path -LiteralPath "$root\local\secrets" -PathType Container)){throw 'Unexpected installation'}
foreach($p in $root,"$root\windows","$root\local","$root\local\secrets"){
    if((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked installation path refused'}
}
$src="$root\local\relay\windows\cid-relay.exe"
$dest='C:\ProgramData\CIDRelay'
$exe="$dest\cid-relay.exe"
$service=Get-CimInstance Win32_Service -Filter "Name='CIDRelay'"
if(!$service -or $service.PathName -ne $exe -or $service.StartName -ne 'NT AUTHORITY\LocalService' -or $service.State -ne 'Running'){throw 'Unexpected service identity'}
if((Get-LocalUser -Name cid_hostrun -ErrorAction SilentlyContinue).Enabled){. "$PSScriptRoot\SharedAccess.ps1";Assert-CidSharedCredentials $root -Installed}
foreach($path in $dest,$src,$exe){
    if((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Link refused'}
}
function Get-CidHash([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash}
if((Get-CidHash $src) -ne $ExpectedSHA256){throw 'Staged executable changed'}
$old=Get-CidHash $exe
$backend="$dest\relay-backend"
$rotate=$false
if($ExpectedBackendSHA256){
    $sourceKey="$root\local\secrets\relay-backend"
    foreach($path in $backend,$sourceKey){
        $info=Get-Item -LiteralPath $path -Force
        if($info.Length -gt 128 -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected service key file'}
    }
    $newKey=[IO.File]::ReadAllText($sourceKey)
    if($newKey -cnotmatch '\A[a-f0-9]{64}\z' -or (Get-CidHash $sourceKey) -ne $ExpectedBackendSHA256){throw 'Invalid service credential'}
    $saved=[IO.File]::ReadAllBytes($backend)
    $rotate=(Get-CidHash $backend) -ne $ExpectedBackendSHA256
}
if($old -eq $ExpectedSHA256 -and !$rotate){exit 0}
$stage=Join-Path $dest ('stage-'+[guid]::NewGuid().ToString('N')+'.exe')
$swap=Join-Path $dest ('rollback-'+[guid]::NewGuid().ToString('N')+'.exe')
$backup=Join-Path $dest ("previous-"+$old+".exe")
Copy-Item -LiteralPath $src -Destination $stage
if((Get-CidHash $stage) -ne $ExpectedSHA256){throw 'Staging failed'}
if(!(Test-Path -LiteralPath $backup)){Copy-Item -LiteralPath $exe -Destination $backup}
if((Get-CidHash $backup) -ne $old){throw 'Release backup mismatch'}
function Stop-CidRelay {
    Stop-Service CIDRelay
    (Get-Service CIDRelay).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(25))
}
function Start-CidRelay {
    Start-Service CIDRelay
    (Get-Service CIDRelay).WaitForStatus('Running',[TimeSpan]::FromSeconds(25))
    for($i=0;$i -lt 20;$i++){
        $s=Get-CimInstance Win32_Service -Filter "Name='CIDRelay'"
        if($s.State -ne 'Running'){throw 'Unexpected relay exit'}
        $ports=@(Get-NetTCPConnection -State Listen -LocalAddress '127.0.0.1' -LocalPort 13443,13480 -ErrorAction SilentlyContinue|Where-Object {$_.OwningProcess -eq $s.ProcessId})
        if($ports.Count -eq 2){return}
        Start-Sleep 1
    }
    throw 'Local service listeners not ready'
}
Stop-CidRelay
try{
 [IO.File]::Replace($stage,$exe,$swap)
 if((Get-CidHash $exe) -ne $ExpectedSHA256){throw 'Bad installation'}
 if($rotate){
   [IO.File]::WriteAllText($backend,$newKey,[Text.UTF8Encoding]::new($false))
   if((Get-CidHash $backend) -ne $ExpectedBackendSHA256){throw 'Credential mismatch'}
 }
 Start-CidRelay
}catch{
 if((Get-Service CIDRelay).Status -ne 'Stopped'){Stop-CidRelay}
 if($rotate){[IO.File]::WriteAllBytes($backend,$saved)}
 if((Get-CidHash $exe) -ne $old){Copy-Item -LiteralPath $backup -Destination $exe -Force}
 if((Get-CidHash $exe) -eq $old){Start-CidRelay}
 exit 1
}finally{
 if([IO.File]::Exists($stage)){[IO.File]::Delete($stage)}
 if([IO.File]::Exists($swap) -and (Get-CidHash $backup) -eq $old){[IO.File]::Delete($swap)}
}
