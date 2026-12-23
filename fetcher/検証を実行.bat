@echo off
rem Teams Graph check V4-V5 (chats, read only). Messages are in verify.ps1. Result is also saved to verify-result.txt
rem To read another chat: add  -ChatIndex 1  after -Install below (number from the V4 list)
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Transcript -Path '%~dp0verify-result.txt' -Force | Out-Null; try { & '%~dp0verify.ps1' -Install } catch { Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red } finally { Stop-Transcript | Out-Null }"
echo.
echo Done. Please share only the lines in the result box. (also saved in verify-result.txt)
pause
