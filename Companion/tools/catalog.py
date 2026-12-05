#!/usr/bin/env python3
"""Writes addons.json, the addon catalog of a release, for the Questbond Launcher.

usage: catalog.py <tag> <launcher version> <zip dir> <addon folder>...   (prints JSON to stdout)
Per addon: name (folder), title, notes / notes_de (TOC Notes, Notes-deDE), version (TOC),
changelog (first section of CHANGELOG.md), file (<name>.zip), sha256 and size of the zip.
"""
import hashlib, json, os, re, sys

def toc_field(toc, key):
    m = re.search(r"^##\s*" + re.escape(key) + r":\s*(.+?)\s*$", toc, re.M)
    return m.group(1) if m else ""

def first_section(path):
    try:
        text = open(path, encoding="utf-8").read()
    except OSError:
        return ""
    parts = re.split(r"(?m)^(?=# )", text.strip())
    parts = [p for p in parts if p.strip()]
    return parts[0].strip() if parts else ""

def main(tag, launcher_version, zipdir, folders):
    addons = []
    for folder in folders:
        name = os.path.basename(os.path.normpath(folder))
        toc = open(os.path.join(folder, name + ".toc"), encoding="utf-8").read()
        zpath = os.path.join(zipdir, name + ".zip")
        data = open(zpath, "rb").read()
        addons.append({
            "name": name,
            "title": toc_field(toc, "Title") or name,
            "notes": toc_field(toc, "Notes"),
            "notes_de": toc_field(toc, "Notes-deDE"),
            "version": toc_field(toc, "Version"),
            "changelog": first_section(os.path.join(folder, "CHANGELOG.md")),
            "file": name + ".zip",
            "sha256": hashlib.sha256(data).hexdigest(),
            "size": len(data),
        })
    json.dump({"release": tag, "launcher_version": launcher_version, "addons": addons}, sys.stdout, ensure_ascii=False, indent=2)
    print()

if __name__ == "__main__":
    if len(sys.argv) < 5:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:])
