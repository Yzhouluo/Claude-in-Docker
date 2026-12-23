#requires -Version 7
param([ValidateSet('test','pair','revoke')][string]$Action='test',[switch]$ProtectExistingGoldCage)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$dir=Join-Path $root 'local/hostrun'
[IO.Directory]::CreateDirectory($dir) | Out-Null
if($Action -ne 'revoke'){
    if((Get-Service CIDRelay -ErrorAction SilentlyContinue).Status -eq 'Running'){
        . "$PSScriptRoot/SharedAccess.ps1"
        Assert-CidSharedCredentials $root
    }elseif(Get-NetTCPConnection -State Listen -LocalPort 13443 -ErrorAction SilentlyContinue){throw 'Unexpected listener'}
    if($Action -eq 'test' -and (Test-Path "$dir\finish.test")){Move-Item -LiteralPath "$dir\finish.test" -Destination "$dir\completed-$([guid]::NewGuid().ToString('N'))"}
    if(Test-Path "$dir\worker"){
        if((Get-LocalUser -Name cid_hostrun -ErrorAction SilentlyContinue).Enabled){throw 'Revoke current key first'}
        Move-Item -LiteralPath "$dir\worker" -Destination "$dir\retired-$([guid]::NewGuid().ToString('N'))"
        if(Test-Path "$dir\worker.pub"){Move-Item -LiteralPath "$dir\worker.pub" -Destination "$dir\pub-$([guid]::NewGuid().ToString('N'))"}
    }
    ssh-keygen.exe -q -t ed25519 -N '' -f "$dir\worker" -C 'cid-worker'
    if($LASTEXITCODE){throw 'Could not generate SSH key'}
}
$id=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$log=Join-Path $dir worker.log
[IO.File]::WriteAllText($log,"Preparing $Action"+[char]10)
$argsForAdmin=@('-NoProfile','-NonInteractive','-File',('"'+$root+'\windows\Worker-Admin.ps1"'),'-Action',$Action,'-OwnerSid',$id)
if($ProtectExistingGoldCage){$argsForAdmin+='-ProtectExistingGoldCage'}
$process=Start-Process -WindowStyle Hidden -Verb RunAs -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $argsForAdmin -PassThru
$ready=if($Action -eq 'revoke'){'REVOKED'}else{'READY'}
for($i=0;$i -lt 300;$i++){
    $lines=Get-Content -LiteralPath $log
    if($lines -contains $ready){$lines;return}
    if($process.HasExited -or ($lines -like 'FAILED*')){break}
    Start-Sleep -Seconds 1
}
Get-Content -LiteralPath $log
throw 'Worker was not prepared. Check worker.log and the UAC prompt.'
