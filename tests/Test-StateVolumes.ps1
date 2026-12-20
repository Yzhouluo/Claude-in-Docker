#requires -Version 7.4
# Offline storage test with new volumes only. Never targets a mounted desktop.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
. ./windows/Tools.ps1
. ./windows/Volumes.ps1
. ./windows/State.ps1
Find-CidDocker
Initialize-CidStorage
$base=Get-CidDigest 'claude-in-docker/desktop:local'
$stamp="v-"+[guid]::NewGuid().ToString('N')
$dir="$root\local\system\test\$stamp"
Protect-CidPrivate $dir
$clean=@()
try{
    $src=New-CidVolumes
    $clean+=,$src
    $cmd=@('run','--rm','--pull','never','--network','none','--user','0:0','--cap-drop','ALL','--cap-add','CHOWN','--cap-add','DAC_OVERRIDE','--cap-add','FOWNER',
        '--security-opt','no-new-privileges','--read-only','--entrypoint','/bin/sh')
    docker @cmd --mount "type=volume,src=$($src.home),dst=/home/cid" --mount "type=volume,src=$($src.workspace),dst=/workspace" $base -ec '
        mkdir -p /workspace/中文 /home/cid/.config
        echo private >/workspace/中文/config
        chmod 600 /workspace/中文/config
        ln /workspace/中文/config /workspace/linked
        echo persisted >/home/cid/.config/saved
        chown 1000:1000 /home/cid/.config/saved
        ln -s .config/saved /home/cid/alias
        python3 -B -c "import os; os.setxattr(\"/workspace/linked\", \"user.cid\", b\"example\")"'
    if($LASTEXITCODE){throw 'Failed to seed fixture'}
    Save-CidUserVolumes $src $base $dir $stamp
    $out=Restore-CidUserVolumes $base $dir $stamp
    $clean+=,$out
    docker @cmd --mount "type=volume,src=$($out.home),dst=/home/cid,readonly" --mount "type=volume,src=$($out.workspace),dst=/workspace,readonly" $base -ec '
        test "$(stat -c %u:%g:%a /workspace/中文/config)" = 0:0:600
        test "$(cat /workspace/中文/config)" = private
        test /workspace/linked -ef /workspace/中文/config
        test "$(stat -c %u:%g /home/cid/.config/saved)" = 1000:1000
        test "$(stat -c %u:%g /home/cid)" = 1000:1000
        test "$(cat /home/cid/alias)" = persisted
        python3 -B -c "import os; assert os.getxattr(\"/workspace/linked\", \"user.cid\")==b\"example\""'
    if($LASTEXITCODE){throw 'Metadata mismatch'}
    'PASS User and root volume restore, UTF-8 paths, permissions, hard/symbolic links, extended attributes'
    $file="$dir\workspace.bin"
    $accepted=$false;try{Import-CidBlob $file "$stamp/home";$accepted=$true}catch{}
    if($accepted){throw 'Role swapped'}
    $f=[IO.File]::Open($file,'Open','ReadWrite')
    try{
        $f.Position=$f.Length-6
        $value=$f.ReadByte()
        $f.Position--
        $f.WriteByte($value -bxor 1)
    }finally{$f.Dispose()}
    try{Import-CidBlob $file "$stamp/workspace";$accepted=$true}catch{}
    if($accepted){throw 'Damage accepted'}
    'PASS Backup authentication, context binding and corruption detection'
}finally{
    foreach($copy in $clean){Remove-CidScratchVolumes $copy}
    if([IO.Path]::GetFullPath($dir) -eq "$root\local\system\test\$stamp"){
        foreach($file in 'home.bin','workspace.bin'){[IO.File]::Delete("$dir\$file")}
        [IO.Directory]::Delete($dir)
    }
    Pop-Location
}
