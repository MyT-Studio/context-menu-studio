@echo off
rem MyT Studio - Context Menu Studio : launcher
rem Starts the local server (hidden) and opens the UI in the default browser.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0server.ps1" %*
exit /b 0
