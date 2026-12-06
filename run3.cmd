@echo off
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" -Story "%~dp0story3.txt" %*
if "%~1"=="" pause
