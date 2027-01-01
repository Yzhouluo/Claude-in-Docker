# Windows PowerShell 5.1 and pwsh. All privileged input is revalidated here.
function Get-CidProjectPolicy([string]$Dir){
    $file=Join-Path $Dir projects.json
    if(![IO.File]::Exists($file)){
        if([IO.File]::Exists("$Dir\projects.managed")){throw 'MISSING_POLICY'}
        return [pscustomobject]@{revision=0;items=@([pscustomobject]@{
            id='work';path='C:\CIDWork\code';name='code';mode='rw';enabled=$true;note=''
        });history=@()}
    }
    $p=[IO.File]::ReadAllText($file)|ConvertFrom-Json
    $work=@($p.items|Where-Object id -eq work)
    if($work.Count -ne 1 -or $work[0].path -ne 'C:\CIDWork\code' -or $work[0].mode -notin 'ro','rw' -or $work[0].enabled -isnot [bool] -or $p.revision -lt 1){throw 'INVALID_POLICY'}
    return $p
}
function Get-CidWorkMode {
    $p=Get-CidProjectPolicy "$root\local\hostrun"
    $w=$p.items|Where-Object id -eq work
    if(!$w.enabled){return 'off'}
    # Never bind a redirected default path, even after an out-of-band replacement.
    if($p.revision -or (Test-Path -LiteralPath $w.path)){
        Assert-CidProjectPath $w.path $root -Work
    }
    return $w.mode
}
function Test-CidOverlap([string]$A,[string]$B){
    return ($A+'\').StartsWith($B+'\',[StringComparison]::OrdinalIgnoreCase) -or ($B+'\').StartsWith($A+'\',[StringComparison]::OrdinalIgnoreCase)
}
function Assert-CidProjectPath([string]$Path,[string]$Install,[switch]$Work){
    if($Work){
        if($Path -ne 'C:\CIDWork\code'){throw 'DEFAULT'}
    }elseif($Path -notmatch '^[A-Z]:\\Projects\\[^\\/:*?"<>|\x00-\x1f]+$' -or $Path -match '[. ]$|~[0-9]|\[|\]'){throw 'PATH'}
    $protected=@($Install,'C:\Projects\Claude-in-Docker','C:\Projects\goldcage')
    $local=Join-Path $Install 'local\hostrun\reserved-projects.txt'
    if([IO.File]::Exists($local)){
        if((Get-Item -LiteralPath $local -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'LINK'}
        $protected+=@([IO.File]::ReadAllLines($local)|Where-Object {$_ -match '^[A-Z]:\\Projects\\[^\\]+$'})
    }
    foreach($reserved in $protected){
        if(Test-CidOverlap $Path $reserved){throw 'RESERVED'}
    }
    $disk=[IO.DriveInfo]::new($Path.Substring(0,3))
    if($disk.DriveType -ne 'Fixed' -or $disk.DriveFormat -ne 'NTFS'){throw 'PATH'}
    foreach($entry in (Split-Path -Parent $Path),$Path){
        $d=Get-Item -Force -LiteralPath $entry -ErrorAction Stop
        if(!$d.PSIsContainer -or ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $d.FullName -ne $entry){throw 'LINK'}
    }
    if([IO.File]::Exists("$Path\cid.ps1") -or [IO.Directory]::Exists("$Path\local\hostrun")){throw 'RESERVED'}
}
function Assert-CidGrantTree([string]$Path,[string]$Sid){
    $pending=[Collections.Generic.Stack[string]]::new()
    $pending.Push($Path)
    while($pending.Count){
        foreach($f in [IO.DirectoryInfo]::new($pending.Pop()).EnumerateFileSystemInfos()){
            if(($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or (!$f.PSIsContainer -and $f.LinkType -eq 'HardLink')){throw 'LINK'}
            $acl=Get-Acl -LiteralPath $f.FullName
            if($acl.AreAccessRulesProtected -or $acl.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier]).Count){throw 'CUSTOM_ACL'}
            if($f -is [IO.DirectoryInfo]){$pending.Push($f.FullName)}
        }
    }
}
function New-CidProjectPlan($Policy,$Request,[string]$Install){
    if($Request.revision -ne $Policy.revision){throw 'STALE'}
    $op=$Request.op
    $old=$Policy.items|Where-Object id -eq $Request.id
    if($op -notin 'add','edit','remove','pause','resume','init'){throw 'ACTION'}
    if($op -eq 'init'){return}
    if($op -eq 'add'){
        if($old -or $Policy.items.Count -ge 64){throw 'DUPLICATE'}
        $next=[pscustomobject]@{id=[guid]::NewGuid().ToString('N');enabled=$true}
    }else{
        if(!$old){throw 'UNKNOWN'}
        $next=$old.PSObject.Copy()
    }
    if($op -in 'add','edit'){
        if($Request.mode -notin 'ro','rw'){throw 'MODE'}
        foreach($field in 'name','note','path','mode'){
            $v=([string]$Request.$field).Trim()
            if($v -match '[\x00-\x1f\u202a-\u202e\u2066-\u2069]' -or $v.Length -gt 240 -or ($field -eq 'name' -and (!$v -or $v.Length -gt 36))){throw 'NAME'}
            $next|Add-Member -Force NoteProperty $field $v
        }
        Assert-CidProjectPath $next.path $Install -Work:($next.id -eq 'work')
        foreach($other in $Policy.items){
            if($other.id -ne $next.id -and ((Test-CidOverlap $next.path $other.path) -or $next.name -eq $other.name)){throw 'DUPLICATE'}
        }
    }
    if($op -eq 'pause'){$next.enabled=$false}
    if($op -eq 'resume'){$next.enabled=$true}
    if($op -eq 'remove'){
        if($next.id -eq 'work'){throw 'DEFAULT'}
        $next=$null
    }
    $workChange=$old.id -eq 'work' -and ($old.enabled -ne $next.enabled -or $old.mode -ne $next.mode)
    $Policy.items=@(foreach($row in $Policy.items){if($row.id -ne $old.id){$row}elseif($next){$next}})
    if(!$old){$Policy.items+=@($next)}
    return [pscustomobject]@{old=$old;next=$next;binding=$workChange}
}
function Set-CidProjectAcl([string]$Path,$User,[string]$Mode,$Undo){
    $acl=Get-Acl -LiteralPath $Path
    if(!$acl.AreAccessRulesCanonical -or $acl.GetOwner([Security.Principal.SecurityIdentifier]) -eq $User){throw 'CUSTOM_ACL'}
    $original=$acl.GetSecurityDescriptorSddlForm('Access')
    $acl.PurgeAccessRules($User)
    function Add-Rule($rights,$inherit,$propagate,$type){
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($User,$rights,$inherit,$propagate,$type))
    }
    if($Mode -eq 'off'){Add-Rule FullControl 3 0 Deny}
    else{
        Add-Rule 'Delete,ChangePermissions,TakeOwnership' 0 0 Deny
        if($Mode -eq 'ro'){
            Add-Rule 'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership' 3 0 Deny
            Add-Rule ReadAndExecute 3 0 Allow
        }elseif($Mode -eq 'rw'){
            Add-Rule 'ReadAndExecute,Write' 0 0 Allow
            Add-Rule Modify 3 2 Allow
        }else{throw 'MODE'}
    }
    if(($original -replace '^D:AI','D:') -ceq ($acl.GetSecurityDescriptorSddlForm('Access') -replace '^D:AI','D:')){return}
    if(!$Undo.Contains($Path)){$Undo[$Path]=$original}
    Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
    if(((Get-Acl -LiteralPath $Path).GetSecurityDescriptorSddlForm('Access') -replace '^D:AI','D:') -cne ($acl.GetSecurityDescriptorSddlForm('Access') -replace '^D:AI','D:')){throw 'ACL_VERIFY'}
}
function Restore-CidProjectAcl($Undo){
    $paths=@($Undo.Keys)
    foreach($path in $paths){
        $acl=Get-Acl -LiteralPath $path
        $acl.SetSecurityDescriptorSddlForm($Undo[$path],'Access')
        Set-Acl -LiteralPath $path -AclObject $acl -ErrorAction Stop
    }
}
function Invoke-CidProjectUpdate($Request,[string]$Install,[string]$Dir,$User){
    $policy=Get-CidProjectPolicy $Dir
    $change=New-CidProjectPlan $policy $Request $Install
    $sidValue=$User.SID.Value
    if(([IO.File]::ReadAllText("$Dir\sid")).Trim() -ne $sidValue -or $User.Name -ne 'cid_hostrun'){throw 'IDENTITY'}
    $undo=[ordered]@{}
    $reenable=$User.Enabled
    $committed=$false
    $file="$Dir\projects.json"
    $tmp="$file.$([guid]::NewGuid().ToString('N'))"
    if($reenable){Disable-LocalUser -SID $User.SID}
    try{
        # End sessions and outstanding handles before changing grants.
        for($i=0;$i -lt 4;$i++){
            $owned=@(Get-Process -IncludeUserName|Where-Object UserName -eq "$env:COMPUTERNAME\cid_hostrun")
            if(!$owned.Count){break}
            foreach($proc in $owned){try{$proc.Kill()}catch{}}
            Start-Sleep -Milliseconds 350
        }
        if($owned.Count){throw 'SESSION'}
        $roots=@('C:\Projects')
        $paths=@{}
        $targets=@()
        if($change.old -and $change.old.path -ne $change.next.path){$targets+=@($change.old)}
        foreach($item in $policy.items){
            Assert-CidProjectPath $item.path $Install -Work:($item.id -eq 'work')
            if($paths.ContainsKey($item.path)){throw 'DUPLICATE'}
            $paths[$item.path]=$true
            if($item.id -ne 'work'){$roots+=@(Split-Path -Parent $item.path)}
            if($item.enabled -and ($Request.op -eq 'init' -or $item.id -eq $change.next.id)){Assert-CidGrantTree $item.path $sidValue}
        }
        foreach($row in $targets){
            Assert-CidProjectPath $row.path $Install
            $row.enabled=$false
        }
        foreach($parent in ($roots|Sort-Object -Unique)){
            if(Test-Path -LiteralPath $parent){
                if((Get-Item -LiteralPath $parent -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'LINK'}
                Set-CidProjectAcl $parent $User.SID off $undo
            }
        }
        foreach($row in @($targets)+@($policy.items)){
            $access=if($row.enabled){$row.mode}else{'off'}
            Set-CidProjectAcl $row.path $User.SID $access $undo
        }
        if(!('WorkerNetwork' -as [type])){Add-Type -Path "$Install\windows\WorkerNetwork.cs"}
        if([IO.File]::Exists("$Dir\jumps.json")){
            . "$Install\windows\JumpHosts.ps1"
            $jumpPolicy=Get-CidJumps $Dir
            Set-CidJumpNetwork $jumpPolicy $sidValue
        }else{[WorkerNetwork]::Apply($sidValue,$true)}
        $policy.revision++
        $entry=[ordered]@{time=[DateTime]::Now.ToString('yyyy-MM-dd HH:mm');op=$Request.op;path=$change.next.path;before=$change.old.path;mode=$change.next.mode}
        $policy.history=@(@($entry)+@($policy.history)|Select-Object -First 100)
        $backup=Join-Path $Dir "policy-$($policy.revision)-$([guid]::NewGuid().ToString('N')).json"
        $snapshot=[ordered]@{sid=$sidValue;acl=$undo;policy=$(if(Test-Path -LiteralPath $file){[IO.File]::ReadAllText($file)})}
        [IO.File]::WriteAllText($backup,($snapshot|ConvertTo-Json -Depth 8))
        [IO.File]::WriteAllText($tmp,($policy|ConvertTo-Json -Depth 8))
        if([IO.File]::Exists($file)){[IO.File]::Replace($tmp,$file,"$backup.previous")}else{[IO.File]::Move($tmp,$file)}
        $committed=$true
        [IO.File]::WriteAllText("$Dir\projects.managed",$sidValue)
    }catch{
        if($committed){$reenable=$false;throw}
        try{Restore-CidProjectAcl $undo}catch{$reenable=$false;throw 'RECOVERY'}
        throw
    }finally{
        if($reenable){Enable-LocalUser -SID $User.SID}
    }
}
