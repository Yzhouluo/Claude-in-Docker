#requires -RunAsAdministrator
#requires -Version 5.1
param([ValidateSet('test','pair','revoke')][string]$Action='test',[switch]$ProtectExistingGoldCage,
      [Parameter(Mandatory)][ValidatePattern('^S-1-5-21-[0-9-]+$')][string]$OwnerSid)
$ErrorActionPreference='Stop'
$account='cid_hostrun'
$root=Split-Path -Parent $PSScriptRoot
if(!(Test-Path -LiteralPath "$root\cid.ps1" -PathType Leaf) -or !(Test-Path -LiteralPath "$root\local\secrets" -PathType Container)){throw 'Unexpected installation'}
foreach($p in $root,"$root\windows","$root\local","$root\local\secrets"){
    if((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked installation path refused'}
}
$prior='C:\Projects\goldcage'
$work='C:\CIDWork'
$rule='CID-Worker-DenyOutbound'
$dir=Join-Path $root 'local\hostrun'
$log=Join-Path $dir worker.log
if($root -notmatch '^[a-z]:\\[^\\]+\\[^\\]+' -or $root.StartsWith($work+'\',[StringComparison]::OrdinalIgnoreCase) -or $root -eq $work){throw 'Use a dedicated installation directory outside the work directory'}
function Add-CidRecord([string]$Text){Add-Content -LiteralPath $log -Value $Text -Encoding UTF8}
function Set-CidAcl([string[]]$Argv) {
 & "$env:SystemRoot\System32\icacls.exe" @Argv | Out-Null
 if($LASTEXITCODE){throw "Failed to set access for $($Argv[0])"}
}
function Get-CidOwnedProcesses([string]$Sid) {
 foreach($p in Get-CimInstance -Class Win32_Process){
   if($p.ProcessId -lt 8){continue}
   try{$o=Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid -ErrorAction Stop}catch{continue}
   if($o.Sid -eq $Sid){$p}
 }
}
function Disable-CidWorker {
 if(!$script:sid){return}
 Disable-LocalUser -SID $script:sid
 if($script:keys -and (Test-Path -LiteralPath $script:keys)){
    $f=Get-Item -Force -LiteralPath $script:keys
    if(($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or ($f.Directory.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Refusing to change reparse point'}
    [IO.File]::WriteAllText($script:keys,"",[Text.Encoding]::ASCII)
 }
 foreach($p in Get-CidOwnedProcesses $script:sid){
   try{
     $owner=Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid
     if($owner.Sid -eq $script:sid){Invoke-CimMethod -InputObject $p -MethodName Terminate | Out-Null}
   }catch{}
 }
 if(Get-CidOwnedProcesses $script:sid){throw 'Worker process still running'}
 if((Get-LocalUser -SID $script:sid).Enabled){throw 'Account still enabled'}
 Add-CidRecord 'REVOKED'
}
$script:sid=$null
$script:keys=$null
try{
 $marker=Join-Path $dir 'sid'
 $created=$false
 $u=Get-LocalUser -Name $account -ErrorAction SilentlyContinue
 if(!$u){
   if($Action -eq 'revoke'){throw 'No such CID worker'}
   if((Test-Path $work) -or (Test-Path $marker) -or (Test-Path "C:\Users\$account") -or (Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue)){throw 'Worker name or path conflict'}
   if((Get-Service sshd).Status -ne 'Running'){throw 'Windows OpenSSH is stopped'}
   $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
   $buf=New-Object byte[] 48
   $rng.GetBytes($buf)
   $pw=ConvertTo-SecureString ('Z9!q'+[Convert]::ToBase64String($buf)) -AsPlainText -Force
   $u=New-LocalUser -Name $account -Password $pw -PasswordNeverExpires -UserMayNotChangePassword -Disabled -Description 'CID isolated local OpenSSH worker'
   $script:sid=$u.SID.Value
   $script:sid | Set-Content -LiteralPath $marker -Encoding ascii
   $created=$true
   Add-CidRecord 'DISABLED NEW IDENTITY'
 }else{
   if(!(Test-Path $marker) -or (Get-Content $marker -Raw).Trim() -ne $u.SID.Value){throw 'Unmanaged identity; refusing changes'}
   $script:sid=$u.SID.Value
 }
 $profilePath="C:\Users\$account"
 $ssh=Join-Path $profilePath .ssh
 $script:keys=Join-Path $ssh authorized_keys
 if($Action -eq 'revoke'){Disable-CidWorker;exit 0}
 if((Get-LocalUser -SID $sid).Enabled){throw 'Worker already enabled'}
 $relay=Get-Service CIDRelay -ErrorAction SilentlyContinue
 if($relay){
    . "$PSScriptRoot\SharedAccess.ps1"
    Assert-CidSharedCredentials $root -Installed
 }
 if($relay.Status -ne 'Running' -and (Get-NetTCPConnection -State Listen -LocalPort 13443 -ErrorAction SilentlyContinue)){throw 'Unexpected listener'}
 if(!(Get-LocalGroupMember -SID 'S-1-5-32-545'|Where-Object {$_.SID.Value -eq $sid})){Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $u}
 if(Get-LocalGroupMember -SID 'S-1-5-32-544'|Where-Object {$_.SID.Value -eq $sid}){throw 'Admin membership forbidden'}
 if(!(Test-Path $profilePath)){
   Add-Type -TypeDefinition @"
using System.Text;
using System.Runtime.InteropServices;
public static class CidProfile {
  [DllImport("userenv.dll",CharSet=CharSet.Unicode, ExactSpelling=true)]
  public static extern int CreateProfile(string sid,string user,StringBuilder path,uint size);
}
"@
   $path=New-Object Text.StringBuilder 260
   $hr=[CidProfile]::CreateProfile($sid,$account,$path,260)
   if($hr -ne 0 -and !(Test-Path -LiteralPath $profilePath)){
       Add-CidRecord 'Using standard Windows profile loading'
       $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
       $tmpBytes=New-Object byte[] 48
       $rng.GetBytes($tmpBytes)
       $newSecret=ConvertTo-SecureString ('Ci9#'+[Convert]::ToBase64String($tmpBytes)) -AsPlainText -Force
       Set-LocalUser -Name $account -Password $newSecret
       $credential=New-Object Management.Automation.PSCredential ("$env:COMPUTERNAME\$account",$newSecret)
       try{
        Enable-LocalUser -SID $sid
        $run=Start-Process -WindowStyle Hidden -Wait -PassThru -Credential $credential -LoadUserProfile -WorkingDirectory "$env:SystemRoot\System32" -FilePath "$env:SystemRoot\System32\whoami.exe"
        if($run.ExitCode -ne 0){throw 'Windows profile test failed'}
       }finally{Disable-LocalUser -SID $sid}
   }
   if(!(Test-Path $profilePath)){throw "Profile directory not created ($hr)"}
   if((Get-ItemPropertyValue "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" ProfileImagePath) -ne $profilePath){throw 'Unexpected worker profile location'}
 }
 foreach($path in @($profilePath,$ssh,$work,"$work\code",$prior)){
   if((Test-Path $path) -and ((Get-Item $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Refusing to follow reparse point'}
 }
 if(!(Test-Path $work)){New-Item -Path $work -ItemType Directory|Out-Null}
 Set-CidAcl @($work,'/inheritance:r','/grant:r','*S-1-5-18:(OI)(CI)F','*S-1-5-32-544:(OI)(CI)F',("*"+$OwnerSid+':(OI)(CI)F'),("*"+$sid+':RX'))
 if(!(Test-Path "$work\code")){New-Item -Path "$work\code" -ItemType Directory|Out-Null}
 . "$PSScriptRoot\Projects.ps1"
 $projects=Get-CidProjectPolicy $dir
 Invoke-CidProjectUpdate ([pscustomobject]@{op='init';revision=$projects.revision}) $root $dir (Get-LocalUser -SID $sid)
 # Keep the existing GoldCage deny ACE. On other installations refuse
 # pairing if the previous deployment would be exposed. Never grant access.
 function Test-CidWorkerDeny([string]$Path){
    $rules=(Get-Acl -LiteralPath $Path).GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier])
    $blocked=@($rules|Where-Object {$_.IdentityReference.Value -eq $sid -and $_.AccessControlType -eq 'Deny' -and
        $_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::ReadData -and [int]$_.InheritanceFlags -eq 3 -and [int]$_.PropagationFlags -eq 0})
    return $blocked.Count -gt 0
 }
 if(!(Test-CidWorkerDeny $root)){
    Set-CidAcl @($root,'/deny',("*"+$sid+':(OI)(CI)F'))
    if(!(Test-CidWorkerDeny $root)){throw 'CID directory is not protected'}
 }
 if(Test-Path -LiteralPath $prior){
   $deny=(Get-Acl -LiteralPath $prior).GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier]) | Where-Object {$_.IdentityReference.Value -eq $sid -and $_.AccessControlType -eq 'Deny'}
   if(!$deny -and !$ProtectExistingGoldCage){throw 'GoldCage present. Its worker isolation must be confirmed before pairing; the worker remains disabled.'}
   if(!$deny){Set-CidAcl @($prior,'/deny',("*"+$sid+':(OI)(CI)F'))}
   if(!(Test-CidWorkerDeny $prior)){throw 'GoldCage isolation could not be verified; refusing to enable worker'}
 }
 if(!(Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue)){
  New-NetFirewallRule -Name $rule -DisplayName 'CID - block worker outbound' -Profile Any -Direction Outbound -Action Block -LocalUser "D:(A;;CC;;;$sid)" -Enabled True|Out-Null
 }
 $active=Get-NetFirewallRule -Name $rule -PolicyStore ActiveStore
 if($active.Action -ne 'Block' -or $active.Enabled -ne 'True' -or $active.Direction -ne 'Outbound'){throw 'Worker firewall not active'}
 if(!(Test-Path $ssh)){New-Item -Path $ssh -ItemType Directory|Out-Null}
 Set-CidAcl @($ssh,'/inheritance:r','/grant:r','*S-1-5-18:(OI)(CI)F','*S-1-5-32-544:(OI)(CI)F',("*"+$sid+':(OI)(CI)RX'))
 Set-CidAcl @($ssh,'/setowner','*S-1-5-32-544')
 $pub=(Get-Content -LiteralPath "$dir\worker.pub" -Raw).Trim().Split(' ')
 if($pub[0] -ne 'ssh-ed25519' -or $pub[1] -cnotmatch '^AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43}$'){throw 'Invalid client key'}
 if((Test-Path $keys) -and ((Get-Item $keys -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected key link'}
 $keyLine='from="127.0.0.1",restrict,pty ssh-ed25519 '+$pub[1]+' cid-worker'
 [IO.File]::WriteAllText($keys,$keyLine+[char]10,[Text.Encoding]::ASCII)
 Set-CidAcl @($keys,'/inheritance:r','/grant:r','*S-1-5-18:F','*S-1-5-32-544:F',("*"+$sid+':R'))
 Set-CidAcl @($keys,'/setowner','*S-1-5-32-544')
 $hostPub=(Get-Content -LiteralPath "$env:ProgramData\ssh\ssh_host_ed25519_key.pub" -Raw).Trim().Split(' ')
 if($hostPub[0] -ne 'ssh-ed25519' -or $hostPub[1] -notmatch '^[A-Za-z0-9+/]{68}$'){throw 'Missing host key'}
 [IO.File]::WriteAllText("$dir\known_hosts","cid-windows ssh-ed25519 "+$hostPub[1]+[char]10,[Text.Encoding]::ASCII)
 Enable-LocalUser -SID $sid
 Add-CidRecord 'READY'
 if($Action -eq 'test'){
  $until=[DateTime]::UtcNow.AddMinutes(12)
  do {Start-Sleep 2} until ((Test-Path -LiteralPath "$dir\finish.test") -or [DateTime]::UtcNow -ge $until)
  Disable-CidWorker
 }
}catch{
 Add-CidRecord ("FAILED line "+$_.InvocationInfo.ScriptLineNumber+" "+$_.Exception.Message)
 if($sid){Disable-LocalUser -SID $sid -ErrorAction SilentlyContinue}
 exit 1
}
