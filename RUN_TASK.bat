@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\run-task.ps1" %*
exit /b %ERRORLEVEL%