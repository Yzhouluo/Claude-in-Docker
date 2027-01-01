# Keep endpoint grants separate from filesystem grants. Never accept wildcards,
# DNS aliases, key material or shell arguments from the desktop.
function Get-CidJumps($Dir){
    $file="$Dir\jumps.json"
    if(![IO.File]::Exists($file)){return [pscustomobject]@{revision=0;items=@()}}
    if((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'LINK'}
    $p=[IO.File]::ReadAllText($file)|ConvertFrom-Json
    if(!$p -or $p.revision -lt 1 -or $p.items -isnot [array] -or $p.items.Count -gt 32){throw 'POLICY'}
    foreach($h in $p.items){
        Assert-CidJump $h
        if($h.id -cnotmatch '^[a-f0-9]{32}\z' -or $h.enabled -isnot [bool] -or $h.key -cnotmatch '^(ssh-ed25519|ecdsa-sha2-nistp256|ssh-rsa) [A-Za-z0-9+/]{40,2048}={0,2}\z'){throw 'POLICY'}
    }
    return $p
}
function Assert-CidJump($Row){
    if($Row.ip -isnot [string] -or $Row.ip -cnotmatch '^\d{1,3}(\.\d{1,3}){3}\z' -or
       $Row.user -isnot [string] -or $Row.user -cnotmatch '^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}\z' -or
       "$($Row.port)" -notmatch '^[1-9][0-9]{0,4}\z' -or [int]$Row.port -gt 65535){throw 'INPUT'}
    $ip=$null
    if(![ipaddress]::TryParse($Row.ip,[ref]$ip) -or $ip.ToString() -cne $Row.ip){throw 'INPUT'}
    $b=$ip.GetAddressBytes()
    if($b[0] -in 0,127 -or $b[0] -ge 224 -or ($b[0] -eq 169 -and $b[1] -eq 254) -or
       $Row.ip -in '192.168.65.254','192.168.65.1','168.63.129.16' -or $b[3] -eq 255){throw 'RESERVED'}
}
function Get-CidHostLabel($Row){
    if([int]$Row.port -eq 22){return $Row.ip}
    return "[$($Row.ip)]:$($Row.port)"
}
function Get-CidJumpKey($Row){
    $label=Get-CidHostLabel $Row
    $store="$HOME\.ssh\known_hosts"
    if(!(Test-Path -LiteralPath $store -PathType Leaf)){throw 'TRUST'}
    $lines=@(& "$env:WINDIR\System32\OpenSSH\ssh-keygen.exe" -F $label -f $store 2>$null)
    if($LASTEXITCODE -ne 0){throw 'TRUST'}
    Select-CidJumpKey $label $lines
}
function Select-CidJumpKey($Label,$Lines){
    # ssh-keygen -F has already matched the hashed entries. Do not import
    # wildcard host records or silently pick among conflicting keys.
    if($Lines -match '^@revoked\s'){throw 'TRUST'}
    foreach($alg in 'ssh-ed25519','ecdsa-sha2-nistp256','ssh-rsa'){
        $keys=@(foreach($s in $Lines){
            if($s -cmatch ("^(\S+)\s+("+$alg+" [A-Za-z0-9+/]{40,2048}={0,2})(?:\s|$)")){
                $names=$Matches[1];$key=$Matches[2]
                if($names.StartsWith('|1|') -or ($names.Split(',') -ccontains $Label)){$key}
            }
        })
        if($keys.Count){
            foreach($key in $keys){if($key -cne $keys[0]){throw 'TRUST'}}
            return $keys[0]
        }
    }
    throw 'TRUST'
}
function New-CidJumpPlan($Old,$Request){
    if($Request.revision -ne $Old.revision){throw 'STALE'}
    $p=$Old|ConvertTo-Json -Depth 6|ConvertFrom-Json
    $op=$Request.op
    $row=$p.items|Where-Object id -eq $Request.id
    if($op -eq 'add'){
        if($p.items.Count -ge 32){throw 'LIMIT'}
        $row=[pscustomobject]@{id=[guid]::NewGuid().ToString('N');ip='';port=0;user='';enabled=$true;key=''}
        $p.items=@($p.items)+@($row)
    }elseif(!$row){throw 'STALE'}
    if($op -in 'add','edit'){
        Assert-CidJump $Request
        if($p.items|Where-Object {$_.id -ne $row.id -and $_.ip -eq $Request.ip -and $_.port -eq $Request.port}){throw 'DUPLICATE'}
        $row.ip=$Request.ip;$row.port=[int]$Request.port;$row.user=$Request.user
        $row.key=Get-CidJumpKey $row
    }elseif($op -eq 'remove'){$p.items=@($p.items|Where-Object id -ne $row.id)}
    elseif($op -eq 'resume'){$row.enabled=$true;$row.key=Get-CidJumpKey $row}
    elseif($op -eq 'pause'){$row.enabled=$false}
    else{throw 'INPUT'}
    $p.revision++
    return $p
}
function Get-CidJumpEndpoints($Policy){
    foreach($item in $Policy.items){
        if($item.enabled){Assert-CidJump $item;"$($item.ip):$($item.port)"}
    }
}
function Get-CidBlockedRanges($Policy){
    # Complement of the approved IPv4 destinations. WFP further limits the
    # process, protocol and port at those addresses. All IPv6 stays blocked.
    $ips=@($Policy.items|Where-Object enabled|ForEach-Object {
        $bytes=([ipaddress]$_.ip).GetAddressBytes()
        [array]::Reverse($bytes)
        [BitConverter]::ToUInt32($bytes,0)
    }|Sort-Object -Unique)
    if(!$ips.Count){return 'Any'}
    function Format-CidV4([uint32]$v){
        $a=[BitConverter]::GetBytes($v);[array]::Reverse($a)
        [ipaddress]::new($a).ToString()
    }
    '::/1'
    '8000::/1'
    $start=0L
    foreach($ip in $ips){
        $end=[long]$ip-1
        if($start -lt $end){"$(Format-CidV4 $start)-$(Format-CidV4 $end)"}
        elseif($start -eq $end){Format-CidV4 $start}
        $start=[long]$ip+1
    }
    "$(Format-CidV4 $start)-255.255.255.255"
}
function Set-CidJumpNetwork($Policy,$Sid){
    $rule='CID-Worker-DenyOutbound'
    $active=Get-NetFirewallRule -Name $rule -PolicyStore ActiveStore
    if($active.Enabled -ne 'True' -or $active.Action -ne 'Block' -or $active.Direction -ne 'Outbound' -or
       ($active|Get-NetFirewallSecurityFilter).LocalUser -notlike "*$Sid*"){throw 'FIREWALL'}
    $targets=[string[]]@(Get-CidJumpEndpoints $Policy)
    if($targets.Count){
        $local=@(Get-NetIPAddress -AddressFamily IPv4|ForEach-Object IPAddress)
        if($Policy.items|Where-Object {$_.enabled -and $_.ip -in $local}){throw 'RESERVED'}
    }
    # Close the firewall first. Switch WFP atomically, then narrow only this rule.
    Set-NetFirewallRule -Name $rule -RemoteAddress Any
    [WorkerNetwork]::ApplyHosts($Sid,$true,$targets)
    if($targets.Count){Set-NetFirewallRule -Name $rule -RemoteAddress ([string[]]@(Get-CidBlockedRanges $Policy))}
}
function Set-CidJumpTrust($Policy){
    $profilePath='C:\Users\cid_hostrun'
    $ssh="$profilePath\.ssh"
    $file="$ssh\known_hosts"
    foreach($path in $profilePath,$ssh){
        if((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'LINK'}
    }
    $marker='# Managed SSH destinations'
    if(Test-Path -LiteralPath $file){
        if(((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
           [IO.File]::ReadAllLines($file)[0] -cne $marker){throw 'EXISTING'}
    }
    $text=@($marker)+@($Policy.items|Where-Object enabled|ForEach-Object {"$(Get-CidHostLabel $_) $($_.key)"})
    $tmp="$ssh\cid-trust-$([guid]::NewGuid().ToString('N'))"
    try{
        [IO.File]::WriteAllLines($tmp,[string[]]$text,[Text.Encoding]::ASCII)
        [IO.File]::Move($tmp,$file,$true)
    }finally{[IO.File]::Delete($tmp)}
}
function Invoke-CidJumpUpdate($Dir,$Request){
    $u=Get-LocalUser cid_hostrun
    $sid=$u.SID.Value
    if(!$u.Enabled -or $sid -ne [IO.File]::ReadAllText("$Dir\sid").Trim() -or
       $sid -ne [IO.File]::ReadAllText("$Dir\projects.managed").Trim()){throw 'PAIR'}
    $old=Get-CidJumps $Dir
    $next=New-CidJumpPlan $old $Request
    Add-Type -Path "$PSScriptRoot\WorkerNetwork.cs"
    $file="$Dir\jumps.json"
    $tmp="$file.$([guid]::NewGuid().ToString('N'))"
    $resume=$true
    Disable-LocalUser -SID $u.SID
    try{
        for($i=0;$i -lt 5;$i++){
            $processes=@(Get-Process -IncludeUserName|Where-Object UserName -eq "$env:COMPUTERNAME\cid_hostrun")
            if(!$processes.Count){break}
            foreach($p in $processes){try{$p.Kill()}catch{}}
            Start-Sleep -Milliseconds 300
        }
        if($processes.Count){throw 'SESSION'}
        [IO.File]::WriteAllText($tmp,($next|ConvertTo-Json -Depth 6))
        Set-CidJumpTrust $next
        try{
            Set-CidJumpNetwork $next $sid
            if([IO.File]::Exists($file)){[IO.File]::Replace($tmp,$file,"$Dir\jumps-$([guid]::NewGuid().ToString('N')).previous")}
            else{[IO.File]::Move($tmp,$file)}
        }catch{
            $failure=$_
            try{Set-CidJumpNetwork $old $sid}
            catch{
                $resume=$false
                [IO.File]::AppendAllText("$Dir\jump-errors.log",($failure|Out-String)+($_|Out-String))
                throw 'RECOVERY'
            }
            try{Set-CidJumpTrust $old}catch{
                [IO.File]::AppendAllText("$Dir\jump-errors.log",($_|Out-String))
            }
            throw $failure
        }
    }finally{
        if($resume){Enable-LocalUser -SID $u.SID}
        [IO.File]::Delete($tmp)
    }
}
