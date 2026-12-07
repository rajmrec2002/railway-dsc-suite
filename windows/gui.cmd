@echo off
REM Railway DSC Signer Suite for Windows: graphical manager (drivers, services, issues, logs).
powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0railway-dsc-gui.ps1" %*
