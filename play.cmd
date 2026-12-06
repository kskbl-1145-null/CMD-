@echo off
rem ============================================================
rem  NEON TERMINAL // typing defense  (mini game)
rem  Words fall from the top - type them to observe & destroy.
rem  Three breaches and you get 0xNO_HOMEWORK.
rem  Keys: letters / BACKSPACE / ESC ; [R] restart on the result card
rem ============================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0neon-show.ps1" -Game %*
pause
