# WoW-Addons

Addons für World of Warcraft Forever (Interface 16001). Lizenz: MIT.

- **TankList** (`TankList/`): Feindliste für Tanks (`/tl`). Tests: `luajit TankList/tests/test_logic.lua TankList/TankList.lua TankList`.
- **Questbond** (`Questbond/`, früher Hearthbound und GruppenStand): Quest-Fortschritt einer Freundesgruppe (`/qb`, Aliasse `/hb`, `/gs`). Design und Recherche: `Questbond/DESIGN.md`. Tests: `cd Questbond && lua tests/test_core.lua && lua tests/test_sim.lua`.
- **Questbond Companion** (`Companion/`, optional): Freunde sehen ihre Stände auch ohne gleichzeitig online zu sein. Server: Cloudflare Worker (`Companion/server`), App: Go (`Companion/app`), Anleitung: `Companion/ANLEITUNG.txt`. Die App schreibt das Hilfs-Addon `QuestbondData` selbst (Muster wie WeakAuras Companion); `QuestbondData/` im Repo ist nur die Vorlage und wird nicht auf CurseForge verteilt. Tests: `cd Companion/server && node --test test/`, `cd Companion/app && go test ./...`, `Companion/test_e2e.sh`.

## Veröffentlichen

GitHub Actions (`.github/workflows/`), Tests laufen jeweils vorher:

| Tag | Was passiert |
| --- | --- |
| `questbond-vX.Y.Z` | BigWigs-Packager baut `Questbond` und lädt es auf CurseForge hoch (Spieltyp Forever). |
| `tanklist-vX.Y.Z` | dasselbe für `TankList`. |
| `companion-vX.Y.Z` | Windows- und Mac-Binaries der App als GitHub-Release. |

Voraussetzungen: Secret `CF_API_KEY`, Zeile `## X-Curse-Project-ID: <id>` in der TOC, Tag-Version = `## Version` der TOC
bzw. `const Version` in `Companion/app/main.go`. Vor dem Tag `CHANGELOG.md` des Addons ergänzen.
Ein Push auf `main` baut die Pakete nur zur Probe (Artefakte im Actions-Lauf, kein Upload).
