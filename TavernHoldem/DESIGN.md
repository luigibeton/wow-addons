# Tavern Hold'em – Design-Notizen

Stand 05.12.2026, Version 0.4.0 (Prüfung: Abschnitt 3, KI-Modus: Abschnitt 4). Protokoll und Technik: `README.md`.

## 1. UX-Durchgang: was ein Spieler in 1 s sehen muss

Quellen:
- Online-Poker-Clients (Überblick über die Bedienelemente): Einsatz-Schieberegler mit Voreinstellungen
  „½ Pot“, „Pot“ und „All-in/Max“ an den Enden; der Regler ist die häufigste Quelle für versehentliche
  All-ins, Voreinstellungen sind sicherer als Ziehen; die Zeitbank gehört zu den Elementen, die direkt
  über Gewinn/Verlust entscheiden.
  [The Online Interface: Sliders, Time Banks, and Auto-Actions](https://betterpoker.vercel.app/learn/absolute-beginner/positions-and-table-mechanics/online-interface-basics)
- Patent zum Einsatz-Regler (EP 1895484): Betrag per Textfeld oder Regler wählen, dann mit einem Knopf
  bestätigen; ein umständlicher Regler erhöht die Denklast.
  [EP1895484](https://data.epo.org/publication-server/rest/v1.2/patents/EP1895484NWA1/document.pdf)
- WoW-UI-Konventionen: Aufmerksamkeit holt Blizzard mit `PlaySound(SOUNDKIT.…)` (z. B. Bereitschafts-
  check, Gruppeneinladung) und `FlashClientIcon()` (Taskleiste blinkt, wenn WoW im Hintergrund ist).
  [API PlaySound](https://warcraft.wiki.gg/wiki/API_PlaySound),
  [API FlashClientIcon](https://warcraft.wiki.gg/wiki/API_FlashClientIcon)

Was in 1 s erfassbar sein muss, und wie der Tisch es zeigt:

| Frage | Antwort im Fenster |
| --- | --- |
| Wer ist dran? | Grünes Leuchten um den Sitzplatz plus Zeitbalken (grün → gelb → rot) darunter; bin ich es, pulsiert das Leuchten, Ton und Taskleiste blinken. Text unten rechts „Du bist dran (42 s)“. |
| Wie groß ist der Pot? | Groß und gold über dem Board in der Tischmitte. |
| Was muss ich callen? | Auf dem Knopf selbst: „Mitgehen 40“ bzw. „Schieben“; Einsätze liegen als Chip mit Zahl vor jedem Platz. |
| Meine Karten? | Groß unten links (60×84), darunter der aktuelle Handname („Zwei Paare“). |
| Board? | Fünf Kartenplätze in der Mitte (40×56), echte Karten mit Rang und Farbsymbol, rot/schwarz. |

Weitere Regeln aus den Quellen:
- Ich sitze immer unten in der Mitte, die anderen im Uhrzeigersinn in Sitzreihenfolge (links von mir
  handelt als Nächstes), wie in allen großen Clients.
- Aktionen rechts unten, die häufigste (Mitgehen/Schieben) in der Mitte, Passen links, Erhöhen rechts.
- Erhöhen in zwei Schritten: Betrag wählen (Regler, Feld, „½ Pot“, „Pot“, „All-in“ füllen nur den
  Betrag), dann „Erhöhen“. Kein Ein-Klick-All-in, ausgenommen wenn nur noch Mitgehen geht.
- Ton nur einmal pro Zug, auf dem Master-Kanal (hörbar, auch wenn Effekte leise sind), ein leiserer
  Hinweis bei 10 s Restzeit auf dem Effekt-Kanal; abschaltbar mit `/poker sound aus`. Zusätzlich
  `FlashClientIcon()` und das Fenster öffnet sich, falls es zu ist.
- Showdown: Gewinnerplatz gold, die fünf Gewinnerkarten gold gerahmt, die übrigen Board-Karten
  abgeblendet, in der Mitte „Anna gewinnt 300 – Full House“, bis die nächste Hand kommt.
- Schlicht und WoW-typisch: Standard-Fensterrahmen (`BasicFrameTemplateWithInset`), Standard-Knöpfe,
  Standard-Schriften (gold für Werte), nur eingebaute Texturen.

## 2. Umsetzung (UI.lua)

- Tisch: Oval aus eingebauten Texturen (`UI-Background-Marble` braun getönt als Holzrand,
  `UI-Background-Rock` grün getönt als Filz), rund maskiert mit `TempPortraitAlphaMask`. Fehlt eine
  Textur auf dem Client, nimmt der Code eine Farbfläche (gleiche Farbe).
- Sitze auf einer Ellipse (8 Plätze, bei weniger Spielern gleichmäßig verteilt), je Platz Name, Chips,
  Status, Zeitbalken; davor Einsatz-Chip mit Betrag; Dealer-Button „D“; Karten der anderen als
  Rückseiten (blau), beim Showdown aufgedeckt.
- Karten werden aus Texturen und Schrift (`ARIALN.TTF`, enthält ♠♥♦♣) gezeichnet; `/poker letters`
  schaltet auf Buchstaben.
- Ton: `SOUNDKIT.IG_PLAYER_INVITE` (Zug), `SOUNDKIT.ALARM_CLOCK_WARNING_2` (10 s), mit Zahl-Rückfall.

Statische Vorschau ohne WoW: `~/.orca/bots/bibi/wow/dist/poker-preview/index.html` (nicht im Repo).
Im Spiel zu prüfen: Texturpfade, Maske, Symbole in ARIALN, Lautstärke der Töne.

## 3. Prüfung 0.3.2 (unabhängig, Code-Review + Fuzz-Simulation)

Anlass: Der Owner hatte mit Freunden auf 0.3.0 gespielt („irgendwas ist buggy“), seine SavedVariables
zeigten 60 Chips. Geprüft wurden Engine, Game, Lobby, Net, UI und Main gegen die Regeln, den Chip-Erhalt,
den Zustandsautomaten, das Netzprotokoll, die Sicherheit und die Knöpfe; dazu `tests/test_fuzz.lua`.

### 3.1 Gefundene Fehler (was ein Spieler sah, Ursache, Fix, Test)

| # | Was ein Spieler sah | Ursache | Fix | Test |
| --- | --- | --- | --- | --- |
| 1 | Tisch bleibt mitten in der Hand für immer stehen | Wer mit 0 Chips zuschaute oder gerade erst saß, stand auf: `Engine.RemovePlayer` löschte den Sitz sofort, `toAct`/Blinds zeigten auf falsche Sitze, der Timeout scheiterte jede Sekunde | Sitz bleibt bis Handende (Status `x`) | engine „spectator leaves“ |
| 2 | Chips aus dem Nichts / doppelt gezählter Blind | Aufstehen speicherte den letzten Stand des Spielers; hatte der Dealer schon die nächste Hand gegeben, stand der Blind im Pot und in den gespeicherten Chips | Dealer bestätigt mit `K tid chips`, `L` wird wiederholt; gilt auch beim Wiederhinsetzen unter demselben Dealer | regress 1 |
| 3 | All-in und aufgestanden: Pot weg, obwohl beste Hand | Aufstehen = Passen, auch all-in | All-in spielt bis zum Showdown mit, `K` nach Handende | engine „all-in leaver“ |
| 4 | Als Big Blind eingeschlafen: Hand verloren, obwohl Schieben ging | Timeout passte immer | Timeout schiebt, wenn gratis | engine „timeout“ |
| 5 | Kein Re-Raise nach zwei kurzen All-ins | nur eine einzelne volle Erhöhung öffnete die Runde | geöffnet, wenn der Einsatz seit der eigenen Aktion um ≥ eine volle Erhöhung stieg (TDA) | engine „two short all-ins“ |
| 6 | Eine ganze Hand ohne eigene Karten | verlorene `D`-Nachricht wurde nie wiederholt | Spieler merkt fehlende Karten im Stand und fragt nach; `R`/`J` schicken `D` (und `W`) mit | regress 2 |
| 7 | „Setze mich an den Tisch …“ für immer | verlorenes `J` | `J` alle 5 s, nach 30 s Abbruch mit Meldung | regress 3 |
| 8 | Nach `/reload`/Disconnect nicht mehr am Tisch, Platz zahlt weiter Blinds | kein Wiedereinstieg; Geister-Sitz | automatisch wieder hinsetzen (`TavernHoldemDB.seat`); fremde Tischstände werden mit `L` beantwortet | regress 4, 5 |
| 9 | Zwei Dealer geben am selben Tisch, Chips laufen auseinander | alter Dealer kam nach der Übernahme zurück; Spieler mit verpasstem `N` blieben beim alten | Epoche je Tisch in `S`/`T`/`N`/`M`, höhere gewinnt (gleich: kleinerer Name); Dealer melden sich alle 30 s bei früheren Mitspielern ohne Platz | regress 6, fuzz |
| 10 | Tisch weg nach `/poker host` oder Aufstehen des Dealers | Übergabe an einen Offline-Spieler; verlorenes `M`; der alte Dealer beantwortete die Nachfrage des neuen mit „geschlossen“ | nur an erreichbare Spieler, `M` wird wiederholt, kein `C` an den Nachfolger | regress 7, 8 |
| 11 | Nach einem Ladebildschirm „neuer Dealer: du“, laufende Hand verloren | eingefrorener Client wertete seine eigene Stille als Dealer-Ausfall; nach dem letzten Kandidaten „Tisch verloren“ | Lücke > 5 s im Takt: erst nachfragen; Nachfolger-Liste läuft reihum, überspringt Aufgestandene/Abwesende; veraltetes `N` zählt nicht als Lebenszeichen | regress 10 |
| 12 | Eine alte Aktion wirkt in einer späteren Setzrunde | `A` trug nur die Handnummer | Nummer der Entscheidung in `S` und `A`, Abweichung wird verworfen | regress 9 |
| 13 | Nach einer Übernahme hat ein Spieler die Chips eines anderen | Übernahme kombinierte den letzten Stand mit einer neueren Sitzliste | Sitzliste wird mit dem Stand gespeichert; neuer Dealer nimmt bis zur ersten Hand den neuesten Stand der Spieler (`U`) | regress 11 |
| 14 | „All-in“ machte still „Mitgehen“; Rebuy mit Chips im Pot meldete Erfolg | UI-Knopf und Rebuy prüften zu wenig | All-in nur bei erlaubtem Erhöhen; Rebuy erst nach der Hand | regress 12, 14 |
| 15 (0.3.3) | Wer kurz vor dem neuen Stand aufstand, hatte danach die Chips eines anderen | Sitzliste (`T`) schon neu, Stand (`S`) noch alt: Aufstehen, Rebuy, Statuszeile, UI und Knöpfe lasen den alten Stand mit der neuen Platznummer | `Game.ViewRoster`/`ViewIndex`: immer die Sitzliste zum gezeigten Stand | regress 15 |
| 16 (0.3.3) | Aufstehen und sofort `/reload`: alter Stand gespeichert | die Erwartung der Bestätigung `K` ging mit dem Reload verloren | offenes Aufstehen in `TavernHoldemDB.leaving` | fuzz |
| 17 (0.3.3) | Rückkehrer an den Tisch brachten einen Stand mit, den der Tisch nicht kannte | die Merkliste der Aufgestandenen gehörte dem einzelnen Dealer und ging bei Übergabe/Übernahme verloren | Hauptbuch des Tisches in `T`, `M`, `U`; Rückkehrer sitzen mit dessen Stand; Erstattungen erst nach der Sammelphase | fuzz |
| 18 (0.3.4) | Eine Hand wartete 75 s und länger auf einen Spieler | der Dealer übernahm aus seinen eigenen Zustandsnachrichten die aufgerundete Restzeit als neue Frist (bis 1 s pro Nachricht; viele Aufstehende = viele Nachrichten) | eigene Frist wird nicht überschrieben; wiederholtes `L` nur mit `K` beantwortet | regress 17 |

Außerdem: Teilnachrichten mit verlorenem Stück werden nach 30 s verworfen (Ids wiederholen sich nach
999); bei Drosselung ersetzt ein neuer Tischstand den noch nicht gesendeten alten (die Warteschlange
bleibt kurz; vorher kamen bei 8 Spielern per Whisper je Zustandsänderung 7 Nachrichten dazu, während
die Server-Drosselung nur 1 pro Sekunde durchlässt);
der Zeitbalken nutzt die tatsächliche Zugzeit (15 s für Säumige); stand der Dealer mitten in der Hand
auf, begann die Zugzeit des Spielers am Zug neu.

Die 60 Chips des Owners lassen sich nicht mehr zurückverfolgen (keine Protokolle). Fehler 2, 3, 4 und 13
verschieben Chips genau in dieser Art; 60 Chips sind ebenso gut durch normales Spiel erklärbar.

### 3.2 Was die Tests jetzt zusichern

`tests/test_fuzz.lua` (alle Clients sind das echte Addon, verbunden über einen Bus mit 5–20 % Verlust,
bis 2,7 s Verzögerung und damit Umordnung, bis 4 % Duplikaten, in der Hälfte der Runden der
Server-Drosselung 10 Nachrichten/1 pro s, Lockdown, Disconnects mit und ohne Reload, Dealer-Ausfall,
Übergaben, Pausen, Aufstehen und Wiederkommen, Rebuys, 1,5 % Timeouts, 3 % unzulässige Aktionen):
- nach jedem Engine-Aufruf des Dealers: Stacks + Pot unverändert, der Spieler am Zug kann handeln, nie
  zwei Spieler zugleich, keine negativen Werte;
- ständig: keine Lua-Fehler, keine Hand steht länger als Zugzeit + 15 s, eine neue Hand beginnt, sobald
  zwei Spieler Chips haben, die Knöpfe (`UI.MyLegal`) stimmen mit `Engine.Legal` überein, Hole-Cards
  nur per Whisper an ihren Besitzer, keine Nachricht über 255 Byte;
- an Ruhepunkten (alle 8 bis 25 Hände): genau ein Dealer, jeder Client zeigt den Stand des Dealers,
  keine Geister- oder Doppelsitze, gespeicherte Chips = Sitz, Summe aller Chips (Sitze + gespeichert)
  = Start + Rebuys, solange kein Dealer verloren ging.

Ergebnis: siehe 3.4. CI: 1000 Hände mit Seed 1 bei jedem Push und vor jedem Release.

### 3.3 Offen (nur im echten Client prüfbar oder ohne Server nicht lösbar)

- **Ohne Server ist ein verlorener Tisch nicht für alle gleich wiederherstellbar** (Entscheidung des
  Owners, 05.12.2026: so akzeptiert). Geht der Dealer mitten in einer Hand verloren, ist die Hand beim
  neuen Dealer nichtig; der weiterlaufende Tisch ist in sich konsistent und erzeugt keine Chips. Geht
  der Tisch ganz verloren, behält jeder den letzten Stand, den er gesehen hat – das sagt eine klare
  Zeile im Chat und in der Statuszeile („Tisch verloren … deine Chips stehen auf dem letzten Stand,
  den du gesehen hast: N“), keine stille Abweichung. Ein gebuchter, aber nicht mehr verteilter Rebuy
  verfällt (der Spieler hat 0 und kauft neu ein). Siehe 3.4.
- Vertrauen: Der Dealer sieht alle Karten; die Chips, mit denen sich ein Neuer hinsetzt, nennt sein
  Client; ein verändertes Addon könnte sich per `N` mit hoher Epoche zum Dealer machen.
- Im Spiel zu prüfen: die genaue Drosselung von Whispern auf Forever (bei 8 Spielern ohne Gruppe
  ist der Tisch mit 1 Nachricht/s spürbar träge: gemeinsam in eine Gruppe gehen hilft), Verhalten
  während Ladebildschirmen, Lockdown in Instanzen, die Offline-Systemmeldung, Texturen und Töne.

### 3.4 Ergebnis der Fuzz-Runden (Stand 0.3.4)

| Lauf | Hände | Verletzungen |
| --- | --- | --- |
| Seeds 1 bis 6 (CI-Form) | je 1000 | 0 |
| Seeds 1, 2, 3, 4 | je 10.000 | 0 |

Je 10.000-Hände-Lauf: rund 76.000 Aktionen, 1.000.000 Nachrichten, davon über 100.000 verloren,
20.000 doppelt, 100.000–200.000 gedrosselt; 5500–6400 Disconnects (1100–1300 davon der Dealer),
3300–3800 Reloads, 960–1000 Übergaben, 4100–4200 Rebuys, über 600 Ruhepunkte. Keine Lua-Fehler,
Knöpfe immer regelkonform, Hole-Cards nie an Fremde, ohne verlorenen Dealer stimmt die Summe aller
Chips an jedem Ruhepunkt.

Nach einem verlorenen Dealer (Übernahme oder ganz verlorener Tisch) weichen an 15–17 % der
Ruhepunkte gespeicherte Stände ab (0.3.2: 25 %; im Fuzz verschwindet der Dealer etwa alle 9 Hände). Meist ist es ein Rebuy, den der verschwundene Dealer
gebucht, aber nicht mehr verteilt hatte (−1000: der Spieler hat 0 und kauft neu ein). Sonst ist es
das Ergebnis einer Hand, das nur ein Teil der Spieler noch gesehen hat, bevor der Tisch ganz verloren
ging. Ohne feste Instanz ist eine Einigung über ein verlustbehaftetes Netz grundsätzlich nicht
erreichbar. Der Tisch, der weiterläuft, ist in sich immer konsistent, und Rückkehrer sitzen mit
dessen Stand.

## 4. Übungstisch gegen die KI (0.4.0)

Wunsch des Owners: allein im Hauptmenü wählen und 1 gegen 1 gegen eine KI spielen.

- **Start:** Das Fenster zeigt ohne Tisch zwei Wege: oben „Gegen die KI üben (1 gegen 1)“ mit drei
  Knöpfen (Leicht, Mittel, Schwer) und den Übungschips, darunter „Mit der Gruppe spielen“ (offene Tische,
  Online-Liste, „Tisch eröffnen“). Funktioniert ohne Questbond. `/poker ki leicht|mittel|schwer`.
- **Technik:** Ein lokaler Tisch in `Game.lua` (`G.practice`): ich bin der Dealer, dieselbe Engine,
  dieselben Regeln und dieselbe Oberfläche; `sendState`, Ergebnisse, Karten und Einladungen gehen nicht
  ins Netz (Test: null Addon-Nachrichten). Chips in `TavernHoldemDB.aiChips`, die KI kauft bei 0 für
  1000 nach.
- **KI (`AI.lua`), ehrlich:** `AI.View` gibt ihr nur die eigenen Karten, das Board und öffentliche
  Beträge (Test: keine anderen Felder, nie die Karten des Spielers). Starthände nach den Chen-Punkten
  (eine einfache Punktetabelle), Equity per Monte-Carlo (schneller 7-Karten-Bewerter, gleich
  `Engine.Evaluate` geprüft an 60.000 Händen), Mittel und Schwer gegen die Hände, die zu den Einsätzen
  des Gegners passen (nach Erhöhung preflop genug Chen-Punkte, nach einem Einsatz ab ⅓ Pot meist eine
  gemachte Hand), Pot-Odds, Wert-Einsätze nach Stärke, gelegentlich Bluff/Semi-Bluff. Leicht: Equity
  verrauscht, ruft viel, erhöht selten.
- **Kein Ruckeln:** 80/200/400 Stichproben je Entscheidung, 25 pro 0,05 s Takt während der Denkzeit
  von 1–2 s (zufällig).
- **Messung** (3000 Hände, zwei Seeds, bb/100): gegen einen Zufallsspieler Leicht ~+1000, Mittel
  ~+750, Schwer ~+650 (der Zufallsspieler erhöht mit allem, das bestraft die Spannen-Annahme); Schwer
  gegen Mittel +50 bis +120, Schwer gegen Leicht meist positiv (−16 bis +155; Heads-up streut etwa
  ±100 bb/100 auf 3000 Hände).
- **Tests:** `tests/test_ai.lua` (10.000 Hände gegen den Zufallsspieler und 10.000 KI gegen KI: nur
  legale Aktionen, Chips erhalten, jede Hand endet; Schwer schlägt den Zufallsspieler mit ≥ 300 bb/100),
  `tests/test_practice.lua` (ganzer Client: Startbereich, kein Netz, Denkzeit, Übungschips getrennt,
  Aufstehen). Beide laufen bei jedem Push und vor jedem Release.

## Nutzungsbedingungen

Jede Änderung wird vor dem Release gegen die Prüfliste in [COMPLIANCE.md](../COMPLIANCE.md) geprüft
(Blizzard-EULA, UI Add-On Development Policy, Forever-Einschränkungen). Im Zweifel nicht bauen,
sondern den Owner fragen.
