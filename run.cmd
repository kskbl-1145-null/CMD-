@echo off
rem ============================================================
rem  NEON TERMINAL SHOW launcher  (double-click this file)
rem ============================================================
setlocal
cd /d "%~dp0"
title NEON TERMINAL SHOW
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" %*
set RC=%ERRORLEVEL%
if not "%RC%"=="0" (
  echo.
  echo [!] animation exited with code %RC%
)
rem keep the window open on double-click (no arguments given)
if "%~1"=="" pause
