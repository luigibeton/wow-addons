#!/usr/bin/env python3
"""Write the release catalog to stdout and optionally the GitHub release notes to a file."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys


LAUNCHER_TITLE = "Questbond Launcher"
LAUNCHER_CHANGELOG = Path(__file__).resolve().parents[1] / "CHANGELOG.md"
EVIDENCE_FIELD = "Client-Beleg:"
# Canonical format from Companion/feedback/src/index.js (ID and newID).
FEEDBACK_ID = re.compile(r"FB-[0-9A-HJKMNP-TV-Z]{4}(?:-[0-9A-HJKMNP-TV-Z]{4}){3}")
PLACEHOLDER_ID = re.compile(r"FB-([0-9A-Z])\1{3}(?:-\1{4}){3}")
# Older headings can have a parenthesized suffix after the component version.
VERSION_HEADING = re.compile(
    r" {0,3}#[ \t]+.+?[ \t]+([0-9]+\.[0-9]+\.[0-9]+)(?:[ \t]+\([^()]*\))?[ \t]*"
)
CODE_FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")
UNCHECKED = "im Client ungeprüft"

DOWNLOAD_NOTES = """## Downloads

- Windows: `QuestbondLauncher.exe` (nothing to unpack; unsigned: "More info" → "Run anyway"). It keeps installed addons up to date and updates itself when a new launcher version is available.
- macOS: `QuestbondLauncher-mac.zip` (Apple Silicon + Intel; unsigned: right-click → Open).
- `Questbond.exe`, `Questbond-mac.zip`: the same app under its old name (self-update of 0.6.0).
- Addons by hand: `Questbond.zip`, `TankList.zip`, `TavernHoldem.zip` into `_forever_/Interface/AddOns`.
- Anleitung / instructions: `ANLEITUNG.txt`. Checksums: `SHA256SUMS`.
"""


def toc_field(toc, key):
    m = re.search(r"^##\s*" + re.escape(key) + r":\s*(.+?)\s*$", toc, re.M)
    return m.group(1) if m else ""


def markdown_lines(lines):
    """Mark fenced code so its contents cannot introduce headings or evidence."""
    fence = ""
    for line in lines:
        marker = CODE_FENCE.fullmatch(line)
        if fence:
            if marker and marker[1].startswith(fence) and not marker[2].strip():
                fence = ""
            yield line, True
        elif marker and (marker[1][0] == "~" or "`" not in marker[2]):
            fence = marker[1]
            yield line, True
        else:
            yield line, False


def version_body(path, version):
    try:
        lines = path.read_text(encoding="utf-8-sig").splitlines()
    except FileNotFoundError:
        return []

    matches = []
    body = None
    for line, in_code in markdown_lines(lines):
        heading = None if in_code else VERSION_HEADING.fullmatch(line)
        if heading:
            body = [] if heading[1] == version else None
            if body is not None:
                matches.append(body)
        elif body is not None:
            body.append((line, in_code))
    return matches[0] if len(matches) == 1 else []


def release_note(path, title, version):
    lines = version_body(path, version)
    # One standalone metadata line, first after the heading. Ambiguous or malformed
    # declarations are treated like a missing declaration and kept out of the public text.
    fields = [line for line, in_code in lines if not in_code and line.startswith(EVIDENCE_FIELD)]
    first_line = next((line for line, _ in lines if line.strip()), "")
    evidence = ""
    if fields == [first_line]:
        evidence = fields[0][len(EVIDENCE_FIELD):].strip()
    if FEEDBACK_ID.fullmatch(evidence) and not PLACEHOLDER_ID.fullmatch(evidence):
        status = f"{EVIDENCE_FIELD} {evidence}"
        metadata = {"client_evidence": evidence}
    else:
        status, metadata = UNCHECKED, {"client_label": UNCHECKED}
    changes = "\n".join(
        line for line, in_code in lines if in_code or not line.startswith(EVIDENCE_FIELD)
    ).strip()
    parts = [f"# {title} {version}".rstrip(), status, changes]
    return {**metadata, "changelog": "\n\n".join(part for part in parts if part)}


def make_catalog(tag, launcher_version, launcher_changelog, zipdir, folders):
    addons = []
    for folder in folders:
        name = folder.name
        toc = (folder / (name + ".toc")).read_text(encoding="utf-8")
        title = toc_field(toc, "Title") or name
        version = toc_field(toc, "Version")
        filename = name + ".zip"
        data = (zipdir / filename).read_bytes()
        addons.append({
            "name": name,
            "title": title,
            "notes": toc_field(toc, "Notes"),
            "notes_de": toc_field(toc, "Notes-deDE"),
            "version": version,
            **release_note(folder / "CHANGELOG.md", title, version),
            "file": filename,
            "sha256": hashlib.sha256(data).hexdigest(),
            "size": len(data),
        })
    return {
        "release": tag,
        "launcher_version": launcher_version,
        "launcher": release_note(launcher_changelog, LAUNCHER_TITLE, launcher_version),
        "addons": addons,
    }


def github_notes(catalog):
    parts = [f"Questbond Launcher und Addons für WoW Forever ({catalog['release']})."]
    for part in [catalog["launcher"], *catalog["addons"]]:
        parts.append("#" + part["changelog"])  # Render the generated title as an H2.
    parts.append(DOWNLOAD_NOTES)
    return "\n\n".join(parts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--notes-file", type=Path)
    parser.add_argument("--launcher-changelog", type=Path, default=LAUNCHER_CHANGELOG)
    parser.add_argument("tag")
    parser.add_argument("launcher_version")
    parser.add_argument("zipdir", type=Path)
    parser.add_argument("folders", type=Path, nargs="+")
    args = parser.parse_args()
    catalog = make_catalog(args.tag, args.launcher_version, args.launcher_changelog, args.zipdir, args.folders)
    if args.notes_file is not None:
        args.notes_file.write_text(github_notes(catalog), encoding="utf-8")
    json.dump(catalog, sys.stdout, ensure_ascii=False, indent=2)
    print()


if __name__ == "__main__":
    main()
