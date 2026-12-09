# WoW-Addons

Addons für World of Warcraft Forever (Interface 16001). Lizenz: MIT.

- **TankList** (`TankList/`): Feindliste für Tanks (`/tl`). Tests: `luajit TankList/tests/test_logic.lua TankList/TankList.lua TankList`.
- Sprache: Alle Addons zeigen ihre Texte in der Sprache des Clients (`GetLocale`, Deutsch vollständig, sonst Englisch). Prüfung aller Locale-Tabellen: `luajit tests/test_locales.lua`.
- **Questbond** (`Questbond/`, früher Hearthbound und GruppenStand): Quest-Fortschritt einer Freundesgruppe (`/qb`, Aliasse `/hb`, `/gs`). Design und Recherche: `Questbond/DESIGN.md`. Tests: `cd Questbond && lua tests/test_core.lua && lua tests/test_sim.lua`.
- **Tavern Hold'em** (`TavernHoldem/`): Texas Hold'em No-Limit mit Spielchips für die Freundesgruppe, 2 bis 8 Spieler, oder allein 1 gegen 1 gegen eine KI (`/poker`, `/th`, `/poker ki`). Tests: `cd TavernHoldem && luajit tests/test_engine.lua && luajit tests/test_sim.lua && luajit tests/test_flow.lua && luajit tests/test_regress.lua && luajit tests/test_fuzz.lua 1000 1 && luajit tests/test_ai.lua && luajit tests/test_practice.lua && luajit tests/test_layout.lua && luajit tests/test_commands.lua` (Fuzz-Runde mit 10.000 Händen: `luajit tests/test_fuzz.lua 10000 1`).
- **Questbond Launcher** (`Companion/`, früher Questbond/Hearthbound Companion): Fenster wie eine Addon-Verwaltung (Installieren, Aktualisieren, Entfernen, Selbst-Update) für die Addons aus dem neuesten GitHub-Release, im Infobereich mit Abgleich; Freunde sehen ihre Stände auch ohne gleichzeitig online zu sein. Server: Cloudflare Worker (`Companion/server`), App: Go (`Companion/app`), Anleitung: `Companion/ANLEITUNG.txt`. Die App schreibt das Hilfs-Addon `QuestbondData` selbst (Muster wie WeakAuras Companion); `QuestbondData/` im Repo ist nur die Vorlage und ist nicht Teil des Release. Tests: `cd Companion/server && node --test test/`, `cd Companion/app && go test ./...`, `Companion/test_e2e.sh` (Abgleich), `Companion/test_launcher_e2e.sh` (Fenster: nichts ohne Klick installiert).
- **Feedback-Worker** (`Companion/feedback`): nimmt „Feedback senden“ des Launchers an, ohne KI. **Quarantäne:** Was fremden Text liest, hat keine Werkzeuge; was Werkzeuge hat, liest keinen fremden Text. Der Lese-Token des Kundendienst-Bots bekommt nur eine geschwärzte (Links, Karten, IBANs, Kontonummern, E-Mails, Gruppencodes, Pfade), von einem Modell ohne Werkzeuge in festes JSON eingeordnete Sicht mit maschinell ausgewerteten Anhängen; Rohtext nur mit dem Admin-Token des Owners. Abholen: `node Companion/feedback/tools/quarantine-fetch.mjs --out <Ordner>`, tägliche Wächter-Probe: `node Companion/feedback/tools/quarantine-probe.mjs`. Einzelheiten: [Companion/feedback/README.md](Companion/feedback/README.md), Abschnitt „Quarantäne“. Tests: `cd Companion/feedback && npm test`, `Companion/test_feedback_e2e.sh`.

## Veröffentlichen

GitHub Actions (`.github/workflows/`), Tests laufen jeweils vorher:

| Tag | Was passiert |
| --- | --- |
| `vX.Y.Z` | GitHub-Release (`release.yml`): `addons.json` (Katalog), `Questbond.zip`, `TankList.zip`, `TavernHoldem.zip`, `QuestbondLauncher.exe`, `QuestbondLauncher-mac.zip`, `ANLEITUNG.txt`, `SHA256SUMS`, dazu `Questbond.exe`/`Questbond-mac.zip` für das Selbst-Update von 0.6.0. |

Der Tag steigt bei jedem Release. `const Version` in `Companion/app/main.go` steigt nur bei Änderungen
am Launcher und steht als `launcher_version` im Katalog. Alte Launcher der Reihe 0.8.x laden die neue
Logik noch anhand des Tags. Die Download-Dateien bleiben daher in jedem Release verfügbar.
Die Version jedes Addons steht in seiner TOC unter `## Version`. Der Launcher aktualisiert installierte Addons
standardmäßig automatisch. Neue Addons installiert er nach einem Klick. Questbond übernimmt weiterhin Installationen von Hearthbound/GruppenStand. Neue
Katalog-Addons zeigt das Fenster als „Neu“. Download für
Freunde, fest: <https://github.com/luigibeton/wow-addons/releases/latest/download/QuestbondLauncher.exe>.
Neues Addon: Ordner anlegen und in `release.yml` beim Packen und beim Katalog eintragen.
Vor dem Tag die passende Version in der `CHANGELOG.md` des Addons oder in
[`Companion/CHANGELOG.md`](Companion/CHANGELOG.md) ergänzen. Wenn ein Feedback die Prüfung dieser
Version im WoW-Client belegt, steht direkt nach dem Versionskopf auf einer eigenen Zeile
`Client-Beleg: <Feedback-ID>` mit der tatsächlichen Feedback-ID. Ohne gültigen Beleg
erzeugt der Workflow je Komponente „im Client ungeprüft“ und veröffentlicht regulär.
Die lokale Wächter-Probe läuft mit `python3 -I tests/test_release_notes.py`.
Ein Push auf `main` baut alles nur zur Probe
(Artefakte im Actions-Lauf). Die App fragt `releases/latest` beim Start und alle 30 Minuten ab.
CurseForge ist aufgegeben (Owner-Entscheidung 09.12.): Es gibt keinen Upload und keine Projekt-IDs mehr, verteilt wird nur über den Launcher. Die Tags `tanklist-v1.1.0` und `companion-v0.4.0` sind Altlasten.

## Nutzungsbedingungen

Jede Änderung wird vor dem Release gegen die Prüfliste in [COMPLIANCE.md](COMPLIANCE.md) geprüft
(Blizzard-EULA, UI Add-On Development Policy, Forever-Einschränkungen). Stand je Addon und Launcher steht dort. Im Zweifel nicht bauen,
sondern den Owner fragen.
