#requires -Version 7
param([switch]$Shortcut,[ValidateSet("release","lab","candidate")][string]$Mode="release")
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot)
Push-Location $root
try{
 $v='1.0.4402.50'
 $hash='CE932A5FC2E49A050839434EEC3D31F8FF0B7CB8E2FFCC79CB541B256F4B1F2B'
 $w=Join-Path $root 'local/tools/webview2'
 $pkg=Join-Path $root 'local/tools/webview2.zip'
 if(!(Test-Path -LiteralPath $pkg)){
  [IO.Directory]::CreateDirectory((Split-Path $pkg))|Out-Null
  $url="https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$v/microsoft.web.webview2.$v.nupkg"
  curl.exe --proto '=https' --proto-redir '=https' -fsSL --max-time 120 --retry 1 $url -o "$pkg.partial"
  if($LASTEXITCODE){curl.exe --noproxy '*' --proto '=https' --proto-redir '=https' -fsSL --max-time 120 --retry 1 $url -o "$pkg.partial"}
  if($LASTEXITCODE -or (Get-FileHash -LiteralPath "$pkg.partial").Hash -ne $hash){throw 'WebView2 SDK package download failed'}
  [IO.File]::Move("$pkg.partial",$pkg,$true)
 }
 if((Get-FileHash -LiteralPath $pkg).Hash -ne $hash){throw 'Unexpected WebView2 package hash'}
 Expand-Archive -LiteralPath $pkg -DestinationPath $w -Force
 if($Shortcut -and $Mode -ne 'release'){throw 'Only a release can install shortcuts'}
 $extra=@()
 $folder=switch($Mode){'release'{'windows'} 'candidate'{'candidate'} 'lab'{$extra=@('/define:CID_LAB');'lab'}}
 $out=Join-Path $root "dist/$folder"
 if(Get-Process 'CǐD' -ErrorAction SilentlyContinue|Where-Object {$_.Path -eq "$out\CǐD.exe"}){throw 'Close the selected Windows client before rebuilding it.'}
 [IO.Directory]::CreateDirectory($out)|Out-Null
 foreach($name in 'lib/net462/Microsoft.Web.WebView2.Core.dll','lib/net462/Microsoft.Web.WebView2.WinForms.dll','runtimes/win-x64/native/WebView2Loader.dll'){
  $path=Join-Path $w $name
  $sig=Get-AuthenticodeSignature $path
  if($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '^CN=Microsoft Corporation,'){throw "Invalid signature on $name"}
  Copy-Item -LiteralPath $path -Destination $out -Force
 }
 Copy-Item "$w/LICENSE.txt","$w/NOTICE.txt" -Destination $out -Force
 $exe=Join-Path $out 'CǐD.exe'
 & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" @extra /nologo /optimize+ /target:winexe /platform:x64 /codepage:65001 /win32icon:assets\cid.ico /win32manifest:windows\client\client.manifest "/out:$exe" /reference:System.dll /reference:System.Core.dll /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Net.Http.dll "/reference:$out\Microsoft.Web.WebView2.Core.dll" "/reference:$out\Microsoft.Web.WebView2.WinForms.dll" /reference:System.Security.dll /reference:System.Web.Extensions.dll windows\client\Client.cs windows\client\Dashboard.cs windows\client\Backups.cs windows\client\WindowControls.cs /resource:windows\client\NativeSidebar.js,NativeSidebar.js windows\client\Credentials.cs windows\client\WindowTest.cs windows\client\ClipboardBridge.cs windows\client\ClipboardTest.cs
 if($LASTEXITCODE){throw 'Windows client compilation failed'}
 $proc=Start-Process -WindowStyle Hidden -FilePath $exe -ArgumentList '--self-test' -PassThru -Wait
 if($proc.ExitCode){throw "Windows WebView2/icon test failed $($proc.ExitCode)"}
 if($Shortcut){
   $shell=New-Object -ComObject WScript.Shell
   $file=Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Claude-in-Docker · CǐD.lnk'
   $link=$shell.CreateShortcut($file)
   if($link.TargetPath -and $link.TargetPath -ne $exe){throw 'Shortcut name already used'}
   $link.TargetPath=$exe
   $link.IconLocation="$exe,0"
   $link.WorkingDirectory=$out
   $link.Description='CǐD · Claude-in-Docker'
   $link.Save()
   if($shell.CreateShortcut($file).TargetPath -ne $exe){throw 'Shortcut verification failed'}
   "Verified $file"
   $panel=Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'CǐD 控制台.lnk'
   $consoleLink=$shell.CreateShortcut($panel)
   if($consoleLink.TargetPath -and $consoleLink.TargetPath -ne $exe){throw 'Control shortcut already used'}
   $consoleLink.TargetPath=$exe
   $consoleLink.WorkingDirectory=$out
   $consoleLink.Arguments='--console'
   $consoleLink.Description='Claude-in-Docker · 本机控制台'
   $consoleLink.IconLocation="$exe,0"
   $consoleLink.Save()
   if($shell.CreateShortcut($panel).Arguments -ne '--console'){throw 'Console shortcut verification failed'}
   "Verified $panel"
 }
 (Get-Item -LiteralPath $exe).VersionInfo | Select-Object ProductName,FileDescription,FileVersion
}finally{Pop-Location}
