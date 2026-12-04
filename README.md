# WoW-Addons (privat)

Addons für World of Warcraft Forever.

- TankList: Feindliste für Tanks.
- Hearthbound (früher GruppenStand): Quest-Fortschritt einer Freundesgruppe (/hb, Alias /gs). Design und Recherche: Hearthbound/DESIGN.md. Tests: `cd Hearthbound && lua tests/test_core.lua && lua tests/test_sim.lua`.
- Hearthbound Companion (`Companion/`): Freunde sehen ihre Stände auch ohne gleichzeitig online zu sein. Server: Cloudflare Worker `gruppenstand-sync` (`Companion/server`), App: Go (`Companion/app`), Anleitung: `Companion/ANLEITUNG.txt`. Tests: `cd Companion/server && node --test test/`, `cd Companion/app && go test ./...`, `Companion/test_e2e.sh`.
