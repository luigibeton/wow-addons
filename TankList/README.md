# TankList

*Deutsch weiter unten.*

An enemy list for tanks in **World of Warcraft Forever**, like the enmity list in FFXIV: every enemy
fighting you or your group, its health, your threat and who has aggro.

## Features
- Only enemies with a proven link to your group are listed (threat table, target, or a group member in combat targets it).
- Two modes, because the colours depend on it (header button: left click switches, right click menu; `/tl mode tank|dd|auto`; saved).
  Default `auto`: your group role, else your specialization, else class and stance. The header shows the mode, its tooltip the colours.
- Mode **not a tank** (DD/healer): green = a tank of your group has it, red (blinking) = you have it, orange = another group member (not a tank) has it,
  yellow = your threat is high (80 % or more), you are about to pull it, light grey = aggro unknown.
- Mode **tank** colours: green = you have aggro, yellow = someone is catching up, orange = you are top threat but it hits someone else,
  red = a group member (not you, not another tank) has it, teal = another tank has it, light grey = fighting your group, aggro unknown;
  dark grey (only with `/tl all`) = hostile, no link to your group.
- Values the client keeps secret never count as red: the row stays neutral.
- Enemies you have not pulled yet are not listed. In dungeons and raids every enemy fighting there is listed (only your group fights there). An empty list says so in a grey line ("/tl all shows all").
- Enemy casts: a thin bar under the name fills while the enemy casts. Yellow-orange = can be interrupted,
  grey with a shield = cannot, pale blue = unknown, red = interrupted. Plain melee shows nothing.
- Click a row to target the enemy. Clickable rows carry a number (1–10) on their left. In combat WoW freezes the clickable rows: each number keeps its enemy until the fight ends, and enemies joining mid-combat appear below with a dash instead of a number (visible, not clickable; a grey footer line and the row tooltip say so).
- Tank mode: a strip below the list shows the mana of your group's healers (raid: your subgroup), name in class colour, bar and percent; red below 30 % (time to drink), a cup while the healer drinks, greyed out when dead or offline. Healers are members with the healer role; without any roles in the group, healing classes with mana. Secret mana is drawn by the game itself.
- Group targets: small dots in class colour before an enemy's name show which members of your group have it targeted (raid: your subgroup; not you, your own target has the bright frame). One fixed place per member in a 2×2 block; hover the row for the names. All modes. In dungeons and raids WoW keeps this secret: the game draws the dots itself, TankList cannot read them. Only "targeted" is shown: no WoW function says whom a member is hitting.
- Does your tank hold them? In not-a-tank mode with a tank in your group (assigned role), each row has a thin edge on its left: green = your tank has it, orange = not on the tank. The title then says it in one phrase: "Tank holds all", "2 not on tank", "1 on you!" (red), "1 on healer!" (magenta), "Tank dead". Raids: tanks from the whole raid. If WoW keeps the tank's threat secret, the game colours the edge itself and the title gives no count. No tank role in the group, solo or tank mode: nothing changes.
- Own keys through the list (Options > Keybindings > AddOns): "TankList: next entry", "previous entry" and one key per row. They follow the list order, also in combat, over the numbered rows. With a "next" key bound, the number it targets next is yellow. WoW's own Tab order cannot be read or changed by addons.
- Texts in the game language (German or English).

## Usage
After `/tl unlock`, drag the bottom-right corner outside combat to resize the window (from 160 wide; text and columns scale with it).
`/tl lock | unlock | reset | scale <0.5-2> | all | mode tank|dd|auto | debug` — `all` also shows idle hostile enemies (grey).

If something does not work: type `/tl debug`, play normally with enemy nameplates on
(for the window: `/tl unlock` and drag the corner outside combat), then type `/reload`.
Send `_forever_/WTF/Account/<account>/SavedVariables/TankList.lua` to the owner.
The log keeps the last 400 entries in `TankListDB.debugLog`: what the WoW API returned
(secret values only as the word "secret"), cast events, the resize state, how many enemies
are listed and why the others are not, which healers were found and their mana (readable or "secret"), which member targets which row (or "secret", "notlisted"), whether the tank holds each row (readable or "secret") and the last error. A Lua error shows once in the chat. Recording
stops with `/tl debug off` or the reload. `/tl debug threat` prints the old threat dump to chat.

---

## Deutsch

Feindliste für Tanks in **World of Warcraft Forever**, wie die Feindesliste in FFXIV: jeder Gegner,
der mit dir oder deiner Gruppe kämpft, mit Leben, deiner Bedrohung und wer die Aggro hat.

### Funktionen
- Standardmäßig erscheinen nur Gegner mit nachweisbarem Bezug zur eigenen Gruppe (im Schlachtzug zur eigenen Untergruppe).
- Symbol und Balken verblassen stufenlos. Im Tankmodus zeigen sie den Vorsprung vor dem stärksten Verfolger in deiner Gruppe. Als DD oder Heiler zeigen sie, wie viel Spielraum du hast, bevor du Aggro ziehst.
- Ein grauer Strich steht für einen unbekannten Vorsprung. Ein roter Strich steht für bestätigten Aggroverlust im Tankmodus oder für selbst gezogene Aggro als DD oder Heiler.
- Zwei Modi, denn die Farben hängen davon ab (Knopf rechts in der Kopfzeile: Linksklick wechselt, Rechtsklick Menü; `/tl mode tank|dd|auto`; wird gespeichert).
  Standard `auto`: deine Gruppenrolle, sonst deine Spezialisierung, sonst Klasse und Haltung. Der Tooltip der Kopfzeile erklärt Anzeige und Lebensfarben.
- Modus **kein Tank** (DD/Heiler), Lebensfarben: Grün = ein Tank der Gruppe hat ihn, pulsierendes Rot = du hast ihn,
  Orange = ein anderes Gruppenmitglied (kein Tank) hat ihn, Gelb = du bist nah am Ziehen, Hellgrau = Aggro unbekannt.
- Modus **Tank**, Farben: Grün = du hast Aggro, Gelb = jemand holt auf, Orange = du hast die höchste Bedrohung, aber er schlägt jemand anderen,
  Rot = ein Gruppenmitglied (nicht du, kein anderer Tank) hat ihn, Türkis = ein anderer Tank hat ihn, Hellgrau = kämpft mit der Gruppe, Aggro unbekannt;
  Dunkelgrau (nur mit `/tl all`) = feindlich, ohne Bezug zur Gruppe.
- Gegner, die du noch nicht gezogen hast, stehen nicht in der Liste. Im Dungeon und Schlachtzug steht jeder kämpfende Gegner drin (dort kämpft nur deine Gruppe). Eine leere Liste sagt das in einer grauen Zeile („/tl all zeigt alle“).
- Gegnerzauber: Eine schmale Leiste unter dem Namen füllt sich, solange der Gegner zaubert. Gelb-orange = unterbrechbar,
  grau mit Schild = nicht unterbrechbar, hellblau = unbekannt, rot = unterbrochen. Im reinen Nahkampf erscheint nichts.
- Klick auf eine Zeile wählt den Gegner als Ziel. Anklickbare Zeilen tragen links eine Nummer (1–10). Im Kampf friert WoW die anklickbaren Zeilen ein: Jede Nummer behält ihren Gegner bis zum Kampfende, und Gegner, die mitten im Kampf dazukommen, erscheinen darunter mit Strich statt Nummer (sichtbar, nicht anklickbar; eine graue Fußzeile und der Tooltip der Zeile sagen das).
- Modus Tank: Unter der Liste zeigt eine Leiste das Mana der Heiler deiner Gruppe (im Schlachtzug deiner Untergruppe), Name in Klassenfarbe, Balken und Prozent. Unter 30 % rot (Zeit zum Trinken), ein Becher, solange der Heiler trinkt, blass bei tot oder offline. Heiler sind Mitglieder mit der Rolle Heiler; hat niemand in der Gruppe eine Rolle, heilfähige Klassen mit Mana. Geheimes Mana zeichnet das Spiel selbst.
- Gruppenziele: Kleine Punkte in Klassenfarbe vor dem Gegnernamen zeigen, welche Mitglieder deiner Gruppe ihn im Ziel haben (im Schlachtzug deiner Untergruppe; du selbst nicht, dein Ziel hat schon den hellen Rahmen). Jedes Mitglied hat einen festen Platz in einem 2×2-Block; die Namen stehen im Tooltip der Zeile. In allen Modi. Im Dungeon und Schlachtzug hält WoW das geheim: Das Spiel zeichnet die Punkte selbst, TankList kann sie nicht lesen. Gezeigt wird nur „im Ziel“: Keine WoW-Funktion sagt, wen ein Mitglied gerade schlägt.
- Hält dein Tank sie? Im Modus DD/Heiler mit Tank in der Gruppe (zugewiesene Rolle) hat jede Zeile links eine schmale Kante: grün = dein Tank hat ihn, orange = nicht beim Tank. Der Titel sagt es dann in einem Satz: „Tank hält alle“, „2 nicht am Tank“, „1 auf dir!“ (rot), „1 auf Heiler!“ (magenta), „Tank tot“. Im Schlachtzug zählen die Tanks des ganzen Schlachtzugs. Hält WoW die Bedrohung des Tanks geheim, färbt das Spiel die Kante selbst, und der Titel nennt keine Zahl. Ohne Tank-Rolle in der Gruppe, solo oder im Modus Tank ändert sich nichts.
- Eigene Tasten durch die Liste (Optionen > Tastaturbelegung > AddOns): „TankList: nächster Eintrag“, „vorheriger Eintrag“ und eine Taste je Zeile. Sie folgen der Listenreihenfolge, auch im Kampf, über die nummerierten Zeilen. Ist „nächster Eintrag“ belegt, ist die Nummer gelb, die als Nächstes drankommt. WoWs eigene Tab-Reihenfolge können Addons weder lesen noch ändern.
- Texte in der Sprache des Spiels (Deutsch oder Englisch).

### Bedienung
- Mit `/tl unlock` kannst du das Fenster außerhalb des Kampfes verschieben und unten rechts größer oder schmaler ziehen (ab 160 breit; Schrift und Spalten passen sich an). Die Größe wird gespeichert. Ziehst du die Ecke bis zu den sichtbaren Zeilen zurück, folgt die Höhe wieder automatisch der Liste. `/tl lock` sperrt Verschieben und Vergrößern.
`/tl lock | unlock | reset | scale <0.5-2> | all | mode tank|dd|auto | debug` – `all` zeigt auch untätige feindliche Gegner (grau).

Wenn etwas nicht geht: `/tl debug` eingeben, normal mit gegnerischen
Namensplaketten spielen (fürs Fenster: `/tl unlock` und außerhalb des Kampfes an
der Ecke ziehen), dann `/reload`. Die Datei
`_forever_/WTF/Account/<Konto>/SavedVariables/TankList.lua` an den Owner schicken.
Das Protokoll hält die letzten 400 Einträge in `TankListDB.debugLog`: was die
WoW-API geliefert hat (geheime Werte nur als Wort „secret“), Zauber-Ereignisse,
den Zustand beim Größerziehen, wie viele Gegner gelistet sind und warum die anderen nicht,
welche Heiler erkannt wurden und ihr Mana (lesbar oder „secret“), welches Mitglied welche Zeile im Ziel hat (oder „secret“, „notlisted“), ob der Tank die Gegner der Zeilen hält (lesbar oder „secret“) und den letzten Fehler. Ein Lua-Fehler erscheint einmal im Chat. `/tl debug off` oder das Neuladen beendet die
Aufzeichnung. `/tl debug threat` gibt die alte Bedrohungsübersicht im Chat aus.

Lizenz: MIT
