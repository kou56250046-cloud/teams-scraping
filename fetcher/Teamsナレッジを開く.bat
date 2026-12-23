@echo off
rem Start the local fetch server (127.0.0.1 only) and open the tool in the browser. Messages are in server.ps1.
rem Close this window to stop the server. For a demo without sign-in, add -Mock after server.ps1 below.
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1" %*
echo.
echo Stopped. Press any key to close this window.
pause >nul
