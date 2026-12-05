<#
Railway DSC Signer Suite for Windows (preview)

Installs and looks after the signers the railway portals need: the eOffice signer
(NIC 4.1.8 and/or 7.0.6), CrisSigner and IREPSSigner. On Windows the vendors' own
installers do the real work; this script finds and checks them, installs them
silently, supplies the Java 8 that CrisSigner/IREPSSigner expect, trusts the needed
root certificates, keeps the signer ports closed to the network and restarts a
signer that stops answering.

Run in Windows Terminal (PowerShell), from the folder that holds this script:

    powershell -ExecutionPolicy Bypass -File .\railway-dsc.ps1 install
    powershell -ExecutionPolicy Bypass -File .\railway-dsc.ps1 doctor

Commands: install | doctor | restart | heal | uninstall | help
Options : -EOffice 4|7|both   which eOffice signer (asked when not given)
          -From "DIR;DIR"     where to look for the vendor installers
                              (default: this folder, Downloads, Desktop)
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Command = 'help',
    [ValidateSet('', '4', '7', 'both')][string]$EOffice = '',
    [string]$From = '',
    [string]$ForUser = ''          # internal: the desktop user, when re-run elevated
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'      # Invoke-WebRequest is very slow with the progress bar
$Version = '0.1.0'
$Root = Join-Path $env:ProgramData 'railway-dsc'          # config + installed copy of this script
$UserDir = Join-Path $env:LOCALAPPDATA 'railway-dsc'      # watchdog state and log (per user)
$ConfFile = Join-Path $Root 'config.json'
$TaskName = 'Railway DSC watchdog'
$FwRule = 'Railway DSC - signer ports local only'
$HostsName = 'eoffsigner.eoffice.gov.in'

# --------------------------------------------------------------- known data ---
$Signers = @(
    [pscustomobject]@{ Id = 'eoffice';  Label = 'eOffice signer (NIC 4.1.8)'; Port = 55101; Kind = 'http'; TlsName = $HostsName; Exe = 'DigitalSignerService.exe'; Name = 'Digital ?Signer ?Service'; Ver = '4.1.8'; Folder = '' }
    [pscustomobject]@{ Id = 'eoffice7'; Label = 'eOffice signer (NIC 7.0.6)'; Port = 55103; Kind = 'http'; TlsName = $HostsName; Exe = 'DigitalSignerService.exe'; Name = 'Digital ?Signer ?Service'; Ver = '7.0.6'; Folder = '' }
    [pscustomobject]@{ Id = 'cris';     Label = 'CrisSigner';                 Port = 2039;  Kind = 'ws';   TlsName = '127.0.0.1'; Exe = 'CrisSigner.exe';  Name = 'CrisSigner';  Ver = ''; Folder = 'CrisSigner' }
    [pscustomobject]@{ Id = 'ireps';    Label = 'IREPSSigner';                Port = 2175;  Kind = 'ws';   TlsName = '127.0.0.1'; Exe = 'IREPSSigner.exe'; Name = 'IREPSSigner'; Ver = ''; Folder = 'IREPSSigner' }
)

# Vendor installers: only these exact builds (SHA-256) are ever run. A newer vendor build is
# refused with its hash printed, so it can be reviewed and added here.
$Installers = @(
    @{ Id = 'cris';     Pattern = 'CrisSigner*.msi';                      Sha = 'AAA1C7AAB92304AD0C0985ADD3561902FEF2D6ABF46E4ED602E8F8F8B339B442' }
    @{ Id = 'ireps';    Pattern = 'IREPSSigner*.msi';                     Sha = '1969E090F462B59A1502A6809A8F74D9BE9F03EA9B43E83F83E6022F5DE3D675' }
    @{ Id = 'eoffice';  Pattern = 'Digital Signer Service 4.1.8*.msi';    Sha = 'E97EB27250FFAD7174FA73641B6270572F61A8C779665DC55F6209ACD8A64D78' }
    @{ Id = 'eoffice7'; Pattern = 'Digital Signer Service 7.0.6*.msi';    Sha = '46C513EB7D792EC5B58AA3DB4641407D87DAC53FF95705B94401780FE7188F4A' }
    @{ Id = 'mtoken';   Pattern = 'mToken*CryptoID*.exe';                 Sha = '1F4D39BFA3157A1896F61F9280A51BBB2115DCB932F899AACE79CF401ACC514C' }
    @{ Id = 'temurin8'; Pattern = 'OpenJDK8U-jre_x64_windows_hotspot*.msi'; Sha = '595E113A6E208B032C092C23C5527FC811BA9CF7E7D5FE61184EC7A163A305BC'
       Url = 'https://github.com/adoptium/temurin8-binaries/releases/download/jdk8u514-b01/OpenJDK8U-jre_x64_windows_hotspot_8u514b01.msi' }
)
$Zips = @('*DigitalSignerService*Windows*Installer*.zip', 'mToken*Windows*driver*.zip')

# USB vendor id -> token, the name its Windows middleware registers under, and our installer id
$Tokens = @{
    '055C' = @{ Name = 'Longmai mToken CryptoID';       Middleware = 'CryptoID|mToken';               Installer = 'mtoken' }
    '096E' = @{ Name = 'Feitian ePass2003';             Middleware = 'ePass2003|Feitian';             Installer = '' }
    '2CCF' = @{ Name = 'Hypersecu HYP2003';             Middleware = 'HYP2003|Hypersecu';             Installer = '' }
    '338C' = @{ Name = 'InnaIT KeyDSC';                 Middleware = 'InnaIT';                        Installer = '' }
    '163C' = @{ Name = 'WatchData ProxKey / TrustKey';  Middleware = 'ProxKey|WatchData|TrustKey';    Installer = '' }
    '0529' = @{ Name = 'SafeNet eToken';                Middleware = 'SafeNet';                       Installer = '' }
    '08E6' = @{ Name = 'Gemalto token';                 Middleware = 'SafeNet|Gemalto|IDGo|Classic Client'; Installer = '' }
    '24DC' = @{ Name = 'Aladdin JaCarta';               Middleware = 'JaCarta';                       Installer = '' }
}

# Public root certificates (DER, base64) with their pinned SHA-256.
$RootCerts = @(
    @{ Name = 'eOfficeCA2022 (NIC, eOffice signer TLS)'; Sha = '28D3F352E17605165CBDC275EB4C63B255FF6388AC5AA2CE1A84A097D4A3E140'; B64 = 'MIID3zCCAsegAwIBAgIUYbdIaFYie6ayPGXR75l5/EEZ2jcwDQYJKoZIhvcNAQENBQAwfzELMAkGA1UEBhMCSU4xEjAQBgNVBAgMCU5FVyBERUxISTEOMAwGA1UEBwwFREVMSEkxJDAiBgNVBAoMG05hdGlvbmFsIEluZm9ybWF0aWNzIENlbnRyZTEOMAwGA1UECwwFTklDU0kxFjAUBgNVBAMMDWVPZmZpY2VDQTIwMjIwHhcNMjIwODI5MTEzNDM0WhcNMjgwODI3MTEzNDM0WjB/MQswCQYDVQQGEwJJTjESMBAGA1UECAwJTkVXIERFTEhJMQ4wDAYDVQQHDAVERUxISTEkMCIGA1UECgwbTmF0aW9uYWwgSW5mb3JtYXRpY3MgQ2VudHJlMQ4wDAYDVQQLDAVOSUNTSTEWMBQGA1UEAwwNZU9mZmljZUNBMjAyMjCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBALZhVibmxgdXmMWe3mulBzjBmQvUHAeH011nTG19kmgTVJnDChwoY7eyMQhrUBUnyFDglo/zQ7VVj2ovOYdTKG+YSDqJu5aYZcnnz9XGHxUKRAuHJu1bCtBzFjuxeHfQCKCSQ2CnMaiYDRZvV8AM62YmhQBmPaj/2zneZbcgDjbIfA/yUct+jbJ22dik7aAkn30C8lT6i4YV+JNfOxe6p8bF9EzgR6W6j9sK2ohkivfeFfW/Vlwx5Abu0v4UrOx7SZAbnLG6vFqhbs/QncZJ2yMzGkmd+dCIl9OBmCrRmrdZrsXCPTDQltPVNj+s6C3TCGgYUB7nXQP2gyTZ2VArhLsCAwEAAaNTMFEwHQYDVR0OBBYEFKhosm4IWo5uALlYJIORnqzReUWfMB8GA1UdIwQYMBaAFKhosm4IWo5uALlYJIORnqzReUWfMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQENBQADggEBAB65aaLcALJ5WeEeQbjIN65GJ2sreYKvlMf8uvYIjfu9YQpmL0ffT/j81DDcbQgFhly0L8YQdd9fx9Rc3Aw4EJcFcpG8N9wVJ87XbqFZ084vH48qg0KgZC53KBVSUVLqkHdaanCZQyKccf8knvQkjQ/7i4yEHsBi5WWgqrlElnJZCjXd0BjS/Hn1P2RgqQO7TmEUzCh8P/M4NChdb5S76QKxcE+Lc/BGSpNy83SHf2gnJzvCDMma/sZZFqSa9TiS/jE2UTFa48wwHYMr1vvUKND+60k6YN/G0jjH5mddf+Okvzh6hg3aCwymkggHPevjwQmQ9Zl+qOsqj1+LFRoiJeQ=' }
    @{ Name = 'CCA India 2022';                          Sha = '9A3FD3176798E842DDCB12C262F11CFACCA70A8B84C6EA6FDA30842A95A94CD8'; B64 = 'MIIFNDCCAxygAwIBAgIQdiQz69smdlqFYM0KqC/hFzANBgkqhkiG9w0BAQsFADA6MQswCQYDVQQGEwJJTjESMBAGA1UEChMJSW5kaWEgUEtJMRcwFQYDVQQDEw5DQ0EgSW5kaWEgMjAyMjAeFw0yMjAyMDIxMjA0MzdaFw00MjAyMDIxMjA0MzdaMDoxCzAJBgNVBAYTAklOMRIwEAYDVQQKEwlJbmRpYSBQS0kxFzAVBgNVBAMTDkNDQSBJbmRpYSAyMDIyMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAv3EBudWC8HY0oSwtJZCqpjQTGpEewl3EdDqUORV0qoFp78mdR/vuATXI83G7nF9RLvmNjgQgKr/bMx6gPO4Y57bMjAsgwEzleFclZka/sqc68iN5rS3huhrCX6MEINLyDOQ71MRA7GJCaNL6E3j1438eTu011mlikeZYBdkhvfpAVjCw90w8wcWDmqx66Y561T/RiXyz2uEhBBZAD43gV58eXStOeOTwAzEZYMrmp232GfmQKabYRfdIRus1avyuGea2nICEsRHE8M2tdzwpGP7oIy2qHBFJJ+3AwmwQA4DjmDkJtCD+58awohQavRNhqjsGD+ZifG3VR4i6WrKv8OWqZzcZj3g3Elr5+fRMlz1GSqkWPBw1Ev8KWTHazSUKF7OMxm3XzyXxQnw7fZF9GOVtx3adpfRPqYGgtbOP34EVkz4wsHvNMrvUrYcKymdOrnkTjlX26fIHUJpKGYkLk9q0jhMNKs4Rn8lj4pJ7YF33/ND4bjpV0ex1EAQz0iZvT37OnxNiuAZ/+4Djf075UuNX2ecWnadOrN1r8NAParZIwUoSUnWhU8TqAWWRqzFURHUZuOMQcA0geg4c9zqtBoUPgtQksbIAEsEXmDuRpwSIFjEkK11f5Eemfmfdg37KyIjQ67TRTmBA+kT9Q5JIm/e7m1ILg/HKckgLUOCnAMsCAwEAAaM2MDQwDwYDVR0TAQH/BAUwAwEB/zARBgNVHQ4ECgQITjtINlziX30wDgYDVR0PAQH/BAQDAgEGMA0GCSqGSIb3DQEBCwUAA4ICAQCdbE8d1c1DysKtrtYlApYIXTlY3N2XHNQ6gKoaVWsKa1TJ/ovrT+FV3bmQLet3aSoEG6pTe/vLZSg8WiF7cn7WuF4XlQS3yA2Uu8/cg/S4owqhQJp6K/Xg6UoSBad9Kog1H8deOfV8Nmb8a89zB4Yf8/AepId+Lr/3I6O7iub+PUT2QBXnksa+cf0yf+49GhyMCILZvctNSQd4Vxr9EgRvBARTrAgNQ9sEOJ6myOz4iTFR7T2pIFP8Cp15e8jEVI1q4IuHu3XlwJNk9f5k3gbwrzoy9P5rP8voQU3u9wh62JZa9U63b+u/Ur1tsKb5Lx0YUedtHvpIiIRurEPxumW0twjrx8TrAcXRrViSL7dsXAoYC0dXo154EE8jBAzgIIur7tJizxgXDEn4i2pu8Yd615YML9ii5BooEJ2j6fQ0nzyPRmx1Egw2Fjlgzzceai4TUOcaCKab86yyu5MZIp+BiPR840nw5MggbRgYH2nFRBA70toVm4VFlbZs3reGmaICm4ST6R395OxYS1iYBm5kXm9tLb4pkIhUxrkgyuiwE+DsWceBjHAYaXnCgUGKtiG9tfBMUw3fChoPb9L1yKdNof3zXDdTloMqEpO4BFrmjco8kt1v0LUQPhNZmQP4nqd4Hqx2384nPmWDXbQ+eePyxRteYGY0hJeDLVpyeYG8VQ==' }
    @{ Name = 'CCA India 2022 SPL';                      Sha = 'B724689B79B2EF9421EF8F5CC733EB093851B170EE715177005A09F226D8C91A'; B64 = 'MIIFPDCCAySgAwIBAgIQYoKBxu6+xz94CH5f9Y9J9DANBgkqhkiG9w0BAQsFADA+MQswCQYDVQQGEwJJTjESMBAGA1UEChMJSW5kaWEgUEtJMRswGQYDVQQDExJDQ0EgSW5kaWEgMjAyMiBTUEwwHhcNMjIwOTIwMDkxODE5WhcNNDIwOTIwMDkxODE5WjA+MQswCQYDVQQGEwJJTjESMBAGA1UEChMJSW5kaWEgUEtJMRswGQYDVQQDExJDQ0EgSW5kaWEgMjAyMiBTUEwwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQDMA++VJxEXN+coznBAEf0dz+8DBj9SpEQGoehjxoDnD+WYEBAXnap2lh5yE7/wlpHUQ7hJ54JsqLBZQGkM0pk35bkvvcf2wAGSdK0KRilNeFDmVdduqAUJUlmNeL0ufIufsSBEusOWKK6VvQHxiZ0qoyoeqV+CpnDm8I2IE0WBSbaotXtGWSyBLNDCEH3lRA9GQDOZ5Utc8soR2YVwbQSicGoyAC1PiPah7LY6nZCbBjc63r22dE+Cm1TGeqEb0ZUdhHl051WqEGXXmtQNfytdNP+VdKU1nrYEcQ5BeGMaWA5bHkO2ERldI5F55pX06hUxwjL39H6JVX5/0I+bBiPsZiCpea2gKozNBg+MBWLqyBUzFRVhLfdCPB6tm9EKHgrlP6rsWrjgZ5FcREmerCYs7HIYeemiI0UO4X8rqpobT3rL7mWALB2plyFaBdiUWW1r87eZQDEeYWavOhNITYNc31FG3Kn8DANF3IhNeYmUDzG7/M1XyGycqBmXG7tVVXezO1GbgfM0SYlkVFRDOD6u9Tf0lR1MfjrJpMB+JdIJlimMM5G6LGia7+3Nlll8SJ0DhW49FdKlLB92iXuOok4iwPzyFKg8Eax/9iN9TxMadYxbpKkePL9DpL/ymRvpGDkPaurqUP77smtB8Jlf7bx8SB9DWVjVqsgvemN+DZfNawIDAQABozYwNDAPBgNVHRMBAf8EBTADAQH/MBEGA1UdDgQKBAhIEoydvDOh6jAOBgNVHQ8BAf8EBAMCAQYwDQYJKoZIhvcNAQELBQADggIBADYv91JbnwU+Ih5gNzZSJY0yJkYk4tbBBsCZDivmZknCTbM8B9j/hEZcfXZCTbP6GCGkrxVx8aDl7E1s5DGmdO7x5R+dxrLD2B4+ORhDetlMYd22mopVnzqY5UdaQ8u16JNEp/m75UqT5NvcgtE+/s1Hr+3lhWKKvN7u9PxDSIoMT/I0/sje9fWwjeX29nzqHTw7hYTLCIeQv8c9+wGBFAAFArUq0MaI6jxIav10DKeHptycUHwMNyzP9hh7G4nHo+lEIT0/jWIrjv53+aVFLdAvBKQ2jyAKd/OhuQFCue3zMVMoTQ7Zl9HZk72CkBecaZhHnEzqjpOzueCweK0h27IvwED7scudpOPnY7ml6fEFdpHXZXcVz8TZbqirkHTLepfAOUBcyuadAKkOR+m5uU1UKkESexaY2yVEdWcVAeCM6p6FXlFeRMEebMbppkPeSFUPMRA9mhsUTOk5sbnGN2TVkSfUpcUMoQgz2bSqvGyR7sAZ9Un457swjwEEEnzijdMvd9YDj1wRq+tsq38zq5IaE50VMMXeBoVz2/2Bn8Mrp8kN7XIkrCui8wjclnG9BB1SbwjXPhE+7zE6GKh+oIRZua2RkamTpjwe+2oSihGVFeD7pSMh/Pgyxg1lxSVDKvbBdxNrBpot2OQN35+DkAU2exJMtUYAvzdPVx9d2elo' }
)

# ------------------------------------------------------------------ helpers ---
function Say([string]$Mark, [string]$Text, [string]$Color = 'Gray') { Write-Host ("{0} {1}" -f $Mark, $Text) -ForegroundColor $Color }
function Ok([string]$t)   { Say '[ ok ]' $t 'Green' }
function Warn([string]$t) { Say '[warn]' $t 'Yellow' }
function Fail([string]$t) { Say '[FAIL]' $t 'Red' }
function Fix([string]$t)  { Write-Host ("         -> {0}" -f $t) -ForegroundColor Cyan }
function Step([string]$t) { Write-Host ""; Write-Host "==> $t" -ForegroundColor White }

function Test-Admin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-Sha256Hex([byte[]]$Bytes) {
    $h = [Security.Cryptography.SHA256]::Create()
    try { return (($h.ComputeHash($Bytes) | ForEach-Object { $_.ToString('X2') }) -join '') } finally { $h.Dispose() }
}

function Get-Conf {
    if (Test-Path $ConfFile) { return (Get-Content $ConfFile -Raw | ConvertFrom-Json) }
    return [pscustomobject]@{ EOffice = '4'; User = ''; Version = '' }
}

function Get-ChosenSigners($Conf) {
    $ids = @('cris', 'ireps')
    switch ($Conf.EOffice) { '7' { $ids += 'eoffice7' } 'both' { $ids += 'eoffice', 'eoffice7' } default { $ids += 'eoffice' } }
    return @($Signers | Where-Object { $ids -contains $_.Id })
}

function Get-UninstallEntries([switch]$MachineOnly) {
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
              'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
    if (-not $MachineOnly) { $keys += 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' }
    return @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName })
}

function Get-StartupTargets {
    $sh = New-Object -ComObject WScript.Shell
    foreach ($d in @([Environment]::GetFolderPath('CommonStartup'))) {     # all-users: only admins can write it
        if (-not $d -or -not (Test-Path $d)) { continue }
        foreach ($l in Get-ChildItem $d -Filter *.lnk -ErrorAction SilentlyContinue) {
            $t = $sh.CreateShortcut($l.FullName).TargetPath
            if ($t) { $t }
        }
    }
}

# The folder a signer is installed in, or $null. Only places an administrator set up are trusted
# (machine-wide uninstall entry, all-users Startup shortcut), so another user of this PC cannot
# plant a program for the watchdog to start: a folder in C:\ alone is never enough.
function Find-SignerDir($S) {
    $cands = New-Object System.Collections.Generic.List[string]
    $known = $false
    foreach ($e in Get-UninstallEntries -MachineOnly) {
        if ($e.DisplayName -notmatch $S.Name) { continue }
        if ($S.Ver -and -not (($e.PSObject.Properties['DisplayVersion'] -and "$($e.DisplayVersion)".StartsWith($S.Ver)) -or $e.DisplayName -match [regex]::Escape($S.Ver))) { continue }
        $known = $true
        if ($e.PSObject.Properties['InstallLocation'] -and $e.InstallLocation) { $cands.Add($e.InstallLocation.Trim('"')) }
        if ($e.PSObject.Properties['DisplayIcon'] -and $e.DisplayIcon) { $cands.Add((Split-Path (($e.DisplayIcon -split ',')[0].Trim('"')) -Parent)) }
    }
    foreach ($t in Get-StartupTargets) {
        if ((Split-Path $t -Leaf) -ieq $S.Exe -and (-not $S.Ver -or $known -or $t -match [regex]::Escape($S.Ver))) { $cands.Add((Split-Path $t -Parent)) }
    }
    if ($known -and $S.Folder) {      # the vendor's default folders, only for a product the uninstall list knows
        foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, 'C:\')) {
            if ($base) { $cands.Add((Join-Path $base "$($S.Folder)\$($S.Folder)")); $cands.Add((Join-Path $base $S.Folder)) }
        }
    }
    foreach ($c in $cands) {
        if (-not $c -or -not (Test-Path -LiteralPath $c)) { continue }
        $exe = Join-Path $c $S.Exe
        if (-not (Test-Path -LiteralPath $exe)) {
            $f = Get-ChildItem -LiteralPath $c -Recurse -Depth 2 -Filter $S.Exe -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $f) { continue }
            $exe = $f.FullName
        }
        # an installer (running as SYSTEM/admin) leaves the folder and exe owned by administrators;
        # a copy another user planted is owned by that user
        if ((Test-AdminOwned (Split-Path $exe -Parent)) -and (Test-AdminOwned $exe)) { return (Split-Path $exe -Parent) }
        Warn "ignoring $exe for $($S.Label): not owned by administrators"
    }
    return $null
}

$TrustedOwners = 'S-1-5-32-544', 'S-1-5-18', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'   # Administrators, SYSTEM, TrustedInstaller

function Test-AdminOwned([string]$Path) {
    try { $o = (Get-Acl -LiteralPath $Path).GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { return $false }
    return ($TrustedOwners -contains $o)
}

# True if ordinary users may change files in $Dir (then anyone using this PC could replace the signer).
function Test-UserWritable([string]$Dir) {
    $open = 'S-1-1-0', 'S-1-5-11', 'S-1-5-32-545', 'S-1-5-4'      # Everyone, Authenticated Users, Users, INTERACTIVE
    $write = [Security.AccessControl.FileSystemRights]'WriteData, AppendData, Write, Modify, FullControl'
    foreach ($a in (Get-Acl $Dir).Access) {
        if ($a.AccessControlType -ne 'Allow') { continue }
        try { $sid = $a.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { continue }
        if ($open -contains $sid -and ($a.FileSystemRights -band $write)) { return $true }
    }
    return $false
}

function Get-ListenInfo([int]$Port) {
    return @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
}

function Test-OpenToNetwork([int]$Port) {
    foreach ($c in Get-ListenInfo $Port) {
        $a = "$($c.LocalAddress)"
        if (-not ($a -like '127.*' -or $a -eq '::1' -or $a -like '::ffff:127.*')) { return $true }
    }
    return $false
}

function Get-SignerProcesses($S, [string]$Dir) {
    $ids = @(Get-ListenInfo $S.Port | ForEach-Object { $_.OwningProcess })
    $d = $Dir.ToLower()
    $names = @('java.exe', 'javaw.exe', $S.Exe.ToLower())      # never an editor that has a file from the folder open
    foreach ($p in Get-CimInstance Win32_Process -ErrorAction SilentlyContinue) {
        if ($names -notcontains "$($p.Name)".ToLower()) { continue }
        $path = "$($p.ExecutablePath)".ToLower(); $cmd = "$($p.CommandLine)".ToLower()
        if (($path -and $path.StartsWith($d)) -or ($cmd -and $cmd.Contains($d))) { $ids += $p.ProcessId }
    }
    return @($ids | Where-Object { $_ -and $_ -ne $PID } | Sort-Object -Unique)
}

function Stop-Signer($S, [string]$Dir) {
    foreach ($id in Get-SignerProcesses $S $Dir) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
}

function Start-Signer($S, [string]$Dir) {
    Start-Process -FilePath (Join-Path $Dir $S.Exe) -WorkingDirectory $Dir
}

# Functional probe: the eOffice signer must answer /check/isLive over TLS, CRIS/IREPS must
# accept a WebSocket upgrade over TLS. Also reports whether Windows trusts the certificate.
function Invoke-Probe($S) {
    $r = @{ Ok = $false; Trusted = $false; Error = '' }
    $tcp = New-Object Net.Sockets.TcpClient
    try {
        $iar = $tcp.BeginConnect('127.0.0.1', $S.Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(4000)) { $r.Error = 'nothing listens on the port'; return $r }
        $tcp.EndConnect($iar)
        $script:SslErrors = $null
        $cb = [Net.Security.RemoteCertificateValidationCallback] { param($a, $c, $ch, $e) $script:SslErrors = $e; return $true }
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $cb)
        $ssl.ReadTimeout = 8000; $ssl.WriteTimeout = 8000
        $ssl.AuthenticateAsClient($S.TlsName, $null, [Security.Authentication.SslProtocols]::Tls12, $false)
        $r.Trusted = ($script:SslErrors -eq [Net.Security.SslPolicyErrors]::None)
        if ($S.Kind -eq 'http') {
            $req = "GET /check/isLive HTTP/1.0`r`nHost: $($S.TlsName):$($S.Port)`r`nOrigin: https://localhost`r`nConnection: close`r`n`r`n"
        } else {
            $key = [Convert]::ToBase64String([byte[]](1..16 | ForEach-Object { Get-Random -Maximum 256 }))
            $req = "GET / HTTP/1.1`r`nHost: 127.0.0.1:$($S.Port)`r`nUpgrade: websocket`r`nConnection: Upgrade`r`nSec-WebSocket-Key: $key`r`nSec-WebSocket-Version: 13`r`nOrigin: https://localhost`r`n`r`n"
        }
        $b = [Text.Encoding]::ASCII.GetBytes($req); $ssl.Write($b, 0, $b.Length); $ssl.Flush()
        $buf = New-Object byte[] 4096; $txt = ''
        while ($txt.Length -lt 65536) {
            $n = $ssl.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $txt += [Text.Encoding]::ASCII.GetString($buf, 0, $n)
            if ($S.Kind -eq 'http' -and $txt.Contains('version')) { break }
            if ($S.Kind -ne 'http' -and $txt.Contains("`r`n`r`n")) { break }
        }
        $first = ($txt -split "`r`n")[0]
        if ($S.Kind -eq 'http') { $r.Ok = ($first -match ' 200') -and ($txt -match 'success') }
        else {
            $r.Ok = ($first -match ' 101')
            try { $ssl.Write([byte[]](0x88, 0x80, 1, 2, 3, 4), 0, 6) } catch { }   # polite close frame
        }
        if (-not $r.Ok) { $r.Error = "unexpected answer: $first" }
    } catch { $r.Error = $_.Exception.Message } finally { $tcp.Close() }
    return $r
}

function Find-Java8 {
    foreach ($k in 'HKLM:\SOFTWARE\JavaSoft\Java Runtime Environment', 'HKLM:\SOFTWARE\JavaSoft\JRE', 'HKLM:\SOFTWARE\JavaSoft\Java Development Kit') {
        if (-not (Test-Path $k)) { continue }
        foreach ($v in Get-ChildItem $k -ErrorAction SilentlyContinue | Sort-Object PSChildName -Descending) {
            if ($v.PSChildName -notlike '1.8*') { continue }
            $h = (Get-ItemProperty $v.PSPath -ErrorAction SilentlyContinue).JavaHome
            if ($h -and (Test-Path (Join-Path $h 'bin\javaw.exe'))) { return $h.TrimEnd('\') }
            if ($h -and (Test-Path (Join-Path $h 'jre\bin\javaw.exe'))) { return (Join-Path $h 'jre') }
        }
    }
    return $null
}

function Get-PluggedTokenVids {
    $v = @()
    foreach ($d in Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue) {
        if ("$($d.InstanceId)" -match 'VID_([0-9A-F]{4})') { $v += $Matches[1] }
    }
    return @($v | Sort-Object -Unique | Where-Object { $Tokens.ContainsKey($_) })
}

function Test-Middleware([string]$Pattern) {
    return [bool](Get-UninstallEntries | Where-Object { $_.DisplayName -match $Pattern } | Select-Object -First 1)
}

function Test-RootTrusted($C) {
    foreach ($x in Get-ChildItem Cert:\LocalMachine\Root) { if ((Get-Sha256Hex $x.RawData) -eq $C.Sha) { return $true } }
    return $false
}

# ------------------------------------------------------- installer discovery ---
function Get-SearchRoots {
    $r = @()
    if ($From) { $r += ($From -split ';' | Where-Object { $_ }) }
    else { $r += $PSScriptRoot, (Join-Path $env:USERPROFILE 'Downloads'), (Join-Path $env:USERPROFILE 'Desktop') }
    return @($r | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique)
}

function Expand-VendorZips([string[]]$Roots) {
    $out = Join-Path $env:TEMP 'railway-dsc-unpack'
    foreach ($root in $Roots) {
        foreach ($pat in $Zips) {
            foreach ($z in Get-ChildItem $root -Recurse -Depth 3 -File -Filter $pat -ErrorAction SilentlyContinue) {
                $dest = Join-Path $out $z.BaseName
                if (-not (Test-Path $dest)) { Expand-Archive -Path $z.FullName -DestinationPath $dest -Force }
            }
        }
    }
    if (Test-Path $out) { return $out }
    return $null
}

# ProgramData lets every user create folders, so a $Root made in advance by someone else (or a
# link put in its place) could be changed under the elevated install. Each install therefore moves
# the old folder aside (rd /s /q removes links without following them) and builds a new one,
# owned by Administrators, with a protected ACL: administrators and SYSTEM may change it, users read.
function Reset-Root {
    $script:SelfText = Get-Content -LiteralPath $PSCommandPath -Raw      # this script may live in $Root
    $old = "$Root.old"
    if (Test-Path -LiteralPath $old) { & cmd.exe /d /c rd /s /q "`"$old`"" 2>$null; Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $old) { throw "could not remove $old" }
    if (Test-Path -LiteralPath $Root) { Move-Item -LiteralPath $Root -Destination $old -Force }
    $adm = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetOwner($adm)
    $acl.SetAccessRuleProtection($true, $false)
    $inh = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    foreach ($r in @(@('S-1-5-32-544', 'FullControl'), @('S-1-5-18', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule ((New-Object Security.Principal.SecurityIdentifier $r[0]), $r[1], $inh, 'None', 'Allow')))
    }
    # created with its ACL in one step: there is no moment where ProgramData's "users may add" applies
    if (Test-Path -LiteralPath $Root) { throw "$Root reappeared while installing; run install again" }
    [IO.Directory]::CreateDirectory($Root, $acl) | Out-Null       # also "succeeds" on something made there meanwhile, hence:
    if ((Get-Item -LiteralPath $Root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$Root is a link, not a folder; run install again" }
    Set-Acl -LiteralPath $Root -AclObject $acl
    if (-not (Test-AdminOwned $Root) -or @(Get-ChildItem -LiteralPath $Root -Force).Count) { throw "$Root is not a new administrators-only folder; run install again" }
}

# Installers are copied here, checked here and run from here, inside the protected $Root, so
# nothing can swap the file between the check and the elevated install.
function Get-Staging {
    $d = Join-Path $Root 'staging'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -ErrorAction Stop | Out-Null }
    return $d
}

# Returns @{ Path; Why } - a checked copy in the staging folder of the pinned build of $Id - or $null.
function Find-Installer([string]$Id, [string[]]$Roots) {
    $k = $Installers | Where-Object { $_.Id -eq $Id }
    $files = @()
    foreach ($root in $Roots) { $files += @(Get-ChildItem $root -Recurse -Depth 4 -File -Filter $k.Pattern -ErrorAction SilentlyContinue) }
    $stage = Get-Staging
    foreach ($f in $files) {
        $copy = Join-Path $stage $f.Name
        Copy-Item -LiteralPath $f.FullName -Destination $copy -Force
        $h = (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash
        if ($h -eq $k.Sha) {
            Unblock-File -LiteralPath $copy -ErrorAction SilentlyContinue    # drop the internet mark: silent installers stop at it
            return @{ Path = $copy; Why = "tested build, from $($f.FullName)" }
        }
        Remove-Item -LiteralPath $copy -Force
        Warn "ignoring $($f.FullName): not the tested build (SHA-256 $h)"
    }
    return $null
}

function Install-Msi([string]$Path, [string]$Log, [string[]]$Extra = @()) {
    $msiArgs = @('/i', "`"$Path`"", '/qn', '/norestart', '/l*v', "`"$Log`"") + $Extra
    $p = Start-Process msiexec.exe -ArgumentList $msiArgs -Wait -PassThru
    if ($p.ExitCode -notin 0, 3010, 1641) { throw "msiexec exit code $($p.ExitCode) (log: $Log)" }
    if ($p.ExitCode -ne 0) { Warn 'Windows wants a restart to finish this installation' }
}

# ------------------------------------------------------------------ install ---
function Install-Java8([string[]]$Roots) {
    $h = Find-Java8
    if ($h) { Ok "Java 8: $h"; return $h }
    $i = Find-Installer 'temurin8' $Roots
    $msi = if ($i) { $i.Path } else { $null }
    if (-not $msi) {
        $k = $Installers | Where-Object { $_.Id -eq 'temurin8' }
        Say '    ' 'Downloading Eclipse Temurin 8 (Java 8 runtime) from github.com/adoptium ...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $msi = Join-Path (Get-Staging) (Split-Path $k.Url -Leaf)
        Invoke-WebRequest $k.Url -OutFile $msi -UseBasicParsing
        if ((Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash -ne $k.Sha) { Remove-Item -LiteralPath $msi -Force; throw 'Java download is not the expected file (checksum differs)' }
    }
    # FeatureOracleJavaSoft writes HKLM\SOFTWARE\JavaSoft, where IREPSSigner's launcher looks for Java 8
    Install-Msi $msi (Join-Path $Root 'java8-install.log') @('ADDLOCAL=FeatureMain,FeatureEnvironment,FeatureJavaHome,FeatureOracleJavaSoft')
    $h = Find-Java8
    if (-not $h) { throw 'Java 8 was installed but cannot be found in the registry' }
    Ok "Java 8 installed: $h"
    return $h
}

# CrisSigner's launcher only uses a Java in a "jre" folder beside it, which its installer does not ship.
function Set-CrisJava([string]$Dir, [string]$JavaHome) {
    $j = Join-Path $Dir 'jre'
    if (Test-Path (Join-Path $j 'bin\javaw.exe')) { Ok "CrisSigner has its Java ($j)"; return }
    if (Test-Path $j) {
        $item = Get-Item $j -Force
        if ($item.LinkType -or -not (Get-ChildItem $j -Force -ErrorAction SilentlyContinue)) { cmd /c rmdir "$j" | Out-Null }
        else { Warn "$j exists without Java in it; leaving it alone. CrisSigner may not start."; return }
    }
    New-Item -ItemType Junction -Path $j -Target $JavaHome | Out-Null
    Ok "CrisSigner uses Java 8 through $j"
}

function Register-Watchdog([string]$User) {
    $ps = Join-Path $Root 'railway-dsc.ps1'
    Set-Content -LiteralPath $ps -Value $script:SelfText -NoNewline -Encoding UTF8
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$ps`" heal"
    # conhost --headless keeps the console window from flashing every 3 minutes (Windows 10 2004+)
    if ([Environment]::OSVersion.Version.Build -ge 19041) { $act = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe $psArgs" }
    else { $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-WindowStyle Hidden $psArgs" }
    $t1 = New-ScheduledTaskTrigger -AtLogOn -User $User
    $t2 = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 3) -RepetitionDuration (New-TimeSpan -Days 3650)
    $pr = New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Limited
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 3) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $TaskName -Action $act -Trigger $t1, $t2 -Principal $pr -Settings $set -Force | Out-Null
    Ok "watchdog task '$TaskName' runs every 3 minutes as $User"
}

function Invoke-InstallElevated([string]$Choice, [string]$User) {
    Reset-Root
    Start-Transcript -Path (Join-Path $Root 'install.log') -Force | Out-Null
    try {
        Write-Host "Railway DSC Signer Suite for Windows $Version - install (eOffice: $Choice, user: $User)"
        $conf = [pscustomobject]@{ EOffice = $Choice; User = $User; Version = $Version }
        $roots = Get-SearchRoots
        $u = Expand-VendorZips $roots
        if ($u) { $roots += $u }
        Say '    ' ("Looking for installers in: " + ($roots -join '; '))

        Step 'Java 8 for CrisSigner and IREPSSigner'
        $java = Install-Java8 $roots

        Step 'Signers'
        foreach ($s in Get-ChosenSigners $conf) {
            $dir = Find-SignerDir $s
            if ($dir) { Ok "$($s.Label) already installed in $dir"; continue }
            $i = Find-Installer $s.Id $roots
            if (-not $i) { Fail "$($s.Label): tested installer not found"; Fix "put the vendor's installer (.msi, or NIC's .zip) in Downloads or next to this script, then run install again"; continue }
            Say '    ' "Installing $($s.Label) from $($i.Path) ($($i.Why)) ..."
            Install-Msi $i.Path (Join-Path $Root "$($s.Id)-install.log")
            $dir = Find-SignerDir $s
            if ($dir) { Ok "$($s.Label) installed in $dir" } else { Fail "$($s.Label) installer finished but the program was not found" }
        }
        if ($Choice -eq 'both' -and -not (Find-SignerDir ($Signers | Where-Object { $_.Id -eq 'eoffice' }))) {
            Warn "eOffice 4.1.8 is gone after installing 7.0.6: NIC's installers may replace each other. Choose one with -EOffice 4 or -EOffice 7."
        }
        $cdir = Find-SignerDir ($Signers | Where-Object { $_.Id -eq 'cris' })
        if ($cdir -and $java) { Set-CrisJava $cdir $java }

        Step 'Certificates and network'
        foreach ($c in $RootCerts) {
            if (Test-RootTrusted $c) { Ok "$($c.Name) trusted"; continue }
            $bytes = [Convert]::FromBase64String($c.B64)
            if ((Get-Sha256Hex $bytes) -ne $c.Sha) { throw "embedded certificate $($c.Name) is damaged" }
            $tmp = Join-Path $env:TEMP 'railway-dsc-root.cer'
            [IO.File]::WriteAllBytes($tmp, $bytes)
            Import-Certificate -FilePath $tmp -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
            Remove-Item $tmp -Force
            Ok "$($c.Name) added to the trusted roots"
        }
        $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        if (Select-String -Path $hosts -Pattern ([regex]::Escape($HostsName)) -Quiet) { Ok "hosts entry for $HostsName present" }
        else {
            try { Add-Content -Path $hosts -Value "`r`n127.0.0.1 $HostsName" -Encoding ASCII; Ok "hosts entry added: 127.0.0.1 $HostsName" }
            catch { Fail "could not add the hosts entry (antivirus?): $($_.Exception.Message)"; Fix "add the line '127.0.0.1 $HostsName' to $hosts by hand" }
        }
        # The vendors' programs listen on every network interface. Firewall rules do not apply to
        # 127.0.0.1, so this blocks other computers without affecting the browser on this PC.
        if (Get-NetFirewallRule -DisplayName $FwRule -ErrorAction SilentlyContinue) { Ok 'firewall rule present: signer ports closed to the network' }
        else {
            New-NetFirewallRule -DisplayName $FwRule -Direction Inbound -Protocol TCP -LocalPort 2039, 2175, 55101, 55103 -Action Block -Profile Any | Out-Null
            Ok 'firewall rule added: signer ports closed to the network'
        }

        Step 'DSC token'
        $vids = Get-PluggedTokenVids
        if (-not $vids) { Warn 'no known DSC token plugged in: its driver was not checked. Plug it in and run install again.' }
        foreach ($v in $vids) {
            $t = $Tokens[$v]
            if (Test-Middleware $t.Middleware) { Ok "$($t.Name): driver installed"; continue }
            $i = if ($t.Installer) { Find-Installer $t.Installer $roots } else { $null }
            if (-not $i) { Fail "$($t.Name) plugged in but its Windows driver is not installed"; Fix "install the driver from the token vendor (or e-mudhra.com > Repository), then run install again"; continue }
            Say '    ' "Installing the $($t.Name) driver ($($i.Why)) ..."
            $p = Start-Process $i.Path -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
            if ($p.ExitCode -eq 0) { Ok "$($t.Name) driver installed" } else { Fail "$($t.Name) driver installer exit code $($p.ExitCode)" }
        }

        Step 'Watchdog'
        $conf | ConvertTo-Json | Set-Content $ConfFile -Encoding UTF8
        Register-Watchdog $User
        Start-ScheduledTask -TaskName $TaskName      # starts the signers in the user's own session
    } catch {
        Fail $_.Exception.Message
        throw
    } finally { Stop-Transcript | Out-Null }
}

function Invoke-Install {
    $choice = $EOffice
    if (-not $choice) {
        $old = Get-Conf
        Write-Host 'Which eOffice signer do your portals need?'
        Write-Host '  4    = NIC 4.1.8, port 55101 (railway eOffice; default)'
        Write-Host '  7    = NIC 7.0.6, port 55103'
        Write-Host '  both = both side by side'
        $choice = Read-Host "Choice [$($old.EOffice)]"
        if (-not $choice) { $choice = $old.EOffice }
        if ($choice -notin '4', '7', 'both') { throw "unknown choice '$choice'" }
    }
    $user = if ($ForUser) { $ForUser } else { "$env:USERDOMAIN\$env:USERNAME" }
    if (Test-Admin) { Invoke-InstallElevated $choice $user }
    else {
        $from = if ($From) { $From } else { (Get-SearchRoots) -join ';' }
        Write-Host 'Administrator rights are needed (installers, certificates, firewall). Windows will ask now ...'
        $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" install -EOffice $choice -ForUser `"$user`" -From `"$from`""
        try { $p = Start-Process powershell.exe -Verb RunAs -ArgumentList $a -Wait -PassThru }
        catch { throw 'administrator rights were refused, nothing was installed' }
        $log = Join-Path $Root 'install.log'
        if (Test-Path $log) {             # show the elevated window's output, without the transcript header
            $show = $false
            foreach ($l in Get-Content $log) {
                if ($l -like 'Railway DSC Signer Suite*') { $show = $true }
                if ($show -and $l -notmatch '^\*{10}|^Windows PowerShell transcript end|^End time') { Write-Host $l }
            }
        }
        if ($p.ExitCode -ne 0) { Fail "install stopped (exit code $($p.ExitCode)); full log: $log" }
    }
    Write-Host ''
    Say '    ' 'Waiting 20 seconds for the signers to start ...'
    Start-Sleep -Seconds 20
    Invoke-Doctor
}

# ------------------------------------------------------------------- doctor ---
function Invoke-Doctor {
    $conf = Get-Conf
    $script:Warns = 0; $script:Fails = 0
    function DOk([string]$t) { Ok $t }
    function DWarn([string]$t) { Warn $t; $script:Warns++ }
    function DFail([string]$t) { Fail $t; $script:Fails++ }

    Write-Host "Railway DSC Signer Suite for Windows $Version - doctor"
    Step 'System'
    $os = Get-CimInstance Win32_OperatingSystem
    DOk "$($os.Caption) $($os.OSArchitecture), build $($os.BuildNumber); PowerShell $($PSVersionTable.PSVersion)"
    if (-not [Environment]::Is64BitProcess) { DWarn 'this is 32-bit PowerShell: open the normal (64-bit) Windows Terminal / PowerShell' }
    $java = Find-Java8
    if ($java) { DOk "Java 8: $java" } else { DFail 'no Java 8: CrisSigner and IREPSSigner cannot start'; Fix 'run install' }

    Step 'Signers'
    foreach ($s in Get-ChosenSigners $conf) {
        $dir = Find-SignerDir $s
        if (-not $dir) { DFail "$($s.Label) not installed"; Fix 'run install (with its installer in Downloads)'; continue }
        if ($s.Id -eq 'cris' -and -not (Test-Path (Join-Path $dir 'jre\bin\javaw.exe'))) { DFail "CrisSigner has no Java in $dir\jre"; Fix 'run install' }
        $p = Invoke-Probe $s
        if (-not $p.Ok) { DFail "$($s.Label) (port $($s.Port)) not answering: $($p.Error)"; Fix 'railway-dsc.ps1 restart  (the watchdog also restarts it within 3 minutes)' }
        elseif (-not $p.Trusted) { DWarn "$($s.Label) answers on port $($s.Port) but Windows does not trust its certificate: the portal will say it cannot reach the signer"; Fix $(if ($s.Kind -eq 'http') { 'run install (adds eOfficeCA2022 and the hosts entry)' } else { "run $dir\certificate.bat once, then restart the browser" }) }
        else { DOk "$($s.Label) answers on port $($s.Port) with a trusted certificate ($dir)" }
        if (Test-UserWritable $dir) { DWarn "$dir can be changed by every user of this PC (the vendor's install folder): on a shared PC someone could replace the signer"; Fix 'only let people you trust log in to this PC, or reinstall the signer into Program Files' }
        if (Test-OpenToNetwork $s.Port) {
            $rule = Get-NetFirewallRule -DisplayName $FwRule -ErrorAction SilentlyContinue
            if ($rule -and $rule.Enabled -eq 'True') { DOk "port $($s.Port) listens on all interfaces, but the firewall rule keeps other computers out" }
            else { DWarn "port $($s.Port) is open to other computers on the network (they could make the signer ask for your PIN)"; Fix 'run install (adds a firewall rule)' }
        }
    }
    $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if (Select-String -Path $hosts -Pattern ([regex]::Escape($HostsName)) -Quiet) { DOk "hosts entry for $HostsName" } else { DFail "no hosts entry for $HostsName (the eOffice portal cannot find the signer)"; Fix 'run install' }

    Step 'Certificates'
    foreach ($c in $RootCerts) { if (Test-RootTrusted $c) { DOk "$($c.Name) trusted" } else { DWarn "$($c.Name) not in the trusted roots"; Fix 'run install' } }

    Step 'DSC token'
    $vids = Get-PluggedTokenVids
    if (-not $vids) { DWarn 'no known DSC token plugged in'; Fix 'plug the token in (try another USB port)' }
    foreach ($v in $vids) {
        $t = $Tokens[$v]
        if (Test-Middleware $t.Middleware) { DOk "$($t.Name) plugged in, driver installed" }
        else { DFail "$($t.Name) plugged in but its Windows driver is missing"; Fix 'install it from the token vendor, then run install again' }
    }
    $now = Get-Date
    $dsc = @(Get-ChildItem Cert:\CurrentUser\My -ErrorAction SilentlyContinue | Where-Object { $_.HasPrivateKey -and $_.NotAfter -gt $now -and $_.Issuer -match 'CA' })
    if ($dsc) { foreach ($c in $dsc) { DOk ("certificate visible to Windows: {0}, valid until {1:dd-MM-yyyy}" -f $c.GetNameInfo('SimpleName', $false), $c.NotAfter) } }
    elseif ($vids) { DWarn 'the token is plugged in but Windows shows no certificate from it'; Fix 'unplug and replug it; if that does not help, reinstall its driver' }

    Step 'Watchdog'
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) { DOk "task '$TaskName' is $($task.State)" } else { DWarn 'watchdog task missing'; Fix 'run install' }
    $log = Join-Path $UserDir 'heal.log'
    if (Test-Path $log) { Write-Host '    Last watchdog actions:'; Get-Content $log -Tail 4 | ForEach-Object { Write-Host "      $_" } }

    Write-Host ''
    if ($script:Fails) { Fail "$($script:Fails) failure(s), $($script:Warns) warning(s)." }
    elseif ($script:Warns) { Warn "$($script:Warns) warning(s), no failures." }
    else { Ok 'everything ok.' }
}

# --------------------------------------------------------------- heal/restart ---
function Write-HealLog([string]$t) {
    New-Item -ItemType Directory -Force -Path $UserDir | Out-Null
    $log = Join-Path $UserDir 'heal.log'
    if ((Test-Path $log) -and (Get-Item $log).Length -gt 1MB) { Move-Item $log "$log.old" -Force }
    Add-Content -Path $log -Value ("{0:yyyy-MM-dd HH:mm:ss} {1}" -f (Get-Date), $t)
}

function Invoke-Heal {
    New-Item -ItemType Directory -Force -Path $UserDir | Out-Null
    foreach ($s in Get-ChosenSigners (Get-Conf)) {
        $dir = Find-SignerDir $s
        if (-not $dir) { continue }
        $state = Join-Path $UserDir "$($s.Id).fails"
        if ((Invoke-Probe $s).Ok) { Remove-Item $state -ErrorAction SilentlyContinue; continue }
        if (-not (Get-SignerProcesses $s $dir)) {
            Write-HealLog "STARTED $($s.Label): not running"; Start-Signer $s $dir; continue
        }
        $n = 1 + [int](Get-Content $state -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($n -lt 2) { Set-Content $state $n; continue }          # one miss can be a slow start
        Write-HealLog "RESTARTED $($s.Label): running but not answering on port $($s.Port)"
        Stop-Signer $s $dir; Start-Sleep -Seconds 2; Start-Signer $s $dir
        Remove-Item $state -ErrorAction SilentlyContinue
    }
}

function Invoke-Restart {
    foreach ($s in Get-ChosenSigners (Get-Conf)) {
        $dir = Find-SignerDir $s
        if (-not $dir) { Warn "$($s.Label) not installed"; continue }
        Stop-Signer $s $dir; Start-Sleep -Seconds 1; Start-Signer $s $dir
        Ok "$($s.Label) restarted"
    }
}

function Invoke-Uninstall {
    if (-not (Test-Admin)) {
        Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" uninstall"
        return
    }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-NetFirewallRule -DisplayName $FwRule -ErrorAction SilentlyContinue
    foreach ($d in @($Root, "$Root.old")) { if (Test-Path -LiteralPath $d) { & cmd.exe /d /c rd /s /q "`"$d`"" 2>$null } }   # rd does not follow links
    Ok 'watchdog task, firewall rule and settings removed'
    Write-Host 'The signers, Java 8 and the root certificates stay installed. Remove the signers in'
    Write-Host 'Settings > Apps if you no longer need them.'
}

switch ($Command.ToLower()) {
    'install'   { Invoke-Install }
    'repair'    { Invoke-Install }
    'doctor'    { Invoke-Doctor }
    'status'    { Invoke-Doctor }
    'heal'      { Invoke-Heal }
    'restart'   { Invoke-Restart }
    'uninstall' { Invoke-Uninstall }
    default     { foreach ($l in Get-Content $PSCommandPath) { if ($l -eq '#>') { break }; if ($l -ne '<#') { Write-Host $l } } }
}
