# Questbond Launcher (Companion) – Design

Das ausführliche Design steht in [Questbond/DESIGN.md](../Questbond/DESIGN.md), Abschnitte 6
(Begleit-App) und 10 bis 14 (Launcher), „Feedback senden“ in Abschnitt 19 (Server:
[feedback/README.md](feedback/README.md)). Anleitung für Spieler: [ANLEITUNG.txt](ANLEITUNG.txt).

## Release-Notizen und Client-Beleg

Die Addon-Changelogs und [Companion/CHANGELOG.md](CHANGELOG.md) haben pro Version eine Überschrift
nach dem Muster `# <Name> <Version>`. `Companion/tools/catalog.py` wählt genau den Abschnitt zur
Version aus der Addon-TOC beziehungsweise zur geprüften Launcher-Version aus `app/main.go`.
Nur Versionsüberschriften außerhalb eingezäunter Markdown-Codeblöcke beginnen einen Abschnitt.
Der Release-Tag kann von diesen Versionen abweichen. Als erste nichtleere Zeile nach dem
Versionskopf kann genau ein Feld `Client-Beleg: <Feedback-ID>` stehen. Der Eintrag stammt vom
Release-Verantwortlichen. Das Werkzeug prüft lokal das kanonische Format des Feedback-Workers
mit Präfix `FB-` und 16 Crockford-Zeichen in vier Vierergruppen. Folgen aus nur einem Zeichen,
etwa Nullmuster, gelten als Platzhalter. Der Beleg ist eine Selbstauskunft. Das Werkzeug ruft
keine Meldungen ab und prüft weder die Existenz der ID noch ihre Zuordnung zur Version.
Ohne passenden Abschnitt oder eindeutigen gültigen Beleg erzeugt es „im Client ungeprüft“ für
diese Komponente. Die Kennzeichnung hat keinen Einfluss auf die Veröffentlichung oder Installation.

Der Generator schreibt die Kennzeichnung oder Belegzeile zusammen mit den Änderungen in
`addons.json`, bei jedem Addon unter `changelog` und für die Launcher-Version unter
`launcher.changelog`. Der Launcher zeigt `changelog` auf der Addon-Karte an. Die Notiz zur
Launcher-Version steht im GitHub-Release-Text. Die Katalogfelder `client_evidence` oder
`client_label` stehen jeweils neben dem zugehörigen `changelog`. Aus demselben Text erzeugt der
Generator die Abschnitte der GitHub-Release-Notiz, die `release.yml` per `--notes-file` übergibt.
Die bestehende Katalog-Schnittstelle bleibt durch die zusätzlichen JSON-Felder kompatibel.

Die lokale und tägliche Wächter-Probe `python3 -I tests/test_release_notes.py` prüft Katalog und
GitHub-Text mit künstlichen Releases. Sie prüft beide Ausgänge für Launcher und Addons sowie
gemischte, veraltete und ungültige Belege, Codeblöcke und die Übergabe der Notizdatei im Workflow.

- Handgeschriebene Änderungen je Versionsabschnitt sind das Vorbild. Die vorhandenen H1-Köpfe
  der Addon-Changelogs bleiben das Eingabeformat. [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
- Eine erzeugte Markdown-Datei ist der Release-Text für GitHub. [GitHub CLI, gh release create](https://cli.github.com/manual/gh_release_create)
- Unbekannte JSON-Felder werden beim vorhandenen Go-Decoder ignoriert. So liest auch ein älterer
  Launcher den erzeugten Addon-Text im vorhandenen Feld. [Go, encoding/json](https://pkg.go.dev/encoding/json#Unmarshal)
- Für den Beleg gilt das ausgegebene Alphabet des Workers. Mehrdeutige Schreibweisen der
  Crockford-Dekodierung zählen deshalb nicht als Belege. [Feedback-Worker](feedback/src/index.js) · [Crockford Base32](https://www.crockford.com/base32.html)

## Nutzungsbedingungen

Jede Änderung wird vor dem Release gegen die Prüfliste in [COMPLIANCE.md](../COMPLIANCE.md) geprüft
(Blizzard-EULA, UI Add-On Development Policy, Forever-Einschränkungen). Der Launcher liest nur SavedVariables, schreibt nur eigene Addon-Ordner unter `Interface/AddOns` und steuert das Spiel nie. Im Zweifel nicht bauen,
sondern den Owner fragen.
