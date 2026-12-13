@echo off
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0scripts\ime-sync.ps1" -Verbose %*
if errorlevel 1 pause
