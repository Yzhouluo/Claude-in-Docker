#requires -Version 7.4
param([ValidateSet('get','apply')]$Action='get',[string]$Zone)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
. ./windows/Apps.ps1
$file="$root\.env"
$lock=$null
try{
    if($Action -eq 'apply'){
        if($Zone -cnotin [IO.File]::ReadAllLines("$PSScriptRoot/zones.txt") -or $Zone -cnotmatch '^[A-Za-z0-9_+/-]+$' -or $env:CID_TZ){throw 'Invalid zone or environment override'}
        $lock=[IO.File]::Open("$root/local/operation.lock",'OpenOrCreate','ReadWrite','None')
    }
    $old=[IO.File]::ReadAllText($file)
    $lines=@($old -split '\r?\n'|Where-Object {$_ -match '^\s*(export\s+)?CID_TZ\b'})
    if($lines.Count -gt 1 -or ($lines.Count -and $lines[0] -cnotmatch '^CID_TZ=[A-Za-z0-9_+/-]+$')){throw 'Check CID_TZ'}
    if($Action -eq 'get'){if($lines.Count){$lines[0].Substring(7)}else{'Etc/UTC'};return}
    Assert-CidReady
    Find-CidDocker
    $pair=@(Get-CidOwnedStack)
    if($pair.Count -ne 2 -or @($pair|Where-Object {$_.State.Status -ne 'exited'}).Count){throw 'Stop both containers first'}
    $cpu=Resolve-CidCpuMode -Stack $pair
    $mode=Get-CidMode
    $new=if($lines.Count){$old -creplace '(?m)^CID_TZ=[A-Za-z0-9_+/-]+(?=\r?$)',"CID_TZ=$Zone"}else{$old.TrimEnd()+[char]10+"CID_TZ=$Zone"+[char]10}
    Write-CidAtomic $file $new
    try{Start-CidStack $mode $cpu|Out-Null}
    catch{Write-CidAtomic $file $old;throw}
    $Zone
}finally{if($lock){$lock.Dispose()}}
