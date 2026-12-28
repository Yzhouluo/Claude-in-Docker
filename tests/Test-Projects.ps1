#requires -Version 7.4
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot
Set-Location -LiteralPath $repo
. ./windows/Tools.ps1
$root=$repo
function Denied([scriptblock]$call,[string]$why){
    try{& $call|Out-Null}catch{if($_.Exception.Message -eq $why){return};throw}
    throw "Not rejected: $why"
}
$test=[IO.Directory]::CreateTempSubdirectory()
try{
    $dir=$test.FullName
    $p=Get-CidProjectPolicy $dir
    $null=New-Item -ItemType Directory -Path "$dir\local\hostrun" -Force
    Set-Content -LiteralPath "$dir\local\hostrun\reserved-projects.txt" -Value 'D:\Projects\Reserved'
    Denied {Assert-CidProjectPath 'D:\Projects\Reserved' $dir} RESERVED
    foreach($x in 'C:\','C:\Projects','C:\Projects\..','C:\Projects\abc\def','C:\Projects\file:bad','C:\Projects\PROJEC~1','\\server\test\dir'){
        Denied {Assert-CidProjectPath $x $repo} PATH
    }
    foreach($x in 'C:\Projects\Claude-in-Docker','C:\Projects\GOLDCAGE'){Denied {Assert-CidProjectPath $x $repo} RESERVED}
    Denied {New-CidProjectPlan $p @{op='remove';id='work';revision=0} $repo} DEFAULT
    Denied {New-CidProjectPlan $p @{op='pause';id='work';revision=1} $repo} STALE
    $r=New-CidProjectPlan $p @{op='pause';id='work';revision=0} $repo
    if(!$r.binding -or $r.next.enabled){throw 'pause'}
    $r=New-CidProjectPlan $p @{op='resume';id='work';revision=0} $repo
    if(!$r.binding -or !$r.next.enabled){throw 'resume'}
    'PASS protected paths, traversal, stale writes, pause and resume'
    $a=New-Item -ItemType File -Path "$dir\a"
    $b=New-Item -ItemType HardLink -Path "$dir\b" -Target $a
    Denied {Assert-CidGrantTree $dir ''} LINK
    $a.Delete();$b.Delete()
    $link=New-Item -ItemType Junction -Path "$dir\link" -Target $repo
    try{Denied {Assert-CidGrantTree $dir ''} LINK}finally{$link.Delete()}
    'PASS links'
    function Assert-CidProjectPath{}
    $add=@{op='add';id=$null;revision=0;name='Alpha';path='D:\Projects\Alpha';mode='ro';note='测试'}
    $x=New-CidProjectPlan $p $add $repo
    if($p.items.Count -ne 2 -or $x.next.mode -ne 'ro'){throw 'add'}
    Denied {New-CidProjectPlan $p $add $repo} DUPLICATE
    $add.op='edit';$add.id=$x.next.id;$add.path='D:\Projects\Beta';$add.mode='rw'
    $y=New-CidProjectPlan $p $add $repo
    if($y.next.path -eq $y.old.path -or $y.old.mode -ne 'ro'){throw 'change'}
    $add.op='remove'
    $null=New-CidProjectPlan $p $add $repo
    if($p.items.Count -ne 1 -or $p.items[0].id -ne 'work'){throw 'remove'}
    'PASS add, edit, move, remove and duplicates'
    foreach($access in 'rw','ro','off'){
        function Get-CidWorkMode{return $access}
        foreach($mode in 'hostrun','combined'){
            $args2=Get-CidStack $mode $true
            $cfg=docker @args2 config --format json|ConvertFrom-Json
            if($LASTEXITCODE){throw 'config'}
            $m=@($cfg.services.desktop.volumes|Where-Object target -eq '/workspace/code')
            if($access -eq 'off'){if($m.Count){throw 'stale mount'}}
            elseif($m.Count -ne 1 -or [bool]$m[0].read_only -ne ($access -eq 'ro')){throw 'wrong mount mode'}
        }
    }
    'PASS 6 desktop binding plans'
}finally{$test.Delete($true)}
