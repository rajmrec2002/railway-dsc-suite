#!/usr/bin/env python3
"""Builds railway-dsc-windows-<version>.zip: the Windows script, double-click starters and the
vendors' Windows installers plus Temurin Java 8 - exactly the builds railway-dsc.ps1 pins
(also taken from inside NIC's zips) - so a PC can be set up without internet.

The zip contains vendor programs: keep it private, like the Linux .run bundle.

usage: python3 -I make_bundle.py [--no-7] [--no-java] [--out FILE] [SEARCH_DIR ...]
       (default search dir: ~/Downloads)
"""
import argparse, fnmatch, hashlib, json, os, re, sys, urllib.request, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "railway-dsc.ps1")


def pinned():
    """(id, name pattern, sha256) of every pinned installer, read from railway-dsc.ps1 itself."""
    text = open(SCRIPT, encoding="utf-8").read()
    rows = re.findall(r"@\{ Id = '(\w+)';\s+Pattern = '([^']+)';\s+Sha = '([0-9A-F]*)'", text)
    return [(i, p, s.lower()) for i, p, s in rows if s]


def version():
    return re.search(r"^\$Version = '([^']+)'", open(SCRIPT, encoding="utf-8").read(), re.M).group(1)


def sha_stream(f):
    h = hashlib.sha256()
    for b in iter(lambda: f.read(1 << 20), b""):
        h.update(b)
    return h.hexdigest()


def find(dirs, wanted):
    """Maps id -> ('file', path) or ('zip', zip path, member) for each pinned installer found."""
    found = {}
    for d in dirs:
        for top, _, files in os.walk(d):
            for name in files:
                p = os.path.join(top, name)
                for i, pat, sha in wanted:
                    if i not in found and fnmatch.fnmatch(name, pat):
                        with open(p, "rb") as f:
                            if sha_stream(f) == sha:
                                found[i] = ("file", p, name)
                if name.lower().endswith(".zip"):
                    try:
                        z = zipfile.ZipFile(p)
                    except zipfile.BadZipFile:
                        continue
                    for m in z.namelist():
                        base = m.rsplit("/", 1)[-1]
                        for i, pat, sha in wanted:
                            if i not in found and base and fnmatch.fnmatch(base, pat):
                                with z.open(m) as f:
                                    if sha_stream(f) == sha:
                                        found[i] = ("zip", p, m)
    return found


UA = {"User-Agent": "railway-dsc-bundle"}


def java_url():
    return re.search(r"Url = '([^']+)'", open(SCRIPT, encoding="utf-8").read()).group(1)


def fetch_java(dest_dir, sha):
    """Downloads the pinned Temurin 8 MSI (railway-dsc.ps1 names URL and SHA-256)."""
    url = java_url()
    path = os.path.join(dest_dir, url.rsplit("/", 1)[-1])
    print(f"downloading {url} ...")
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r, open(path + ".part", "wb") as w:
        for b in iter(lambda: r.read(1 << 20), b""):
            w.write(b)
    if sha_stream(open(path + ".part", "rb")) != sha:
        os.remove(path + ".part")
        sys.exit("Java download is not the pinned file")
    os.replace(path + ".part", path)
    return path


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dirs", nargs="*", default=[os.path.expanduser("~/Downloads")])
    ap.add_argument("--no-7", action="store_true", help="leave out NIC 7.0.6 (243 MB)")
    ap.add_argument("--no-java", action="store_true", help="leave out Java 8 (the PC downloads the pinned build)")
    ap.add_argument("--out")
    a = ap.parse_args()
    wanted = [w for w in pinned() if not (a.no_7 and w[0] == "eoffice7") and not (a.no_java and w[0] == "temurin8")]
    found = find(a.dirs, wanted)
    if "temurin8" not in found and not a.no_java:
        sha = next(w[2] for w in wanted if w[0] == "temurin8")
        found["temurin8"] = ("file", fetch_java(a.dirs[0], sha), "")
    for i, pat, _ in wanted:
        print(f"{'found  ' if i in found else 'MISSING'} {i:9} {pat}" + (f"  <- {found[i][1]}" + (f" : {found[i][2]}" if found[i][0] == 'zip' else '') if i in found else ''))
    missing = [i for i, _, _ in wanted if i not in found and i != "mtoken"]
    if missing:
        sys.exit(f"missing pinned installers: {', '.join(missing)}")
    out = a.out or os.path.abspath(f"railway-dsc-windows-{version()}.zip")
    top = f"railway-dsc-windows-{version()}"
    with zipfile.ZipFile(out + ".part", "w", zipfile.ZIP_DEFLATED) as z:
        for name in ("railway-dsc.ps1", "railway-dsc-gui.ps1", "install.cmd", "doctor.cmd", "gui.cmd", "README-WINDOWS.txt"):
            z.write(os.path.join(HERE, name), f"{top}/{name}")
        for i, src in sorted(found.items()):
            name = os.path.basename(src[2] or src[1])
            if src[0] == "file":
                z.write(src[1], f"{top}/installers/{name}", zipfile.ZIP_STORED)
            else:
                with zipfile.ZipFile(src[1]) as zz, zz.open(src[2]) as f, z.open(zipfile.ZipInfo(f"{top}/installers/{name}", (2026, 12, 6, 0, 0, 0)), "w", force_zip64=True) as w:
                    for b in iter(lambda: f.read(1 << 20), b""):
                        w.write(b)
    os.chmod(out + ".part", 0o600)                    # vendor programs: owner only
    os.replace(out + ".part", out)
    print(f"written {out} ({os.path.getsize(out) // (1 << 20)} MB) - private, do not publish")


if __name__ == "__main__":
    main()
