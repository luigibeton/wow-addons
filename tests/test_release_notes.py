#!/usr/bin/env python3
"""Local release-note probe. Runs the production generator on disposable releases."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile


GENERATOR = Path(__file__).resolve().parents[1] / "Companion" / "tools" / "catalog.py"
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
