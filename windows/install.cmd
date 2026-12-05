@echo off
REM Railway DSC Signer Suite for Windows: install or repair. Windows asks for administrator rights.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0railway-dsc.ps1" install %*
pause
