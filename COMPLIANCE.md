# Nutzungsbedingungen (ToS-Prüfung)

Vorgabe des Owners (05.12.2026): Jede Änderung wird darauf geprüft, ob sie mit den Blizzard-Regeln
vereinbar ist. Diese Datei ist die Prüfliste dafür. Sie ist keine Rechtsberatung. Blizzard
entscheidet allein, was erlaubt ist („at its sole discretion“). Im Zweifel gilt: nicht bauen und den
Owner fragen.

Stand der Recherche: 05.12.2026.

## Quellen

| Kürzel | Dokument | Stand |
| --- | --- | --- |
| **AOP** | [UI Add-On Development Policy](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534) (Blizzard-Forum) | 2009, im Forum neu eingestellt am 19.11.2018 |
| **EULA** | [Blizzard End User License Agreement](https://www.blizzard.com/en-us/legal/2c72a35c-bf1b-4ae6-99ec-80624e1b429c), Abschnitt 1.C „License Limitations“ | „Last revised March 21, 2024“ |
| **TSA** | [Blizzard Termination of Service Agreement](https://www.blizzard.com/en-us/legal/b8a1574a-8137-44ad-acf0-11c92e90b26f) (Liste der „serious violations“) | 03.02.2016, älter als die EULA |
| **MID** | [Combat Philosophy and Addon Disarmament in Midnight](https://news.blizzard.com/en-us/article/24246290/combat-philosophy-and-addon-disarmament-in-midnight) (Blizzard News), dazu [Patch 12.0.0 API changes](https://warcraft.wiki.gg/wiki/Patch_12.0.0/API_changes/notes) | 2025/2026 |
| **FOR** | Forever übernimmt die Addon-Einschränkungen von Midnight: [GamesRadar](https://www.gamesradar.com/games/world-of-warcraft/world-of-warcraft-forever-takes-page-out-of-retails-book-as-blizzard-confirms-access-to-add-ons-will-be-restricted-in-the-throwback-mmo/), [Kami-labs](https://kami-labs.fr/en/wow-classic/wow-forever-addons-restreints-comme-sur-midnight/) | 2026, nur Presseberichte |
| **MSG** | [C_ChatInfo.SendAddonMessage](https://warcraft.wiki.gg/wiki/API:C_ChatInfo.SendAddonMessage) (Drosselung: Vorrat 10, dann 1/s je Präfix) | Community-Wiki |

Wichtige Wortlaute (gekürzt):
- AOP 1–8: „Add-ons must be free of charge.“, „Add-on code must be completely visible.“, „must not
  negatively impact World of Warcraft realms or other players“ (Beispiele: „excessive use of the chat
  system, unnecessary loading from the hard disk, and slow frame rates“), „may not include
  advertisements“, „may not solicit donations“ (Spendenhinweise nur auf der Download-Seite, nie im
  Spiel), „must not contain offensive or objectionable material“, „must abide by World of Warcraft
  ToU and EULA“, Blizzard darf Addon-Funktionen jederzeit abschalten.
- EULA 1.C.2: verboten sind cheats, bots („automated control of a Game“), hacks und „any code
  and/or software, not expressly authorized by Blizzard, that can be used in connection with the
  Platform … which changes and/or facilitates the gameplay“.
- EULA 1.C.3 (v): verboten ist „organizing, promoting, facilitating, or participating in any event
  involving wagering on the outcome … of Blizzard's Games“, „whether or not such conduct constitutes
  gambling“. Dazu (ii)/(iii): Gold/Items für Verkauf außerhalb des Spiels sammeln, Dienste gegen Bezahlung.
- EULA 1.C.6: verboten ist „any unauthorized process or software that intercepts, collects, reads,
  or ‚mines‘ information“ aus dem Spiel.
- TSA: „Modifying … any files that are a part of a Game installation“, „third-party software that
  intercepts, ‚mines‘, or otherwise collects information“, „Buying or selling for ‚real‘ money …
  gold … or any other virtual items“.

Die EULA erwähnt UI-Addons nicht ausdrücklich. Die Erlaubnis für Addons ergibt sich nur aus der AOP
und aus der Praxis (Blizzard liefert die Addon-Schnittstelle selbst aus).

## Prüfliste vor jedem Release und jedem neuen Feature

Jeden Punkt mit Ja/Nein beantworten. Ein „Nein“ (oder „unklar“) stoppt das Release, bis der Owner
entschieden hat.

1. **Kostenlos, keine Werbung, keine Spendenbitte im Spiel.** Kein Bezahl-Feature, kein Link, kein
   „Unterstütze uns“-Text in Addon-Fenstern, Chatzeilen, Tooltips oder TOC. (AOP 1, 4, 5)
2. **Code offen und lesbar.** Kein minifizierter oder verschleierter Lua-Code, kein `loadstring` mit
   nachgeladenem Code. Erzeugte Daten (z. B. `QuestbondData/Data.lua`) sind Daten, kein Code. (AOP 2)
3. **Keine Automatisierung.** Jede Aktion im Spiel geht auf einen Klick oder getippten Befehl
   zurück (Hardware-Ereignis). Keine simulierten Tastendrücke, kein automatisches `/reload`, kein
   Bewegen, Zielen, Zaubern, Handeln, Post oder Kauf durch Addon oder Launcher. (EULA 1.C.2.b)
4. **Nur die offizielle Addon-API.** Kein Lesen von Spielspeicher, kein Netzwerkmitschnitt, kein
   Bildschirm-/Pixel-Auslesen, keine Brücke an der Sandbox vorbei. Secret Values (Midnight/Forever)
   werden respektiert, nie umgangen. (EULA 1.C.2.c/d, 1.C.6, TSA, MID, FOR)
5. **Kein Kampfvorteil über die Standard-UI hinaus.** Combat-Addons zeigen nur, was die API unter
   Midnight/Forever ohnehin freigibt. (MID, FOR)
6. **Nachrichten gedrosselt.** Addon-Nachrichten nur über `SendAddonMessage` mit eigener
   Warteschlange unter der Serverdrosselung, Throttle- und Lockdown-Ergebnis ausgewertet, keine
   sichtbaren Chatnachrichten im Namen des Spielers, keine Nachrichten an Fremde. (AOP 3, MSG)
7. **Keine Performance-Schäden.** Kein Arbeiten in `OnUpdate` ohne Takt, keine großen Tabellen pro
   Frame, keine unnötigen Dateizugriffe. (AOP 3)
8. **Kein Echtgeld, kein Gold, keine Wetten.** Nichts, was einen Wert außerhalb des Addons hat, wird
   gesetzt, übertragen oder verrechnet. Spielchips bleiben wertlos (kein Tausch, keine Rangliste mit
   Preisen). (EULA 1.C.3, TSA)
9. **Launcher außerhalb des Spiels** liest nur SavedVariables und schreibt nur in eigene
   Addon-Ordner unter `Interface/AddOns` und eigene Dateien. Keine Spieldateien ändern, nie
   `Wow.exe` starten, beenden oder ansprechen. (TSA „Modifying … files that are a part of a Game
   installation“, EULA 1.C.6)
10. **Inhalt im Rahmen der Altersfreigabe von WoW**, keine fremden geschützten Grafiken oder Marken
    als eigene ausgeben. (AOP 6)
11. **Datenschutz der Freunde.** Hochgeladen wird nur der eigene Stand, verschlüsselt mit dem
    Gruppencode; keine Daten Fremder.

## Stand je Addon (05.12.2026)

Legende: **konform** = nach heutigem Wissen erlaubt; **prüfen** = vermutlich erlaubt, aber
Wortlaut nicht eindeutig; **Risiko** = konkreter Verstoß oder naheliegender Verstoß.

| Teil | Stand | Begründung |
| --- | --- | --- |
| **Questbond** (Addon) | konform | Kostenlos, MIT, offener Code, keine Werbung. Nur Whisper-Addon-Nachrichten an selbst eingetragene Freunde, eigene Drosselung (Vorrat 8, 1/s) unter der Servergrenze, wertet Throttle/Lockdown aus (`Questbond/Comm.lua`). Daten nur aus der offiziellen Quest-API. Neu laden nur per Klick oder `/qb reload`, nie im Kampf (`Questbond/Main.lua`). Bildschirm-Auslesen wurde bewusst verworfen (`Questbond/DESIGN.md` Abschnitt 12.1). |
| **TankList** | konform | 1.4.0: Prüfliste 1–11 geprüft, alle Ja für diese Änderung (6, 8, 9 und 11 ohne betroffene Funktion). Der Balken und das Symbol visualisieren lesbare Bedrohungswerte aus der offiziellen API. Geheime oder fehlende Werte ergeben keinen errechneten Vorsprung. Nur lesbare Namen werden für das Kürzen gemessen. Geheime Namen gehen unverändert an die Anzeige. Rot erfordert einen lesbaren Nachweis aus der eigenen Gruppe. Gezeichnet mit WoW-Texturen im bestehenden 150-ms-Takt. Manuelle Fenstergröße nur durch Benutzereingabe außerhalb des Kampfes, beim Ziehen auf 30 Aktualisierungen pro Sekunde begrenzt und lokal gespeichert. Der Hintergrund folgt sichtbaren Zeilen im bestehenden Zeichentakt. Im Kampf bleibt der sichere Zielrahmen dabei unverändert. Bei jedem Patch neu prüfen (MID, FOR). |
| **Tavern Hold'em** | prüfen | Nur Spielchips in den SavedVariables, kein Gold, kein Echtgeld, kostenloses Nachkaufen (`/poker rebuy`), keine Rangliste. EULA 1.C.3 (v) verbietet Wetten auf den Ausgang „of Blizzard's Games“ auch ohne Echtgeld. Ein Pokerspiel im Addon ist kein Ereignis eines Blizzard-Spiels, die Chips haben keinen Wert; nach heutigem Wortlaut also kein Verstoß. Unklar: (a) ob Blizzard simuliertes Glücksspiel unter AOP 6 (Altersfreigabe) anders sieht, (b) wenn Spieler privat Gold auf Chipstände setzen, wäre das ihr Verstoß; das Addon darf das nie erleichtern (kein Gold-Feld, kein Handel, keine Auszahlung). Nachrichten über `PARTY`/`RAID`/`WHISPER` mit Byte-Drosselung (`TavernHoldem/Net.lua`). |
| **Questbond Launcher** (`Companion/`) | prüfen | Liest SavedVariables (vom Addon selbst geschrieben) und schreibt `QuestbondData/Data.lua` sowie die Addon-Ordner unter `Interface/AddOns`. Ändert keine Spieldateien, liest keinen Spielspeicher, startet oder steuert WoW nicht, beendet nur eigene alte Apps (`KillOldApps`). Gleiches Muster wie WeakAuras Companion, Raider.IO-Client, CurseForge. Unklar: EULA 1.C.2.d und 1.C.6 verbieten „nicht ausdrücklich erlaubte“ Software, die Informationen „reads“ bzw. Gameplay „facilitates“. Blizzard hat solche Companion-Apps nie ausdrücklich erlaubt, duldet sie aber seit Jahren. Deshalb „prüfen“, nicht „konform“. |

## Offene Punkte

- Eine eigene Forever-Regelseite von Blizzard gibt es (Stand 05.12.2026) nicht; die Angaben zu
  Forever stammen aus Presseberichten (FOR). Sobald Blizzard eine veröffentlicht, hier eintragen.
- Die AOP ist alt (2009). Sie gilt laut Blizzard-Forum weiter, ein neueres Dokument wurde nicht gefunden.
- Die TSA ist von 2016; maßgeblich ist die EULA von 2024.
