@echo off
setlocal
if /I "%~1"=="setup" (
  call "%~dp0Setup.cmd"
  exit /b
)
set "CID_SHELL=%ProgramFiles%\PowerShell\7\pwsh.exe"
if exist "%~dp0local\tools\shell\pwsh.exe" set "CID_SHELL=%~dp0local\tools\shell\pwsh.exe"
if not exist "%CID_SHELL%" (
  echo Please run Setup.cmd to prepare PowerShell 7. 1>&2
  exit /b 2
)
"%CID_SHELL%" -NoLogo -NoProfile -File "%~dp0cid.ps1" %*
exit /b %errorlevel%
