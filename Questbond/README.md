# Questbond

*Deutsch weiter unten.*

Quest progress of your friend group in **World of Warcraft Forever**: who has done which quest,
where everyone is, and what you can still catch up on together. Works with or without Questie.

## Features
- Group window: your friends' characters with level, zone, last seen and quest progress.
- Start page of the window and zone tracker: quests of your current zone where at least one of your
  group is further than you (not accepted < in the log < finished < turned in). The list is called "Straggler"; in front of a quest
  your own state as in Questie (yellow "!" not accepted, grey "?" in your log, yellow "?" done – turn in). Two sections:
  "All others" (every friend with a known state is further) on top, "Some" below. Behind each quest one dot per friend
  (gold done, light in the log, dark not yet; no dot while a friend has no state); the tooltip says who. `/qb tracker all` shows only the top section.
- Minimap button and a click on the tracker header open the window (`/qb minimap on|off`).
  The tooltip says where a quest is turned in; a small "?" marks a quest of your log that is
  finished and turned in here. `/qb turnin on` adds a chat line when you enter the turn-in zone
  of a finished quest (off by default). Quests not accepted yet show "Start: <NPC> in <zone> (x, y)".
- A click on a quest opens Questie's Journey on its zone with the quest selected; without Questie the
  world map opens on the quest giver's zone with a map pin.
- Exchange in game through addon messages while you play at the same time.

## Usage
- `/qb` opens the window (aliases `/hb`, `/gs`, `/questbond`).
- `/qb add First Surname` adds a friend, `/qb remove Name` removes one, `/qb list`, `/qb status`.
- `/qb debug [on|off]` records a log into `QuestbondDB.debugLog` (saved on `/reload`); "Send feedback" in the launcher takes it along.
- `/qb tracker` toggles the zone tracker. Texts follow the game language (German or English).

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
- Startseite des Fensters und Zonen-Tracker: Quests der aktuellen Zone, in denen mindestens einer aus
  der Gruppe weiter ist als du (nicht angenommen < im Log < fertig < abgegeben). Die Liste heißt „Nachzügler“;
  vor der Quest dein eigener Stand wie bei Questie (gelbes „!“ nicht angenommen, graues „?“ im Log, gelbes „?“
  fertig – abgeben). Zwei Abschnitte: oben „Alle anderen“ (jeder Freund mit bekanntem Stand ist weiter), darunter
  „Einige“. Hinter jeder Quest ein Punkt je Freund (gold abgeschlossen, hell im Log, dunkel noch nicht; kein Punkt,
  solange ein Freund keinen Stand hat); der Tooltip sagt, wer. `/qb tracker alle` zeigt nur den oberen Abschnitt.
- Minimap-Knopf und ein Klick auf den Tracker-Kopf öffnen das Fenster (`/qb minimap an|aus`).
  Im Tooltip steht, wo du eine Quest abgibst; ein kleines „?“ markiert eine Quest aus deinem Log,
  die fertig ist und hier abgegeben wird. `/qb abgabe an` schaltet eine Chatzeile beim Betreten
  der Abgabezone einer fertigen Quest ein (Standard aus). Nicht angenommene Quests zeigen „Start: <NPC> in <Zone> (x, y)“.
- Ein Klick auf eine Quest öffnet Questies Journey auf ihrer Zone mit der Quest ausgewählt; ohne Questie öffnet sich
  die Weltkarte auf der Zone des Questgebers mit Kartenpunkt.
- Abgleich im Spiel über Addon-Nachrichten, solange ihr gleichzeitig spielt.

### Bedienung
- `/qb` öffnet das Fenster (auch `/hb`, `/gs`, `/questbond`).
- `/qb add Vorname Nachname` trägt einen Freund ein, `/qb remove Name` entfernt ihn, `/qb list`, `/qb status`.
- `/qb debug [an|aus]` schreibt ein Protokoll nach `QuestbondDB.debugLog` (gespeichert bei `/reload`); „Feedback senden“ im Launcher nimmt es mit.
- `/qb tracker` schaltet den Zonen-Tracker um. Texte in der Sprache des Spiels (Deutsch oder Englisch).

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
