# Also loaded from elevated Windows PowerShell 5.1. No secrets in output.
function Assert-CidSharedCredentials([string]$Base,[switch]$Installed){
    $vault=Join-Path $Base 'local\secrets'
    $pair=Join-Path $Base 'local\relay\windows'
    $pass=[IO.File]::ReadAllText("$vault\remote-password").Trim()
    $seed=[IO.File]::ReadAllText("$vault\totp-secret").Trim()
    if($pass.Length -lt 20 -or $seed -cnotmatch '^[A-Z2-7]{32}$'){throw 'Missing remote credentials'}
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($pass))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
    $paths=@($pair)
    if($Installed){
        $svc=Get-CimInstance Win32_Service -Filter "Name='CIDRelay'"
        if($svc.PathName -ne 'C:\ProgramData\CIDRelay\cid-relay.exe' -or $svc.StartName -ne 'NT AUTHORITY\LocalService'){throw 'Unexpected relay service'}
        $paths+='C:\ProgramData\CIDRelay'
    }
    foreach($path in $paths){
        if([IO.File]::ReadAllText("$path\password.sha256").Trim() -cne $digest -or
           [IO.File]::ReadAllText("$path\totp-secret").Trim() -cne $seed -or
           [IO.File]::ReadAllText("$path\relay-backend").Trim() -cne [IO.File]::ReadAllText("$vault\relay-backend").Trim()){
            throw 'Relay credentials do not match'
        }
    }
}
