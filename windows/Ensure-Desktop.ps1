#requires -Version 7
param([int]$ExpectedPort)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Set-Location -LiteralPath $root
. ./windows/Tools.ps1
try{
    Wait-CidDocker
    $lock=[IO.File]::Open("$root\local\operation.lock",'OpenOrCreate','ReadWrite','None')
    if($ExpectedPort -and $ExpectedPort -ne (Get-CidLocalPort)){throw 'UNSAFE_BINDING'}
    Resume-CidDesktop
    if(Test-Path -LiteralPath "$root/local/secrets/keyring.auto"){
        . ./windows/Keyring.ps1
        $pair=Get-CidOwnedStack
        $desk=$pair|Where-Object Name -eq '/claude-in-docker-desktop-1'
        $edge=$pair|Where-Object Name -eq '/claude-in-docker-net-1'
        Assert-CidRuntimePolicy $desk $edge (Get-CidMode)
        try{$null=Sync-CidKeyring $desk.Id "$root/local/secrets"}catch{exit 18}
    }
    exit 0
}catch{
    switch -Exact ($_.Exception.Message) {
        DOCKER_MISSING {exit 11}
        DOCKER_OFFLINE {exit 12}
        SETUP_REQUIRED {exit 13}
        STACK_CONFLICT {exit 14}
        MODE_MISMATCH {exit 15}
        UNSAFE_BINDING {exit 16}
        START_FAILED {exit 17}
        default {exit 19}
    }
}finally{if($lock){$lock.Dispose()}}
