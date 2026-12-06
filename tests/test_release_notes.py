#!/usr/bin/env python3
"""Local release-note probe. Runs the production generator on disposable releases."""
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import unittest
import zipfile


REPO = Path(__file__).resolve().parents[1]
GENERATOR = REPO / "Companion" / "tools" / "catalog.py"
LAUNCHER = "Questbond Launcher"
ADDONS = {"Questbond": "Questbond", "TankList": "TankList", "TavernHoldem": "Tavern Hold'em"}
VERSION = "2.3.4"
FEEDBACK_ID = "FB-0123-4567-89AB-CXYZ"
EVIDENCE_LINE = f"Client-Beleg: {FEEDBACK_ID}"
LABEL = "im Client ungeprüft"


def section(title, fields="", version=VERSION):
    return f"# {title} {version}\n\n{fields}\n\n- Änderung für {title} {version}.\n"


class ReleaseNotesProbe(unittest.TestCase):
    def generate(self, launcher_log, addon_logs):
        with tempfile.TemporaryDirectory(prefix="release-notes-") as temp:
            root = Path(temp)
            launcher_path = root / "Launcher.md"
            notes_path = root / "notes.md"
            launcher_path.write_text(launcher_log, encoding="utf-8")
            folders = []
            for name, title in ADDONS.items():
                folder = root / name
                folder.mkdir()
                folders.append(folder)
                toc = f"{name}.toc"
                (folder / toc).write_text(
                    f"## Title: {title}\n## Version: {VERSION}\n", encoding="utf-8"
                )
                if name in addon_logs:
                    (folder / "CHANGELOG.md").write_text(addon_logs[name], encoding="utf-8")
                with zipfile.ZipFile(root / f"{name}.zip", "w") as archive:
                    archive.write(folder / toc, f"{name}/{toc}")
            result = subprocess.run(
                [sys.executable, "-I", str(GENERATOR), "--notes-file", str(notes_path),
                 "--launcher-changelog", str(launcher_path), "v8.0.0", VERSION, str(root),
                 *map(str, folders)],
                cwd=root, check=True, stdout=subprocess.PIPE,
            )
            catalog = json.loads(result.stdout)
            notes = notes_path.read_text(encoding="utf-8")
            self.assertEqual(catalog["release"], "v8.0.0")
            self.assertEqual(catalog["launcher_version"], VERSION)
            self.assertEqual([a["name"] for a in catalog["addons"]], list(ADDONS))
            for part in [catalog["launcher"], *catalog["addons"]]:
                self.assertIn("#" + part["changelog"] + "\n\n", notes)
            return catalog, notes

    def assert_status(self, part, title, evidence, *, changes=True):
        expected = EVIDENCE_LINE if evidence else LABEL
        self.assertEqual(part.get("client_evidence"), FEEDBACK_ID if evidence else None)
        self.assertEqual(part.get("client_label"), None if evidence else LABEL)
        heading, status, *details = part["changelog"].split("\n\n", 2)
        self.assertEqual(heading, f"# {title} {VERSION}")
        self.assertEqual(status, expected)
        self.assertEqual(details, [f"- Änderung für {title} {VERSION}."] if changes else [])

    def test_release_with_evidence(self):
        catalog, notes = self.generate(
            section(LAUNCHER, EVIDENCE_LINE),
            {name: section(title, EVIDENCE_LINE) for name, title in ADDONS.items()},
        )
        self.assert_status(catalog["launcher"], LAUNCHER, True)
        for addon in catalog["addons"]:
            self.assert_status(addon, addon["title"], True)
        self.assertNotIn(LABEL, notes)

    def test_release_without_evidence(self):
        catalog, notes = self.generate(
            section(LAUNCHER), {name: section(title) for name, title in ADDONS.items()},
        )
        self.assert_status(catalog["launcher"], LAUNCHER, False)
        for addon in catalog["addons"]:
            self.assert_status(addon, addon["title"], False)
        self.assertEqual(notes.count(LABEL), 1 + len(ADDONS))

    def test_evidence_stays_with_its_component_and_version(self):
        catalog, notes = self.generate(
            section(LAUNCHER, EVIDENCE_LINE, version="2.3.40") +
            section(LAUNCHER, EVIDENCE_LINE, version="2.3.3"),
            {
                "Questbond": section("Questbond", EVIDENCE_LINE, version="2.3.40") +
                section("Questbond", EVIDENCE_LINE),
                "TankList": section("TankList") +
                section("TankList", EVIDENCE_LINE, version="2.3.3"),
            },
        )
        qb, tl, tavern = catalog["addons"]
        self.assert_status(catalog["launcher"], LAUNCHER, False, changes=False)
        self.assert_status(qb, "Questbond", True)
        self.assert_status(tl, "TankList", False)
        self.assert_status(tavern, ADDONS["TavernHoldem"], False, changes=False)
        self.assertEqual(notes.count(EVIDENCE_LINE), 1)
        self.assertNotIn("2.3.40", notes)
        self.assertNotIn("2.3.3", notes)

    def test_invalid_or_ambiguous_evidence_still_allows_release(self):
        invalid = "Client-Beleg: FB-0123-4567-89AB-CIOU"
        catalog, notes = self.generate(
            section(LAUNCHER, invalid),
            {
                "Questbond": section("Questbond", f"{EVIDENCE_LINE}\n{EVIDENCE_LINE}"),
                "TankList": section("TankList", EVIDENCE_LINE) + section("TankList"),
                "TavernHoldem": section(ADDONS["TavernHoldem"]) + EVIDENCE_LINE + "\n",
            },
        )
        self.assert_status(catalog["launcher"], LAUNCHER, False)
        qb, tl, tavern = catalog["addons"]
        self.assert_status(qb, "Questbond", False)
        self.assert_status(tl, "TankList", False, changes=False)
        self.assert_status(tavern, ADDONS["TavernHoldem"], False)
        self.assertNotIn("Client-Beleg:", notes)

    def test_placeholder_evidence_still_allows_release(self):
        placeholder = "FB-XXXX-XXXX-XXXX-XXXX"
        zeros = "FB-0000-0000-0000-0000"
        repeated = "FB-AAAA-AAAA-AAAA-AAAA"
        catalog, notes = self.generate(
            section(LAUNCHER, f"Client-Beleg: {placeholder}"),
            {
                "Questbond": section("Questbond", f"Client-Beleg: {zeros}"),
                "TankList": section("TankList", f"Client-Beleg: {repeated}"),
            },
        )
        self.assert_status(catalog["launcher"], LAUNCHER, False)
        self.assert_status(catalog["addons"][0], "Questbond", False)
        self.assert_status(catalog["addons"][1], "TankList", False)
        for value in (placeholder, zeros, repeated):
            self.assertNotIn(value, notes)

    def test_only_version_headings_outside_code_split_notes(self):
        examples = (
            "````sh\n# Shell-Kommentar\n```\n# Questbond 2.3.4\n"
            "Client-Beleg: Beispiel im Code\n````\n"
            "~~~sh\n# Questbond 2.3.4\n~~~\n"
            "# Erklärung\n\nAuch dieser Absatz bleibt erhalten.\n"
        )
        current = section("Questbond", EVIDENCE_LINE)
        history = section("Questbond", version="2.3.3")
        catalog, notes = self.generate("", {"Questbond": current + examples + history})
        entry = catalog["addons"][0]
        self.assertEqual(entry["client_evidence"], FEEDBACK_ID)
        self.assertIn(examples.rstrip(), entry["changelog"])
        self.assertIn(examples.rstrip(), notes)
        self.assertNotIn("2.3.3", notes)

    def test_workflow_generates_and_publishes_same_notes_file(self):
        workflow = (REPO / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
        release_job = workflow.split("\n  release:\n", 1)[1]
        joined_lines = re.sub(r"\\\n[ \t]*", " ", release_job)
        note_commands = [
            shlex.split(line, comments=True)
            for line in joined_lines.splitlines()
            if not line.lstrip().startswith("#")
            and re.search(r"notes\.md|--notes-file|\bgh\s+release\s+create\b|\bcatalog\.py\b", line)
        ]
        self.assertEqual(len(note_commands), 2)
        generate, publish = note_commands
        self.assertEqual(generate[:5], [
            "python3", "-I", "Companion/tools/catalog.py", "--notes-file", "notes.md",
        ])
        self.assertEqual(publish[:3], ["gh", "release", "create"])
        self.assertEqual(publish[-2:], ["--notes-file", "notes.md"])
        self.assertEqual(sum("notes.md" in arg for cmd in note_commands for arg in cmd), 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
