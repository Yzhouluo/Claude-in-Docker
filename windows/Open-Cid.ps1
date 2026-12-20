#requires -Version 7
param([switch]$Tab,[switch]$TakeOver)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
if(!$Tab){
    # The native client has a single-instance guard and handles its own ticket.
    Start-Process -FilePath "$root\dist\windows\CǐD.exe"
    return
}
# Never put even a short-lived ticket in a browser's process arguments.
. "$root/windows/Runtime.ps1"
Start-Process "http://127.0.0.1:$(Get-CidLocalPort)/"
