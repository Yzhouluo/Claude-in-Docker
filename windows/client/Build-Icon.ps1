#requires -Version 7
# Package the source artwork as PNG payloads at the Windows shell's icon sizes.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$path=Join-Path $PSScriptRoot '../../assets'
$src=[Drawing.Image]::FromFile((Join-Path $path 'cid.png'))
$sizes=@(16,20,24,32,40,48,64,96,128,256)
$entries=@()
try{
 foreach($size in $sizes){
    $bmp=[Drawing.Bitmap]::new($size,$size,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g=[Drawing.Graphics]::FromImage($bmp)
    $buf=[IO.MemoryStream]::new()
    try{
        $g.Clear([Drawing.Color]::Transparent)
        $g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode=[Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.CompositingQuality=[Drawing.Drawing2D.CompositingQuality]::HighQuality
        $scale=[Math]::Min($size/$src.Width,$size/$src.Height)
        $w=[int]($src.Width*$scale)
        $h=[int]($src.Height*$scale)
        $g.DrawImage($src,[Drawing.Rectangle]::new([int](($size-$w)/2),[int](($size-$h)/2),$w,$h))
        $bmp.Save($buf,[Drawing.Imaging.ImageFormat]::Png)
        $entries+=,[byte[]]$buf.ToArray()
        if($size -eq 256){
            [IO.File]::WriteAllBytes((Join-Path $path 'cid-256.png'),$buf.ToArray())
            [IO.File]::WriteAllBytes((Join-Path $PSScriptRoot '../../remote/gateway/icon.png'),$buf.ToArray())
        }
    }finally{$g.Dispose();$bmp.Dispose();$buf.Dispose()}
 }
}finally{$src.Dispose()}
$writer=[IO.BinaryWriter]::new([IO.File]::Open((Join-Path $path 'cid.ico'),[IO.FileMode]::Create))
try{
 $writer.Write([UInt16]0);$writer.Write([UInt16]1);$writer.Write([UInt16]$sizes.Count)
 $offset=6+16*$sizes.Count
 for($i=0;$i -lt $sizes.Count;$i++){
    $width=[byte]($sizes[$i] % 256)
    $writer.Write($width);$writer.Write($width);$writer.Write([UInt16]0)
    $writer.Write([UInt16]1);$writer.Write([UInt16]32)
    $writer.Write([UInt32]$entries[$i].Length);$writer.Write([UInt32]$offset)
    $offset+=$entries[$i].Length
 }
 foreach($entry in $entries){$writer.Write([byte[]]$entry)}
}finally{$writer.Dispose()}
foreach($s in ($sizes | Where-Object {$_ -lt 256})){
    $icon=[Drawing.Icon]::new((Join-Path $path 'cid.ico'),$s,$s)
    try{if($icon.Width -ne $s){throw "Unexpected icon size $s"}}finally{$icon.Dispose()}
}
# ICO uses a width byte of zero for 256. Verify all PNG payloads, since
# System.Drawing.Icon does not always return the 256 px entry on .NET.
$icoBytes=[IO.File]::ReadAllBytes((Join-Path $path 'cid.ico'))
for($i=0;$i -lt $sizes.Count;$i++){
    $idx=6+16*$i
    $off=[BitConverter]::ToUInt32($icoBytes,$idx+12)
    $ww=256*$icoBytes[$off+18]+$icoBytes[$off+19]
    $hh=256*$icoBytes[$off+22]+$icoBytes[$off+23]
    if($ww -ne $sizes[$i] -or $hh -ne $ww -or $icoBytes[$idx] -ne ($ww%256)){throw 'Invalid embedded image'}
}
"Icon verified at $($sizes -join ', ') px"
