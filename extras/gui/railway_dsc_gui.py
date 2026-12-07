#!/usr/bin/env python3
"""Universal native GTK (GTK 4 with GTK 3 fallback) GUI for Railway DSC Signer Suite.

Handles token driver installation, service installation/repair/control,
structured diagnostics (reading doctor/status issues with filters & fixes),
and multi-source log inspection.
"""
import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import urllib.error
import urllib.request
import webbrowser

ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")

TOKEN_VIDS = {
    "055c": "Longmai mToken",
    "096e": "Feitian ePass2003",
    "2ccf": "Hypersecu HYP2003",
    "338c": "InnaIT KeyDSC",
    "163c": "WatchData ProxKey / TrustKey",
    "0529": "SafeNet eToken",
    "08e6": "Gemalto",
    "24dc": "Aladdin JaCarta",
    "1a44": "VASCO",
    "04e6": "SCM Smart-Card Reader",
    "072f": "ACS Smart-Card Reader",
}

EMUDHRA_REPO_URL = "https://www.e-mudhra.com/Repository/"
DRIVER_DOWNLOAD_DIR = os.path.expanduser("~/Downloads/token-drivers/emudhra")

# Token drivers from eMudhra Repository & verified OEM / CA portals
EMUDHRA_TOKENS = [
    {
        "id": "mtoken",
        "name": "Longmai mToken CryptoID (CryptoIDATools 1.0.3)",
        "vids": ("055c",),
        "url": "https://www.getmtokens.com/download/Update_Ubuntu_Driver.zip",
        "filename": "Update_Ubuntu_Driver.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/libcryptoid_pkcs11.so", "/usr/lib/libgm3000_pkcs11.so"),
        "note": "Latest CryptoIDATools 1.0.3 Ubuntu deb -> installs libcryptoid_pkcs11.so.",
    },
    {
        "id": "epass2003_new",
        "name": "ePass 2003 Auto (New — Feitian)",
        "vids": ("096e",),
        "url": "https://www.e-mudhra.com/Repository/downloads/ePass2003_Linux.zip",
        "filename": "ePass2003_Linux.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/railway-dsc/feitian2/libcastle_v2.so.1.0.0",),
        "note": "eMudhra Linux zip; installs libcastle_v2.so.1.0.0 (OpenSC also supports ePass2003).",
    },
    {
        "id": "epass2003_classic",
        "name": "ePass 2003 Classic (Feitian)",
        "vids": ("096e",),
        "url": "https://www.e-mudhra.com/Repository/downloads/ePass-Linux.zip",
        "filename": "ePass-Linux.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/libcastle.so.1.0.0",),
        "note": "eMudhra Linux zip; installs classic libcastle.so.1.0.0.",
    },
    {
        "id": "proxkey",
        "name": "WatchData ProxKey (eMudhra ZIP)",
        "vids": ("163c",),
        "url": "https://www.e-mudhra.com/Repository/downloads/ProxKey_Linux.zip",
        "filename": "ProxKey_Linux.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/WatchData/ProxKey/lib/libwdpkcs_SignatureP11.so",),
        "note": "eMudhra Linux zip; installs libwdpkcs_SignatureP11.so + PCSC/libxml2 links.",
    },
    {
        "id": "proxkey_cryptoplanet",
        "name": "WatchData ProxKey (Cryptoplanet OEM DEB)",
        "vids": ("163c",),
        "url": "https://www.support.cryptoplanet.in/DownloadFiles/proxkey_ubantu.deb",
        "filename": "proxkey_ubantu.deb",
        "batch": False,
        "lib_paths": ("/usr/lib/WatchData/ProxKey/lib/libwdpkcs_SignatureP11.so",),
        "note": "WatchData India distributor DEB build -> installs libwdpkcs_SignatureP11.so + compat links.",
    },
    {
        "id": "trustkey",
        "name": "WatchData TrustKey",
        "vids": ("163c",),
        "url": "https://www.e-mudhra.com/Repository/downloads/TrustKey_linux.zip",
        "filename": "TrustKey_linux.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/WatchData/TRUSTKEY/lib/libwdpkcs_TRUSTKEY.so",),
        "note": "eMudhra Linux zip; extracts nested .deb/.tar -> libwdpkcs_TRUSTKEY.so + compat links.",
    },
    {
        "id": "emudhra_wd",
        "name": "eMudhra WatchData Token",
        "vids": ("163c",),
        "url": "https://www.e-mudhra.com/Repository/downloads/eMudhra_watchdata_linux.zip",
        "filename": "eMudhra_watchdata_linux.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/WatchData/eMudhra_3.4.3/lib/libwdpkcs_eMudhra_343.so",),
        "note": "eMudhra Linux zip; extracts nested .deb/.tar -> libwdpkcs_eMudhra_343.so + compat links.",
    },
    {
        "id": "innait",
        "name": "Precision InnaIT KeyDSC (Official OEM)",
        "vids": ("338c",),
        "url": "https://dsc.innait.com/innaitkey-dsc/files/INNAITKEY-DSC/Linux/InnaITDSC_Setup.zip",
        "filename": "InnaITDSC_Setup.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/railway-dsc/innait/libInnaITPKCS11Driver.so",),
        "note": "Official InnaIT OEM Linux zip (Nov 2026); installs libInnaITPKCS11Driver.so.",
    },
    {
        "id": "innait_driver",
        "name": "Precision InnaIT KeyDSC (Driver-Only OEM)",
        "vids": ("338c",),
        "url": "https://dsc.innait.com/innaitkey-dsc/files/INNAITKEY-DSC/Without-UI/Linux/InnaITDSC_Driver_Setup.zip",
        "filename": "InnaITDSC_Driver_Setup.zip",
        "batch": False,
        "lib_paths": ("/usr/lib/railway-dsc/innait/libInnaITPKCS11Driver.so",),
        "note": "Lightweight InnaIT Without-UI OEM Linux zip (Nov 2026); installs libInnaITPKCS11Driver.so.",
    },
    {
        "id": "hypersecu_std",
        "name": "Hypersecu HYP2003 (Linux x86_64 Mirror)",
        "vids": ("2ccf",),
        "url": "https://www.svsdigisign.com/uploads/new_usb_tokens/HYP2003-Linux-x86_64.zip",
        "filename": "HYP2003-Linux-x86_64.zip",
        "batch": True,
        "lib_paths": ("/usr/lib/railway-dsc/hypersecu/libcastle_v2.so.1.0.0",),
        "note": "Verified Linux x86_64 HYP2003 zip; use FIPS 140-3 portal below for newer FIPS 140-3 keys.",
    },
    {
        "id": "hypersecu_fips",
        "name": "Hypersecu HYP2003 FIPS 140-3 (OEM Portal)",
        "vids": ("2ccf",),
        "url": "",
        "portal": "https://www.hypersecu.com/india-support",
        "filename": "HYP2003-Linux-x86_64-FIPS140-3.zip",
        "batch": False,
        "lib_paths": ("/usr/lib/railway-dsc/hypersecu/libcastle_v2.so.1.0.0",),
        "note": "Download HYP2003-Linux-x86_64-FIPS140-3.zip from Hypersecu India Support portal, or install cached zip.",
    },
    {
        "id": "safenet_sac",
        "name": "SafeNet / Gemalto eToken (SAC 10.8 R1 GA)",
        "vids": ("0529", "08e6", "24dc"),
        "url": "https://gitlab.com/harica/drivers/-/raw/main/Safenet/Linux/SAC_10_8_R1_GA.zip",
        "filename": "SAC_10_8_R1_GA.zip",
        "mode": "archive_only",
        "portal": "https://www.harica.gr/en/guides/download-safenet-authentication-client",
        "batch": False,
        "lib_paths": (
            "/usr/lib/libeTPkcs11.so",
            "/usr/lib/libIDPrimePKCS11.so",
            "/usr/lib/x86_64-linux-gnu/opensc-pkcs11.so",
            "/usr/lib64/opensc-pkcs11.so",
        ),
        "note": "Downloads Thales SAC 10.8 R1 GA (HARICA OEM mirror) & unpacks Ubuntu core deb; OpenSC also works.",
    },
]

DRIVER_PATTERNS = (
    "*ePass*Linux*.zip",
    "*ProxKey*.zip",
    "*proxkey*.deb",
    "*TrustKey*.zip",
    "*trustkey*.deb",
    "*eMudhra*watchdata*.zip",
    "*emudhra*.deb",
    "*HYP2003*.zip",
    "*InnaIT*.zip",
    "*InnaIT*.deb",
    "*mToken*.zip",
    "*mToken*.deb",
    "*CryptoID*.zip",
    "*CryptoID*.deb",
    "*Update_Ubuntu_Driver*.zip",
    "*SAC_*.zip",
)

INSTALLER_PATTERNS = {
    "msi": ("*Digital*Signer*Service*4.1.8*.msi",),
    "zip7": ("*DigitalSignerService*7.0.6*.zip",),
    "cris": ("CrisSigner*.msi",),
    "ireps": ("IREPSSigner*.msi",),
}

LOG_SOURCES = [
    ("summary", "Suite Summary (railway-dsc logs)"),
    ("heal", "Watchdog (~/.local/share/railway-dsc/heal.log)"),
    ("eoffice_app", "eOffice 4.1.8 App Log (~/DscSignerAppLogs/app-info.log)"),
    ("eoffice_err", "eOffice 4.1.8 Error Log (logs/error.log)"),
    ("eoffice7", "eOffice 7.0.6 Logs (~/DigitalSignerService-7.0.6-Logs)"),
    ("cris", "CrisSigner Service Log"),
    ("ireps", "IREPSSigner Service Log"),
]


def strip_ansi(text):
    """Remove terminal color escape sequences."""
    return ANSI_RE.sub("", text or "")


def find_suite_script(explicit=None):
    """Locate the railway-dsc CLI/suite script."""
    candidates = []
    if explicit:
        candidates.append(explicit)
    if os.environ.get("RDSC_SUITE_SCRIPT"):
        candidates.append(os.environ["RDSC_SUITE_SCRIPT"])
    here = os.path.dirname(os.path.abspath(__file__))
    candidates.extend([
        os.path.abspath(os.path.join(here, "..", "..", "railway-dsc-suite.sh")),
        os.path.expanduser("~/.local/bin/railway-dsc"),
        shutil.which("railway-dsc") or "",
    ])
    for path in candidates:
        if path and os.path.isfile(path):
            return os.path.abspath(path)
    return ""


def scan_plugged_tokens():
    """Return list of (vid, pid, label) for recognized USB DSC tokens."""
    found = []
    seen = set()
    usb_root = "/sys/bus/usb/devices"
    if not os.path.isdir(usb_root):
        return found
    for entry in sorted(os.listdir(usb_root)):
        vid_p = os.path.join(usb_root, entry, "idVendor")
        pid_p = os.path.join(usb_root, entry, "idProduct")
        if not os.path.isfile(vid_p):
            continue
        try:
            vid = open(vid_p, encoding="utf-8").read().strip().lower()
            pid = open(pid_p, encoding="utf-8").read().strip().lower() if os.path.isfile(pid_p) else ""
        except OSError:
            continue
        if vid in TOKEN_VIDS and (vid, pid) not in seen:
            seen.add((vid, pid))
            found.append((vid, pid, TOKEN_VIDS[vid]))
    return found


def _walk_files(roots, max_depth=3):
    """Yield files under roots up to max_depth."""
    seen = set()
    for root in roots:
        if not root or not os.path.isdir(root):
            continue
        root = os.path.abspath(root)
        base_depth = root.rstrip(os.sep).count(os.sep)
        for cur, dirs, files in os.walk(root):
            if cur.rstrip(os.sep).count(os.sep) - base_depth >= max_depth:
                dirs[:] = []
            for name in sorted(files):
                full = os.path.join(cur, name)
                if full not in seen:
                    seen.add(full)
                    yield full


def scan_local_packages(suite_dir=""):
    """Find candidate driver archives and vendor service installers in common folders."""
    import fnmatch

    roots = [
        os.path.expanduser("~/Downloads"),
        os.path.expanduser("~/Desktop"),
        suite_dir,
    ]
    drivers = []
    installers = {k: [] for k in INSTALLER_PATTERNS}
    for full in _walk_files(roots, max_depth=3):
        name = os.path.basename(full)
        lname = name.lower()
        if any(fnmatch.fnmatch(lname, pat.lower()) for pat in DRIVER_PATTERNS):
            drivers.append(full)
        for key, pats in INSTALLER_PATTERNS.items():
            if any(fnmatch.fnmatch(lname, pat.lower()) for pat in pats):
                installers[key].append(full)
    return drivers, installers


def parse_status_output(raw_text):
    """Parse `railway-dsc status` output into structured entries."""
    clean = strip_ansi(raw_text)
    rows = []
    for raw in clean.splitlines():
        line = raw.strip()
        if not line or line.startswith("Railway DSC Signer Suite"):
            continue
        if line.startswith("Last watchdog actions"):
            continue
        m = re.match(r"^(.+?)\s{2,}(.+)$", line)
        if m:
            label, value = m.group(1).strip(), m.group(2).strip()
            low = value.lower()
            if any(k in low for k in ("not running", "not active", "missing", "none found")):
                level = "FAIL"
            elif any(k in low for k in ("not answering", "not detected")):
                level = "WARN"
            elif any(k in low for k in ("healthy", "active")):
                level = "OK"
            else:
                level = "INFO"
            rows.append({"label": label, "value": value, "level": level})
    return rows


def parse_doctor_output(raw_text):
    """Parse `railway-dsc doctor` output into structured issues + counts."""
    clean = strip_ansi(raw_text)
    issues = []
    section = "General"
    last_issue = None
    counts = {"FAIL": 0, "WARN": 0, "OK": 0}

    for raw in clean.splitlines():
        line = raw.rstrip()
        stripped = line.strip()
        if not stripped:
            continue
        if stripped.startswith("Railway DSC Signer Suite"):
            continue
        if stripped.startswith("[ ok ]") or stripped.startswith("[warn]") or stripped.startswith("[FAIL]"):
            continue
        # Section headers have no leading indentation
        if not line.startswith(" "):
            section = stripped
            last_issue = None
            continue

        m = re.match(r"^\s+(ok|warn|FAIL)\s+(.*)$", line)
        if m:
            tag = m.group(1)
            sev = "OK" if tag == "ok" else ("WARN" if tag == "warn" else "FAIL")
            counts[sev] += 1
            item = {
                "section": section,
                "severity": sev,
                "message": m.group(2).strip(),
                "fix": "",
                "notes": [],
            }
            issues.append(item)
            last_issue = item
            continue

        if stripped.startswith("-> ") and last_issue is not None:
            fix = stripped[3:].strip()
            last_issue["fix"] = f"{last_issue['fix']}\n{fix}".strip() if last_issue["fix"] else fix
        elif last_issue is not None:
            last_issue["notes"].append(stripped)

    return issues, counts


def token_driver_status(spec, plugged_vids, found_paths):
    """Return (is_installed, cached_path, status_label) for an EMUDHRA_TOKENS entry."""
    installed = any(os.path.isfile(p) for p in spec.get("lib_paths", ()))
    plugged = any(v in plugged_vids for v in spec.get("vids", ()))
    cached = ""
    fname = (spec.get("filename") or "").lower()
    if fname:
        direct = os.path.join(DRIVER_DOWNLOAD_DIR, spec["filename"])
        if os.path.isfile(direct) and os.path.getsize(direct) > 0:
            cached = direct
        else:
            for p in found_paths:
                if os.path.basename(p).lower() == fname:
                    cached = p
                    break
    parts = []
    if plugged:
        parts.append("Plugged")
    if installed:
        parts.append("Installed")
    elif cached:
        parts.append("Downloaded")
    elif spec.get("url"):
        parts.append("Download ready")
    else:
        parts.append("Portal / Bundled")
    return installed, cached, " · ".join(parts)


def download_driver_archive(url, filename, dest_dir=DRIVER_DOWNLOAD_DIR, log_cb=None):
    """Download a verified-URL HTTPS driver archive to dest_dir safely via a .part file."""
    if not url or not url.startswith("https://"):
        raise ValueError(f"Refusing non-HTTPS driver URL: {url}")
    os.makedirs(dest_dir, exist_ok=True)
    safe_name = os.path.basename(filename or url.split("?", 1)[0])
    dest = os.path.join(dest_dir, safe_name)
    if os.path.isfile(dest) and os.path.getsize(dest) > 1024:
        if log_cb:
            log_cb(f"[ok] Using existing archive: {dest}\n")
        return dest
    part = dest + ".part"
    if log_cb:
        log_cb(f"[..] Downloading {safe_name} from {url}...\n")
    req = urllib.request.Request(url, headers={"User-Agent": "RailwayDSC-GUI/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=60) as resp, open(part, "wb") as fh:
            total = int(resp.headers.get("Content-Length") or 0)
            done = 0
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                fh.write(chunk)
                done += len(chunk)
            if done == 0:
                raise IOError(f"Empty response from {url}")
            if log_cb:
                mb = done / (1024 * 1024)
                extra = f" / {total / (1024 * 1024):.1f} MB" if total else ""
                log_cb(f"[ok] Saved {safe_name} ({mb:.1f} MB{extra}) -> {dest}\n")
        os.replace(part, dest)
        return dest
    except Exception:
        try:
            if os.path.exists(part):
                os.remove(part)
        except OSError:
            pass
        raise


def build_install_args(suite_script, opts):
    """Build argument list for `bash <suite_script> install ...`."""
    args = ["/bin/bash", suite_script, "install"]
    if opts.get("eoffice"):
        args.append(f"--eoffice={opts['eoffice']}")
    drivers = opts.get("drivers")
    if drivers is None:
        drivers = [opts["driver"]] if opts.get("driver") else []
    for drv in drivers:
        if drv:
            args.append(f"--driver={drv}")
    if opts.get("msi"):
        args.append(f"--msi={opts['msi']}")
    if opts.get("zip7"):
        args.append(f"--zip7={opts['zip7']}")
    if opts.get("cris"):
        args.append(f"--cris-msi={opts['cris']}")
    if opts.get("ireps"):
        args.append(f"--ireps-msi={opts['ireps']}")
    if opts.get("ui_scale") and opts["ui_scale"] != "auto":
        args.append(f"--ui-scale={opts['ui_scale']}")
    if opts.get("pin_scale") and opts["pin_scale"] != "auto":
        args.append(f"--pin-scale={opts['pin_scale']}")
    args.append("--pdf" if opts.get("pdf", True) else "--no-pdf")
    if opts.get("no_download"):
        args.append("--no-download")
    if opts.get("no_root"):
        args.append("--no-root")
    return args


def _tail_file(path, limit=250):
    if not os.path.isfile(path):
        return f"(File not found: {path})"
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            lines = fh.read().splitlines()
        return "\n".join(lines[-limit:]) if lines else "(Log is empty)"
    except OSError as exc:
        return f"(Could not read {path}: {exc})"


def read_log_source(source_key, suite_script, limit=250, errors_only=False, search=""):
    """Read and filter log content for the requested log source."""
    home = os.path.expanduser("~")
    text = ""
    if source_key == "summary":
        if suite_script:
            r = subprocess.run(["/bin/bash", suite_script, "logs"], capture_output=True, text=True, check=False)
            text = strip_ansi(r.stdout + ("\n" + r.stderr if r.stderr else ""))
        else:
            text = "(railway-dsc script not found)"
    elif source_key == "heal":
        text = _tail_file(os.path.join(home, ".local/share/railway-dsc/heal.log"), limit)
    elif source_key == "eoffice_app":
        text = _tail_file(os.path.join(home, "DscSignerAppLogs/app-info.log"), limit)
    elif source_key == "eoffice_err":
        raw = _tail_file(os.path.join(home, "DigitalSignerService-4.1.8/logs/error.log"), limit * 2)
        lines = [ln for ln in raw.splitlines() if ln.strip() != "Inside Filter"]
        text = "\n".join(lines[-limit:])
    elif source_key == "eoffice7":
        log_dir = os.path.join(home, "DigitalSignerService-7.0.6-Logs")
        files = sorted(glob.glob(os.path.join(log_dir, "*.log")))
        if not files:
            text = f"(No log files found in {log_dir})"
        else:
            chunks = []
            for p in files[-4:]:
                chunks.append(f"=== {os.path.basename(p)} ===\n" + _tail_file(p, max(60, limit // len(files[-4:]))))
            text = "\n\n".join(chunks)
    elif source_key in ("cris", "ireps"):
        unit = "crissigner.service" if source_key == "cris" else "irepssigner.service"
        if shutil.which("journalctl"):
            r = subprocess.run(
                ["journalctl", "--user", "-u", unit, "--no-pager", "-n", str(limit)],
                capture_output=True,
                text=True,
                check=False,
            )
            if r.returncode == 0 and r.stdout.strip():
                text = strip_ansi(r.stdout)
        if not text:
            text = _tail_file(os.path.join(home, f".local/share/railway-dsc/{source_key}.log"), limit)

    lines = text.splitlines()
    if errors_only:
        lines = [ln for ln in lines if re.search(r"error|fail|warn|exception|denied|refused|expired|timeout|needs admin", ln, re.I)]
    if search:
        q = search.lower()
        lines = [ln for ln in lines if q in ln.lower()]
    return "\n".join(lines) if lines else "(No matching log lines)"


def create_askpass_env():
    """Create a private 0700 SUDO_ASKPASS helper script for GUI sudo elevation."""
    tdir = tempfile.mkdtemp(prefix="rdsc-askpass-")
    os.chmod(tdir, 0o700)
    helper = os.path.join(tdir, "askpass.sh")
    self_py = os.path.abspath(__file__)
    if shutil.which("zenity"):
        body = (
            "#!/bin/sh\n"
            'exec zenity --password --title="Railway DSC Administrator Password" 2>/dev/null\n'
        )
    else:
        body = f'#!/bin/sh\nexec "{sys.executable}" -I "{self_py}" --askpass\n'
    with open(helper, "w", encoding="utf-8") as fh:
        fh.write(body)
    os.chmod(helper, 0o700)
    env = os.environ.copy()
    env["SUDO_ASKPASS"] = helper
    return env, lambda: shutil.rmtree(tdir, ignore_errors=True)


def run_askpass_dialog():
    """Fallback GTK password prompt when zenity is unavailable."""
    gtk_ver, Gtk, GLib = _load_gtk()
    pw = {"val": None}
    app = Gtk.Application(application_id=None)

    def on_act(_app):
        win = Gtk.ApplicationWindow(application=app, title="Administrator Password")
        win.set_default_size(360, 130)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        _set_margins(box, 14)
        _set_child(win, box)
        _append(box, Gtk.Label(label="Enter sudo password for Railway DSC setup:", xalign=0))
        entry = Gtk.Entry()
        entry.set_visibility(False)
        _append(box, entry)
        btns = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        cancel_b = Gtk.Button(label="Cancel")
        ok_b = Gtk.Button(label="Authenticate")
        _append(btns, cancel_b)
        _append(btns, ok_b)
        _append(box, btns)

        def submit(*_):
            pw["val"] = entry.get_text()
            win.close()

        ok_b.connect("clicked", submit)
        entry.connect("activate", submit)
        cancel_b.connect("clicked", lambda *_: win.close())
        win.present() if gtk_ver == 4 else win.show_all()

    app.connect("activate", on_act)
    app.run([])
    if pw["val"] is None:
        return 1
    sys.stdout.write(pw["val"] + "\n")
    sys.stdout.flush()
    return 0


# ---- GTK 4 / GTK 3 minimal compat helpers ------------------------------------

def _load_gtk():
    import gi
    for ver in ("4.0", "3.0"):
        try:
            gi.require_version("Gtk", ver)
            from gi.repository import GLib, Gtk  # noqa: F401
            return int(ver[0]), Gtk, GLib
        except (ValueError, ImportError):
            continue
    raise RuntimeError("Neither GTK 4 nor GTK 3 PyGObject bindings found (Ubuntu: sudo apt install python3-gi gir1.2-gtk-4.0)")


def _load_pango():
    try:
        from gi.repository import Pango
        return Pango
    except Exception:
        return None


def _flow_append(flow, child):
    if hasattr(flow, "append"):
        flow.append(child)
    elif hasattr(flow, "insert"):
        flow.insert(child, -1)
    else:
        flow.add(child)


def _set_margins(w, px):
    w.set_margin_top(px)
    w.set_margin_bottom(px)
    w.set_margin_start(px)
    w.set_margin_end(px)


def _append(box, child, expand=False):
    if hasattr(box, "append"):
        if expand:
            child.set_hexpand(True) if box.get_orientation() == type(box.get_orientation()).HORIZONTAL else child.set_vexpand(True)
        box.append(child)
    else:
        box.pack_start(child, expand, expand, 0)


def _set_child(parent, child):
    if hasattr(parent, "set_child"):
        parent.set_child(child)
    else:
        parent.add(child)


def _clear_listbox(lb):
    if hasattr(lb, "remove_all"):
        lb.remove_all()
        return
    if hasattr(lb, "get_first_child"):
        ch = lb.get_first_child()
        while ch is not None:
            nxt = ch.get_next_sibling()
            lb.remove(ch)
            ch = nxt
        return
    for ch in list(lb.get_children()):
        lb.remove(ch)


def _install_css(gtk_ver, win, Gtk):
    css = Gtk.CssProvider()
    data = (
        ".rdsc-card { border: 1px solid alpha(currentColor, 0.16); border-radius: 8px; padding: 8px; }"
        " .badge-ok { color: #1b8a3e; font-weight: bold; }"
        " .badge-warn { color: #b26b00; font-weight: bold; }"
        " .badge-fail { color: #c01c28; font-weight: bold; }"
        " .badge-info { color: #1c71d8; font-weight: bold; }"
        " .mono { font-family: monospace; font-size: 11px; }"
        " .dim { opacity: 0.78; font-size: 11px; }"
    )
    if gtk_ver == 4:
        css.load_from_string(data)
        Gtk.StyleContext.add_provider_for_display(win.get_display(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    else:
        css.load_from_data(data.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(win.get_screen(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)


# ---- Main GUI Application ----------------------------------------------------

def launch_gui(suite_script):
    gtk_ver, Gtk, GLib = _load_gtk()
    Pango = _load_pango()
    app = Gtk.Application(application_id=None)

    def make_combo(items, initial=0, ellipsize=False):
        if gtk_ver == 4 and hasattr(Gtk, "DropDown"):
            model = Gtk.StringList.new(items)
            w = Gtk.DropDown(model=model)
            if ellipsize and Pango is not None and hasattr(Gtk, "SignalListItemFactory"):
                btn_f = Gtk.SignalListItemFactory()

                def on_bsetup(_f, li):
                    lbl = Gtk.Label(xalign=0)
                    lbl.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
                    lbl.set_max_width_chars(30)
                    li.set_child(lbl)

                def on_bbind(_f, li):
                    it = li.get_item()
                    li.get_child().set_text(it.get_string() if it else "")

                btn_f.connect("setup", on_bsetup)
                btn_f.connect("bind", on_bbind)
                w.set_factory(btn_f)

                list_f = Gtk.SignalListItemFactory()
                list_f.connect("setup", lambda _f, li: li.set_child(Gtk.Label(xalign=0)))
                list_f.connect("bind", on_bbind)
                w.set_list_factory(list_f)
            w.set_selected(initial)

            def get_val():
                it = w.get_selected_item()
                if it is not None and hasattr(it, "get_string"):
                    return it.get_string()
                return items[0] if items else ""

            return w, get_val
        w = Gtk.ComboBoxText()
        for it in items:
            w.append_text(it)
        w.set_active(initial)
        return w, lambda: w.get_active_text() or (items[0] if items else "")

    def set_combo_items(combo_tuple, items, gtk_v):
        w, _ = combo_tuple
        if gtk_v == 4 and hasattr(Gtk, "DropDown"):
            w.set_model(Gtk.StringList.new(items))
            w.set_selected(0)
        else:
            w.remove_all()
            for it in items:
                w.append_text(it)
            w.set_active(0)

    def get_combo_index(combo_tuple):
        w, _ = combo_tuple
        if gtk_ver == 4 and hasattr(w, "get_selected"):
            return w.get_selected()
        if hasattr(w, "get_active"):
            return max(0, w.get_active())
        return 0

    def set_combo_index(combo_tuple, idx):
        w, _ = combo_tuple
        if gtk_ver == 4 and hasattr(w, "set_selected"):
            w.set_selected(idx)
        elif hasattr(w, "set_active"):
            w.set_active(idx)

    def pick_file(win, title, patterns, on_picked):
        if gtk_ver == 4 and hasattr(Gtk, "FileDialog"):
            dlg = Gtk.FileDialog(title=title)
            if patterns:
                flt = Gtk.FileFilter()
                flt.set_name(title)
                for pat in patterns:
                    flt.add_pattern(pat)
                dlg.set_default_filter(flt)

            def done(d, res):
                try:
                    f = d.open_finish(res)
                    if f and f.get_path():
                        on_picked(f.get_path())
                except Exception:
                    pass

            dlg.open(win, None, done)
        else:
            dlg = Gtk.FileChooserNative.new(title, win, Gtk.FileChooserAction.OPEN, "Select", "Cancel")
            if patterns:
                flt = Gtk.FileFilter()
                flt.set_name(title)
                for pat in patterns:
                    flt.add_pattern(pat)
                dlg.add_filter(flt)
            if dlg.run() == Gtk.ResponseType.ACCEPT:
                p = dlg.get_filename()
                if p:
                    on_picked(p)
            dlg.destroy()

    def save_file(win, title, default_name, on_picked):
        if gtk_ver == 4 and hasattr(Gtk, "FileDialog"):
            dlg = Gtk.FileDialog(title=title, initial_name=default_name)

            def done(d, res):
                try:
                    f = d.save_finish(res)
                    if f and f.get_path():
                        on_picked(f.get_path())
                except Exception:
                    pass

            dlg.save(win, None, done)
        else:
            dlg = Gtk.FileChooserNative.new(title, win, Gtk.FileChooserAction.SAVE, "Save", "Cancel")
            dlg.set_current_name(default_name)
            if dlg.run() == Gtk.ResponseType.ACCEPT:
                p = dlg.get_filename()
                if p:
                    on_picked(p)
            dlg.destroy()

    def confirm_dialog(win, title, body, on_yes):
        if gtk_ver == 4 and hasattr(Gtk, "AlertDialog"):
            dlg = Gtk.AlertDialog(message=title, detail=body, buttons=["Cancel", "Proceed"])
            dlg.set_cancel_button(0)
            dlg.set_default_button(1)

            def done(d, res):
                try:
                    if d.choose_finish(res) == 1:
                        on_yes()
                except Exception:
                    pass

            dlg.choose(win, None, done)
        else:
            dlg = Gtk.MessageDialog(
                transient_for=win,
                modal=True,
                message_type=Gtk.MessageType.QUESTION,
                buttons=Gtk.ButtonsType.YES_NO,
                text=title,
            )
            dlg.format_secondary_text(body)
            resp = dlg.run()
            dlg.destroy()
            if resp == Gtk.ResponseType.YES:
                on_yes()

    def on_activate(_app):
        win = Gtk.ApplicationWindow(application=app, title="Railway DSC Manager (Linux)")
        win.set_resizable(True)
        win.set_default_size(940, 660)
        _install_css(gtk_ver, win, Gtk)

        hb = Gtk.HeaderBar()
        if gtk_ver == 4:
            hb.set_show_title_buttons(True)
        else:
            hb.set_title("Railway DSC Manager (Linux)")
            hb.set_show_close_button(True)
        max_btn = Gtk.Button(label="Maximize")
        hb.pack_end(max_btn)
        win.set_titlebar(hb)

        def sync_max_btn(*_):
            is_max = win.is_maximized() if hasattr(win, "is_maximized") else False
            max_btn.set_label("Restore" if is_max else "Maximize")

        def toggle_maximize(_b):
            if hasattr(win, "is_maximized") and win.is_maximized():
                win.unmaximize()
            else:
                win.maximize()

        max_btn.connect("clicked", toggle_maximize)
        if gtk_ver == 4:
            win.connect("notify::maximized", sync_max_btn)
        else:
            win.connect("window-state-event", lambda *_: sync_max_btn())

        state = {
            "suite": suite_script,
            "proc": None,
            "downloading": False,
            "issues": [],
            "counts": {"FAIL": 0, "WARN": 0, "OK": 0},
            "drivers_found": [],
            "plugged_vids": set(),
            "emudhra_idx_init": False,
            "selected_issue": None,
        }

        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        _set_margins(root, 10)
        _set_child(win, root)

        # ---- Top Header + Live Summary ---------------------------------------
        hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        title_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
        t_lbl = Gtk.Label(label="Railway DSC Signer Suite — Universal Manager", xalign=0)
        t_lbl.add_css_class("title-2")
        sub_lbl = Gtk.Label(label=f"Suite script: {state['suite'] or 'Not found'}", xalign=0)
        sub_lbl.add_css_class("dim")
        if Pango is not None:
            t_lbl.set_ellipsize(Pango.EllipsizeMode.END)
            sub_lbl.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        _append(title_box, t_lbl)
        _append(title_box, sub_lbl)
        _append(hdr, title_box, expand=True)

        refresh_btn = Gtk.Button(label="Refresh Status & Diagnostics")
        _append(hdr, refresh_btn)
        _append(root, hdr)

        summary_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        summary_bar.add_css_class("rdsc-card")
        token_lbl = Gtk.Label(label="USB Token: checking...", xalign=0)
        svc_lbl = Gtk.Label(label="Services: checking...", xalign=0)
        issue_badge = Gtk.Label(label="Doctor: pending...", xalign=1)
        if Pango is not None:
            token_lbl.set_ellipsize(Pango.EllipsizeMode.END)
            svc_lbl.set_ellipsize(Pango.EllipsizeMode.END)
        _append(summary_bar, token_lbl, expand=True)
        _append(summary_bar, svc_lbl, expand=True)
        _append(summary_bar, issue_badge)
        _append(root, summary_bar)

        # ---- Notebook Tabs ---------------------------------------------------
        nb = Gtk.Notebook()
        _append(root, nb, expand=True)

        def wrap_scroll(child):
            sc = Gtk.ScrolledWindow()
            if hasattr(sc, "set_policy"):
                sc.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC)
            if hasattr(sc, "set_propagate_natural_height"):
                sc.set_propagate_natural_height(False)
            if hasattr(sc, "set_propagate_natural_width"):
                sc.set_propagate_natural_width(False)
            _set_child(sc, child)
            return sc

        # ==================== TAB 1: INSTALL & MANAGE =========================
        tab1 = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        _set_margins(tab1, 10)
        tab1_sc = wrap_scroll(tab1)

        # Driver Frame
        drv_frame = Gtk.Frame(label="1. USB Token Driver Catalog (eMudhra & Latest OEM)")
        drv_grid = Gtk.Grid(column_spacing=8, row_spacing=6)
        _set_margins(drv_grid, 8)
        _set_child(drv_frame, drv_grid)

        drv_grid.attach(Gtk.Label(label="Token Driver Catalog:", xalign=0), 0, 0, 1, 1)
        emudhra_combo = make_combo([s["name"] for s in EMUDHRA_TOKENS], 0, ellipsize=True)
        emudhra_combo[0].set_hexpand(True)
        drv_grid.attach(emudhra_combo[0], 1, 0, 1, 1)
        dl_inst_btn = Gtk.Button(label="Download & Install")
        dl_inst_btn.add_css_class("suggested-action")
        drv_grid.attach(dl_inst_btn, 2, 0, 1, 1)
        dl_all_btn = Gtk.Button(label="Install All Drivers")
        drv_grid.attach(dl_all_btn, 3, 0, 1, 1)

        emudhra_note_lbl = Gtk.Label(label=EMUDHRA_TOKENS[0]["note"], xalign=0, wrap=True)
        emudhra_note_lbl.set_max_width_chars(60)
        emudhra_note_lbl.add_css_class("dim")
        drv_grid.attach(emudhra_note_lbl, 1, 1, 3, 1)

        drv_grid.attach(Gtk.Label(label="Detected in Downloads:", xalign=0), 0, 2, 1, 1)
        drv_detected_items = ["(Auto-detect from plugged token / Downloads)"]
        drv_combo = make_combo(drv_detected_items, 0, ellipsize=True)
        drv_combo[0].set_hexpand(True)
        drv_grid.attach(drv_combo[0], 1, 2, 1, 1)
        use_det_btn = Gtk.Button(label="Use Selected")
        drv_grid.attach(use_det_btn, 2, 2, 2, 1)

        drv_grid.attach(Gtk.Label(label="Custom Driver File:", xalign=0), 0, 3, 1, 1)
        drv_entry = Gtk.Entry(placeholder_text="Optional: path to .zip / .deb / .rar driver archive (--driver=FILE)")
        drv_entry.set_width_chars(12)
        drv_entry.set_hexpand(True)
        drv_grid.attach(drv_entry, 1, 3, 1, 1)
        drv_browse = Gtk.Button(label="Browse...")
        drv_grid.attach(drv_browse, 2, 3, 2, 1)

        _append(tab1, drv_frame)

        # Services & Installers Frame
        svc_frame = Gtk.Frame(label="2. Signer Services & Installer Options")
        svc_grid = Gtk.Grid(column_spacing=8, row_spacing=6)
        _set_margins(svc_grid, 8)
        _set_child(svc_frame, svc_grid)

        svc_grid.attach(Gtk.Label(label="eOffice Version:", xalign=0), 0, 0, 1, 1)
        eoffice_opts = ["4 (4.1.8 - port 55101)", "7 (7.0.6 - port 55103)", "both (4.1.8 + 7.0.6)"]
        eoffice_combo = make_combo(eoffice_opts, 0)
        svc_grid.attach(eoffice_combo[0], 1, 0, 1, 1)

        scale_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        _append(scale_box, Gtk.Label(label="UI Scale:"))
        ui_combo = make_combo(["auto", "1", "1.5", "2"], 0)
        _append(scale_box, ui_combo[0])
        _append(scale_box, Gtk.Label(label="PIN Scale:"))
        pin_combo = make_combo(["auto", "1", "1.5", "2"], 0)
        _append(scale_box, pin_combo[0])
        svc_grid.attach(scale_box, 2, 0, 2, 1)

        file_entries = {}
        installer_rows = [
            ("msi", "eOffice 4.1.8 MSI:", "Auto-found in ~/Downloads if blank", ["*.msi"]),
            ("zip7", "eOffice 7.0.6 ZIP:", "Auto-found in ~/Downloads if blank", ["*.zip"]),
            ("cris", "CrisSigner MSI:", "Auto-found in ~/Downloads if blank", ["*.msi"]),
            ("ireps", "IREPSSigner MSI:", "Auto-found in ~/Downloads if blank", ["*.msi"]),
        ]
        for idx, (key, label, ph, pats) in enumerate(installer_rows, start=1):
            svc_grid.attach(Gtk.Label(label=label, xalign=0), 0, idx, 1, 1)
            ent = Gtk.Entry(placeholder_text=ph)
            ent.set_hexpand(True)
            svc_grid.attach(ent, 1, idx, 2, 1)
            btn = Gtk.Button(label="Browse...")
            btn.connect("clicked", lambda _b, e=ent, lb=label, p=pats: pick_file(win, lb, p, e.set_text))
            svc_grid.attach(btn, 3, idx, 1, 1)
            file_entries[key] = ent

        chk_row = Gtk.FlowBox(
            selection_mode=Gtk.SelectionMode.NONE,
            column_spacing=12,
            row_spacing=4,
            min_children_per_line=1,
            max_children_per_line=4,
        )
        pdf_chk = Gtk.CheckButton(label="PDF signing (sign-pdf + Document Viewer)")
        pdf_chk.set_active(True)
        offline_chk = Gtk.CheckButton(label="Offline (--no-download)")
        noroot_chk = Gtk.CheckButton(label="Skip admin steps (--no-root)")
        _flow_append(chk_row, pdf_chk)
        _flow_append(chk_row, offline_chk)
        _flow_append(chk_row, noroot_chk)
        svc_grid.attach(chk_row, 0, 5, 4, 1)

        _append(tab1, svc_frame)

        # Action Buttons (wrap automatically when window is narrow)
        act_row = Gtk.FlowBox(
            selection_mode=Gtk.SelectionMode.NONE,
            column_spacing=6,
            row_spacing=6,
            min_children_per_line=2,
            max_children_per_line=10,
        )
        install_btn = Gtk.Button(label="Install / Repair All")
        install_btn.add_css_class("suggested-action")
        drv_only_btn = Gtk.Button(label="Install Driver Only")
        start_btn = Gtk.Button(label="Start")
        stop_btn = Gtk.Button(label="Stop")
        restart_btn = Gtk.Button(label="Restart")
        heal_btn = Gtk.Button(label="Heal Now")
        trust_btn = Gtk.Button(label="Trust Certs")
        uninst_btn = Gtk.Button(label="Uninstall...")
        uninst_btn.add_css_class("destructive-action")
        cancel_btn = Gtk.Button(label="Cancel Task")
        cancel_btn.set_sensitive(False)
        for b in (install_btn, drv_only_btn, start_btn, stop_btn, restart_btn, heal_btn, trust_btn, uninst_btn, cancel_btn):
            _flow_append(act_row, b)
        _append(tab1, act_row)

        # Live Console Output
        out_sc = Gtk.ScrolledWindow()
        if hasattr(out_sc, "set_min_content_height"):
            out_sc.set_min_content_height(150)
        out_view = Gtk.TextView(editable=False, monospace=True, wrap_mode=Gtk.WrapMode.WORD_CHAR)
        out_buf = out_view.get_buffer()
        _set_child(out_sc, out_view)
        _append(tab1, out_sc, expand=True)

        nb.append_page(tab1_sc, Gtk.Label(label="Install & Services"))

        # ==================== TAB 2: ISSUES & DIAGNOSTICS =====================
        tab2 = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        _set_margins(tab2, 10)

        flt_row = Gtk.FlowBox(
            selection_mode=Gtk.SelectionMode.NONE,
            column_spacing=8,
            row_spacing=6,
            min_children_per_line=2,
            max_children_per_line=8,
        )
        sev_combo = make_combo(["All Items", "Problems & Warnings Only", "Failures Only", "Warnings Only"], 1, ellipsize=True)
        sec_items = ["All Sections"]
        sec_combo = make_combo(sec_items, 0, ellipsize=True)
        iss_search = Gtk.Entry(placeholder_text="Search issues or fixes...")
        iss_search.set_width_chars(14)
        iss_search.set_hexpand(True)
        run_doc_btn = Gtk.Button(label="Re-run Doctor")
        copy_rep_btn = Gtk.Button(label="Copy Full Report")
        for w in (Gtk.Label(label="Show:"), sev_combo[0], Gtk.Label(label="Category:"), sec_combo[0], iss_search, run_doc_btn, copy_rep_btn):
            _flow_append(flt_row, w)
        _append(tab2, flt_row)

        iss_sc = Gtk.ScrolledWindow()
        if hasattr(iss_sc, "set_min_content_height"):
            iss_sc.set_min_content_height(120)
        iss_list = Gtk.ListBox()
        iss_list.set_selection_mode(Gtk.SelectionMode.SINGLE)
        _set_child(iss_sc, iss_list)
        _append(tab2, iss_sc, expand=True)

        detail_frame = Gtk.Frame(label="Selected Issue & Remediation")
        detail_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        _set_margins(detail_box, 8)
        _set_child(detail_frame, detail_box)
        detail_lbl = Gtk.Label(label="Select any issue above to read full details and suggested fix.", xalign=0, wrap=True)
        detail_lbl.set_max_width_chars(65)
        detail_btn_row = Gtk.FlowBox(
            selection_mode=Gtk.SelectionMode.NONE,
            column_spacing=8,
            row_spacing=6,
            min_children_per_line=2,
            max_children_per_line=6,
        )
        fix_install_btn = Gtk.Button(label="Run Install / Repair")
        fix_heal_btn = Gtk.Button(label="Run Heal")
        fix_restart_btn = Gtk.Button(label="Restart Signers")
        fix_trust_btn = Gtk.Button(label="Trust Certificates")
        for b in (fix_install_btn, fix_heal_btn, fix_restart_btn, fix_trust_btn):
            _flow_append(detail_btn_row, b)
        _append(detail_box, detail_lbl)
        _append(detail_box, detail_btn_row)
        _append(tab2, detail_frame)

        nb.append_page(wrap_scroll(tab2), Gtk.Label(label="Issues & Diagnostics"))

        # ==================== TAB 3: LOGS VIEWER ==============================
        tab3 = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        _set_margins(tab3, 10)

        log_top = Gtk.FlowBox(
            selection_mode=Gtk.SelectionMode.NONE,
            column_spacing=8,
            row_spacing=6,
            min_children_per_line=2,
            max_children_per_line=6,
        )
        log_labels = [lbl for _, lbl in LOG_SOURCES]
        log_combo = make_combo(log_labels, 0, ellipsize=True)
        log_err_chk = Gtk.CheckButton(label="Errors / Warnings only")
        log_search = Gtk.Entry(placeholder_text="Filter log text...")
        log_search.set_width_chars(14)
        log_search.set_hexpand(True)
        log_ref_btn = Gtk.Button(label="Refresh Log")
        log_save_btn = Gtk.Button(label="Export Report...")
        for w in (log_combo[0], log_err_chk, log_search, log_ref_btn, log_save_btn):
            _flow_append(log_top, w)
        _append(tab3, log_top)

        log_sc = Gtk.ScrolledWindow()
        if hasattr(log_sc, "set_min_content_height"):
            log_sc.set_min_content_height(150)
        log_view = Gtk.TextView(editable=False, monospace=True, wrap_mode=Gtk.WrapMode.WORD_CHAR)
        log_buf = log_view.get_buffer()
        _set_child(log_sc, log_view)
        _append(tab3, log_sc, expand=True)

        nb.append_page(wrap_scroll(tab3), Gtk.Label(label="Logs Viewer"))

        # ---- Behavior & Threading --------------------------------------------
        def append_console(line):
            end = out_buf.get_end_iter()
            out_buf.insert(end, line)
            mark = out_buf.create_mark(None, out_buf.get_end_iter(), False)
            out_view.scroll_to_mark(mark, 0.0, True, 0.0, 1.0)

        def set_busy(busy):
            for b in (dl_inst_btn, dl_all_btn, install_btn, drv_only_btn, start_btn, stop_btn, restart_btn, heal_btn,
                      trust_btn, uninst_btn, fix_install_btn, fix_heal_btn, fix_restart_btn, fix_trust_btn):
                b.set_sensitive(not busy)
            cancel_btn.set_sensitive(busy and state["proc"] is not None)

        def run_suite_action(argv, needs_askpass=False, on_done=None, clear_console=True):
            if not state["suite"]:
                append_console("[FAIL] railway-dsc suite script not found.\n")
                return
            if state["proc"] is not None or state["downloading"]:
                append_console("[warn] Another task is already running.\n")
                return
            if clear_console:
                out_buf.set_text("")
            append_console("$ " + " ".join(argv) + "\n\n")
            set_busy(True)

            def worker():
                cleanup = lambda: None
                env = os.environ.copy()
                if needs_askpass:
                    env, cleanup = create_askpass_env()
                rc = 1
                try:
                    proc = subprocess.Popen(
                        argv,
                        stdin=subprocess.DEVNULL,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT,
                        text=True,
                        env=env,
                        bufsize=1,
                    )
                    state["proc"] = proc
                    GLib.idle_add(cancel_btn.set_sensitive, True)
                    for raw in proc.stdout:
                        line = strip_ansi(raw)
                        GLib.idle_add(append_console, line)
                    rc = proc.wait()
                except Exception as exc:
                    GLib.idle_add(append_console, f"\n[FAIL] Execution error: {exc}\n")
                finally:
                    state["proc"] = None
                    cleanup()
                    GLib.idle_add(append_console, f"\n--- Finished (exit code {rc}) ---\n")
                    GLib.idle_add(set_busy, False)
                    if on_done:
                        GLib.idle_add(on_done, rc)
                    GLib.idle_add(refresh_diagnostics)

            threading.Thread(target=worker, daemon=True).start()

        def update_selected_emudhra_note():
            idx = get_combo_index(emudhra_combo)
            if not (0 <= idx < len(EMUDHRA_TOKENS)):
                return
            spec = EMUDHRA_TOKENS[idx]
            installed, cached, st = token_driver_status(spec, state["plugged_vids"], state["drivers_found"])
            extra = []
            if cached:
                extra.append(f"Archive: {cached}")
            elif spec.get("url"):
                extra.append(f"URL: {spec['url']}")
            elif spec.get("portal"):
                extra.append(f"Portal: {spec['portal']}")
            if installed:
                libs = [p for p in spec.get("lib_paths", ()) if os.path.isfile(p)]
                if libs:
                    extra.append(f"Active lib: {libs[0]}")
            emudhra_note_lbl.set_text(f"[{st}] {spec['note']}" + (f" ({'; '.join(extra)})" if extra else ""))

        def refresh_local_discovery():
            tokens = scan_plugged_tokens()
            state["plugged_vids"] = {v for v, _, _ in tokens}
            if tokens:
                token_lbl.set_text("USB Token: " + ", ".join(f"{name} ({vid}:{pid})" for vid, pid, name in tokens))
            else:
                token_lbl.set_text("USB Token: none detected (plug token in before signing)")
            suite_dir = os.path.dirname(state["suite"]) if state["suite"] else ""
            drivers, installers = scan_local_packages(suite_dir)
            state["drivers_found"] = drivers
            home_dir = os.path.expanduser("~")
            items = ["(Auto-detect from plugged token / Downloads)"] + [
                f"{os.path.basename(p)}  ({os.path.dirname(p).replace(home_dir, '~')})" for p in drivers
            ]
            set_combo_items(drv_combo, items, gtk_ver)
            prev_idx = get_combo_index(emudhra_combo)
            if not state["emudhra_idx_init"] and state["plugged_vids"]:
                for ix, spec in enumerate(EMUDHRA_TOKENS):
                    if any(v in state["plugged_vids"] for v in spec.get("vids", ())):
                        prev_idx = ix
                        break
            state["emudhra_idx_init"] = True
            cat_items = []
            for spec in EMUDHRA_TOKENS:
                _, _, st = token_driver_status(spec, state["plugged_vids"], drivers)
                cat_items.append(f"{spec['name']}  [{st}]")
            set_combo_items(emudhra_combo, cat_items, gtk_ver)
            if 0 <= prev_idx < len(cat_items):
                set_combo_index(emudhra_combo, prev_idx)
            update_selected_emudhra_note()
            for key, ent in file_entries.items():
                if not ent.get_text().strip() and installers.get(key):
                    ent.set_placeholder_text(f"Found: {installers[key][0]}")

        def render_issues():
            _clear_listbox(iss_list)
            mode = sev_combo[1]()
            sec_want = sec_combo[1]()
            query = iss_search.get_text().strip().lower()
            shown = 0
            for item in state["issues"]:
                sev = item["severity"]
                if mode == "Problems & Warnings Only" and sev == "OK":
                    continue
                if mode == "Failures Only" and sev != "FAIL":
                    continue
                if mode == "Warnings Only" and sev != "WARN":
                    continue
                if sec_want != "All Sections" and item["section"] != sec_want:
                    continue
                hay = f"{item['section']} {item['message']} {item['fix']} {' '.join(item['notes'])}".lower()
                if query and query not in hay:
                    continue

                row_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
                _set_margins(row_box, 6)
                badge = Gtk.Label(label=sev, xalign=0)
                badge.set_size_request(52, -1)
                badge.add_css_class("badge-fail" if sev == "FAIL" else ("badge-warn" if sev == "WARN" else "badge-ok"))
                txt_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
                top_txt = Gtk.Label(label=f"[{item['section']}] {item['message']}", xalign=0, wrap=True)
                _append(txt_box, top_txt)
                if item["fix"]:
                    fix_lbl = Gtk.Label(label=f"Fix: {item['fix']}", xalign=0, wrap=True)
                    fix_lbl.add_css_class("dim")
                    _append(txt_box, fix_lbl)
                _append(row_box, badge)
                _append(row_box, txt_box, expand=True)

                lrow = Gtk.ListBoxRow()
                lrow._issue_data = item
                _set_child(lrow, row_box)
                iss_list.append(lrow) if hasattr(iss_list, "append") else iss_list.add(lrow)
                shown += 1

            if shown == 0:
                empty = Gtk.Label(label="No issues match the current filter.", xalign=0)
                _set_margins(empty, 12)
                lrow = Gtk.ListBoxRow()
                lrow._issue_data = None
                _set_child(lrow, empty)
                iss_list.append(lrow) if hasattr(iss_list, "append") else iss_list.add(lrow)
            if gtk_ver == 3:
                iss_list.show_all()

        def set_combo_preserve(combo_tuple, items, preferred):
            set_combo_items(combo_tuple, items, gtk_ver)
            if preferred in items:
                set_combo_index(combo_tuple, items.index(preferred))

        def refresh_diagnostics():
            refresh_local_discovery()
            if not state["suite"]:
                issue_badge.set_text("Suite script missing")
                return
            issue_badge.set_text("Doctor: scanning...")

            def worker():
                st_res = subprocess.run(["/bin/bash", state["suite"], "status"], capture_output=True, text=True, check=False)
                st_rows = parse_status_output(st_res.stdout + "\n" + st_res.stderr)

                def apply_status():
                    svc_bits = [f"{r['label']}: {r['value']}" for r in st_rows if "signer" in r["label"].lower() or r["label"] == "Watchdog"]
                    svc_lbl.set_text(" | ".join(svc_bits[:4]) if svc_bits else "No signers installed yet")

                GLib.idle_add(apply_status)

                doc_lines = []
                proc = subprocess.Popen(
                    ["/bin/bash", state["suite"], "doctor"],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    bufsize=1,
                )
                for raw in proc.stdout:
                    doc_lines.append(raw)
                    if len(doc_lines) % 6 == 0:
                        issues, counts = parse_doctor_output("".join(doc_lines))
                        GLib.idle_add(apply_doctor_ui, issues, counts, True)
                proc.wait()
                issues, counts = parse_doctor_output("".join(doc_lines))
                GLib.idle_add(apply_doctor_ui, issues, counts, False)

            def apply_doctor_ui(issues, counts, scanning):
                prev_sec = sec_combo[1]()
                state["issues"] = issues
                state["counts"] = counts
                suffix = " (scanning...)" if scanning else ""
                issue_badge.set_text(f"Doctor: {counts['FAIL']} FAIL · {counts['WARN']} WARN · {counts['OK']} OK{suffix}")
                secs = ["All Sections"] + list(dict.fromkeys(it["section"] for it in issues))
                set_combo_preserve(sec_combo, secs, prev_sec)
                render_issues()

            threading.Thread(target=worker, daemon=True).start()

        def refresh_logs():
            idx = get_combo_index(log_combo)
            key = LOG_SOURCES[idx][0] if 0 <= idx < len(LOG_SOURCES) else "summary"
            errs = log_err_chk.get_active()
            q = log_search.get_text().strip()
            log_buf.set_text("Loading logs...")

            def worker():
                txt = read_log_source(key, state["suite"], limit=300, errors_only=errs, search=q)
                GLib.idle_add(log_buf.set_text, txt)

            threading.Thread(target=worker, daemon=True).start()

        def current_install_opts():
            eo_raw = eoffice_combo[1]()
            eo = "both" if eo_raw.startswith("both") else ("7" if eo_raw.startswith("7") else "4")
            return {
                "eoffice": eo,
                "driver": drv_entry.get_text().strip(),
                "msi": file_entries["msi"].get_text().strip(),
                "zip7": file_entries["zip7"].get_text().strip(),
                "cris": file_entries["cris"].get_text().strip(),
                "ireps": file_entries["ireps"].get_text().strip(),
                "ui_scale": ui_combo[1](),
                "pin_scale": pin_combo[1](),
                "pdf": pdf_chk.get_active(),
                "no_download": offline_chk.get_active(),
                "no_root": noroot_chk.get_active(),
            }

        # Wire Signals
        def connect_combo_changed(combo_tuple, fn):
            w = combo_tuple[0]
            if gtk_ver == 4 and hasattr(w, "connect") and hasattr(Gtk, "DropDown"):
                w.connect("notify::selected", lambda *_: fn())
            else:
                w.connect("changed", lambda *_: fn())

        connect_combo_changed(emudhra_combo, update_selected_emudhra_note)
        drv_browse.connect("clicked", lambda *_: pick_file(win, "Choose Token Driver Archive", ["*.zip", "*.deb", "*.rar", "*.so*"], drv_entry.set_text))

        def download_and_install_specs(specs, batch=False):
            if not state["suite"]:
                append_console("[FAIL] railway-dsc suite script not found.\n")
                return
            if state["proc"] is not None or state["downloading"]:
                append_console("[warn] Another task is already running.\n")
                return
            offline = offline_chk.get_active()
            found_now = list(state["drivers_found"])
            if not batch and len(specs) == 1:
                spec = specs[0]
                _, cached, _ = token_driver_status(spec, state["plugged_vids"], found_now)
                if not spec.get("url") and not cached:
                    out_buf.set_text("")
                    portal = spec.get("portal") or EMUDHRA_REPO_URL
                    append_console(f"[info] {spec['name']}: {spec['note']}\n")
                    append_console(f"[info] Opening browser to: {portal}\n")
                    try:
                        webbrowser.open(portal)
                    except Exception as exc:
                        append_console(f"[warn] Could not open browser automatically: {exc}\n")
                    return

            out_buf.set_text("")
            state["downloading"] = True
            set_busy(True)
            base_opts = current_install_opts()

            def worker():
                paths = []
                archive_only_paths = []
                errors = []
                try:
                    for spec in specs:
                        installed, cached, _ = token_driver_status(spec, state["plugged_vids"], found_now)
                        if batch and installed:
                            GLib.idle_add(append_console, f"[ ok ] {spec['name']}: driver already installed\n")
                            continue
                        dest_p = cached if (cached and os.path.isfile(cached)) else ""
                        if dest_p:
                            GLib.idle_add(append_console, f"[ ok ] Using cached archive: {dest_p}\n")
                        else:
                            if not spec.get("url"):
                                continue
                            if offline:
                                errors.append(f"{spec['name']}: offline mode enabled and archive not found locally")
                                continue
                            try:
                                dest_p = download_driver_archive(
                                    spec["url"],
                                    spec["filename"],
                                    log_cb=lambda msg: GLib.idle_add(append_console, msg),
                                )
                            except (OSError, urllib.error.URLError, ValueError) as exc:
                                errors.append(f"{spec['name']}: download failed ({exc})")
                                continue
                        if spec.get("mode") == "archive_only":
                            archive_only_paths.append((spec, dest_p))
                        else:
                            paths.append(dest_p)
                finally:
                    def finish():
                        state["downloading"] = False
                        set_busy(False)
                        for spec, ap in archive_only_paths:
                            append_console(f"[ok] Saved OEM package for {spec['name']}: {ap}\n")
                            append_console(f"[info] {spec['note']}\n")
                            if spec.get("portal"):
                                append_console(f"[info] Guide URL: {spec['portal']}\n")
                        for err in errors:
                            append_console(f"[FAIL] {err}\n")
                        if not paths:
                            if not errors and not archive_only_paths:
                                append_console("[ ok ] All direct OEM/eMudhra Linux token drivers are already installed.\n")
                            refresh_diagnostics()
                            return
                        if len(paths) == 1:
                            drv_entry.set_text(paths[0])
                        else:
                            drv_entry.set_text("")
                        append_console("\n")
                        run_opts = dict(base_opts)
                        run_opts["drivers"] = paths
                        run_suite_action(
                            build_install_args(state["suite"], run_opts),
                            needs_askpass=not base_opts["no_root"],
                            clear_console=False,
                        )

                    GLib.idle_add(finish)

            threading.Thread(target=worker, daemon=True).start()

        def on_dl_install_selected(_b):
            idx = get_combo_index(emudhra_combo)
            if 0 <= idx < len(EMUDHRA_TOKENS):
                download_and_install_specs([EMUDHRA_TOKENS[idx]], batch=False)

        dl_inst_btn.connect("clicked", on_dl_install_selected)
        dl_all_btn.connect("clicked", lambda *_: download_and_install_specs(
            [s for s in EMUDHRA_TOKENS if s.get("batch") and s.get("url")],
            batch=True,
        ))

        def on_use_detected(_b):
            idx = get_combo_index(drv_combo)
            if idx >= 1 and (idx - 1) < len(state["drivers_found"]):
                drv_entry.set_text(state["drivers_found"][idx - 1])
            else:
                drv_entry.set_text("")

        use_det_btn.connect("clicked", on_use_detected)

        install_btn.connect("clicked", lambda *_: run_suite_action(
            build_install_args(state["suite"], current_install_opts()),
            needs_askpass=not noroot_chk.get_active(),
        ))
        drv_only_btn.connect("clicked", lambda *_: run_suite_action(
            build_install_args(state["suite"], {
                "eoffice": current_install_opts()["eoffice"],
                "driver": drv_entry.get_text().strip(),
                "pdf": pdf_chk.get_active(),
                "no_download": offline_chk.get_active(),
                "no_root": noroot_chk.get_active(),
            }),
            needs_askpass=not noroot_chk.get_active(),
        ))
        start_btn.connect("clicked", lambda *_: run_suite_action(["/bin/bash", state["suite"], "start"]))
        stop_btn.connect("clicked", lambda *_: run_suite_action(["/bin/bash", state["suite"], "stop"]))
        restart_btn.connect("clicked", lambda *_: run_suite_action(["/bin/bash", state["suite"], "restart"]))
        heal_btn.connect("clicked", lambda *_: run_suite_action(["/bin/bash", state["suite"], "heal"]))
        trust_btn.connect("clicked", lambda *_: run_suite_action(["/bin/bash", state["suite"], "trust"]))

        def on_uninstall(_b):
            confirm_dialog(
                win,
                "Uninstall Railway DSC Signer Services?",
                "This stops and removes the user services and watchdog. Program files stay unless you run --purge from CLI.",
                lambda: run_suite_action(["/bin/bash", state["suite"], "uninstall"]),
            )

        uninst_btn.connect("clicked", on_uninstall)

        def on_cancel(_b):
            p = state.get("proc")
            if p is not None:
                p.terminate()
                append_console("\n[warn] Sent terminate signal to task.\n")

        cancel_btn.connect("clicked", on_cancel)
        refresh_btn.connect("clicked", lambda *_: (refresh_diagnostics(), refresh_logs()))
        run_doc_btn.connect("clicked", lambda *_: refresh_diagnostics())

        connect_combo_changed(sev_combo, render_issues)
        connect_combo_changed(sec_combo, render_issues)
        iss_search.connect("changed", lambda *_: render_issues())

        def on_issue_selected(_lb, row):
            item = getattr(row, "_issue_data", None)
            state["selected_issue"] = item
            if not item:
                detail_lbl.set_text("Select any issue above to read full details and suggested fix.")
                return
            lines = [f"[{item['severity']}] {item['section']}: {item['message']}"]
            if item["notes"]:
                lines.append("Notes: " + " | ".join(item["notes"]))
            if item["fix"]:
                lines.append("Suggested Fix: " + item["fix"])
            detail_lbl.set_text("\n".join(lines))

        iss_list.connect("row-selected", on_issue_selected)
        fix_install_btn.connect("clicked", lambda *_: (
            nb.set_current_page(0),
            run_suite_action(build_install_args(state["suite"], current_install_opts()), needs_askpass=not noroot_chk.get_active()),
        ))
        fix_heal_btn.connect("clicked", lambda *_: (nb.set_current_page(0), run_suite_action(["/bin/bash", state["suite"], "heal"])))
        fix_restart_btn.connect("clicked", lambda *_: (nb.set_current_page(0), run_suite_action(["/bin/bash", state["suite"], "restart"])))
        fix_trust_btn.connect("clicked", lambda *_: (nb.set_current_page(0), run_suite_action(["/bin/bash", state["suite"], "trust"])))

        def build_full_report():
            chunks = []
            for cmd in ("status", "doctor", "logs"):
                r = subprocess.run(["/bin/bash", state["suite"], cmd], capture_output=True, text=True, check=False)
                chunks.append(f"===== railway-dsc {cmd} =====\n" + strip_ansi(r.stdout + r.stderr))
            return "\n\n".join(chunks)

        def on_copy_report(_b):
            if not state["suite"]:
                return
            rep = build_full_report()
            if gtk_ver == 4:
                win.get_clipboard().set(rep)
            else:
                from gi.repository import Gdk
                Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD).set_text(rep, -1)
            issue_badge.set_text("Copied full report to clipboard")

        copy_rep_btn.connect("clicked", on_copy_report)

        connect_combo_changed(log_combo, refresh_logs)
        log_err_chk.connect("toggled", lambda *_: refresh_logs())
        log_search.connect("changed", lambda *_: refresh_logs())
        log_ref_btn.connect("clicked", lambda *_: refresh_logs())

        def on_save_report(_b):
            if not state["suite"]:
                return

            def write_rep(p):
                try:
                    with open(p, "w", encoding="utf-8") as fh:
                        fh.write(build_full_report())
                    issue_badge.set_text(f"Saved report to {os.path.basename(p)}")
                except OSError as exc:
                    append_console(f"[FAIL] Could not save report: {exc}\n")

            save_file(win, "Save Diagnostic Report", "railway-dsc-report.txt", write_rep)

        log_save_btn.connect("clicked", on_save_report)

        refresh_diagnostics()
        refresh_logs()
        win.present() if gtk_ver == 4 else win.show_all()

    app.connect("activate", on_activate)
    return app.run([])


def run_self_test():
    """Verify parsers, command builder, and GTK bindings without opening a window."""
    sample_doc = (
        "\033[1mSystem\033[0m\n"
        "  \033[0;32mok  \033[0m Ubuntu 26.04 LTS, x86_64\n"
        "\n\033[1mToken\033[0m\n"
        "  \033[0;31mFAIL\033[0m WatchData token plugged in, but its Linux driver is not installed\n"
        "         -> download ProxKey_Linux.zip to ~/Downloads, then: railway-dsc install\n"
        "  \033[1;33mwarn\033[0m no udev rule - token may need root access\n"
        "         -> railway-dsc install\n"
    )
    issues, counts = parse_doctor_output(sample_doc)
    assert counts == {"FAIL": 1, "WARN": 1, "OK": 1}, counts
    assert issues[1]["section"] == "Token" and "ProxKey_Linux.zip" in issues[1]["fix"]

    sample_status = (
        "Railway DSC Signer Suite 4.9.1 - status\n"
        "  eOffice signer (NIC 4.1.8)     port 55101  healthy\n"
        "  CrisSigner                     port 2039   not running\n"
        "  Watchdog                       active (every 3 minutes)\n"
    )
    st = parse_status_output(sample_status)
    assert len(st) == 3 and st[0]["level"] == "OK" and st[1]["level"] == "FAIL", st

    cmd = build_install_args("/tmp/rdsc.sh", {"eoffice": "both", "driver": "/tmp/drv.zip", "pdf": False, "no_root": True})
    assert cmd == ["/bin/bash", "/tmp/rdsc.sh", "install", "--eoffice=both", "--driver=/tmp/drv.zip", "--no-pdf", "--no-root"], cmd

    cmd_multi = build_install_args("/tmp/rdsc.sh", {"drivers": ["/tmp/a.zip", "/tmp/b.zip"], "pdf": True})
    assert cmd_multi == ["/bin/bash", "/tmp/rdsc.sh", "install", "--driver=/tmp/a.zip", "--driver=/tmp/b.zip", "--pdf"], cmd_multi

    assert len(EMUDHRA_TOKENS) >= 8 and sum(1 for s in EMUDHRA_TOKENS if s.get("url", "").startswith("https://")) >= 6

    ver, _, _ = _load_gtk()
    print(f"self-test passed (GTK {ver})")
    return 0


def main():
    ap = argparse.ArgumentParser(description="Railway DSC Signer Suite GUI Manager")
    ap.add_argument("--suite-script", default="", help="Path to railway-dsc-suite.sh / railway-dsc")
    ap.add_argument("--askpass", action="store_true", help="Run as SUDO_ASKPASS password prompt")
    ap.add_argument("--self-test", action="store_true", help="Run non-interactive parser and GTK binding checks")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()
    if args.askpass:
        return run_askpass_dialog()
    suite = find_suite_script(args.suite_script)
    return launch_gui(suite)


if __name__ == "__main__":
    sys.exit(main())
