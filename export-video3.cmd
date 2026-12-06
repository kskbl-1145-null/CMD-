@echo off
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" -Story "%~dp0story3.txt" -Export "%~dp0neon-terminal-show-2-5.mp4" %*
echo.
echo [done] neon-terminal-show-2-5.mp4
pause
