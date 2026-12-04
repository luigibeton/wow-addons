# WoW-Addons

Addons für World of Warcraft Forever (Interface 16001). Lizenz: MIT.

- **TankList** (`TankList/`): Feindliste für Tanks (`/tl`). Tests: `luajit TankList/tests/test_logic.lua TankList/TankList.lua TankList`.
- **Questbond** (`Questbond/`, früher Hearthbound und GruppenStand): Quest-Fortschritt einer Freundesgruppe (`/qb`, Aliasse `/hb`, `/gs`). Design und Recherche: `Questbond/DESIGN.md`. Tests: `cd Questbond && lua tests/test_core.lua && lua tests/test_sim.lua`.
- **Questbond Companion** (`Companion/`): installiert und aktualisiert Questbond und TankList aus dem neuesten GitHub-Release (Launcher für die Freunde), und Freunde sehen ihre Stände auch ohne gleichzeitig online zu sein. Server: Cloudflare Worker (`Companion/server`), App: Go (`Companion/app`), Anleitung: `Companion/ANLEITUNG.txt`. Die App schreibt das Hilfs-Addon `QuestbondData` selbst (Muster wie WeakAuras Companion); `QuestbondData/` im Repo ist nur die Vorlage und ist nicht Teil des Release. Tests: `cd Companion/server && node --test test/`, `cd Companion/app && go test ./...`, `Companion/test_e2e.sh`.

## Veröffentlichen

GitHub Actions (`.github/workflows/`), Tests laufen jeweils vorher:

| Tag | Was passiert |
| --- | --- |
| `vX.Y.Z` | GitHub-Release mit `Questbond.zip`, `TankList.zip`, `Questbond.exe`, `Questbond-mac.zip`, `ANLEITUNG.txt`, `SHA256SUMS` (`release.yml`). |

Tag-Version = `const Version` in `Companion/app/main.go`; die Addons behalten ihre eigene `## Version`
in der TOC (die App ersetzt ein Addon, sobald sich seine Zip-Prüfsumme ändert, nie durch eine ältere
Version). Vor dem Tag die `CHANGELOG.md` ergänzen. Ein Push auf `main` baut alles nur zur Probe
(Artefakte im Actions-Lauf). Die App fragt `releases/latest` beim Start und alle 30 Minuten ab.
Kein CurseForge: die Tags `tanklist-v1.1.0` (einmal hochgeladen) und `companion-v0.4.0` sind Altlasten.
