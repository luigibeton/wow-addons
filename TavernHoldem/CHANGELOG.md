# Tavern Hold'em 0.5.1

- **Fenstergröße einstellbar.** Unten rechts gibt es einen Griff: Ziehen macht den ganzen Tisch kleiner oder größer, Sitze, Karten, Chips und Schrift wachsen mit, nichts überlappt und nichts wird abgeschnitten. Von 80 % bis 160 %, nie größer als der Bildschirm; das Seitenverhältnis bleibt. Die Größe wird gespeichert. Zurück auf 100 % über das Menü. Im Kampf lässt sich die Größe nicht ändern, der Griff ist dann ausgeblendet.
- Auf kleinen Bildschirmen öffnet sich das Fenster gleich so groß, dass es passt.
- Im Client noch ungeprüft.
- **Resizable window.** Drag the grip at the bottom right: the whole table scales, seats, cards, chips and text included, nothing overlaps or gets cut. 80 % to 160 %, never bigger than the screen, aspect kept, size saved; back to 100 % in the menu. Not in combat. Not yet checked in the client.

# Tavern Hold'em 0.5.0

- **Tisch ohne Überlappungen.** Jeder Platz hat feste Zonen: Name, Chips und die letzte Aktion („geht mit 20“, „erhöht auf 80“) stehen im Platz selbst, der Einsatz-Chip liegt versetzt Richtung Tischmitte neben den Karten, der Dealer-Button hat eine eigene Ablage auf der anderen Seite und liegt nie unter Karten. Pot und Board haben die Mitte für sich; beim Showdown ersetzt der Gewinner-Text die Pot-Zeile. Vorher lag zu zweit alles auf einer Linie: der Chip der KI auf „Pot 40“, der Dealer-Button unter ihren Karten, „KI geht mit“ auf deinem eigenen Chip.
- Der Pot zählt nichts doppelt: „Pot 40“ bei 20 vor jedem Platz heißt 40 insgesamt, die Chips vor den Plätzen sind schon Teil davon.
- **Jeder Befehl auch im Fenster.** Neuer Knopf „Menü“ oben rechts: Ton an/aus, Kartenbuchstaben, Tischstatus in den Chat, ein Mitglied einladen, Dealer übergeben, Tisch schließen, alle Befehle, Debug. „Rebuy“ erscheint unter deinem Platz, sobald du 0 Chips hast. Im Startbereich wählt ein Knopf die Blinds (5/10 bis 100/200) für „Tisch eröffnen“.
- **Minimap-Knopf:** Klick öffnet und schließt das Fenster, Rechtsklick öffnet es mit dem Menü, Ziehen verschiebt ihn am Rand. Abschalten im Menü („Minimap-Knopf: aus“) oder mit `/poker minimap aus`.
- Im Client noch ungeprüft (geprüft ohne WoW-Client mit Layout-Test und Mock-Bildern).
- **No more overlapping.** Every seat has fixed zones: name, chips and the last action ("calls 20", "raises to 80") inside the seat box, the bet chip offset towards the middle next to the cards, the dealer button on its own spot on the other side, never under cards. Pot and board own the middle; at the showdown the winner line takes the pot line. The pot never counts twice: "Pot 40" with 20 in front of each seat means 40 in total.
- **Every command in the window too:** a "Menu" button (sound, card letters, status, invite a member, hand over the dealer, close the table, all commands, debug), "Rebuy" under your seat at 0 chips, a blinds button next to "Open a table", and a minimap button (click: window, right-click: menu, drag to move, off in the menu or `/poker minimap off`). Not yet checked in the client.

# Tavern Hold'em 0.4.0

- Neu: **Gegen die KI üben (1 gegen 1).** Das Fenster bietet jetzt zwei Wege: „Gegen die KI üben (1 gegen 1)“ mit den Stufen Leicht, Mittel, Schwer, und „Mit der Gruppe spielen“. Auch ohne Questbond und ohne Freunde online, auch mit `/poker ki leicht|mittel|schwer`. Komplett lokal ohne Netz, dieselben Regeln, eigene Übungschips (getrennt von den Gruppen-Chips). Aufstehen mit dem Knopf „Aufstehen“ oder `/poker leave`.
- Die KI spielt ehrlich: Sie kennt nur ihre eigenen Karten und das Board. Starthände nach einer Punktetabelle (Chen), Gewinnchance per Monte-Carlo (über die Denkzeit verteilt, damit nichts ruckelt), Pot-Odds, ab und zu ein Bluff oder Semi-Bluff; Mittel und Schwer schätzen, welche Hände zu deinen Einsätzen passen. Sie denkt 1–2 s.
- Am Tisch gibt es oben links den Knopf „Aufstehen“.
- New: **Practice against the AI (heads-up).** The window offers two ways: "Practice against the AI (heads-up)" with Easy, Medium, Hard, and "Play with the group"; also without Questbond, also `/poker ai easy|medium|hard`. Fully local, same rules, own practice chips. The AI only knows its own cards and the board: starting-hand points, Monte-Carlo equity spread over its 1–2 s think time, pot odds, occasional bluffs; Medium and Hard read your bets. "Stand up" button at the table.

# Tavern Hold'em 0.3.4

- Eine Hand konnte deutlich länger als 60 s auf einen Spieler warten: jede Zustandsnachricht des Dealers verschob seine eigene Zugzeit um bis zu 1 s (wenn mehrere Spieler gleichzeitig aufstanden, um viele Sekunden). Jetzt bleibt die Zugzeit fest; wiederholtes Aufstehen löst keine Rundsendung mehr aus.
- Geht ein Tisch ganz verloren, sagt eine klare Zeile (Chat und Statuszeile), dass deine Chips auf dem letzten Stand stehen, den du gesehen hast: ohne Server ist ein verlorener Tisch nicht für alle gleich wiederherstellbar.
- A hand could wait far longer than 60 s for a player: every state message of the dealer pushed his own turn timer by up to 1 s. Fixed. A table lost for good now says so clearly (chat and status line): your chips are at the last state you saw; without a server a lost table cannot be restored the same for everyone.

# Tavern Hold'em 0.3.3

Nachtrag zur Prüfung (seltene Fälle aus 10.000-Hände-Läufen):
- Stand auf, kurz bevor der neue Tischstand ankam: Es wurden die Chips eines anderen Spielers gespeichert (die Sitzliste war schon neu, der Stand noch alt). Auch Anzeige, Knöpfe und Statuszeile lesen jetzt immer die Sitzliste, die zum gezeigten Stand gehört.
- Aufstehen und sofort `/reload`: die Bestätigung des Dealers ging verloren, gespeichert blieb ein alter Stand. Das offene Aufstehen übersteht jetzt den Reload.
- Wer zu einem Tisch zurückkommt, setzt sich mit dem Stand hin, den der Tisch für ihn kennt (ein Hauptbuch, das mit dem Tisch von Dealer zu Dealer wandert), nie mit einem eigenen gespeicherten Wert.
- Nach einer Übernahme gelten Erstattungen der nichtigen Hand erst, wenn der neue Dealer den neuesten Stand hat.
- Stand der Dealer mitten in der Hand auf, begann die Zugzeit des Spielers am Zug neu.
- Follow-up to the audit: a player who stood up right before the new seat list's state arrived saved another player's chips; standing up and reloading at once lost the dealer's confirmation; a returning player now sits down with the chips the table knows (a ledger that travels with the table), never with his own saved number; refunds after a takeover wait for the final state; the dealer standing up no longer restarts the turn timer.

# Tavern Hold'em 0.3.2

Prüfung mit einer Fuzz-Simulation (10.000 Hände, 2 bis 8 Spieler, schlechtes Netz, Ausfälle); 14 Fehler behoben:
- Der Tisch blieb für immer stehen, wenn jemand mit 0 Chips (Zuschauer) oder jemand, der gerade erst saß, mitten in der Hand aufstand.
- Aufstehen kurz nach Beginn einer neuen Hand speicherte den alten Stand: der gesetzte Blind zählte doppelt. Jetzt bestätigt der Dealer den Endstand.
- Wer all-in war und aufstand, passte und verlor seinen Pot-Anteil. Jetzt spielt er die Hand bis zum Showdown mit.
- Wer 60 s nicht handelt, schiebt jetzt, wenn das gratis geht (vorher: passen, z. B. als Big Blind).
- Mehrere kurze All-ins, die zusammen eine volle Erhöhung ergeben, erlauben wieder ein Re-Raise (Turnierregel).
- Verlorene Karten-Nachricht: man spielte die Hand ohne eigene Karten. Jetzt kommen sie wieder.
- Verlorene Beitritts-Anfrage: „Setze mich an den Tisch …“ für immer. Jetzt wird sie wiederholt.
- `/reload` oder Verbindungsabbruch: man saß nicht mehr am Tisch, der Platz verlor aber weiter Blinds. Jetzt setzt man sich automatisch wieder auf denselben Platz.
- Kam der Dealer nach einer Übernahme zurück, gaben zwei Dealer am selben Tisch. Jetzt gibt es immer nur einen.
- Übergabe an einen Spieler, der offline war oder dessen Nachricht verloren ging: der Tisch war weg.
- Nach einem Ladebildschirm übernahm man den Tisch, obwohl der Dealer da war (die laufende Hand war verloren).
- Eine verspätete oder doppelte Aktion konnte eine spätere Entscheidung treffen.
- Nach einer Übernahme konnten Chips zwischen zwei Spielern vertauscht werden.
- Der Knopf „All-in“ rief still „Mitgehen“ auf, wenn Erhöhen nicht erlaubt war; jetzt ist er dann aus. Rebuy mit Chips im Pot meldete Erfolg und tat nichts.
- Audit with a fuzz simulation (10,000 hands, 2 to 8 players, bad network, failures); 14 bugs fixed: the table froze when a spectator left during a hand; standing up right after a new hand began saved an old stack (the blind counted twice); an all-in player who stood up lost his share of the pot; a timed-out player folds only when he cannot check; short all-ins that add up to a full raise reopen the betting; lost hole cards and lost join requests are resent; after `/reload` or a disconnect you sit down again on your seat; never two dealers at one table; a handoff to an offline player no longer loses the table; no takeover after a loading screen; late or duplicate actions are ignored; chips could swap between two players after a takeover; All-in is disabled when raising is closed.

# Tavern Hold'em 0.3.1

- Die nächste Hand startet zuverlässig nach einem für alle sichtbaren Countdown („Nächste Hand in 5 s“), solange zwei Spieler Chips haben. Vorher blieb der Tisch stehen, wenn ein Spieler einmal die 60 s verpasst hatte (er wurde nicht mehr ausgeteilt) oder bei 0 Chips; den Countdown sah nur der Dealer. Wer die Zeit verpasst, spielt jetzt weiter mit 15 s Zeit, bis er wieder handelt. Wer 0 Chips hat, schaut zu (Hinweis `/poker rebuy`).
- Statuszeile oben am Tisch: „Warte auf Spieler (1/2)“, „Du bist dran (42 s)“, „X ist dran“, „Showdown“, „Nächste Hand in 3 s“, „Pausiert“, „Verbindung zum Dealer verloren – neuer Dealer: Y“. `/poker status` schreibt sie mit Hand, Dealer und Chips in den Chat.
- Selbstheilung: 15 s nichts vom Dealer → Stand neu anfordern; 30 s → der nächste Spieler übernimmt als Dealer (eine laufende Hand wird zurückgegeben).
- The next hand reliably starts after a countdown everyone sees, as long as two players have chips. Before, the table stopped when a player had missed his 60 s once or had 0 chips, and only the dealer saw the countdown. Players at 0 chips watch (hint `/poker rebuy`). Status line at the top of the table and `/poker status`. Self-healing: 15 s without the dealer → resync; 30 s → the next player takes over as dealer (a running hand is returned).

# Tavern Hold'em 0.3.0

- Neuer Tisch: ovaler Filztisch mit Holzrand, Sitzplätze rundherum (du unten), Einsatz-Chips vor den Plätzen, Dealer-Button, echte kleine Karten (rot/schwarz, Rückseiten bei den anderen), Board und Pot in der Mitte, deine Karten groß unten. Wer dran ist, leuchtet und hat einen Zeitbalken. Erhöhen mit Schieberegler und den Knöpfen ½ Pot, Pot, All-in. Showdown: Gewinner und Gewinnerkarten gold, Handname in der Mitte.
- Ton und blinkende Taskleiste, wenn du dran bist, ein leiser Hinweis bei 10 s Restzeit; `/poker sound an|aus`.
- New table: oval felt table with a wooden rim, seats around it (you at the bottom), bet chips in front of the seats, dealer button, real little cards (red/black, card backs for the others), board and pot in the middle, your cards large at the bottom. The player to act glows and has a time bar. Raise with a slider and the buttons ½ Pot, Pot, All-in. Showdown: winner and winning cards in gold, hand name in the middle.
- Sound and a flashing taskbar icon when it is your turn, a soft reminder 10 s before the time runs out; `/poker sound on|off`.

# Tavern Hold'em 0.2.0

- Spielt mit deiner Questbond-Gruppe, ohne Namen zu tippen: „Tisch eröffnen“ (Fenster oder `/poker open`) lädt alle Online-Mitglieder deiner Questbond-Liste ein, im Fenster per Häkchen abwählbar. Offene Tische der Gruppe stehen im Fenster („Tisch von X – Beitreten“), auch ohne Einladung. Nur Mitglieder der Gruppe dürfen beitreten oder einladen, Fremde werden ignoriert. Ohne Questbond gibt es einen Hinweis.
- Plays with your Questbond group, no names to type: "Open a table" (window or `/poker open`) invites every online member of your Questbond list; untick members in the window. Open tables of the group show up in the window ("X's table – Join"), also without an invitation. Only group members may join or invite, strangers are ignored. Without Questbond you get a hint.

# Tavern Hold'em 0.1.0

- Neu: Texas Hold'em No-Limit für die Freundesgruppe, 2 bis 8 Spieler, nur Spielchips (kein Gold). `/poker` oder `/th`. Einer eröffnet und gibt (`/poker invite`), die anderen klicken „Mitspielen“. Jeder startet mit 1000 Chips, `/poker rebuy` bei 0.
- New: Texas Hold'em No-Limit for your group of friends, 2 to 8 players, play chips only (no gold). `/poker` or `/th`. One player opens the table and deals (`/poker invite`), the others click "Join". Everyone starts with 1000 chips, `/poker rebuy` at 0.
