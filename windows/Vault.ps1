#requires -Version 7.4
# Vault files are independent DPAPI envelopes bound to a recovery point and role.
function Initialize-CidVault {
    if(!('CidState.Vault' -as [type])){Add-Type -Path "$PSScriptRoot/Vault.cs"}
    $null=[Security.Cryptography.ProtectedData]
}
function Get-CidEntropy([string]$Role){
    if($Role -cnotmatch '^[a-zA-Z0-9._/-]{1,180}$'){throw 'Bad archive context'}
    return ,([Text.Encoding]::UTF8.GetBytes('CID/backup/v1/'+$Role))
}
function Assert-CidPlainPath([string]$Path){
    $full=[IO.Path]::GetFullPath($Path)
    if(!$full.StartsWith("$root\local\",[StringComparison]::OrdinalIgnoreCase)){throw 'Expected machine-local path'}
    for($part=$full;$part -and $part -ne $root;$part=[IO.Path]::GetDirectoryName($part)){
        if((Test-Path -LiteralPath $part) -and ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint)){throw 'Linked backup storage refused'}
    }
}
function Save-CidRecord([string]$Path,[string]$Role,$Value){
    Assert-CidPlainPath $Path
    $bytes=[Text.Encoding]::UTF8.GetBytes(($Value|ConvertTo-Json -Depth 20 -Compress))
    $data=[Security.Cryptography.ProtectedData]::Protect($bytes,(Get-CidEntropy $Role),'CurrentUser')
    Write-CidAtomic $Path ([Convert]::ToBase64String($data))
}
function Read-CidRecord([string]$Path,[string]$Role){
    Assert-CidPlainPath $Path
    if(([IO.FileInfo]$Path).Length -gt 32MB){throw 'Unreasonable record length'}
    $data=[Convert]::FromBase64String([IO.File]::ReadAllText($Path))
    $bytes=[Security.Cryptography.ProtectedData]::Unprotect($data,(Get-CidEntropy $Role),'CurrentUser')
    return ([Text.Encoding]::UTF8.GetString($bytes)|ConvertFrom-Json -AsHashtable)
}
function Export-CidBlob([string]$Path,[string]$Role,[string[]]$Command){
    Initialize-CidVault
    Assert-CidPlainPath $Path
    $pathTemp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.part'
    $key=[Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
    try{
        $wrapped=[Security.Cryptography.ProtectedData]::Protect($key,(Get-CidEntropy $Role),'CurrentUser')
        $n=[CidState.Vault]::Capture((Get-Command docker.exe).Source,$Command,$pathTemp,$key,$wrapped)
        if([CidState.Vault]::Check($pathTemp,$key,$wrapped) -ne $n){throw 'Archive verification failed'}
        [IO.File]::Move($pathTemp,$Path)
        return $n
    }finally{
        [Array]::Clear($key)
        if([IO.File]::Exists($pathTemp)){[IO.File]::Delete($pathTemp)}
    }
}
function Import-CidBlob([string]$Path,[string]$Role,[string[]]$Command){
    Initialize-CidVault
    Assert-CidPlainPath $Path
    $wrapped=[CidState.Vault]::KeyEnvelope($Path)
    $key=[Security.Cryptography.ProtectedData]::Unprotect($wrapped,(Get-CidEntropy $Role),'CurrentUser')
    try{
        if(!$Command){return [CidState.Vault]::Check($Path,$key,$wrapped)}
        return [CidState.Vault]::Apply((Get-Command docker.exe).Source,$Command,$Path,$key,$wrapped)
    }finally{[Array]::Clear($key)}
}
