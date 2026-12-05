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
   Regler, im Feld oder mit „½ Pot“, „Pot“, „All-in“. Größe: Griff unten rechts (80–160 %, wird
   gespeichert). UX-Notizen: `DESIGN.md`.
4. Jeder startet mit 1000 Chips. Pleite? Knopf „Rebuy“ unter deinem Platz oder `/poker rebuy`. Aufstehen: Knopf „Aufstehen“ oder `/poker leave`.

**Allein üben:** Im Fenster oben „Gegen die KI üben (1 gegen 1)“: Leicht, Mittel oder Schwer anklicken
(oder `/poker ki leicht|mittel|schwer`). Der Übungstisch läuft nur bei dir, ohne Netz, mit denselben
Regeln und eigenen Übungschips (`TavernHoldemDB.aiChips`, getrennt von den Gruppen-Chips; die KI kauft
bei 0 nach, du mit `/poker rebuy`). Aufstehen: Knopf „Aufstehen“ oder `/poker leave`. Die KI (`AI.lua`)
kennt nur ihre eigenen Karten, das Board und die Einsätze: Starthand-Punkte nach Chen, Gewinnchance
per Monte-Carlo gegen die Hände, die zu deinen Einsätzen passen (Leicht: gegen jede Hand, mit Rauschen),
Pot-Odds, Wert-Einsätze nach Stärke, gelegentlich Bluff und Semi-Bluff. Sie denkt 1–2 s und rechnet in
kleinen Schritten (80/200/400 Stichproben je Entscheidung), damit kein Bild ruckelt.

Befehle: `open [klein groß]` (Blinds, Standard 10/20), `invite [Name]` (Gruppe erneut einladen
bzw. ein Mitglied), `join`, `leave`,
`host Name` (Dealer übergeben, nach der laufenden Hand), `pause` (Geben anhalten/weiter, nur Dealer),
`close`, `rebuy`, `ki leicht|mittel|schwer`, `sound an|aus`, `status`, `letters` (Buchstaben s/h/d/c statt ♠♥♦♣), `minimap an|aus`, ohne Befehl: Fenster an/aus.
Jeder Befehl geht auch im Fenster (Minimap-Knopf öffnet es, Knopf „Menü“ oben rechts, Rebuy am eigenen Platz, Blinds-Knopf im
Startbereich); welcher wo: `DESIGN.md` Abschnitt 5.

## Regeln

Blinds einstellbar, Dealer-Button wandert, heads-up postet der Button den Small Blind und handelt
preflop zuerst, nach dem Flop zuletzt. Setzrunden mit Mindest-Raise (mindestens die letzte volle
Erhöhung, mindestens Big Blind); ein All-in unter dem Mindest-Raise öffnet die Runde für Spieler, die
schon gehandelt haben, nicht wieder, mehrere kurze All-ins, die zusammen eine volle Erhöhung ergeben,
aber schon (Turnierregel). Side-Pots aus den Einsätzen, nicht gecallte Beträge gehen zurück.
Showdown: beste fünf aus sieben Karten mit Kickern, Wheel A-2-3-4-5, Split-Pot; ein ungerader Chip
geht an den ersten Gewinner links vom Button. Alle Spieler im Showdown zeigen ihre Karten.
Wer aufsteht, passt; wer dabei all-in ist, spielt die Hand bis zum Showdown mit (0.3.2).

## Technik

| Datei | Inhalt |
| --- | --- |
| `Engine.lua` | reine Lua-Logik ohne WoW-API: Karten, Mischen, Handbewertung, Setzrunden, Side-Pots, Snapshot |
| `AI.lua` | KI für den Übungstisch (0.4.0), reine Lua: schneller 7-Karten-Bewerter, Chen-Punkte, Monte-Carlo-Equity in Schritten, Gegner-Spanne, Entscheidung |
| `Net.lua` | Addon-Nachrichten: Whisper (Forever-Namen „Vorname Nachname“ ohne Realm), PARTY/RAID, Warteschlange, Drosselung, Lockdown, Offline-Erkennung |
| `Lobby.lua` | Spielerkreis (Questbond-Gruppenliste) und Lobby: wer ist online, offene Tische |
| `Game.lua` | Tischprotokoll: Dealer (Autorität) und Spieler |
| `Minimap.lua` | Minimap-Knopf ohne Bibliothek: Fenster auf/zu, Rechtsklick Menü, verschiebbar, abschaltbar |
| `UI.lua` | Tischfenster (ovaler Tisch, Sitze mit festen Zonen, gezeichnete Karten, Aktionsleiste, Menü, Rebuy), Lobby mit Blinds-Knopf, Ton beim Zug; `UI.COMMANDS`: Befehl → Element im Fenster |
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
- **Ausfälle**: Wer 60 s nicht handelt, schiebt (wenn das gratis geht) oder passt und spielt danach mit 15 s Zeit weiter, bis er wieder handelt. Wer offline ist (zurückprallender Whisper, in der Gruppe `UnitIsConnected`), schiebt oder passt sofort, wenn er dran ist, und setzt ab der nächsten Hand aus. Statuszeile oben am Tisch, `/poker status` im Chat.
  Hört ein Spieler 15 s nichts vom Dealer, fordert er den Stand neu an (mit seinen Karten und dem
  letzten Ergebnis); nach 30 s übernimmt der nächste Spieler in Sitzreihenfolge (Aufgestandene und
  Abwesende übersprungen, nach dem letzten wieder der erste), die laufende Hand wird zurückgegeben.
  Bis zur ersten Hand nimmt der neue Dealer den neuesten Stand, den ihm ein Spieler schickt (`U`).
  War der Client selbst eingefroren (Ladebildschirm), fragt er erst nach, bevor er übernimmt.
  Nach `/reload` oder Verbindungsabbruch setzt sich der Spieler von selbst wieder hin (gespeichert in
  `TavernHoldemDB.seat`). Aufstehen: `L` wird wiederholt (auch nach einem Reload), bis der Dealer mit
  `K` den Endstand nennt. Diese Stände stehen im Hauptbuch des Tisches, das in `T`, `M` und `U` mit
  dem Tisch von Dealer zu Dealer wandert: wer zurückkommt, setzt sich mit dem Stand des Tisches hin.
- **Ein Dealer je Tisch**: jede Übergabe und Übernahme zählt die Epoche des Tisches hoch; Dealer-
  Nachrichten tragen sie. Von zwei Dealern eines Tisches gewinnt die höhere Epoche (gleich: der
  kleinere Name), der andere weicht und setzt sich an dessen Tisch. Ein Dealer meldet sich alle 30 s
  bei allen, die an dem Tisch saßen und bei ihm keinen Platz haben, damit sich getrennte Teile finden.
  Die Übergabe (`M`) wird wiederholt, bis der neue Dealer spricht. Aktionen tragen die Nummer der
  Entscheidung: verspätete oder doppelte werden verworfen.
- **Grenze: Ohne Server ist ein verlorener Tisch nicht für alle gleich wiederherstellbar.** Geht ein
  Tisch ganz verloren (kein Dealer mehr), steht im Chat und in der Statuszeile „Tisch verloren … deine
  Chips stehen auf dem letzten Stand, den du gesehen hast: N“; je nachdem, wer das Ende der letzten
  Hand noch gesehen hat, kann sie für den einen zählen und für den anderen nicht.
  Geht der Dealer mitten in einer Hand verloren, ist die Hand beim neuen Dealer nichtig.
  Wer ihr Ende (oder einen Rebuy) noch beim alten Dealer gesehen hat, und der alte Dealer selbst,
  können einen anderen gespeicherten Stand behalten; setzt sich der alte Dealer wieder hin, gilt der
  Stand des neuen Tisches. Eine feste Instanz für die Chips gibt es ohne Server nicht.
- **Zufall**: Fisher-Yates mit `math.random` (vom Client pro Sitzung geseedet) plus Zeit-Jitter aus
  `debugprofilestop()` und Bildzeiten; die Summe modulo n bleibt gleichverteilt.
- **Chips** je Charakter in `TavernHoldemDB.chips`, neu 1000. Jeder bringt seine Chips an den Tisch
  (Vertrauen unter Freunden: der Dealer sieht technisch alle Karten, wie ein echter Geber).

Tests (LuaJIT oder Lua 5.1+): `cd TavernHoldem && luajit tests/test_engine.lua && luajit tests/test_sim.lua && luajit tests/test_flow.lua && luajit tests/test_regress.lua && luajit tests/test_fuzz.lua 1000 1 && luajit tests/test_ai.lua && luajit tests/test_practice.lua && luajit tests/test_layout.lua && luajit tests/test_commands.lua` (`test_flow.lua`: Ablauf nach jeder Hand mit 2 und 3 Spielern, Countdown, Statuszeile, 0 Chips, Timeout, Pause, verlorene Nachrichten, Dealer weg oder geht; `test_ai.lua [Hände] [Seed]`: schneller Bewerter = Engine, Equity, 10.000 Hände gegen Zufallsspieler und gegen sich selbst nur legale Aktionen bei erhaltenen Chips, Schwer schlägt den Zufallsspieler deutlich; `test_practice.lua`: Übungstisch im ganzen Client (kein Netz, Denkzeit, Übungschips getrennt); `test_layout.lua`: Tischfenster ohne Überlappungen für 2, 3, 6, 8 Spieler und den Übungstisch über mehrere Hände, saubere Handanfänge, Pot zählt Einsätze einmal (Geometrie-Stub `tests/wowui.lua`); `test_commands.lua`: jeder `/poker`-Befehl hat ein Gegenstück im Fenster (Tabelle in `DESIGN.md` Abschnitt 5); `render_mock.lua [Ordner]`: Mock-Bilder des Fensters ohne WoW-Client (SVG, mit ImageMagick PNG, Standard `../build/mock`); `test_regress.lua`: je ein Szenario für die Protokollfehler aus der Prüfung 0.3.2; `test_fuzz.lua [Hände] [Seed] [-v|-t]`: 2 bis 8 Clients, zufällige Aktionen, 5–20 % Verlust, Verzögerung, Umordnung, Duplikate, Drosselung, Lockdown, Disconnects, Reloads, Dealer-Ausfall, Übergaben; Invarianten siehe Kopf der Datei und `DESIGN.md` Abschnitt 3).
`test_engine.lua`: alle Kategorien, Kicker, Wheel, Split, Setzrunden, Mindest-Raise, unvollständiges
All-in, Side-Pots, zufällige Partien (Chips bleiben erhalten). `test_sim.lua`: sechs simulierte Clients
über einen Nachrichtenbus (Lobby mit Questbond-Gruppe, Fremdem und Spieler ohne Questbond,
automatische Einladung mit Abwahl, Beitritt aus der Lobby, Einladung, Karten nur per Whisper, Timeout, Verbindungsabbruch,
Side-Pots über das Netz, Gruppe, Lockdown, Dealer-Übergabe, Dealer weg).
