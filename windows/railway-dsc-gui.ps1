<#
Railway DSC Signer Suite for Windows - Native Desktop GUI (PowerShell 5.1 + WinForms)

Provides one unified window to:
  1. Detect DSC USB tokens, install/run token vendor drivers, and install/repair/control
     eOffice (4.1.8 / 7.0.6), CrisSigner, and IREPSSigner.
  2. Read and filter all diagnostic issues from `railway-dsc.ps1 doctor` (with suggested fixes).
  3. Inspect watchdog, installer, and signer logs and export a diagnostic report.

Usage:
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\railway-dsc-gui.ps1
#>
[CmdletBinding()]
param(
    [string]$SuiteScript = ''
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$Here = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $SuiteScript) { $SuiteScript = Join-Path $Here 'railway-dsc.ps1' }
$RootDir = Join-Path $(if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }) 'railway-dsc'
$UserDir = Join-Path $env:LOCALAPPDATA 'railway-dsc'

$TokenTable = @{
    '055C' = @{ Name = 'Longmai mToken CryptoID';      Middleware = 'CryptoID|mToken' }
    '096E' = @{ Name = 'Feitian ePass2003';            Middleware = 'ePass2003|Feitian' }
    '2CCF' = @{ Name = 'Hypersecu HYP2003';            Middleware = 'HYP2003|Hypersecu' }
    '338C' = @{ Name = 'InnaIT KeyDSC';                Middleware = 'InnaIT' }
    '163C' = @{ Name = 'WatchData ProxKey / TrustKey'; Middleware = 'ProxKey|WatchData|TrustKey' }
    '0529' = @{ Name = 'SafeNet eToken';               Middleware = 'SafeNet' }
    '08E6' = @{ Name = 'Gemalto token';                Middleware = 'SafeNet|Gemalto|IDGo|Classic Client' }
    '24DC' = @{ Name = 'Aladdin JaCarta';              Middleware = 'JaCarta' }
}

$DriverDownloadDir = Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'emudhra-drivers'

# Token drivers from eMudhra Repository & latest verified OEM / CA portals
$EMudhraCatalog = @(
    @{ Id = 'mtoken';          Name = 'Longmai mToken CryptoID (Latest OEM EXE)';   Vid = '055C'; Middleware = 'CryptoID|mToken';           Primary = $true;  Url = 'https://prodigisign.com/mtokendriver/mToken_CryptoID.exe';                                  File = 'mToken_CryptoID.exe' }
    @{ Id = 'mtoken_v319';     Name = 'Longmai mToken CryptoID V3.19 Setup (ZIP)';  Vid = '055C'; Middleware = 'CryptoID|mToken';           Primary = $false; Url = 'https://www.svsdigisign.com/uploads/new_usb_tokens/CryptoID_Setup_new_V319.zip';            File = 'CryptoID_Setup_new_V319.zip' }
    @{ Id = 'hypersecu_fips';  Name = 'Hypersecu HYP2003 FIPS 140-3 (OEM Setup)';   Vid = '2CCF'; Middleware = 'HYP2003|Hypersecu';         Primary = $true;  Url = 'https://www.hypersecu.com/_files/archives/f34f4c_c2aecf73cae249a2ac8351b2260b41b7.zip?dn=HYP2003-Setup-FIPS140-3.zip'; File = 'HYP2003-Setup-FIPS140-3.zip' }
    @{ Id = 'hypersecu_std';   Name = 'Hypersecu HYP2003 Standard Setup (Mirror)';  Vid = '2CCF'; Middleware = 'HYP2003|Hypersecu';         Primary = $false; Url = 'https://www.svsdigisign.com/uploads/new_usb_tokens/HyperPKI_HYP2003_Setup.zip';             File = 'HyperPKI_HYP2003_Setup.zip' }
    @{ Id = 'epass2003_setup'; Name = 'Feitian ePass 2003 Auto (New — ZIP)';        Vid = '096E'; Middleware = 'ePass2003|Feitian|eps2003'; Primary = $true;  Url = 'https://www.e-mudhra.com/Repository/downloads/ePass2003_Setup.zip';                         File = 'ePass2003_Setup.zip' }
    @{ Id = 'epass2003_exe';   Name = 'Feitian ePass 2003 Auto (India Setup EXE)';  Vid = '096E'; Middleware = 'ePass2003|Feitian|eps2003'; Primary = $false; Url = 'https://www.e-mudhra.com/Repository/downloads/ePass2003India-Setup.exe';                    File = 'ePass2003India-Setup.exe' }
    @{ Id = 'proxkey_cp';      Name = 'WatchData ProxKey (Cryptoplanet OEM ZIP)';   Vid = '163C'; Middleware = 'ProxKey|WatchData';         Primary = $true;  Url = 'https://www.support.cryptoplanet.in/DownloadFiles/WD_PROXKey_new.zip';                      File = 'WD_PROXKey_new.zip' }
    @{ Id = 'proxkey';         Name = 'WatchData ProxKey (eMudhra EXE)';            Vid = '163C'; Middleware = 'ProxKey|WatchData';         Primary = $false; Url = 'https://www.e-mudhra.com/Repository/downloads/WD_PROXKey_new.exe';                          File = 'WD_PROXKey_new.exe' }
    @{ Id = 'trustkey';        Name = 'WatchData TrustKey';                         Vid = '163C'; Middleware = 'TrustKey|TRUSTKEY';         Primary = $true;  Url = 'https://www.e-mudhra.com/Repository/downloads/Trust_Key.exe';                               File = 'Trust_Key.exe' }
    @{ Id = 'emudhra_wd';      Name = 'eMudhra WatchData Token';                    Vid = '163C'; Middleware = 'eMudhra|WatchData';         Primary = $true;  Url = 'https://www.e-mudhra.com/Repository/downloads/eMudhra_User.zip';                            File = 'eMudhra_User.zip' }
    @{ Id = 'innait';          Name = 'Precision InnaIT KeyDSC (Official OEM)';     Vid = '338C'; Middleware = 'InnaIT';                    Primary = $true;  Url = 'https://dsc.innait.com/innaitkey-dsc/files/INNAITKEY-DSC/Windows/InnaITDSC_Setup.exe';      File = 'InnaITDSC_Setup.exe' }
    @{ Id = 'innait_driver';   Name = 'Precision InnaIT KeyDSC (Driver-Only OEM)';  Vid = '338C'; Middleware = 'InnaIT';                    Primary = $false; Url = 'https://dsc.innait.com/innaitkey-dsc/files/INNAITKEY-DSC/Without-UI/Windows/InnaITDSC_Driver_Setup.exe'; File = 'InnaITDSC_Driver_Setup.exe' }
    @{ Id = 'safenet_109_x64'; Name = 'SafeNet Authentication Client 10.9 R1 (x64)';Vid = '0529'; Middleware = 'SafeNet|Safenet';           Primary = $false; Arch = '64'; Url = 'https://gitlab.com/harica/drivers/-/raw/main/Safenet/Windows_10_11/SafeNetAuthenticationClient-x64-10.9-R1.msi'; File = 'SafeNetAuthenticationClient-x64-10.9-R1.msi' }
    @{ Id = 'safenet_109_x32'; Name = 'SafeNet Authentication Client 10.9 R1 (x32)';Vid = '0529'; Middleware = 'SafeNet|Safenet';           Primary = $false; Arch = '32'; Url = 'https://gitlab.com/harica/drivers/-/raw/main/Safenet/Windows_10_11/SafeNetAuthenticationClient-x32-10.9-R1.msi'; File = 'SafeNetAuthenticationClient-x32-10.9-R1.msi' }
    @{ Id = 'safenet_100';     Name = 'SafeNet Authentication Client 10.0 (eMudhra)';Vid = '0529'; Middleware = 'SafeNet|Safenet';          Primary = $false; Url = 'https://www.e-mudhra.com/Repository/downloads/SafeNetAuthenticationClient-x32-x64-10.0.zip'; File = 'SafeNetAuthenticationClient-x32-x64-10.0.zip' }
    @{ Id = 'aladdin_x64';     Name = 'Aladdin eToken PKI Client 5.1 SP1 (x64)';    Vid = '0529'; Middleware = 'eToken|PKI Client|SafeNet'; Primary = $false; Url = 'https://www.e-mudhra.com/Repository/downloads/eToken_PKIClient-x64bit-5.1SP1.zip';         File = 'eToken_PKIClient-x64bit-5.1SP1.zip' }
    @{ Id = 'aladdin_x32';     Name = 'Aladdin eToken PKI Client 5.1 SP1 (x32)';    Vid = '0529'; Middleware = 'eToken|PKI Client|SafeNet'; Primary = $false; Url = 'https://www.e-mudhra.com/Repository/downloads/eToken_PKIClient-x32bit-5.1SP1.zip';         File = 'eToken_PKIClient-x32bit-5.1SP1.zip' }
)

function Get-InstalledProgramEntries {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    return @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName })
}

function Get-PluggedTokenVids {
    $plugged = @()
    try {
        foreach ($d in Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue) {
            if ("$($d.InstanceId)" -match 'VID_([0-9A-F]{4})') {
                $vid = $Matches[1].ToUpper()
                if ($TokenTable.ContainsKey($vid) -and ($plugged -notcontains $vid)) { $plugged += $vid }
            }
        }
    } catch { }
    return ,$plugged
}

function Get-TokenSummary {
    $plugged = Get-PluggedTokenVids
    if (-not $plugged) { return 'USB Token: none detected (plug token in before signing)' }
    $entries = Get-InstalledProgramEntries
    $parts = foreach ($v in $plugged) {
        $info = $TokenTable[$v]
        $ok = [bool]($entries | Where-Object { $_.DisplayName -match $info.Middleware } | Select-Object -First 1)
        "{0} ({1})" -f $info.Name, $(if ($ok) { 'driver OK' } else { 'driver MISSING' })
    }
    return 'USB Token: ' + ($parts -join ', ')
}

function Get-CatalogStatus($Spec, $Entries, $PluggedVids) {
    $installed = [bool]($Entries | Where-Object { $_.DisplayName -match $Spec.Middleware } | Select-Object -First 1)
    $plugged = $PluggedVids -contains $Spec.Vid
    $cached = ''
    if ($Spec.File) {
        $cand = Join-Path $DriverDownloadDir $Spec.File
        if ((Test-Path -LiteralPath $cand) -and ((Get-Item -LiteralPath $cand).Length -gt 1024)) { $cached = $cand }
    }
    $parts = @()
    if ($plugged) { $parts += 'Plugged' }
    if ($installed) { $parts += 'Installed' }
    elseif ($cached) { $parts += 'Downloaded' }
    elseif ($Spec.Url) { $parts += 'Download ready' }
    else { $parts += 'Vendor Portal' }
    return @{ Installed = $installed; Cached = $cached; Label = ($parts -join ' | ') }
}

function Download-DriverPackage([string]$Url, [string]$FileName) {
    if (-not $Url -or -not $Url.StartsWith('https://')) { throw "Refusing non-HTTPS driver URL: $Url" }
    if (-not (Test-Path -LiteralPath $DriverDownloadDir)) { [void](New-Item -ItemType Directory -Path $DriverDownloadDir -Force) }
    $dest = Join-Path $DriverDownloadDir $FileName
    if ((Test-Path -LiteralPath $dest) -and ((Get-Item -LiteralPath $dest).Length -gt 1024)) {
        $txtConsole.AppendText("[ ok ] Using cached installer: $dest`r`n")
        return $dest
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $part = "$dest.part"
    $txtConsole.AppendText("[..] Downloading $FileName from $Url...`r`n")
    $txtConsole.Refresh()
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', 'RailwayDSC-GUI/1.0')
    try {
        $wc.DownloadFile($Url, $part)
        if (-not (Test-Path -LiteralPath $part) -or ((Get-Item -LiteralPath $part).Length -le 0)) {
            throw "Empty file downloaded from $Url"
        }
        Move-Item -LiteralPath $part -Destination $dest -Force
        $mb = [math]::Round((Get-Item -LiteralPath $dest).Length / 1MB, 2)
        $txtConsole.AppendText("[ok] Saved $FileName ($mb MB) -> $dest`r`n")
        return $dest
    } catch {
        if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
        throw
    } finally {
        $wc.Dispose()
    }
}

function Invoke-DriverPackageFile([string]$Path) {
    $runPath = $Path
    if ($Path -like '*.zip') {
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($Path)
        $unpackDir = Join-Path $DriverDownloadDir "unpacked\$stem"
        if (Test-Path -LiteralPath $unpackDir) { Remove-Item -LiteralPath $unpackDir -Recurse -Force -ErrorAction SilentlyContinue }
        [void](New-Item -ItemType Directory -Path $unpackDir -Force)
        $txtConsole.AppendText("[..] Unpacking $Path...`r`n")
        Expand-Archive -LiteralPath $Path -DestinationPath $unpackDir -Force
        $candidates = @(Get-ChildItem -LiteralPath $unpackDir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { ($_.Extension -in '.exe', '.msi') -and ($_.Name -notmatch 'uninst|remove') })
        if (-not $candidates) {
            throw "No .exe or .msi setup found inside $Path (unpacked to $unpackDir)"
        }
        $is64 = [Environment]::Is64BitOperatingSystem
        if ($candidates.Count -gt 1) {
            $archWant = if ($is64) { 'x64|amd64|64bit|win64' } else { 'x86|x32|32bit|win32' }
            $archBad  = if ($is64) { 'x86|x32|32bit|win32' } else { 'x64|amd64|64bit|win64' }
            $archMatches = @($candidates | Where-Object { ($_.FullName -match $archWant) -and ($_.FullName -notmatch $archBad) })
            if ($archMatches) { $candidates = $archMatches }
            else {
                $notWrong = @($candidates | Where-Object { $_.FullName -notmatch $archBad })
                if ($notWrong) { $candidates = $notWrong }
            }
        }
        $preferred = $candidates | Where-Object { $_.Name -match 'setup|install|epass|proxkey|trust|emudhra|etoken|safenet|innait' } | Select-Object -First 1
        if (-not $preferred) { $preferred = $candidates | Select-Object -First 1 }
        $runPath = $preferred.FullName
        $txtConsole.AppendText("[ok] Extracted setup: $runPath`r`n")
    }
    $txtConsole.AppendText("[..] Launching elevated installer: $runPath`r`n")
    if ($runPath -like '*.msi') {
        Start-Process msiexec.exe -Verb RunAs -ArgumentList "/i `"$runPath`"" -Wait
    } else {
        Start-Process -FilePath $runPath -Verb RunAs -Wait
    }
}

function Parse-DoctorLines([string[]]$Lines) {
    $items = New-Object System.Collections.Generic.List[object]
    $section = 'General'
    $last = $null
    $counts = @{ FAIL = 0; WARN = 0; OK = 0 }
    foreach ($raw in $Lines) {
        if (-not $raw) { continue }
        $t = $raw.Trim()
        if (-not $t -or $t -like 'Railway DSC Signer Suite*') { continue }
        if ($t -match '^==>\s*(.+)$') {
            $section = $Matches[1].Trim()
            $last = $null
            continue
        }
        if ($t -match '^\[( ok |warn|FAIL)\]\s*(.+)$') {
            $tag = $Matches[1].Trim()
            $sev = if ($tag -eq 'ok') { 'OK' } elseif ($tag -eq 'warn') { 'WARN' } else { 'FAIL' }
            $counts[$sev]++
            $obj = [pscustomobject]@{
                Severity = $sev
                Section  = $section
                Message  = $Matches[2].Trim()
                Fix      = ''
            }
            $items.Add($obj)
            $last = $obj
            continue
        }
        if ($t -match '^->\s*(.+)$' -and $null -ne $last) {
            $last.Fix = if ($last.Fix) { "$($last.Fix) | $($Matches[1].Trim())" } else { $Matches[1].Trim() }
        }
    }
    return @{ Items = $items; Counts = $counts }
}

function Get-AvailableLogFiles {
    $list = [ordered]@{}
    $list['Watchdog log (%LOCALAPPDATA%\railway-dsc\heal.log)'] = Join-Path $UserDir 'heal.log'
    $list['Main install log (%ProgramFiles%\railway-dsc\install.log)'] = Join-Path $RootDir 'install.log'
    if (Test-Path -LiteralPath $RootDir) {
        foreach ($f in Get-ChildItem -LiteralPath $RootDir -Filter '*-install.log' -File -ErrorAction SilentlyContinue) {
            $list["MSI log ($($f.Name))"] = $f.FullName
        }
    }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, 'C:\')) {
        if (-not $base -or -not (Test-Path -LiteralPath $base)) { continue }
        foreach ($sub in @('CrisSigner', 'IREPSSigner', 'DigitalSignerService', 'Digital Signer Service')) {
            $d = Join-Path $base $sub
            if (-not (Test-Path -LiteralPath $d)) { continue }
            foreach ($lf in Get-ChildItem -LiteralPath $d -Recurse -Depth 2 -Filter '*.log' -File -ErrorAction SilentlyContinue | Select-Object -First 6) {
                $list["$sub ($($lf.Name))"] = $lf.FullName
            }
        }
    }
    return $list
}

function Read-FilteredLog([string]$Path, [bool]$ErrorsOnly, [string]$Query, [int]$Tail = 300) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return "(Log file not found: $Path)" }
    try {
        $lines = Get-Content -LiteralPath $Path -Tail $Tail -ErrorAction Stop
        if ($ErrorsOnly) { $lines = @($lines | Where-Object { $_ -match 'error|fail|warn|exception|denied|refused|expired|timeout' }) }
        if ($Query) { $lines = @($lines | Where-Object { $_.IndexOf($Query, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
        if (-not $lines) { return '(No matching log lines)' }
        return ($lines -join [Environment]::NewLine)
    } catch {
        return "(Could not read $Path : $($_.Exception.Message))"
    }
}

# ---- Build WinForms UI -------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Railway DSC Manager (Windows)'
$form.Size = New-Object System.Drawing.Size(960, 700)
$form.MinimumSize = New-Object System.Drawing.Size(720, 520)
$form.FormBorderStyle = 'Sizable'
$form.MaximizeBox = $true
$form.MinimizeBox = $true
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)

$topPanel = New-Object System.Windows.Forms.Panel
$topPanel.Dock = 'Top'
$topPanel.Height = 68
$topPanel.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 6)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = 'Railway DSC Signer Suite — Universal Manager'
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)
$lblTitle.Location = New-Object System.Drawing.Point(12, 6)
$lblTitle.AutoSize = $true

$lblToken = New-Object System.Windows.Forms.Label
$lblToken.Text = 'USB Token: checking...'
$lblToken.Location = New-Object System.Drawing.Point(12, 34)
$lblToken.Size = New-Object System.Drawing.Size(560, 22)

$lblDoctorBadge = New-Object System.Windows.Forms.Label
$lblDoctorBadge.Text = 'Doctor: pending...'
$lblDoctorBadge.Location = New-Object System.Drawing.Point(580, 34)
$lblDoctorBadge.Size = New-Object System.Drawing.Size(220, 22)
$lblDoctorBadge.Anchor = 'Top,Right'

$btnRefreshAll = New-Object System.Windows.Forms.Button
$btnRefreshAll.Text = 'Refresh All'
$btnRefreshAll.Location = New-Object System.Drawing.Point(820, 18)
$btnRefreshAll.Size = New-Object System.Drawing.Size(110, 32)
$btnRefreshAll.Anchor = 'Top,Right'

$topPanel.Controls.AddRange(@($lblTitle, $lblToken, $lblDoctorBadge, $btnRefreshAll))

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = 'Fill'

# ==================== TAB 1: INSTALL & SERVICES ===============================
$tabInstall = New-Object System.Windows.Forms.TabPage('Install & Services')
$tabInstall.Padding = New-Object System.Windows.Forms.Padding(10)

$grpDriver = New-Object System.Windows.Forms.GroupBox
$grpDriver.Text = '1. USB Token Drivers (eMudhra & Latest OEM) & Installer Search Folder'
$grpDriver.Location = New-Object System.Drawing.Point(10, 10)
$grpDriver.Size = New-Object System.Drawing.Size(910, 155)
$grpDriver.Anchor = 'Top,Left,Right'

$lblCatalog = New-Object System.Windows.Forms.Label
$lblCatalog.Text = 'eMudhra Token Drivers:'
$lblCatalog.Location = New-Object System.Drawing.Point(12, 26)
$lblCatalog.AutoSize = $true

$cmbCatalog = New-Object System.Windows.Forms.ComboBox
$cmbCatalog.DropDownStyle = 'DropDownList'
$cmbCatalog.Location = New-Object System.Drawing.Point(225, 23)
$cmbCatalog.Size = New-Object System.Drawing.Size(345, 25)
$cmbCatalog.Anchor = 'Top,Left,Right'

$btnDlDrv = New-Object System.Windows.Forms.Button
$btnDlDrv.Text = 'Download & Run'
$btnDlDrv.Location = New-Object System.Drawing.Point(580, 22)
$btnDlDrv.Size = New-Object System.Drawing.Size(135, 26)
$btnDlDrv.Anchor = 'Top,Right'

$btnDlAllDrv = New-Object System.Windows.Forms.Button
$btnDlAllDrv.Text = 'Download & Run All Missing'
$btnDlAllDrv.Location = New-Object System.Drawing.Point(722, 22)
$btnDlAllDrv.Size = New-Object System.Drawing.Size(173, 26)
$btnDlAllDrv.Anchor = 'Top,Right'

$lblCatalogNote = New-Object System.Windows.Forms.Label
$lblCatalogNote.Text = ''
$lblCatalogNote.ForeColor = [System.Drawing.SystemColors]::GrayText
$lblCatalogNote.Location = New-Object System.Drawing.Point(225, 52)
$lblCatalogNote.Size = New-Object System.Drawing.Size(670, 22)
$lblCatalogNote.Anchor = 'Top,Left,Right'

$lblFrom = New-Object System.Windows.Forms.Label
$lblFrom.Text = 'Installer / Driver Folder(s) (-From):'
$lblFrom.Location = New-Object System.Drawing.Point(12, 82)
$lblFrom.AutoSize = $true

$txtFrom = New-Object System.Windows.Forms.TextBox
$txtFrom.Location = New-Object System.Drawing.Point(225, 79)
$txtFrom.Size = New-Object System.Drawing.Size(560, 24)
$txtFrom.Anchor = 'Top,Left,Right'
$txtFrom.Text = (@($Here, (Join-Path $env:USERPROFILE 'Downloads'), $DriverDownloadDir, (Join-Path $env:USERPROFILE 'Desktop')) | Where-Object { Test-Path $_ }) -join ';'

$btnBrowseFrom = New-Object System.Windows.Forms.Button
$btnBrowseFrom.Text = 'Add Folder...'
$btnBrowseFrom.Location = New-Object System.Drawing.Point(795, 78)
$btnBrowseFrom.Size = New-Object System.Drawing.Size(100, 26)
$btnBrowseFrom.Anchor = 'Top,Right'

$lblDrvFile = New-Object System.Windows.Forms.Label
$lblDrvFile.Text = 'Vendor Driver (.exe/.msi/.zip):'
$lblDrvFile.Location = New-Object System.Drawing.Point(12, 116)
$lblDrvFile.AutoSize = $true

$txtDrvFile = New-Object System.Windows.Forms.TextBox
$txtDrvFile.Location = New-Object System.Drawing.Point(225, 113)
$txtDrvFile.Size = New-Object System.Drawing.Size(445, 24)
$txtDrvFile.Anchor = 'Top,Left,Right'

$btnBrowseDrv = New-Object System.Windows.Forms.Button
$btnBrowseDrv.Text = 'Browse...'
$btnBrowseDrv.Location = New-Object System.Drawing.Point(680, 112)
$btnBrowseDrv.Size = New-Object System.Drawing.Size(85, 26)
$btnBrowseDrv.Anchor = 'Top,Right'

$btnRunDrv = New-Object System.Windows.Forms.Button
$btnRunDrv.Text = 'Run Driver Installer'
$btnRunDrv.Location = New-Object System.Drawing.Point(772, 112)
$btnRunDrv.Size = New-Object System.Drawing.Size(123, 26)
$btnRunDrv.Anchor = 'Top,Right'

$grpDriver.Controls.AddRange(@($lblCatalog, $cmbCatalog, $btnDlDrv, $btnDlAllDrv, $lblCatalogNote, $lblFrom, $txtFrom, $btnBrowseFrom, $lblDrvFile, $txtDrvFile, $btnBrowseDrv, $btnRunDrv))

$grpSvc = New-Object System.Windows.Forms.GroupBox
$grpSvc.Text = '2. Signer Services & Controls'
$grpSvc.Location = New-Object System.Drawing.Point(10, 172)
$grpSvc.Size = New-Object System.Drawing.Size(910, 92)
$grpSvc.Anchor = 'Top,Left,Right'

$lblEo = New-Object System.Windows.Forms.Label
$lblEo.Text = 'eOffice Signer Version:'
$lblEo.Location = New-Object System.Drawing.Point(12, 26)
$lblEo.AutoSize = $true

$cmbEo = New-Object System.Windows.Forms.ComboBox
$cmbEo.DropDownStyle = 'DropDownList'
$cmbEo.Location = New-Object System.Drawing.Point(160, 22)
$cmbEo.Size = New-Object System.Drawing.Size(250, 25)
[void]$cmbEo.Items.Add('4 (NIC 4.1.8 - port 55101)')
[void]$cmbEo.Items.Add('7 (NIC 7.0.6 - port 55103)')
[void]$cmbEo.Items.Add('both (4.1.8 + 7.0.6)')
$cmbEo.SelectedIndex = 0

$btnInstall = New-Object System.Windows.Forms.Button
$btnInstall.Text = 'Install / Repair All (Driver + Services)'
$btnInstall.Location = New-Object System.Drawing.Point(12, 54)
$btnInstall.Size = New-Object System.Drawing.Size(250, 28)

$btnRestart = New-Object System.Windows.Forms.Button
$btnRestart.Text = 'Restart Signers'
$btnRestart.Location = New-Object System.Drawing.Point(272, 54)
$btnRestart.Size = New-Object System.Drawing.Size(120, 28)

$btnHeal = New-Object System.Windows.Forms.Button
$btnHeal.Text = 'Heal Now'
$btnHeal.Location = New-Object System.Drawing.Point(400, 54)
$btnHeal.Size = New-Object System.Drawing.Size(100, 28)

$btnUninstall = New-Object System.Windows.Forms.Button
$btnUninstall.Text = 'Uninstall Suite...'
$btnUninstall.Location = New-Object System.Drawing.Point(508, 54)
$btnUninstall.Size = New-Object System.Drawing.Size(120, 28)

$grpSvc.Controls.AddRange(@($lblEo, $cmbEo, $btnInstall, $btnRestart, $btnHeal, $btnUninstall))

$txtConsole = New-Object System.Windows.Forms.TextBox
$txtConsole.Multiline = $true
$txtConsole.ReadOnly = $true
$txtConsole.ScrollBars = 'Both'
$txtConsole.WordWrap = $false
$txtConsole.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$txtConsole.Location = New-Object System.Drawing.Point(10, 272)
$txtConsole.Size = New-Object System.Drawing.Size(910, 306)
$txtConsole.Anchor = 'Top,Bottom,Left,Right'

$tabInstall.Controls.AddRange(@($grpDriver, $grpSvc, $txtConsole))

# ==================== TAB 2: ISSUES & DIAGNOSTICS =============================
$tabIssues = New-Object System.Windows.Forms.TabPage('Issues & Diagnostics')
$tabIssues.Padding = New-Object System.Windows.Forms.Padding(10)

$issTop = New-Object System.Windows.Forms.Panel
$issTop.Dock = 'Top'
$issTop.Height = 38

$cmbSev = New-Object System.Windows.Forms.ComboBox
$cmbSev.DropDownStyle = 'DropDownList'
$cmbSev.Location = New-Object System.Drawing.Point(4, 6)
$cmbSev.Size = New-Object System.Drawing.Size(185, 25)
[void]$cmbSev.Items.AddRange(@('All Items', 'Problems & Warnings Only', 'Failures Only', 'Warnings Only'))
$cmbSev.SelectedIndex = 1

$cmbSec = New-Object System.Windows.Forms.ComboBox
$cmbSec.DropDownStyle = 'DropDownList'
$cmbSec.Location = New-Object System.Drawing.Point(198, 6)
$cmbSec.Size = New-Object System.Drawing.Size(155, 25)
[void]$cmbSec.Items.Add('All Sections')
$cmbSec.SelectedIndex = 0

$txtIssSearch = New-Object System.Windows.Forms.TextBox
$txtIssSearch.Location = New-Object System.Drawing.Point(362, 7)
$txtIssSearch.Size = New-Object System.Drawing.Size(310, 24)
$txtIssSearch.Anchor = 'Top,Left,Right'

$btnRunDoctor = New-Object System.Windows.Forms.Button
$btnRunDoctor.Text = 'Re-run Doctor'
$btnRunDoctor.Location = New-Object System.Drawing.Point(680, 5)
$btnRunDoctor.Size = New-Object System.Drawing.Size(110, 26)
$btnRunDoctor.Anchor = 'Top,Right'

$btnCopyDoc = New-Object System.Windows.Forms.Button
$btnCopyDoc.Text = 'Copy Report'
$btnCopyDoc.Location = New-Object System.Drawing.Point(796, 5)
$btnCopyDoc.Size = New-Object System.Drawing.Size(110, 26)
$btnCopyDoc.Anchor = 'Top,Right'

$issTop.Controls.AddRange(@($cmbSev, $cmbSec, $txtIssSearch, $btnRunDoctor, $btnCopyDoc))

$lvIssues = New-Object System.Windows.Forms.ListView
$lvIssues.Dock = 'Fill'
$lvIssues.View = 'Details'
$lvIssues.FullRowSelect = $true
$lvIssues.GridLines = $true
[void]$lvIssues.Columns.Add('Status', 70)
[void]$lvIssues.Columns.Add('Category', 130)
[void]$lvIssues.Columns.Add('Finding / Issue', 410)
[void]$lvIssues.Columns.Add('Suggested Fix', 290)

$issDetail = New-Object System.Windows.Forms.Panel
$issDetail.Dock = 'Bottom'
$issDetail.Height = 86

$lblIssDetail = New-Object System.Windows.Forms.Label
$lblIssDetail.Text = 'Select an issue row to view details and remediation.'
$lblIssDetail.Location = New-Object System.Drawing.Point(4, 6)
$lblIssDetail.Size = New-Object System.Drawing.Size(900, 42)
$lblIssDetail.Anchor = 'Top,Left,Right'

$btnFixInstall = New-Object System.Windows.Forms.Button
$btnFixInstall.Text = 'Run Install / Repair'
$btnFixInstall.Location = New-Object System.Drawing.Point(4, 52)
$btnFixInstall.Size = New-Object System.Drawing.Size(150, 26)

$btnFixHeal = New-Object System.Windows.Forms.Button
$btnFixHeal.Text = 'Run Heal'
$btnFixHeal.Location = New-Object System.Drawing.Point(162, 52)
$btnFixHeal.Size = New-Object System.Drawing.Size(100, 26)

$btnFixRestart = New-Object System.Windows.Forms.Button
$btnFixRestart.Text = 'Restart Signers'
$btnFixRestart.Location = New-Object System.Drawing.Point(270, 52)
$btnFixRestart.Size = New-Object System.Drawing.Size(120, 26)

$issDetail.Controls.AddRange(@($lblIssDetail, $btnFixInstall, $btnFixHeal, $btnFixRestart))
$tabIssues.Controls.AddRange(@($lvIssues, $issTop, $issDetail))

# ==================== TAB 3: LOGS VIEWER ======================================
$tabLogs = New-Object System.Windows.Forms.TabPage('Logs Viewer')
$tabLogs.Padding = New-Object System.Windows.Forms.Padding(10)

$logTop = New-Object System.Windows.Forms.Panel
$logTop.Dock = 'Top'
$logTop.Height = 38

$cmbLogSrc = New-Object System.Windows.Forms.ComboBox
$cmbLogSrc.DropDownStyle = 'DropDownList'
$cmbLogSrc.Location = New-Object System.Drawing.Point(4, 6)
$cmbLogSrc.Size = New-Object System.Drawing.Size(310, 25)

$chkLogErr = New-Object System.Windows.Forms.CheckBox
$chkLogErr.Text = 'Errors / Warnings only'
$chkLogErr.Location = New-Object System.Drawing.Point(322, 8)
$chkLogErr.AutoSize = $true

$txtLogSearch = New-Object System.Windows.Forms.TextBox
$txtLogSearch.Location = New-Object System.Drawing.Point(480, 7)
$txtLogSearch.Size = New-Object System.Drawing.Size(210, 24)
$txtLogSearch.Anchor = 'Top,Left,Right'

$btnLogRefresh = New-Object System.Windows.Forms.Button
$btnLogRefresh.Text = 'Refresh'
$btnLogRefresh.Location = New-Object System.Drawing.Point(700, 5)
$btnLogRefresh.Size = New-Object System.Drawing.Size(90, 26)
$btnLogRefresh.Anchor = 'Top,Right'

$btnLogExport = New-Object System.Windows.Forms.Button
$btnLogExport.Text = 'Export Report...'
$btnLogExport.Location = New-Object System.Drawing.Point(796, 5)
$btnLogExport.Size = New-Object System.Drawing.Size(110, 26)
$btnLogExport.Anchor = 'Top,Right'

$logTop.Controls.AddRange(@($cmbLogSrc, $chkLogErr, $txtLogSearch, $btnLogRefresh, $btnLogExport))

$txtLogs = New-Object System.Windows.Forms.TextBox
$txtLogs.Dock = 'Fill'
$txtLogs.Multiline = $true
$txtLogs.ReadOnly = $true
$txtLogs.ScrollBars = 'Both'
$txtLogs.WordWrap = $false
$txtLogs.Font = New-Object System.Drawing.Font('Consolas', 9.5)

$tabLogs.Controls.AddRange(@($txtLogs, $logTop))

$tabs.TabPages.AddRange(@($tabInstall, $tabIssues, $tabLogs))
$form.Controls.AddRange(@($tabs, $topPanel))

# ---- State & Helpers ---------------------------------------------------------
$script:AllIssues = @()
$script:LogMap = [ordered]@{}
$script:ActiveProc = $null
$script:OutputQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()

$uiTimer = New-Object System.Windows.Forms.Timer
$uiTimer.Interval = 120
$uiTimer.Add_Tick({
    $chunk = New-Object System.Text.StringBuilder
    $line = $null
    while ($script:OutputQueue.TryDequeue([ref]$line)) {
        [void]$chunk.AppendLine($line)
    }
    if ($chunk.Length -gt 0) {
        $txtConsole.AppendText($chunk.ToString())
    }
    if ($null -ne $script:ActiveProc -and $script:ActiveProc.HasExited) {
        $rc = $script:ActiveProc.ExitCode
        $script:ActiveProc.Dispose()
        $script:ActiveProc = $null
        $txtConsole.AppendText([Environment]::NewLine + "--- Finished (exit code $rc) ---" + [Environment]::NewLine)
        Set-ActionButtonsEnabled $true
        Refresh-Diagnostics
        Refresh-Logs
    }
})
$uiTimer.Start()

$script:CatalogInit = $false
$script:CatalogRefresh = $false

function Set-ActionButtonsEnabled([bool]$Enabled) {
    foreach ($b in @($btnDlDrv, $btnDlAllDrv, $btnInstall, $btnRestart, $btnHeal, $btnUninstall, $btnRunDrv, $btnFixInstall, $btnFixHeal, $btnFixRestart)) {
        $b.Enabled = $Enabled
    }
}

function Start-SuiteCommand([string[]]$VerbArgs) {
    if (-not (Test-Path -LiteralPath $SuiteScript)) {
        [System.Windows.Forms.MessageBox]::Show("Suite script not found: $SuiteScript", 'Error', 'OK', 'Error') | Out-Null
        return
    }
    if ($null -ne $script:ActiveProc) {
        [System.Windows.Forms.MessageBox]::Show('Another operation is currently running.', 'Busy', 'OK', 'Information') | Out-Null
        return
    }
    $txtConsole.Clear()
    $allArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $SuiteScript) + $VerbArgs
    $txtConsole.AppendText("> powershell.exe " + ($allArgs -join ' ') + [Environment]::NewLine + [Environment]::NewLine)

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = ($allArgs | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + $_.Replace('"', '\"') + $(if ($_.EndsWith('\')) { '\' } else { '' }) + '"' } else { $_ }
    }) -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.EnableRaisingEvents = $true
    $q = $script:OutputQueue
    $handler = [System.Diagnostics.DataReceivedEventHandler]{
        param($s, $e)
        if ($null -ne $e.Data) { $q.Enqueue($e.Data) }
    }
    $proc.add_OutputDataReceived($handler)
    $proc.add_ErrorDataReceived($handler)

    Set-ActionButtonsEnabled $false
    $script:ActiveProc = $proc
    [void]$proc.Start()
    $proc.BeginOutputReadLine()
    $proc.BeginErrorReadLine()
}

function Render-Issues {
    $lvIssues.BeginUpdate()
    $lvIssues.Items.Clear()
    $mode = "$($cmbSev.SelectedItem)"
    $sec = "$($cmbSec.SelectedItem)"
    $q = $txtIssSearch.Text.Trim()
    foreach ($it in $script:AllIssues) {
        if ($mode -eq 'Problems & Warnings Only' -and $it.Severity -eq 'OK') { continue }
        if ($mode -eq 'Failures Only' -and $it.Severity -ne 'FAIL') { continue }
        if ($mode -eq 'Warnings Only' -and $it.Severity -ne 'WARN') { continue }
        if ($sec -ne 'All Sections' -and $it.Section -ne $sec) { continue }
        $hay = "$($it.Section) $($it.Message) $($it.Fix)"
        if ($q -and $hay.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }

        $lvi = New-Object System.Windows.Forms.ListViewItem($it.Severity)
        [void]$lvi.SubItems.Add($it.Section)
        [void]$lvi.SubItems.Add($it.Message)
        [void]$lvi.SubItems.Add($it.Fix)
        $lvi.Tag = $it
        if ($it.Severity -eq 'FAIL') { $lvi.ForeColor = [System.Drawing.Color]::DarkRed }
        elseif ($it.Severity -eq 'WARN') { $lvi.ForeColor = [System.Drawing.Color]::DarkGoldenrod }
        else { $lvi.ForeColor = [System.Drawing.Color]::DarkGreen }
        [void]$lvIssues.Items.Add($lvi)
    }
    $lvIssues.EndUpdate()
}

function Invoke-DoctorCapture {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$SuiteScript`" doctor"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $lines = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
    $h = [System.Diagnostics.DataReceivedEventHandler]{ param($s, $e) if ($null -ne $e.Data) { $lines.Enqueue($e.Data) } }
    $p.add_OutputDataReceived($h)
    $p.add_ErrorDataReceived($h)
    [void]$p.Start()
    $p.BeginOutputReadLine()
    $p.BeginErrorReadLine()
    while (-not $p.HasExited) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 40
    }
    $p.WaitForExit()
    return ,($lines.ToArray())
}

function Update-CatalogNote {
    $idx = $cmbCatalog.SelectedIndex
    if ($idx -lt 0 -or $idx -ge $EMudhraCatalog.Count) { return }
    $spec = $EMudhraCatalog[$idx]
    $entries = Get-InstalledProgramEntries
    $plugged = Get-PluggedTokenVids
    $st = Get-CatalogStatus $spec $entries $plugged
    $loc = if ($st.Cached) { $st.Cached } elseif ($spec.Url) { $spec.Url } else { $spec.Portal }
    $lblCatalogNote.Text = "[$($st.Label)] $loc"
}

function Refresh-CatalogCombo {
    $entries = Get-InstalledProgramEntries
    $plugged = Get-PluggedTokenVids
    $idx = $cmbCatalog.SelectedIndex
    if (-not $script:CatalogInit -and $plugged.Count -gt 0) {
        for ($i = 0; $i -lt $EMudhraCatalog.Count; $i++) {
            if ($plugged -contains $EMudhraCatalog[$i].Vid) { $idx = $i; break }
        }
    }
    if ($idx -lt 0 -or $idx -ge $EMudhraCatalog.Count) { $idx = 0 }
    $script:CatalogInit = $true
    $script:CatalogRefresh = $true
    $cmbCatalog.Items.Clear()
    foreach ($spec in $EMudhraCatalog) {
        $st = Get-CatalogStatus $spec $entries $plugged
        [void]$cmbCatalog.Items.Add("$($spec.Name)  [$($st.Label)]")
    }
    if ($cmbCatalog.Items.Count -gt 0) { $cmbCatalog.SelectedIndex = $idx }
    $script:CatalogRefresh = $false
    Update-CatalogNote
}

function Refresh-Diagnostics {
    $lblToken.Text = Get-TokenSummary
    Refresh-CatalogCombo
    if (-not (Test-Path -LiteralPath $SuiteScript)) {
        $lblDoctorBadge.Text = 'railway-dsc.ps1 missing'
        return
    }
    $rawLines = Invoke-DoctorCapture
    $script:LastDoctorText = ($rawLines -join "`r`n")
    $parsed = Parse-DoctorLines $rawLines
    $script:AllIssues = $parsed.Items
    $c = $parsed.Counts
    $lblDoctorBadge.Text = "Doctor: $($c.FAIL) FAIL, $($c.WARN) WARN, $($c.OK) OK"

    $prevSec = "$($cmbSec.SelectedItem)"
    $secs = @('All Sections') + @($script:AllIssues | ForEach-Object { $_.Section } | Select-Object -Unique)
    $cmbSec.Items.Clear()
    [void]$cmbSec.Items.AddRange($secs)
    $ix = $cmbSec.Items.IndexOf($prevSec)
    $cmbSec.SelectedIndex = if ($ix -ge 0) { $ix } else { 0 }
    Render-Issues
}

function Refresh-Logs {
    $prev = "$($cmbLogSrc.SelectedItem)"
    $script:LogMap = Get-AvailableLogFiles
    $cmbLogSrc.Items.Clear()
    foreach ($k in $script:LogMap.Keys) { [void]$cmbLogSrc.Items.Add($k) }
    if ($cmbLogSrc.Items.Count -gt 0) {
        $ix = $cmbLogSrc.Items.IndexOf($prev)
        $cmbLogSrc.SelectedIndex = if ($ix -ge 0) { $ix } else { 0 }
        $key = "$($cmbLogSrc.SelectedItem)"
        $txtLogs.Text = Read-FilteredLog $script:LogMap[$key] $chkLogErr.Checked $txtLogSearch.Text.Trim()
    } else {
        $txtLogs.Text = '(No logs found yet)'
    }
}

# ---- Event Wiring ------------------------------------------------------------
$btnBrowseFrom.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Select folder containing token driver or signer installers'
    if ($dlg.ShowDialog() -eq 'OK' -and $dlg.SelectedPath) {
        $cur = @($txtFrom.Text -split ';' | Where-Object { $_ })
        if ($cur -notcontains $dlg.SelectedPath) { $cur = @($dlg.SelectedPath) + $cur }
        $txtFrom.Text = $cur -join ';'
    }
})

$btnBrowseDrv.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Installers (*.exe;*.msi;*.zip)|*.exe;*.msi;*.zip|All files (*.*)|*.*'
    if ($dlg.ShowDialog() -eq 'OK' -and $dlg.FileName) {
        $txtDrvFile.Text = $dlg.FileName
        $parent = Split-Path $dlg.FileName -Parent
        $cur = @($txtFrom.Text -split ';' | Where-Object { $_ })
        if ($parent -and ($cur -notcontains $parent)) { $txtFrom.Text = (@($parent) + $cur) -join ';' }
    }
})

$cmbCatalog.Add_SelectedIndexChanged({
    if (-not $script:CatalogRefresh) { Update-CatalogNote }
})

function Invoke-CatalogSpecs($Specs, [bool]$Batch) {
    if ($null -ne $script:ActiveProc) {
        [System.Windows.Forms.MessageBox]::Show('Another operation is currently running.', 'Busy', 'OK', 'Information') | Out-Null
        return
    }
    if (-not $Batch -and $Specs.Count -eq 1 -and -not $Specs[0].Url) {
        $portal = $Specs[0].Portal
        $txtConsole.Clear()
        $txtConsole.AppendText("[info] Opening vendor portal for $($Specs[0].Name): $portal`r`n")
        if ($portal) { Start-Process $portal }
        return
    }
    Set-ActionButtonsEnabled $false
    $txtConsole.Clear()
    try {
        foreach ($spec in $Specs) {
            $entries = Get-InstalledProgramEntries
            $st = Get-CatalogStatus $spec $entries @()
            if ($Batch -and $st.Installed) {
                $txtConsole.AppendText("[ ok ] $($spec.Name): already installed`r`n")
                continue
            }
            if (-not $spec.Url) { continue }
            $pkg = Download-DriverPackage $spec.Url $spec.File
            $txtDrvFile.Text = $pkg
            $cur = @($txtFrom.Text -split ';' | Where-Object { $_ })
            if ($cur -notcontains $DriverDownloadDir) { $txtFrom.Text = (@($DriverDownloadDir) + $cur) -join ';' }
            Invoke-DriverPackageFile $pkg
        }
        $txtConsole.AppendText("[ ok ] Driver action completed.`r`n")
    } catch {
        $txtConsole.AppendText("[FAIL] $($_.Exception.Message)`r`n")
        [System.Windows.Forms.MessageBox]::Show("Driver download/install error: $($_.Exception.Message)", 'Driver Installer', 'OK', 'Error') | Out-Null
    } finally {
        Set-ActionButtonsEnabled $true
        Refresh-Diagnostics
    }
}

$btnDlDrv.Add_Click({
    $ix = $cmbCatalog.SelectedIndex
    if ($ix -ge 0 -and $ix -lt $EMudhraCatalog.Count) {
        Invoke-CatalogSpecs @($EMudhraCatalog[$ix]) $false
    }
})

$btnDlAllDrv.Add_Click({
    $osArch = if ([Environment]::Is64BitOperatingSystem) { '64' } else { '32' }
    $batch = @($EMudhraCatalog | Where-Object {
        $_.Url -and ($_.Primary -or $_.Arch -eq $osArch)
    })
    Invoke-CatalogSpecs $batch $true
})

$btnRunDrv.Add_Click({
    $f = $txtDrvFile.Text.Trim()
    if (-not $f -or -not (Test-Path -LiteralPath $f)) {
        [System.Windows.Forms.MessageBox]::Show('Choose a valid .exe, .msi, or .zip driver installer file first.', 'Driver Installer', 'OK', 'Warning') | Out-Null
        return
    }
    Set-ActionButtonsEnabled $false
    try {
        Invoke-DriverPackageFile $f
    } catch {
        [System.Windows.Forms.MessageBox]::Show("Could not launch installer: $($_.Exception.Message)", 'Error', 'OK', 'Error') | Out-Null
    } finally {
        Set-ActionButtonsEnabled $true
        Refresh-Diagnostics
    }
})

function Get-EOfficeArg {
    $s = "$($cmbEo.SelectedItem)"
    if ($s -like 'both*') { return 'both' }
    if ($s -like '7*') { return '7' }
    return '4'
}

$btnInstall.Add_Click({
    $eo = Get-EOfficeArg
    $from = $txtFrom.Text.Trim()
    $args = @('install', '-EOffice', $eo)
    if ($from) { $args += @('-From', $from) }
    Start-SuiteCommand $args
})
$btnRestart.Add_Click({ Start-SuiteCommand @('restart') })
$btnHeal.Add_Click({ Start-SuiteCommand @('heal') })
$btnUninstall.Add_Click({
    $r = [System.Windows.Forms.MessageBox]::Show('Remove the Railway DSC watchdog task, firewall rule, and settings?', 'Confirm Uninstall', 'YesNo', 'Question')
    if ($r -eq 'Yes') { Start-SuiteCommand @('uninstall') }
})

$btnRefreshAll.Add_Click({ Refresh-Diagnostics; Refresh-Logs })
$btnRunDoctor.Add_Click({ Refresh-Diagnostics })
$cmbSev.Add_SelectedIndexChanged({ Render-Issues })
$cmbSec.Add_SelectedIndexChanged({ Render-Issues })
$txtIssSearch.Add_TextChanged({ Render-Issues })
$lvIssues.Add_SelectedIndexChanged({
    if ($lvIssues.SelectedItems.Count -eq 0) { return }
    $it = $lvIssues.SelectedItems[0].Tag
    $lblIssDetail.Text = "[$($it.Severity)] $($it.Section): $($it.Message)" + $(if ($it.Fix) { "`r`nSuggested Fix: $($it.Fix)" } else { '' })
})

$btnFixInstall.Add_Click({ $tabs.SelectedTab = $tabInstall; $btnInstall.PerformClick() })
$btnFixHeal.Add_Click({ $tabs.SelectedTab = $tabInstall; Start-SuiteCommand @('heal') })
$btnFixRestart.Add_Click({ $tabs.SelectedTab = $tabInstall; Start-SuiteCommand @('restart') })

function Get-FullReportText {
    $doc = if ($script:LastDoctorText) { $script:LastDoctorText } else { (Invoke-DoctorCapture) -join "`r`n" }
    $heal = Read-FilteredLog (Join-Path $UserDir 'heal.log') $false '' 100
    $inst = Read-FilteredLog (Join-Path $RootDir 'install.log') $false '' 150
    return "===== railway-dsc doctor =====`r`n$doc`r`n===== heal.log =====`r`n$heal`r`n===== install.log =====`r`n$inst"
}

$btnCopyDoc.Add_Click({
    [System.Windows.Forms.Clipboard]::SetText((Get-FullReportText))
    $lblDoctorBadge.Text = 'Copied report to clipboard'
})

$cmbLogSrc.Add_SelectedIndexChanged({
    $k = "$($cmbLogSrc.SelectedItem)"
    if ($script:LogMap.Contains($k)) { $txtLogs.Text = Read-FilteredLog $script:LogMap[$k] $chkLogErr.Checked $txtLogSearch.Text.Trim() }
})
$chkLogErr.Add_CheckedChanged({
    $k = "$($cmbLogSrc.SelectedItem)"
    if ($script:LogMap.Contains($k)) { $txtLogs.Text = Read-FilteredLog $script:LogMap[$k] $chkLogErr.Checked $txtLogSearch.Text.Trim() }
})
$txtLogSearch.Add_TextChanged({
    $k = "$($cmbLogSrc.SelectedItem)"
    if ($script:LogMap.Contains($k)) { $txtLogs.Text = Read-FilteredLog $script:LogMap[$k] $chkLogErr.Checked $txtLogSearch.Text.Trim() }
})
$btnLogRefresh.Add_Click({ Refresh-Logs })
$btnLogExport.Add_Click({
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.FileName = 'railway-dsc-report.txt'
    $dlg.Filter = 'Text files (*.txt)|*.txt|All files (*.*)|*.*'
    if ($dlg.ShowDialog() -eq 'OK' -and $dlg.FileName) {
        Set-Content -LiteralPath $dlg.FileName -Value (Get-FullReportText) -Encoding UTF8
    }
})

$form.Add_Shown({ Refresh-Diagnostics; Refresh-Logs })
[void]$form.ShowDialog()
