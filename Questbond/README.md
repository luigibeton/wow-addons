# Questbond

*Deutsch weiter unten.*

Quest progress of your friend group in **World of Warcraft Forever**: who has done which quest,
where everyone is, and what you can still catch up on together. Works with or without Questie.

## Features
- Group window: your friends' characters with level, zone, last seen and quest progress.
- Zone tracker: quests of your current zone that everyone else has done, but you have not.
  On top, from your own quest log: **Turn in here** (turn-in or an open objective in this zone,
  finished quests first) and **Turn in elsewhere** (e.g. a quest listed under Westfall that you
  turn in in Stormwind). Entering the turn-in zone of a finished quest prints one chat line.
- Exchange in game through addon messages while you play at the same time.

## Usage
- `/qb` opens the window (aliases `/hb`, `/gs`, `/questbond`).
- `/qb add First Surname` adds a friend, `/qb remove Name` removes one, `/qb list`, `/qb status`.
- `/qb tracker` toggles the zone tracker.

## Questbond Launcher (installs and updates the addons)
The desktop app **Questbond Launcher** (Windows, macOS) installs and updates Questbond and TankList
from the newest release (only after a click on "Install"), and lets friends who are never online at the same time see each other's
progress: it syncs through a small server and writes the helper addon `QuestbondData`, which
Questbond reads at login or `/reload`. WoW lets addons exchange files only then, so the window and
the tracker have a **Sync now** button (`/qb reload`, not in combat): the screen reloads briefly,
your quests go up and your friends' newest states come in. Friends who are online sync live anyway.
The addon also works without it.
Download: <https://github.com/luigibeton/wow-addons/releases/latest/download/QuestbondLauncher.exe>.

---

## Deutsch

Quest-Stand deiner Freundesgruppe in **World of Warcraft Forever**: wer hat welche Quest, wo steht
wer, was holt man gemeinsam nach. Läuft mit und ohne Questie.

### Funktionen
- Gruppenfenster: Charaktere deiner Freunde mit Stufe, Zone, zuletzt gesehen und Quest-Stand.
- Zonen-Tracker: Quests der aktuellen Zone, die alle anderen haben und du nicht.
  Oben aus deinem eigenen Questlog: **Hier abgeben** (Abgabe oder ein offenes Ziel in dieser
  Zone, fertige zuerst) und **Abgabe woanders** (z. B. eine Quest unter Westfall, die du in
  Stormwind abgibst). Betrittst du die Abgabezone einer fertigen Quest, kommt einmal eine Chatzeile.
- Abgleich im Spiel über Addon-Nachrichten, solange ihr gleichzeitig spielt.

### Bedienung
- `/qb` öffnet das Fenster (auch `/hb`, `/gs`, `/questbond`).
- `/qb add Vorname Nachname` trägt einen Freund ein, `/qb remove Name` entfernt ihn, `/qb list`, `/qb status`.
- `/qb tracker` schaltet den Zonen-Tracker um.

### Questbond Launcher (installiert und aktualisiert die Addons)
Die Desktop-App **Questbond Launcher** (Windows, macOS) installiert und aktualisiert Questbond und
TankList aus dem neuesten Release (erst nach einem Klick auf „Installieren“), und ihr seht eure Stände auch, wenn ihr nie gleichzeitig online
seid: Sie gleicht über einen kleinen Server ab und schreibt das Hilfs-Addon `QuestbondData`, das
Questbond beim Login oder `/reload` liest. Nur dann tauscht WoW Dateien mit Addons aus; deshalb haben
Fenster und Tracker den Knopf **Jetzt synchronisieren** (`/qb reload`, nicht im Kampf): Der
Bildschirm lädt kurz neu, deine Quests gehen hoch, die neuesten Stände der Freunde kommen an.
Freunde, die online sind, gleichen ohnehin live ab. Das Addon läuft auch ohne App.
Download: <https://github.com/luigibeton/wow-addons/releases/latest/download/QuestbondLauncher.exe>.

License: MIT
