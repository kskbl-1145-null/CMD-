@echo off
rem ============================================================
rem  NEON TERMINAL SHOW 2  -  episode 2 launcher
rem  Story: story2.txt (14 chapters, ~351 s per loop)
rem ============================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" -Story "%~dp0story2.txt" %*
if "%~1"=="" pause
