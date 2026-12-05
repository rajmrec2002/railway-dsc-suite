@echo off
REM Railway DSC Signer Suite for Windows: check everything, change nothing.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0railway-dsc.ps1" doctor
pause
