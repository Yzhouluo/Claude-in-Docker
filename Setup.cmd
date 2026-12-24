@echo off
setlocal
pushd "%~dp0" || exit /b 2
if not exist "CID-Setup.exe" (
  echo Preparing Claude-in-Docker...
  "%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 /win32icon:assets\cid.ico /win32manifest:windows\client\client.manifest /out:CID-Setup.exe /reference:System.dll /reference:System.Core.dll /reference:System.Drawing.dll /reference:System.Windows.Forms.dll /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll windows\installer\Setup.cs windows\ZonePicker.cs /resource:windows\zone-names.txt,zones
  if errorlevel 1 (
    echo Could not build setup. Check the directory permissions and .NET Framework.
    pause
    popd
    exit /b 2
  )
)
start "" "%CD%\CID-Setup.exe"
popd
