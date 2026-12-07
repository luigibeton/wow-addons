# TankList 1.10.0

- Neu, im Spiel noch ungeprüft: Im Modus DD/Heiler siehst du auf einen Blick, ob dein Tank die Gegner hält. Jede Zeile hat links eine schmale Kante: grün = dein Tank hat ihn, orange = nicht beim Tank. Statt „Gegner (n)“ steht oben ein kurzer Satz: „Tank hält alle“, „2 nicht am Tank“, „1 auf dir!“ in Rot, „1 auf Heiler!“ in Magenta oder „Tank tot“. Tank ist, wer in der Gruppe die Rolle Tank hat; im Schlachtzug auch Tanks aus anderen Untergruppen. Ohne Tank-Rolle, solo und im Modus Tank bleibt alles wie bisher.
- Hält WoW die Bedrohung des Tanks geheim, färbt das Spiel die Kante selbst, TankList liest den Wert nicht. Der Satz nennt dann keine Zahl, nur was lesbar ist („auf dir“, „auf Heiler“). `/tl debug` schreibt je Zeile mit, ob der Tank sie hält und ob das lesbar oder geheim war. Wenn etwas nicht stimmt: bitte `/tl debug`, in der Gruppe normal spielen, `/reload` und die Datei `TankList.lua` aus `WTF/…/SavedVariables` an uns schicken.
- New, not yet tested in the game: in not-a-tank mode you see at a glance whether your tank holds the enemies. Each row has a thin edge on its left: green = your tank has it, orange = not on the tank. Instead of "Enemies (n)" the title says it in one phrase: "Tank holds all", "2 not on tank", "1 on you!" in red, "1 on healer!" in magenta or "Tank dead". The tank is whoever has the tank role in your group; in raids also tanks from other subgroups. Without a tank role, solo and in tank mode nothing changes.
- If WoW keeps the tank's threat secret, the game colours the edge itself and TankList does not read the value. The title then gives no count, only what is readable ("on you", "on healer"). `/tl debug` records for each row whether the tank holds it and whether that was readable or secret. If something looks wrong: please type `/tl debug`, play normally in your group, `/reload` and send the file `TankList.lua` from `WTF/…/SavedVariables` to us.

# TankList 1.9.0

- Neu, im Spiel noch ungeprüft: Vor dem Gegnernamen zeigen kleine Punkte in Klassenfarbe, welche Mitglieder deiner Gruppe den Gegner im Ziel haben (im Schlachtzug deiner Untergruppe, höchstens vier). Jedes Mitglied hat einen festen Platz in einem 2×2-Block. Fährst du mit der Maus über die Zeile, stehen die Namen im Tooltip. Gilt in beiden Modi. Dein eigenes Ziel erkennst du wie bisher am hellen Rahmen.
- Im Dungeon und Schlachtzug hält WoW geheim, wer welchen Gegner im Ziel hat. Dann zeichnet das Spiel die Punkte selbst, TankList liest den Wert nicht; der Tooltip nennt dann nur die Reihenfolge der Punkte. Gezeigt wird nur „im Ziel“, nicht „greift an“: Dafür gibt es keine WoW-Funktion. `/tl debug` schreibt mit, welches Mitglied welche Zeile im Ziel hat oder warum nicht. Wenn etwas nicht stimmt: bitte `/tl debug`, in der Gruppe normal spielen, `/reload` und die Datei `TankList.lua` aus `WTF/…/SavedVariables` an uns schicken.
- New, not yet tested in the game: small dots in class colour before an enemy's name show which members of your group have it targeted (in raids: your subgroup, at most four). Each member has a fixed place in a 2×2 block. Hover the row for the names. Both modes. Your own target still has the bright frame.
- In dungeons and raids WoW keeps secret who targets which enemy. Then the game draws the dots itself and TankList does not read the value; the tooltip then only names the order of the dots. Only "targeted" is shown, not "attacking": no WoW function tells that. `/tl debug` records which member targets which row, or why not. If something looks wrong: please type `/tl debug`, play normally in your group, `/reload` and send the file `TankList.lua` from `WTF/…/SavedVariables` to us.

# TankList 1.8.0

- Neu, im Spiel noch ungeprüft: Im Modus Tank steht unter der Gegnerliste eine schmale Leiste mit dem Mana der Heiler deiner Gruppe (im Schlachtzug deiner Untergruppe): Name in Klassenfarbe, Manabalken und Prozent. Unter 30 % werden Balken und Zahl rot, dann ist Zeit zum Trinken. Trinkt der Heiler gerade, steht ein Becher neben der Zahl. Tot oder offline steht blass da. Heiler sind, wer die Rolle Heiler hat; hat niemand in der Gruppe eine Rolle, zählen Priester, Druiden, Paladine, Schamanen, Mönche und Rufer mit Mana. Im Modus DD/Heiler bleibt alles wie bisher.
- Hält WoW das Mana geheim, zeichnet das Spiel Balken, Zahl und Farbe selbst; TankList liest den Wert nicht. `/tl debug` schreibt mit, welche Heiler erkannt wurden und ob ihr Mana lesbar oder geheim ist. Wenn etwas nicht stimmt: bitte `/tl debug`, in der Gruppe normal spielen, `/reload` und die Datei `TankList.lua` aus `WTF/…/SavedVariables` an uns schicken.
- New, not yet tested in the game: in tank mode a thin strip below the enemy list shows the mana of your group's healers (in raids: your subgroup): name in class colour, mana bar and percent. Below 30 % bar and number turn red, time to drink. A cup next to the number means the healer is drinking right now. Dead or offline healers are greyed out. Healers are members with the healer role; if nobody in the group has a role, priests, druids, paladins, shamans, monks and evokers with mana count. Not-a-tank mode is unchanged.
- If WoW keeps the mana secret, the game draws bar, number and colour itself; TankList does not read the value. `/tl debug` records which healers were found and whether their mana is readable or secret. If something looks wrong: please type `/tl debug`, play normally in your group, `/reload` and send the file `TankList.lua` from `WTF/…/SavedVariables` to us.

# TankList 1.7.0

- Neu, im Spiel noch ungeprüft: Anklickbare Zeilen haben links eine Nummer (1–10). Im Kampf friert WoW die anklickbaren Zeilen ein; wer mitten im Kampf dazukommt, steht darunter mit Strich statt Nummer, und unten steht grau „Strich: nach dem Kampf anklickbar“. Fährst du mit der Maus über eine Zeile, sagt der Tooltip, ob und warum sie anklickbar ist.
- Neu, im Spiel noch ungeprüft: eigene Tasten durch die Liste unter Optionen > Tastaturbelegung > AddOns: „TankList: nächster Eintrag“, „vorheriger Eintrag“ und eine Taste je Zeile. Sie gehen in Listenreihenfolge über die nummerierten Zeilen, auch im Kampf. Mit belegter Taste ist die Nummer gelb, die als Nächstes drankommt. Die Reihenfolge von Tab bestimmt WoW selbst; Addons können sie weder lesen noch ändern.
- New, not yet tested in the game: clickable rows show a number (1–10) on their left. In combat WoW freezes the clickable rows; enemies joining mid-fight appear below with a dash instead of a number, and a grey footer says "Dash: clickable after combat". Hovering a row tells you whether and why it can be clicked.
- New, not yet tested in the game: own keys through the list under Options > Keybindings > AddOns: "TankList: next entry", "previous entry" and one key per row. They go through the numbered rows in list order, also in combat. With the key bound, the number it targets next is yellow. WoW decides Tab's order itself; addons can neither read nor change it.

# TankList 1.6.3

- Repariert: Im Dungeon und im Schlachtzug erscheinen Gegner, sobald sie mit deiner Gruppe kämpfen, auch wenn du selbst noch nicht im Kampf bist. Dort hält WoW Ziel und Bedrohung oft geheim, aber außer deiner Gruppe kämpft dort niemand. Wer die Aggro hat, bleibt dann unbekannt (hellgrau). In der offenen Welt bleiben Gegner fremder Spieler weiter verborgen.
- Fixed: in dungeons and raids, enemies now appear as soon as they fight your group, even before you are in combat yourself. WoW often keeps target and threat secret there, but only your group fights there. Who has aggro then stays unknown (light grey). In the open world, enemies of other players stay hidden.

# TankList 1.6.2

- Repariert: In Dungeons konnte die Liste im Kampf leer bleiben. WoW hält dort die Gegnernamen geheim, und TankList stolperte beim Kürzen der Namen darüber. Jetzt zeichnet jede Zeile für sich: Klappt bei einem Gegner etwas nicht, siehst du die anderen trotzdem, und der Fehler steht einmal rot im Chat. Im Spiel noch ungeprüft.
- Neu: Ist die Liste leer, steht dort grau „Keine Gegner mit Gruppenbezug. /tl all zeigt alle.“ Gegner, die du noch nicht gezogen hast, zeigt TankList absichtlich nicht.
- `/tl debug` schreibt jetzt je Gegner bei jedem Wechsel, ob er gelistet ist und warum nicht, dazu im Snapshot den letzten Fehler.
- Fixed: in dungeons the list could stay empty in combat. WoW keeps enemy names secret there, and TankList tripped over that while shortening names. Now every row draws on its own: if one enemy fails, you still see the others, and the error shows once in red in the chat. Not yet tested in the game.
- New: an empty list says in grey "No enemies linked to your group. /tl all shows all." Enemies you have not pulled are left out on purpose.
- `/tl debug` now logs per enemy, on every change, whether it is listed and why not, and the snapshot names the last error.

# TankList 1.6.1

- Das Fenster lässt sich nach `/tl unlock` jetzt viel schmaler ziehen (bis 160 statt 304). Schrift, Spalten und Balken werden mit kleiner, lange Namen enden mit „…“. Wird es eng, fallen zuerst das Wort zur Bedrohung und dann das zur Entfernung weg; Balken, Strich und das Verblassen der Zeile zeigen beides weiter. Im Spiel noch ungeprüft.
- The window can now be dragged much narrower after `/tl unlock` (down to 160 instead of 304). Text, columns and bars shrink with it, long names end with "…". When space runs out, the threat word and then the distance word are left out; the gauge, the dash and the row's fading still show both. Not yet tested in the game.

# TankList 1.6.0

- Neu, im Spiel noch ungeprüft: Gegnerzauber haben eine feste, schmale Leiste unter dem Namen über die ganze Zeile. Sie füllt sich hell, gelb-orange heißt unterbrechbar, grau mit Schild nicht unterbrechbar, rot unterbrochen. Am Ende blendet sie kurz aus. Im reinen Nahkampf steht dort nichts mehr, auch nicht „Unbekannt“. Die Zeilen sind dafür etwas höher. Wenn etwas nicht stimmt: bitte `/tl debug`, normal spielen, `/reload` und die Datei `TankList.lua` aus `WTF/…/SavedVariables` an uns schicken.
- New, not yet tested in the game: enemy casts get a fixed thin bar under the name across the whole row. It fills brightly: yellow-orange can be interrupted, grey with a shield cannot, red was interrupted. At the end it fades out. Plain melee shows nothing there any more, not even "Unknown". Rows are a little taller for it. If something looks wrong: please type `/tl debug`, play normally, `/reload` and send the file `TankList.lua` from `WTF/…/SavedVariables` to us.

# TankList 1.5.2

- Neu, im Spiel noch ungeprüft: Bei Gegnerzaubern siehst du wieder „+“ (unterbrechbar) oder „×“ (nicht unterbrechbar), auch wenn WoW die Angabe geheim hält. Das Spiel blendet das passende Zeichen ein, TankList liest den Wert nicht. Wenn es nicht klappt: bitte `/tl debug`, normal spielen, `/reload` und die Datei `TankList.lua` aus `WTF/…/SavedVariables` an uns schicken.
- New, not yet tested in the game: enemy casts show "+" (interruptible) or "×" (cannot be interrupted) again, even when WoW keeps that secret. The game shows the matching sign, TankList does not read the value. If it does not work: please type `/tl debug`, play normally, `/reload` and send the file `TankList.lua` from `WTF/…/SavedVariables` to us.

# TankList 1.5.1

- Repariert: Nach `/tl unlock` lässt sich das Fenster unten rechts wieder größer ziehen, und die Gegnerzauber erscheinen jetzt wirklich in der Zeile. Wenn bei euch etwas nicht geht: bitte `/tl debug` eingeben, normal spielen, `/reload` und die Datei `TankList.lua` aus `WTF/…/SavedVariables` an uns schicken.
- Fixed: after `/tl unlock` you can drag the bottom-right corner again, and enemy casts now really show in the rows. If something does not work for you, please type `/tl debug`, play normally, `/reload` and send the file `TankList.lua` from `WTF/…/SavedVariables` to us.

# TankList 1.5.0

- In der Gegnerzeile siehst du jetzt beim Tanken und als DD oder Heiler den Zauber mit Fortschritt und Unterbrechbarkeit, soweit WoW die Daten freigibt.
- Enemy rows now show the spell, its progress, and whether it can be interrupted in both modes when WoW makes those details available.

# TankList 1.4.0

- Symbol und Balken verblassen, wenn die Aggro knapp wird, und das Fenster passt sich der Liste an, bis du es entsperrst und unten rechts größer ziehst.
- The icon and bar fade as aggro gets close, and the window fits the list until you unlock it and drag the bottom-right corner to make it bigger.

# TankList 1.3.0

- Modus „Tank“ oder „kein Tank“ (DD/Heiler), denn er bestimmt die Farben. Kein Tank: Grün = ein Tank der Gruppe hat ihn, Rot (blinkend) = du hast ihn, Orange = ein anderes Gruppenmitglied (kein Tank) hat ihn, Gelb = deine Bedrohung ist hoch (ab 80 %), du ziehst ihn gleich, Hellgrau = unbekannt. Tank: wie bisher.
- Standard „auto“: nach zugewiesener Gruppenrolle, sonst Spezialisierung, sonst Klasse und Haltung (Verteidigungshaltung, Bärengestalt, Zorn der Gerechtigkeit). Umschalten: Knopf rechts in der Kopfzeile (Linksklick wechselt, Rechtsklick Menü) oder `/tl mode tank|dd|auto`, wird gespeichert. Der Modus steht klein in der Kopfzeile, ihr Tooltip erklärt die Farben.
- Rot weiterhin nie aus Unwissen: geheime oder fehlende Werte geben kein Rot.
- Mode "tank" or "not a tank" (DD/healer), which sets the colours. Default "auto" (group role, spec, class and stance); switch with the header button or `/tl mode tank|dd|auto`; colour legend in the header tooltip.

# TankList 1.2.0

- Texte in der Sprache des Spiels: Deutsch (Titel „Gegner“, Entfernung „Nahkampf/Sturm/30 m/weit“, „+ Heiler“, Chatmeldungen und `/tl`-Hilfe), sonst Englisch.
- Texts in the game's language: German, else English (title, distance, healer alert, chat messages and `/tl` help).

# TankList 1.1.0

- Aggro-Farben: Rot nur, wenn ein Gruppenmitglied (nicht du, kein anderer Tank) den Gegner nachweislich hat. Geheime Werte zählen nie als Rot.
- Aggro colours: red only when a group member (not you, not another tank) provably has the enemy. Secret values never count as red.
