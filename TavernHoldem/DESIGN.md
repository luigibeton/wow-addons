# Tavern Hold'em – Design-Notizen

Stand 05.12.2026, Version 0.3.0 (Tisch neu gestaltet, Ton beim Zug). Protokoll und Technik: `README.md`.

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
