@echo off
rem ============================================================
rem  Episode 2 -> MP4 (H.264 + AAC, 1100x640 @30fps)
rem  Needs tools\ffmpeg.exe (bundled)
rem  Optional: -Seconds 20  -> only export the first 20 seconds
rem ============================================================
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" -Story "%~dp0story2.txt" -Export "%~dp0neon-terminal-show-2.mp4" %*
if errorlevel 1 echo [x] export failed
pause
