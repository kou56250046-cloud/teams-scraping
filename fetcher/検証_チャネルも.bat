@echo off
rem Teams Graph check V4-V6 (chats and channels, read only). V6 needs ChannelMessage.Read.All (admin consent) and is likely to stop.
rem If the sign-in window says admin approval is required, close it without sending a request.
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Transcript -Path '%~dp0verify-result.txt' -Force | Out-Null; try { & '%~dp0verify.ps1' -Install -Channels } catch { Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red } finally { Stop-Transcript | Out-Null }"
echo.
echo Done. Please share only the lines in the result box. (also saved in verify-result.txt)
pause
