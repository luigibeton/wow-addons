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
