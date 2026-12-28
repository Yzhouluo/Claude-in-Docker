#requires -RunAsAdministrator
#requires -Version 7.4
param([Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{32}$')][string]$Ticket)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$dir="$root\local\hostrun"
Set-Location -LiteralPath $root
foreach($path in $root,"$root\local",$dir,"$dir\$Ticket.request"){
    if((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'LINK'}
}
. "$PSScriptRoot/Projects.ps1"
try{
    $request=[IO.File]::ReadAllText("$dir\$Ticket.request")|ConvertFrom-Json
    if($request.owner -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value){throw 'IDENTITY'}
    Invoke-CidProjectUpdate $request $root $dir (Get-LocalUser cid_hostrun)
    $result='OK'
}catch{
    $result=$_.Exception.Message
    [IO.File]::AppendAllText("$dir\project-errors.log",($_|Out-String)+$_.ScriptStackTrace+[Environment]::NewLine)
}
[IO.File]::WriteAllText("$dir\$Ticket.result",$result)
