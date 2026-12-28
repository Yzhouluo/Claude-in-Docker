#requires -Version 7.4
# Use a fresh pwsh process. Real SSH + NTFS. No changes to live policy, WFP or account.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Projects.ps1
$worker=Get-LocalUser cid_hostrun
if(!$worker.Enabled -or !(Test-Path local/hostrun/projects.managed)){throw 'Apply worker policy first'}
$testUser=[pscustomobject]@{Enabled=$false;SID=$worker.SID;Name=$worker.Name}
function Get-Process {}
Add-Type 'public static class WorkerNetwork {public static void Apply(string u,bool v){}}'
$aclBody=(Get-Command Set-CidProjectAcl).ScriptBlock
function Set-CidProjectAcl($Path,$User,$Mode,$Undo){
    if($Path -in 'C:\Projects','C:\CIDWork\code'){return}
    if($Path -notin $pathsUnderTest){throw 'Wrong scope'}
    & $aclBody $Path $User $Mode $Undo
}
$tag='cid-sample-'+[guid]::NewGuid().ToString('N')
$base="C:\Projects\$tag"
$pathsUnderTest=@($base,"$base-other")
$dir="$root\local\qa\$tag"
$null=New-Item -ItemType Directory -Path $dir
Copy-Item local/hostrun/sid $dir
function Verify-Access($folder,$mode){
    $cmd='try{[IO.File]::ReadAllText("FOLDER\sample")|Out-Null;try{[IO.File]::WriteAllText("FOLDER\sample","ok");"rw"}catch [UnauthorizedAccessException]{"ro"}}catch [UnauthorizedAccessException]{"off"}'
    $arg=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd.Replace("FOLDER",$folder)))
    $result=ssh.exe -F NUL -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=yes -o HostKeyAlias=cid-windows -o UserKnownHostsFile=local/hostrun/known_hosts -o IdentitiesOnly=yes -i local/hostrun/worker cid_hostrun@127.0.0.1 "powershell.exe -NoProfile -OutputFormat Text -EncodedCommand $arg" 2>$null
    if($LASTEXITCODE -or $result -ne $mode){throw "Expected $mode, saw $result"}
}
try{
    foreach($path in $pathsUnderTest){
        $null=New-Item -ItemType Directory -Path $path
        Set-Content "$path\sample" ok
    }
    Verify-Access $base off
    $r=[pscustomobject]@{op='add';name='项目';mode='ro';path=$base;note='临时测试';revision=0;id=$null}
    foreach($line in 'add ro','edit rw','pause off','resume rw','edit ro','move ro','remove off'){
        $r.op,$expect=$line.Split(' ')
        if($expect -ne 'off'){$r.mode=$expect}
        if($r.op -eq 'move'){$r.op='edit';$r.path="$base-other"}
        Invoke-CidProjectUpdate $r $root $dir $testUser
        $p=Get-CidProjectPolicy $dir
        $r.revision++
        if($p.revision -ne $r.revision -or $p.history.Count -ne $r.revision){throw 'history'}
        $r.id=($p.items|Where-Object id -ne 'work').id
        Verify-Access $r.path $expect
        if($r.path -ne $base){Verify-Access $base off}
        "PASS $line"
    }
    if($p.items.Count -ne 1 -or !(Test-Path "$base-other\sample")){throw 'removal'}
}finally{
    foreach($d in $dir,$base,"$base-other"){
        if([IO.Path]::GetFullPath($d) -cmatch '^C:\\Projects\\(Claude-in-Docker\\local\\qa\\)?cid-sample-[0-9a-f]{32}(-other)?$' -and (Test-Path -LiteralPath $d)){
            Remove-Item -LiteralPath $d -Force -Recurse
        }
    }
}
