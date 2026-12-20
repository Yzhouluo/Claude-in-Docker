#requires -Version 7.4
# Pass only an independent random login key via stdin to a verified local container ID.
function Invoke-CidRingCommand([string]$Id,[string]$Mode,[byte[]]$Bytes){
    if($Id -cnotmatch '^[0-9a-f]{64}$' -or $Mode -notin 'status','empty','locked'){throw 'Invalid keyring target'}
    $p=[Diagnostics.ProcessStartInfo]::new((Get-Command docker.exe).Source)
    $p.UseShellExecute=$false;$p.CreateNoWindow=$true
    $p.RedirectStandardInput=$p.RedirectStandardOutput=$p.RedirectStandardError=$true
    $script=[IO.File]::ReadAllText("$PSScriptRoot/keyring.py").Replace([string][char]13,'')
    foreach($item in @('--context','desktop-linux','exec','-i','--user','1000:1000','-e','XDG_RUNTIME_DIR=/tmp/cid-session','-e','DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus','-e','GNOME_KEYRING_CONTROL=/tmp/cid-session/keyring',$Id,'/usr/bin/python3','-I','-c',$script,$Mode)){$p.ArgumentList.Add($item)}
    $job=[Diagnostics.Process]::Start($p)
    try{
        $read=$job.StandardOutput.ReadToEndAsync();$err=$job.StandardError.ReadToEndAsync()
        if($Bytes){$job.StandardInput.BaseStream.Write($Bytes,0,$Bytes.Length)}
        $job.StandardInput.Close()
        if(!$job.WaitForExit(17000)){$job.Kill();throw 'Keyring timeout'}
        if($job.ExitCode){throw 'Unable to query GNOME login keyring'}
        $read.Result.Trim()
    }finally{$job.Dispose()}
}
function Sync-CidKeyring([string]$Id,[string]$Dir,[switch]$Enroll){
    $file="$Dir/keyring.dpapi"
    $flag="$Dir/keyring.auto"
    if(!$Enroll -and !(Test-Path -LiteralPath $flag)){return 'manual'}
    foreach($path in $Dir,$file,$flag,"$Dir/machine-id"){
        if((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected keyring link'}
    }
    $machine=[IO.File]::ReadAllText("$Dir/machine-id").Trim()
    if($machine -cnotmatch '^[a-f0-9]{32}$'){throw 'Invalid installation'}
    if($Dir -eq "$root/local/secrets"){
        Assert-CidReady
        $image=Get-CidExpectedDesktopImage
        if(!$image -or (docker inspect --format '{{.Image}}' $Id) -cne $image){throw 'Desktop image mismatch'}
        if((docker exec --user 1000:1000 $Id /usr/bin/cat /etc/machine-id) -cne $machine){throw 'Unexpected machine identity'}
    }
    $entropy=[Text.Encoding]::ASCII.GetBytes('CID-keyring-v1|'+$machine)
    $scope=[Security.Cryptography.DataProtectionScope]::CurrentUser
    $state=Invoke-CidRingCommand $Id status
    if($state -notin 'open','empty','locked'){throw 'Keyring already configured or busy'}
    $bytes=$null
    try{
        if(![IO.File]::Exists($file)){
            if(!$Enroll -or $state -ne 'empty' -or [IO.File]::Exists($flag)){throw 'Manual keyring present or local key missing'}
            $bytes=[Text.Encoding]::ASCII.GetBytes((New-CidRandomHex 32))
            $blob=[Security.Cryptography.ProtectedData]::Protect($bytes,$entropy,$scope)
            Write-CidAtomic $file ([Convert]::ToBase64String($blob))
            [Array]::Clear($bytes)
        }
        $blob=[Convert]::FromBase64String([IO.File]::ReadAllText($file))
        $bytes=[Security.Cryptography.ProtectedData]::Unprotect($blob,$entropy,$scope)
        if($bytes.Length -ne 64){throw 'Invalid key material'}
        if($state -ne 'open'){
            if($state -eq 'empty' -and !$Enroll){throw 'Missing login keyring'}
            if((Invoke-CidRingCommand $Id $state $bytes) -ne 'open'){throw 'Unlock failed'}
        }
        if($Enroll){Write-CidAtomic $flag '1'}
        'open'
    }finally{if($bytes){[Array]::Clear($bytes)}}
}
