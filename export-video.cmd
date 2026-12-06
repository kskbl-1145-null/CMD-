@echo off
rem ============================================================
rem  Render the whole show into an MP4 (H.264 + AAC, 1100x640 @30fps)
rem  Needs tools\ffmpeg.exe (bundled) or pass -Ffmpeg <path>
rem  Optional: -Seconds 20  -> only export the first 20 seconds
rem ============================================================
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" -Export "%~dp0neon-terminal-show.mp4" %*
if errorlevel 1 echo [x] export failed
pause
