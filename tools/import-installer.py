#!/usr/bin/env python3
"""Update mods/ from a new REPO_Mod_Installer.exe, without running it.

usage: tools/import-installer.py ~/Downloads/REPO_Mod_Installer.exe

The installer is a Go program that carries its mod list (packages.lock.json) and settings
(Config/*.cfg) as embedded files. This reads them out of the file, checks that the list only
points at Thunderstore, and replaces mods/packages.lock.json and mods/config/. Look at the
result with `git diff` before you use it.
"""
import json
import re
import struct
import sys
from pathlib import Path

MODS = Path(__file__).resolve().parent.parent / "mods"
WANTED = re.compile(rb"packages\.lock\.json|Config/[A-Za-z0-9_.\-]+\.cfg")
URL = "https://thunderstore.io/package/download/"


def embedded_files(exe):
    """Yield (name, data) for each go:embed file: a {name, data, hash} record of string headers."""
    pe = struct.unpack_from("<I", exe, 60)[0]
    if exe[:2] != b"MZ" or exe[pe:pe + 4] != b"PE\0\0":
        sys.exit("not a Windows program")
    count, opt = struct.unpack_from("<H", exe, pe + 6)[0], struct.unpack_from("<H", exe, pe + 20)[0]
    base = struct.unpack_from("<Q", exe, pe + 48)[0]
    sections = [struct.unpack_from("<IIII", exe, pe + 24 + opt + 40 * i + 8) for i in range(count)]

    def read(address, length):
        for _, start, size, offset in sections:
            at = address - base - start
            if 0 <= at and at + length <= size:
                return exe[offset + at:offset + at + length]
        return None

    for _, _, size, offset in sections:
        for i in range(offset, min(offset + size, len(exe)) - 32, 8):
            name_at, name_len, data_at, data_len = struct.unpack_from("<QQQQ", exe, i)
            if 5 < name_len < 120 and data_len < 5_000_000:
                name = read(name_at, name_len)
                if name and WANTED.fullmatch(name):
                    data = read(data_at, data_len)
                    if data is not None:
                        yield name.decode(), data


def check(lock):
    for p in lock["packages"]:
        assert re.fullmatch(r"[A-Za-z0-9_]+-[A-Za-z0-9_]+", p["package"]), p["package"]
        assert p["url"].startswith(URL), f"{p['package']} is not from Thunderstore: {p['url']}"
        assert re.fullmatch(r"[0-9A-Fa-f]{64}", p["sha256"]), f"{p['package']} has no checksum"
        assert p["group"] in ("core", "potions", "price"), f"setup.sh does not know group {p['group']}"
        for e in p["entries"]:
            d = e["destination"]
            assert not d.startswith("/") and "\\" not in d and ".." not in d.split("/"), d
            assert d.startswith("BepInEx/") or d in (
                "winhttp.dll", "doorstop_config.ini", ".doorstop_version"), f"unexpected file {d}"


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    files = dict(embedded_files(Path(sys.argv[1]).expanduser().read_bytes()))
    if "packages.lock.json" not in files:
        sys.exit("No mod list found. The installer may be built differently now; inspect it by hand.")
    lock = json.loads(files.pop("packages.lock.json"))
    check(lock)

    old = {p["package"]: p["version"] for p in json.loads((MODS / "packages.lock.json").read_text())["packages"]}
    new = {p["package"]: p["version"] for p in lock["packages"]}
    for name in sorted(old.keys() | new.keys()):
        if old.get(name) != new.get(name):
            print(f"{name}: {old.get(name, 'not included')} -> {new.get(name, 'removed')}")
    if old == new:
        print("same mods and versions as before")

    (MODS / "packages.lock.json").write_text(json.dumps(lock, indent=2) + "\n")
    for f in (MODS / "config").glob("*.cfg"):
        if f"Config/{f.name}" not in files:
            print(f"settings no longer in the installer, delete by hand if unwanted: {f.name}")
    for name, data in files.items():
        (MODS / "config" / Path(name).name).write_bytes(data)
    print(f"{len(new)} packages and {len(files)} settings files written to {MODS}")


if __name__ == "__main__":
    main()
