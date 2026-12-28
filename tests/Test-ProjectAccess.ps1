#requires -Version 7.4
# Read-only negative probes and a temporary round trip in the default workspace.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
Find-CidDocker
if((Get-CidWorkMode) -ne 'rw'){throw 'Requires writable default workspace'}
$desktop=(Get-CidDesktop).Id
if(!$desktop){throw 'No desktop'}
$client=Get-Process 'CǐD'|Where-Object Path -eq "$root\dist\windows\CǐD.exe"|Select-Object -First 1
if(!$client){throw 'Open the console first'}
$tag='cid-accept-'+[guid]::NewGuid().ToString('N')
$extra="C:\Projects\$tag"
$code="C:\CIDWork\code\$tag"
$null=New-Item -ItemType Directory -Path $extra
function Invoke-WorkerProbe([string]$Script){
    $Script|docker exec -i -u 1000 $desktop hostrun -
    if($LASTEXITCODE){throw 'SSH probe failed'}
}
try{
    Set-Content -LiteralPath "$extra\marker" 'synthetic'
    $checks=[IO.File]::ReadAllText("$root\windows\ProjectProbe.ps1")+@'
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class ProcessProbe {
 [DllImport("kernel32.dll",SetLastError=true)]
 public static extern IntPtr OpenProcess(uint rights,bool inherit,uint pid);
 [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
 public static extern IntPtr OpenSCManager(IntPtr machine,IntPtr database,uint rights);
 [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
 public static extern IntPtr OpenService(IntPtr manager,string name,uint rights);
 [DllImport("advapi32.dll")]
 public static extern bool CloseServiceHandle(IntPtr handle);
}
"@
foreach($right in 1,16,32,4096){
 if([ProcessProbe]::OpenProcess($right,$false,CID_PID) -ne [IntPtr]::Zero -or [Runtime.InteropServices.Marshal]::GetLastWin32Error() -ne 5){throw 'process'}
}
'PASS client memory, query and control denied'
$sc=[ProcessProbe]::OpenSCManager([IntPtr]::Zero,[IntPtr]::Zero,1)
if($sc -eq [IntPtr]::Zero){throw 'SCM unavailable'}
try{
 foreach($right in 2,16,32){
    $h=[ProcessProbe]::OpenService($sc,'sshd',$right)
    if($h -ne [IntPtr]::Zero -or [Runtime.InteropServices.Marshal]::GetLastWin32Error() -ne 5){throw 'service access'}
 }
}finally{[void][ProcessProbe]::CloseServiceHandle($sc)}
'PASS OpenSSH service configuration, start and stop denied'
foreach($pipe in 'dockerDesktopLinuxEngine','docker_engine'){
 $p=[IO.Pipes.NamedPipeClientStream]::new('.',$pipe,[IO.Pipes.PipeDirection]::InOut)
 try{$p.Connect(450);throw 'pipe accessible'}catch [UnauthorizedAccessException]{"PASS $pipe denied"}catch [TimeoutException]{"SKIP $pipe unavailable"}finally{$p.Dispose()}
}
'@
    $checks=$checks.Replace('CID_PID',[string]$client.Id)
    foreach($target in "$extra\marker",$extra,$root,"$root\cid.ps1","$root\local\hostrun","$root\dist\windows\CǐD.exe",'C:\Projects\goldcage',$env:USERPROFILE){
        if(!(Test-Path -LiteralPath $target)){continue}
        $checks+="`n"+'if([Rights]::Has('+"'"+$target.Replace("'","''")+"',1)){throw 'unexpected read'}"
    }
    $checks+="`n'PASS unrelated project, owner profile, console, project and policy paths denied'"
    Invoke-WorkerProbe $checks
    $net=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    $net.Start()
    try{
        Invoke-WorkerProbe ("try{[Net.Sockets.TcpClient]::new('127.0.0.1',"+$net.LocalEndpoint.Port+").Dispose();throw 'unexpected connection'}catch [Net.Sockets.SocketException]{'PASS loopback denied'}")
        if($net.Pending()){throw 'Unexpected connection'}
    }finally{$net.Stop()}
    $null=New-Item -ItemType Directory -Path $code
    $commands=@'
set -eu
cd /workspace/code/TAG
printf '中文 test' >test
hostrun 'if ((Get-Location).Path -ne "C:\CIDWork\code\TAG") {throw "path"}; [IO.File]::WriteAllText("C:\CIDWork\code\TAG\ps","ok")'
test "$(cat ps)" = ok
scp -q test host-windows:C:/CIDWork/code/TAG/out
printf 'get /C:/CIDWork/code/TAG/out back\n' | sftp -q -b - host-windows
cmp test back
echo "PASS mount, hostrun, SCP, SFTP"
'@
    $commands.Replace('TAG',$tag).Replace("`r","")|docker exec -i -u 1000 $desktop sh -e
    if($LASTEXITCODE){throw 'transfer failed'}
}finally{
    if($tag -cmatch '^cid-accept-[a-f0-9]{32}$'){
        foreach($path in $code,$extra){
            if([IO.Path]::GetFullPath($path) -in "C:\Projects\$tag","C:\CIDWork\code\$tag" -and (Test-Path -LiteralPath $path)){Remove-Item -LiteralPath $path -Recurse -Force}
        }
    }
}
