Railway DSC Signer Suite for Windows (preview)
==============================================

Sets up the signers the railway portals need on a Windows 10/11 PC (64-bit):
the eOffice signer (NIC 4.1.8, and/or 7.0.6), CrisSigner and IREPSSigner, with
Java 8, the root certificates, a firewall rule that keeps the signer ports
closed to other computers, and a watchdog that restarts a signer that stops
answering.

1. Plug in your DSC token.
2. Unzip this folder (right-click > Extract All). Do not run it from inside the zip.
3. Double-click install.cmd and answer the questions. Windows asks once for
   administrator rights.
4. When it finishes, it runs the doctor. Fix what it lists, then log out of the
   portals and back in.

Check at any time: double-click doctor.cmd.
Graphical manager (drivers, services, issues & logs): double-click gui.cmd.

From Windows Terminal (PowerShell), in this folder:

    powershell -ExecutionPolicy Bypass -File .\railway-dsc.ps1 install -EOffice 4
    powershell -ExecutionPolicy Bypass -File .\railway-dsc.ps1 doctor
    powershell -ExecutionPolicy Bypass -File .\railway-dsc.ps1 restart
    powershell -ExecutionPolicy Bypass -File .\railway-dsc.ps1 uninstall

-EOffice 4     NIC 4.1.8, port 55101 (railway eOffice; default)
-EOffice 7     NIC 7.0.6, port 55103
-EOffice both  both (NIC's installers may replace each other; the installer warns)

Token drivers: the mToken (CryptoID) driver is included and installed when an
mToken is plugged in. For other tokens (ePass2003, ProxKey, Hypersecu, InnaIT,
SafeNet, ...) install the driver from the token vendor first; the doctor tells
you when it is missing.

Logs: C:\Program Files\railway-dsc\install.log and
%LOCALAPPDATA%\railway-dsc\heal.log

This folder contains vendor programs. Keep it private; do not upload it.
