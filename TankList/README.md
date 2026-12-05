# TankList

*Deutsch weiter unten.*

An enemy list for tanks in **World of Warcraft Forever**, like the enmity list in FFXIV: every enemy
fighting you or your group, its health, your threat and who has aggro.

## Features
- Only enemies with a proven link to your group are listed (threat table, target, or a group member in combat targets it).
- Colours: green = you have aggro, yellow = someone is catching up, orange = you are top threat but it hits someone else,
  red = a group member (not you, not another tank) has it, teal = another tank has it, light grey = fighting your group, aggro unknown;
  dark grey (only with `/tl all`) = hostile, no link to your group.
- Values the client keeps secret never count as red: the row stays neutral.
- Click a row to target the enemy. Enemies joining mid-combat appear in extra rows (visible, not clickable).
- Texts in the game language (German or English).

## Usage
`/tl lock | unlock | reset | scale <0.5-2> | all | debug` — `all` also shows idle hostile enemies (grey).

---

## Deutsch

Feindliste für Tanks in **World of Warcraft Forever**, wie die Feindesliste in FFXIV: jeder Gegner,
der mit dir oder deiner Gruppe kämpft, mit Leben, deiner Bedrohung und wer die Aggro hat.

### Funktionen
- Gelistet werden nur Gegner mit nachweisbarem Bezug zur Gruppe (Bedrohungsliste, Ziel, oder ein Gruppenmitglied im Kampf zielt darauf).
- Farben: Grün = du hast Aggro, Gelb = jemand holt auf, Orange = du hast die höchste Bedrohung, aber er schlägt jemand anderen,
  Rot = ein Gruppenmitglied (nicht du, kein anderer Tank) hat ihn, Türkis = ein anderer Tank hat ihn, Hellgrau = kämpft mit der Gruppe, Aggro unbekannt;
  Dunkelgrau (nur mit `/tl all`) = feindlich, ohne Bezug zur Gruppe.
- Werte, die der Client geheim hält, zählen nie als Rot: die Zeile bleibt neutral.
- Klick auf eine Zeile wählt den Gegner als Ziel. Gegner, die mitten im Kampf dazukommen, erscheinen in Zusatzzeilen (sichtbar, nicht klickbar).
- Texte in der Sprache des Spiels (Deutsch oder Englisch).

### Bedienung
`/tl lock | unlock | reset | scale <0.5-2> | all | debug` – `all` zeigt auch untätige feindliche Gegner (grau).

Lizenz: MIT
