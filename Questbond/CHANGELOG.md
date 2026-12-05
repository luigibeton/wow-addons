# Questbond 0.9.2 (im Client ungeprüft)

- Nachzügler zeigt nur noch Quests, bei denen mindestens ein Freund weiter ist als du (nicht angenommen < im Log < fertig < abgegeben). Hast du eine Quest fertig und die Freunde haben sie nur im Log, steht sie nicht mehr da. „Alle anderen“ heißt: alle mit bekanntem Stand sind weiter. Noch eine Lücke: ist ein Freund fertig, aber hat nicht abgegeben, während du sie im Log hast, erscheint sie noch nicht, weil „fertig“ von Freunden noch nicht übertragen wird.
- Klick auf eine Quest (Tracker und Fenster) öffnet Questies Journey auf ihrer Zone mit der Quest ausgewählt. Das ging seit 0.5.0 nicht: Questie 12.18.0 hat den aufgerufenen Weg nicht. Fehlt Questie oder lädt es noch, steht eine klare Zeile im Chat. Geht es nicht über Questie, öffnet sich bei nicht angenommenen Quests die Weltkarte auf der Zone des Questgebers mit Kartenpunkt.
- Tooltip nicht angenommener Quests: „Start: <NPC> in <Zone> (x, y)“.
- `/qb debug [an|aus]` schreibt ein Protokoll in die SavedVariables (`QuestbondDB.debugLog`) mit Addon-, Client- und Questie-Version; jeder Klick auf eine Quest wird immer festgehalten. Nach `/reload` nimmt „Feedback senden“ im Launcher es mit.
- Nachzügler now lists only quests where at least one friend is further than you (not accepted < in the log < finished < turned in). A quest you finished that friends only have in their log is gone. "All others" means every friend with a known state is further. Known gap: a friend who finished but did not turn in while you have it in the log does not show yet, because friends' "finished" is not synced yet.
- Clicking a quest (tracker and window) opens Questie's Journey on its zone with the quest selected. This did nothing since 0.5.0: Questie 12.18.0 lacks the call used. Without Questie, or while it loads, a clear chat line says so. If Questie cannot show it, a quest not accepted yet opens the world map on the quest giver's zone with a map pin.
- Tooltip of quests not accepted yet: "Start: <NPC> in <zone> (x, y)".
- `/qb debug [on|off]` writes a log into the SavedVariables (`QuestbondDB.debugLog`) with addon, client and Questie version; every click on a quest is always recorded. After `/reload`, "Send feedback" in the launcher takes it along.

# Questbond 0.9.1

- Keine Wörter mehr hinter den Quests („Nur du“, „1 voraus“ sind weg). Tracker und Fenster haben zwei Abschnitte: oben „Alle anderen“ (jeder Freund mit bekanntem Stand hat sie), darunter „Einige“. Innerhalb: erst abgeben, dann in Arbeit, dann aufnehmen, danach nach Stufe.
- Hinter jeder Quest kleine Punkte, einer je Freund in fester Reihenfolge: gold abgeschlossen, hell im Questlog, dunkel noch nicht. Ein Freund ohne Stand (ohne Addon oder nie abgeglichen) bekommt keinen Punkt und zählt nicht für „Alle anderen“; im Tooltip „kein Stand“. Ab 6 Freunden steht statt der Punkte eine Zahl wie „3/7“. Wer welchen Stand hat, zeigt der Tooltip; die Legende steht im Tooltip des Tracker-Kopfs und des „i“ im Fenster.
- No more words behind quests ("Only you", "1 ahead" are gone). Tracker and window have two sections: "All others" (every friend with a known state has it) on top, "Some" below. Inside: turn in first, then in progress, then to pick up, then by level.
- Small dots behind each quest, one per friend in a fixed order: gold done, light in the quest log, dark not yet. A friend without a state (no addon or never synced) gets no dot and does not count for "All others"; the tooltip says "no state". From 6 friends on a number like "3/7" replaces the dots. The tooltip shows who has which state; the legend is in the tooltip of the tracker header and of the "i" in the window.

# Questbond 0.9.0

- Nachzügler zeigt jetzt jede Quest der Zone, die ein Freund hat – im Questlog oder abgeschlossen – und du noch nicht abgegeben hast: auch wenn du sie noch nicht angenommen hast, sie gerade machst oder sie fertig, aber nicht abgegeben ist. Vorher zählten nur Quests, die ein Freund schon abgegeben hatte; Quests aus dem Questlog der Freunde fehlten.
- Vor jeder Quest dein eigener Stand wie bei Questie: gelbes „!“ nicht angenommen, graues „?“ im Log, gelbes „?“ fertig – abgeben. Eine Zeile je Quest im Tracker und im Fenster; wer sie hat, steht im Tooltip, die Legende im Tooltip des Tracker-Kopfs und des „i“ im Fenster.
- Auch in der Zone: Quests, deren Questgeber hier steht (Kategorie woanders), Quests deines Logs unter der Überschrift dieser Zone (auch ohne Questie-Daten), fertige Quests, die hier abgegeben werden, und offene mit Zielen hier. Ohne Questie zeigt der Tracker die Quests deines Logs.
- Stragglers now lists every quest of the zone a friend has – in the quest log or done – that you have not turned in: also when you have not accepted it, are doing it, or finished it without turning it in. Before, only quests a friend had turned in counted; quests in friends' logs were missing.
- In front of each quest your own state as in Questie: yellow "!" not accepted, grey "?" in your log, yellow "?" done – turn in. One line per quest in tracker and window; who has it is in the tooltip, the legend in the tooltip of the tracker header and of the "i" in the window.
- Also in the zone: quests whose quest giver stands here (category elsewhere), quests of your log under this zone's header (also without Questie data), finished quests turned in here and open ones with objectives here. Without Questie the tracker shows the quests of your log.

# Questbond 0.8.1 (Launcher 0.8.7)

- Die Aufhol-Liste heißt „Nachzügler“: Tracker-Kopf „<Zone> – Nachzügler“, Reiter „Nachzügler“ im Fenster mit den Abschnitten „Nur du fehlst“ und „Freunde voraus“.
- Markierung eindeutig: gold „Nur du“, wenn alle deine Freunde die Quest haben, grau „2 voraus“ (Zahl = Freunde, die sie haben), wenn nur einige (vorher „3/3“, das wie „alle inklusive mir“ klang). Der Tooltip nennt, wer sie hat und wer noch nicht, du eingeschlossen.
- The catch-up list is called "Straggler": tracker header "<zone> – Straggler", window tab "Straggler" with the sections "Only You Left" and "Friends Ahead".
- Clear mark: gold "Only you" when all your friends have the quest, grey "2 ahead" (number = friends who have it) when only some do (before "3/3", which read like "everyone including me"). The tooltip names who has it and who not yet, including you.

# Questbond 0.8.0 (Launcher 0.8.6)

- Tracker und Fenster zeigen jetzt standardmäßig alle Quests, die **mindestens einer** aus der Gruppe abgeschlossen hat (vorher: alle anderen). Hinter jeder Quest steht dezent „2/3“: gold, wenn alle anderen sie haben, grau, wenn nur einige; der Tooltip nennt, wer sie hat und wer noch nicht. „Alle anderen haben sie“ bleibt im Rechtsklick-Menü und mit `/qb tracker all` wählbar; wer den Modus selbst gewählt hat, behält ihn ab jetzt, alle anderen bekommen den neuen Standard.
- Neue Startseite im Fenster „Diese Zone“: zwei Abschnitte „Alle haben sie abgeschlossen“ und „Mindestens einer hat sie abgeschlossen“, je Quest Stufe, Name, Markierung und wer. Die Vergleiche mit einem Freund stehen weiter als Reiter daneben (Klick auf einen Namen links).
- Minimap-Knopf öffnet das Fenster (Rechtsklick: Tracker-Optionen, Ziehen: am Rand verschieben, `/qb minimap an|aus`); Tooltip mit Kurzstand („3 Quests hier aufzuholen“). Ein Klick auf den Tracker-Kopf öffnet ebenfalls das Fenster, einklappen geht über „–“ links.
- Alle Texte in der Sprache des Spiels (Deutsch, sonst Englisch), auch Debug- und Statuszeilen.
- Tracker and window now show by default every quest that **at least one** of the group has done (before: everyone else). A discreet "2/3" follows each quest: gold when everyone else has it, grey when only some; the tooltip names who has it and who not yet. "Everyone else has it" stays in the right-click menu and `/qb tracker all`; a mode you pick yourself is kept from now on, everyone else gets the new default.
- New start page in the window, "This zone": two sections "Everyone has done it" and "At least one has done it", each quest with level, name, mark and who. Comparing with one friend stays as tabs next to it (click a name on the left).
- Minimap button opens the window (right-click: tracker options, drag: move along the rim, `/qb minimap on|off`); its tooltip shows a short state ("3 quests to catch up here"). A click on the tracker header opens the window too; collapse with "–" on the left.
- All texts in the game's language (German, else English), including debug and status lines.

# Questbond 0.7.1 (Launcher 0.8.3)

- Tracker wieder wie vorher: Zone als Kopf, darunter nur die Quests zum Aufholen (die anderen haben sie, du nicht). Die Abschnitte „Hier abgeben“ und „Abgabe woanders“ sind raus. Die Abgabe steht dezent im Tooltip („Abgabe: <NPC> in <Zone>“); ist eine dieser Quests in deinem Log fertig und wird hier abgegeben, steht ein kleines „?“ hinter dem Namen. Die Chatzeile beim Betreten der Abgabezone ist jetzt eine Option, standardmäßig aus: `/qb abgabe an|aus` (oder Rechtsklick auf den Tracker).
- Tracker back to how it was: zone as header, below only the quests to catch up on (the others have them, you do not). The sections "Turn in here" and "Turn in elsewhere" are gone. The turn-in place is shown discreetly in the tooltip ("Turn in: <NPC> in <zone>"); if one of these quests is finished in your log and is turned in here, a small "?" follows its name. The chat line when entering the turn-in zone is now an option, off by default: `/qb turnin on|off` (or right-click the tracker).

# Questbond 0.7.0 (Launcher 0.8.1)

- Tracker: Abschnitt „Hier abgeben“ mit den Quests aus deinem Questlog, deren Abgabe (oder ein noch offenes Ziel) in deiner Zone liegt, fertige zuerst, z. B. in Stormwind „Detonation at a Distance – abgeben bei Jasper Fel“. Betrittst du die Abgabezone einer fertigen Quest, kommt einmal eine Chatzeile. Dazu „Abgabe woanders“ für fertige Quests, die unter dieser Zone stehen, aber anderswo abgegeben werden (der Questlog sortiert nach Questkategorie, nicht nach Abgabeort). Tooltips zeigen „Abgabe: <NPC> in <Zone>“. Quelle: zuerst der Spiel-Client (Kartenmarkierung der fertigen Quest, Abschlusstext), sonst die Questie-Datenbank; weichen sie ab, gewinnt der Client mit Warnsymbol.
- Tracker: section "Turn in here" with the quests from your log whose turn-in (or a still open objective) lies in your zone, finished ones first, e.g. in Stormwind "Detonation at a Distance – turn in to Jasper Fel". Entering the turn-in zone of a finished quest prints one chat line. Plus "Turn in elsewhere" for finished quests listed under this zone but turned in somewhere else (the quest log sorts by quest category, not by turn-in place). Tooltips show "Turn in: <NPC> in <zone>". Source: the game client first (map pin of the finished quest, completion text), else the Questie database; if they disagree, the client wins and a warning icon is shown.

# Questbond 0.6.1

- Knopf „Jetzt synchronisieren“ im Fenster und im Tracker (auch `/qb reload`): lädt außerhalb des Kampfes kurz den Bildschirm neu, damit die Begleit-App deine neuen Quests hochlädt und neue Stände der Freunde ankommen. Im Kampf gesperrt. Mit App nach 15 min markiert; hast du neue Quests, erinnert eine Chatzeile (höchstens alle 30 min). Freunde, die online sind, gleichen weiter live ab.
- "Sync now" button in the window and the tracker (also `/qb reload`): reloads the screen briefly outside combat so the companion app uploads your new quests and your friends' new states come in. Locked in combat. With the app it is marked after 15 min; if you have new quests, one chat line reminds you (at most every 30 min). Friends who are online still sync live.

# Questbond 0.6.0

- Neuer Name: Questbond (vorher Hearthbound). Befehl `/qb`, `/hb` und `/gs` gehen weiter. Alte Ordner Hearthbound und HearthboundData löschen. Gruppenliste und Einstellungen übernimmt die Begleit-App 0.6.0 (oder das Addon, wenn Hearthbound noch geladen ist).
- New name: Questbond (formerly Hearthbound). Command `/qb`; `/hb` and `/gs` still work. Delete the old folders Hearthbound and HearthboundData. Your group list and settings are taken over by the companion app 0.6.0 (or by the addon while Hearthbound is still loaded).

# Questbond 0.5.0

- Zonen-Tracker: Quests der aktuellen Zone, die alle anderen aus der Gruppe schon haben, du aber nicht.
- Zone tracker: quests of your current zone that everyone else in the group has done, but you have not.
