@echo off
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" -Game2 %*
if "%~1"=="" pause
