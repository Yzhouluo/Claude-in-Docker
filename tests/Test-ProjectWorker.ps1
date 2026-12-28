#requires -RunAsAdministrator
#requires -Version 7.4
# Only synthetic folders. Temporarily installs then removes filters before first deployment.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Projects.ps1
$log="$root\local\hostrun\project-test.log"
$user=Get-LocalUser cid_hostrun
$sid=$user.SID
if(!$user.Enabled -or $sid.Value -ne ([IO.File]::ReadAllText("$root\local\hostrun\sid")).Trim() -or (Test-Path local/hostrun/projects.json)){throw 'Requires first deployment and an active worker'}
$base='C:\Projects\cid-test-'+[guid]::NewGuid().ToString('N')
$undo=[ordered]@{}
function Invoke-Probe([string]$command,[string]$label){
    $script='$ErrorActionPreference="Stop";'+$command
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    $out=ssh.exe -F NUL -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=yes -o HostKeyAlias=cid-windows -o UserKnownHostsFile=local/hostrun/known_hosts -o IdentitiesOnly=yes -i local/hostrun/worker cid_hostrun@127.0.0.1 "powershell.exe -NoProfile -NonInteractive -OutputFormat Text -EncodedCommand $encoded" 2>&1
    if($LASTEXITCODE -or $out -notcontains 'PASS'){throw "$label $out"}
    Add-Content $log "PASS $label"
}
$applied=$false
try{
    Set-Content $log 'Start'
    Add-Type -Path windows/WorkerNetwork.cs
    $null=New-Item -Path $base -ItemType Directory
    $folder="$base\project"
    $null=New-Item -Path "$folder\sub" -ItemType Directory -Force
    $file="$folder\sub\sample"
    Set-Content $file 'ok'
    $denied="try{[IO.File]::ReadAllText('$file')|Out-Null;throw 'readable'}catch [UnauthorizedAccessException]{'PASS'}"
    Assert-CidGrantTree $folder $sid
    Set-CidProjectAcl $base $sid off $undo
    Invoke-Probe $denied 'unlisted child'
    Set-CidProjectAcl $folder $sid ro $undo
    $readonly="if((Get-Content '$file') -ne 'ok'){throw 'read'};try{[IO.File]::WriteAllText('$file','bad');throw 'writable'}catch [UnauthorizedAccessException]{'PASS'}"
    Invoke-Probe $readonly 'read only'
    Set-CidProjectAcl $folder $sid rw $undo
    Invoke-Probe "Set-Content '$folder\new.txt' test;Remove-Item -LiteralPath '$folder\new.txt';Set-Content '$file' ok;'PASS'" 'read write'
    Set-CidProjectAcl $folder $sid ro $undo
    Invoke-Probe $readonly 'downgrade'
    Set-CidProjectAcl $folder $sid off $undo
    Invoke-Probe $denied 'suspend'
    Set-CidProjectAcl $folder $sid rw $undo
    Invoke-Probe "if((Get-Content '$file') -eq 'ok'){'PASS'}" 'resume'
    Restore-CidProjectAcl $undo
    Invoke-Probe "if((Get-Content '$file') -eq 'ok'){'PASS'}" 'rollback'
    [WorkerNetwork]::Apply($sid.Value,$true)
    $applied=$true
    foreach($ip in '127.0.0.1','::1'){
        $l=[Net.Sockets.TcpListener]::new([ipaddress]$ip,0);$l.Start()
        try{
            $port=$l.LocalEndpoint.Port
            $test=[Net.Sockets.TcpClient]::new($l.LocalEndpoint.AddressFamily)
            $test.Connect([ipaddress]$ip,$port);$test.Dispose()
            $l.AcceptTcpClient().Dispose()
            Invoke-Probe ("try{[Net.Sockets.TcpClient]::new('$ip',$port).Dispose();throw 'connected'}catch [Net.Sockets.SocketException]{'PASS'}") "loopback $ip"
            if($l.Pending()){throw 'leak'}
        }finally{$l.Stop()}
    }
    Add-Content $log 'PASS test complete'
}catch{
    Add-Content $log ($_|Out-String)
    exit 1
}finally{
    if($applied){[WorkerNetwork]::Apply($sid.Value,$false)}
    if([IO.Path]::GetFullPath($base) -cmatch '^C:\\Projects\\cid-test-[0-9a-f]{32}$' -and (Test-Path -LiteralPath $base)){
        Remove-Item -LiteralPath $base -Recurse -Force
    }
    Add-Content $log 'Test finished'
}
