# Tavern Hold'em

Texas Hold'em No-Limit für eine Freundesgruppe auf WoW Forever (Interface 16001), 2 bis 8 Spieler.
Nur **Spielchips** (Addon-Werte in den SavedVariables), kein WoW-Gold, kein Echtgeld: Glücksspiel um
Gold oder Geld ist nach den Blizzard-Regeln heikel. Befehl `/poker` (oder `/th`).

## So spielt ihr

Gespielt wird mit der **Questbond-Gruppe** (den Freunden, die jeder mit `/qb add` eingetragen hat;
nur sie haben die Addons). Ohne Questbond oder mit leerer Liste zeigt das Fenster einen Hinweis.

1. `/poker` öffnet das Fenster: offene Tische der Gruppe („Tisch von X“ – „Beitreten“) und
   „Online in deiner Gruppe“ mit Häkchen. Wer kein Häkchen hat, wird nicht eingeladen (bleibt gespeichert).
2. „Tisch eröffnen“ (oder `/poker open`): du bist Dealer, alle angehakten Online-Mitglieder bekommen
   eine Einladung mit „Mitspielen“/„Ablehnen“. Wer sie verpasst, tritt im Fenster bei.
3. Ab zwei Spielern wird automatisch gegeben. Du sitzt unten, deine Karten liegen groß unten links.
   Bist du dran, leuchtet dein Platz, es gibt einen Ton (`/poker sound aus` schaltet ihn ab) und einen
   Zeitbalken (60 s). Rechts unten: Passen, Schieben/Mitgehen, Erhöhen; den Betrag wählst du mit dem
   Regler, im Feld oder mit „½ Pot“, „Pot“, „All-in“. UX-Notizen: `DESIGN.md`.
4. Jeder startet mit 1000 Chips. Pleite? `/poker rebuy`. Aufstehen: `/poker leave`.

Befehle: `open [klein groß]` (Blinds, Standard 10/20), `invite [Name]` (Gruppe erneut einladen
bzw. ein Mitglied), `join`, `leave`,
`host Name` (Dealer übergeben, nach der laufenden Hand), `pause` (Geben anhalten/weiter, nur Dealer),
`close`, `rebuy`, `sound an|aus`, `status`, `letters` (Buchstaben s/h/d/c statt ♠♥♦♣), ohne Befehl: Fenster an/aus.

## Regeln

Blinds einstellbar, Dealer-Button wandert, heads-up postet der Button den Small Blind und handelt
preflop zuerst. Setzrunden mit Mindest-Raise (mindestens die letzte volle Erhöhung, mindestens Big
Blind); ein All-in unter dem Mindest-Raise öffnet die Runde für Spieler, die schon gehandelt haben,
nicht wieder. Side-Pots aus den Einsätzen, nicht gecallte Beträge gehen zurück. Showdown: beste fünf
aus sieben Karten mit Kickern, Wheel A-2-3-4-5, Split-Pot; ein ungerader Chip geht an den ersten
Gewinner links vom Button. Alle Spieler im Showdown zeigen ihre Karten.

## Technik

| Datei | Inhalt |
| --- | --- |
| `Engine.lua` | reine Lua-Logik ohne WoW-API: Karten, Mischen, Handbewertung, Setzrunden, Side-Pots, Snapshot |
| `Net.lua` | Addon-Nachrichten: Whisper (Forever-Namen „Vorname Nachname“ ohne Realm), PARTY/RAID, Warteschlange, Drosselung, Lockdown, Offline-Erkennung |
| `Lobby.lua` | Spielerkreis (Questbond-Gruppenliste) und Lobby: wer ist online, offene Tische |
| `Game.lua` | Tischprotokoll: Dealer (Autorität) und Spieler |
| `UI.lua` | Tischfenster (ovaler Tisch, Sitze, gezeichnete Karten, Aktionsleiste), Lobby, Ton beim Zug |
| `Main.lua`, `Locales.lua` | Start, Befehle, Texte DE/EN |

- **Netz** wie Questbond (`Questbond/DESIGN.md` 1.3 und 1.6): nur Addon-Nachrichten, Präfix
  `THoldem1`. Der Dealer führt die Engine, mischt und schickt jedem seine zwei Karten nur per Whisper.
  Board, Einsätze und Ergebnisse gehen an alle am Tisch: per Whisper, oder als eine PARTY/RAID-Nachricht,
  wenn alle am Tisch in der Gruppe des Dealers sind. Die anderen schicken nur Anfragen (setzen, Aktion,
  aufstehen) an den Dealer, der sie prüft. Nachrichten über 250 Byte werden zerlegt.
- **Kreis und Lobby**: Spieler-Quelle ist allein `QuestbondDB.members` (keine WoW-Freundesliste,
  keine Party: dort hat sonst keiner das Addon). Nach dem Login und alle 60 s bei offenem Fenster fragt
  das Addon die Gruppe per Whisper `Q`; jeder antwortet `O` mit seinem offenen Tisch (oder keinem).
  Wer antwortet, gilt 150 s als online; Offline-Whisper prallen ab und werden versteckt. Beim Eröffnen
  und Schließen meldet der Dealer den Tisch der Gruppe. Lobby, Einladungen und Beitritte von
  Nicht-Mitgliedern werden verworfen; beitreten darf nur, wer in der Liste des Dealers steht.
- **Drosselung**: eigene Warteschlange mit Byte-Budget wie ChatThrottleLib (800 B/s, Vorrat 4000) und
  dem Server-Ergebnis `AddonMessageThrottle` (dann 1 s Pause). Während `InChatMessagingLockdown`
  (Bosskampf, M+, PvP) wartet die Warteschlange.
- **Ausfälle**: Wer 60 s nicht handelt, passt und spielt danach mit 15 s Zeit weiter, bis er wieder handelt (0.3.1; vorher setzte er aus, und zu zweit blieb der Tisch stehen). Wer offline ist, setzt aus. Statuszeile oben am Tisch, `/poker status` im Chat. Hört ein Spieler 15 s nichts vom Dealer, fordert er den Stand neu an; nach 30 s übernimmt der nächste Spieler in Sitzreihenfolge als Dealer (laufende Hand wird zurückgegeben), alle 30 s der nächste.
  Wer offline geht, passt sofort, sobald der Dealer es merkt (zurückprallender Whisper beim nächsten
  Stand, spätestens nach 20 s; in der Gruppe über `UnitIsConnected`). Hört ein Spieler 75 s nichts vom
  Dealer, verlässt er den Tisch; die Chips einer offenen Hand behält er (gespeichert wird nur nach
  jeder fertigen Hand). Verlässt der Dealer den Tisch, übernimmt der nächste Spieler.
- **Zufall**: Fisher-Yates mit `math.random` (vom Client pro Sitzung geseedet) plus Zeit-Jitter aus
  `debugprofilestop()` und Bildzeiten; die Summe modulo n bleibt gleichverteilt.
- **Chips** je Charakter in `TavernHoldemDB.chips`, neu 1000. Jeder bringt seine Chips an den Tisch
  (Vertrauen unter Freunden: der Dealer sieht technisch alle Karten, wie ein echter Geber).

Tests (LuaJIT oder Lua 5.1+): `cd TavernHoldem && luajit tests/test_engine.lua && luajit tests/test_sim.lua && luajit tests/test_flow.lua` (`test_flow.lua`: Ablauf nach jeder Hand mit 2 und 3 Spielern, Countdown, Statuszeile, 0 Chips, Timeout, Pause, verlorene Nachrichten, Dealer weg oder geht).
`test_engine.lua`: alle Kategorien, Kicker, Wheel, Split, Setzrunden, Mindest-Raise, unvollständiges
All-in, Side-Pots, zufällige Partien (Chips bleiben erhalten). `test_sim.lua`: sechs simulierte Clients
über einen Nachrichtenbus (Lobby mit Questbond-Gruppe, Fremdem und Spieler ohne Questbond,
automatische Einladung mit Abwahl, Beitritt aus der Lobby, Einladung, Karten nur per Whisper, Timeout, Verbindungsabbruch,
Side-Pots über das Netz, Gruppe, Lockdown, Dealer-Übergabe, Dealer weg).
