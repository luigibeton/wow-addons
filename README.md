# WoW-Addons (privat)

Addons für World of Warcraft Forever.

- TankList: Feindliste für Tanks.
- GruppenStand: Quest-Fortschritt einer Freundesgruppe (/gs). Design und Recherche: GruppenStand/DESIGN.md. Tests: `cd GruppenStand && lua tests/test_core.lua && lua tests/test_sim.lua`.
- GruppenStand-Begleit-App (`Companion/`): Freunde sehen ihre Stände auch ohne gleichzeitig online zu sein. Server: Cloudflare Worker `gruppenstand-sync` (`Companion/server`), App: Go (`Companion/app`), Anleitung: `Companion/ANLEITUNG.txt`. Tests: `cd Companion/server && node --test test/`, `cd Companion/app && go test ./...`, `Companion/test_e2e.sh`.
