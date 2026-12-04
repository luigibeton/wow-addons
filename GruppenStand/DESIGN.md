# GruppenStand – Design

Stand 04.12.2026, Version 0.1.0 (LP1). Ziel: Freunde, die nicht immer gleichzeitig spielen,
sehen, wer welche Quest schon hat, wo der andere steht, was man aufholen muss und was man
gemeinsam nachholen kann. Optional mit Questie.

## 1. Recherche (Phase A)

### 1.1 Client und Interface-Version
- Installiert auf dem PC: `D:\Gaming\World of Warcraft\_forever_`, `.build.info` meldet Produkt
  `wowf`, Version `1.60.1.71139`. Die vorhandenen Addons (TankList, Questie_Forever.toc,
  QuestieDB_Forever.toc) tragen `## Interface: 16001`. GruppenStand nutzt dieselbe Nummer.
- Forever erbt die Addon-Einschränkungen von Midnight (12.0): *secret values* (`issecretvalue`),
  SavedVariables dürfen keine Secrets enthalten (werden zu nil), im Instanzkampf werden
  Chat-Nachrichten zu Secrets. TankList behandelt das mit `open(v) = v ~= nil and not issecretvalue(v)`;
  GruppenStand übernimmt das Muster für alle Werte aus der Client-API und für eingehende
  Addon-Nachrichten.
  Quellen: [Patch 12.0.0 API changes](https://warcraft.wiki.gg/wiki/Patch_12.0.0/API_changes/notes),
  [WoW Forever Addon Restrictions (Fan-Seite)](https://wowforevertierlist.com/addons/restrictions).

### 1.2 Erledigte Quests, Questlog, Ort, Level
| Zweck | API | Bemerkung |
|---|---|---|
| alle erledigten Quests | `C_QuestLog.GetAllCompletedQuestIDs()` | sortierte ID-Liste; enthält auch versteckte Hilfsquests ohne Namen. Ersetzt `GetQuestsCompleted()` (9.0.1). Questie für Forever nutzt genau diese Funktion (`QuestieCompat.GetQuestsCompleted`). |
| einzelne Quest | `C_QuestLog.IsQuestFlaggedCompleted(id)` | für Stichproben, hier nicht nötig |
| Questlog | `C_QuestLog.GetNumQuestLogEntries()`, `C_QuestLog.GetInfo(i).questID` | Rückfall `GetQuestLogTitle` |
| Questname | `C_QuestLog.GetTitleForQuestID(id)` | kann leer sein, bis der Server Daten liefert: `C_QuestLog.RequestLoadQuestByID(id)` → Ereignis `QUEST_DATA_LOAD_RESULT` |
| Ort | `C_Map.GetBestMapForUnit("player")` (uiMapID), Name über `C_Map.GetMapInfo(id).name` | Questie-Zonen sind Area-IDs: Name über `C_Map.GetAreaInfo(areaID)` (so macht es Questies zoneDB) |
| Level, Volk, Klasse, Fraktion | `UnitLevel`, `UnitRace` (3. Wert raceID), `UnitClass` (3. Wert classID), `UnitFactionGroup` | lokalisierte Klassennamen: `C_CreatureInfo.GetClassInfo(classID)` |

Quellen: [GetAllCompletedQuestIDs](https://warcraft.wiki.gg/wiki/API_C_QuestLog.GetAllCompletedQuestIDs),
[GetTitleForQuestID](https://warcraft.wiki.gg/wiki/API:C_QuestLog.GetTitleForQuestID),
[RequestLoadQuestByID](https://warcraft.wiki.gg/wiki/API_C_QuestLog.RequestLoadQuestByID),
[IsQuestFlaggedCompleted](https://warcraft.wiki.gg/wiki/API_C_QuestLog.IsQuestFlaggedCompleted),
Questie-Quelltext auf dem PC (`Questie\Modules\QuestieCompat.lua`, `Database\Zones\zoneDB.lua`).

### 1.3 Addon-Nachrichten, Grenzen, Drosselung
- `C_ChatInfo.RegisterAddonMessagePrefix(prefix)`, Präfix höchstens 16 Zeichen;
  `C_ChatInfo.SendAddonMessage(prefix, text, chatType, target)`, Nachricht höchstens 255 Byte.
- Drosselung je Präfix serverseitig: Vorrat von 10 Nachrichten, füllt sich mit 1 pro Sekunde auf.
  Rückgabe `Enum.SendAddonMessageResult` (0 = Success, 3 = AddonMessageThrottle, außerdem
  AddOnMessageLockdown). Erfolg heißt nur „angenommen“.
- Midnight/Forever: Während Instanz-Bosskampf, laufendem M+ oder PvP-Match dürfen Addons
  keine Nachrichten an andere Spieler senden; seit 12.0.5 auch keine Chat-Kanal-Aufrufe.
  Abfrage: `C_ChatInfo.InChatMessagingLockdown()`, Ereignis `ADDON_RESTRICTION_STATE_CHANGED`.
  Laut Community sind Whisper außerhalb von Instanzen nicht von der Präfix-Drosselung betroffen,
  und Trial-/Veteranen-Konten können auf Forever gar keine Addon-Nachrichten senden
  (beides unbestätigt, im Spiel prüfen).
- ChatThrottleLib (Standard CPS 800 Byte/s, Burst 4000 Byte) verteilt Bandbreite zwischen Addons.
  Wir brauchen sie nicht zwingend: unsere eigene Warteschlange hält Burst 8 und 1 Nachricht pro
  Sekunde, also unter der Serverregel, und wertet das Throttle-Ergebnis aus.
Quellen: [SendAddonMessage](https://warcraft.wiki.gg/wiki/API:C_ChatInfo.SendAddonMessage),
[SendAddonMessageLogged (Ergebnis-Enum)](https://warcraft.wiki.gg/wiki/API_C_ChatInfo.SendAddonMessageLogged),
[RegisterAddonMessagePrefix](https://warcraft.wiki.gg/wiki/API:C_ChatInfo.RegisterAddonMessagePrefix),
[bff-wow Issue #2: Addon-Kommunikation unter Midnight/Forever](https://github.com/Shtian/bff-wow/issues/2),
[ChatThrottleLib](https://www.wowace.com/projects/chatthrottlelib),
[CTL-Werte im WowAce-Tracker](https://www.wowace.com/projects/chatthrottlelib/issues/4).

### 1.4 Questie für Forever
- Installiert: Questie 12.17.1 mit `Questie_Forever.toc` (Interface 16001) und die getrennte
  Bibliothek **QuestieDB** 1.1.9 (`QuestieDB_Forever.toc`, Contract-Version 5, Daten „Forever“,
  Regeln „Classic“).
- QuestieDB veröffentlicht `_G.LibQuestieDB` und die Kurzform `_G.QuestDB` mit Feldfunktionen:
  `QuestDB.name(id)`, `questLevel`, `requiredLevel`, `requiredRaces` (Bitmaske, Bit = 2^(raceID-1),
  0 = alle), `requiredClasses` (Bit = 2^(classID-1)), `preQuestGroup` (alle nötig),
  `preQuestSingle` (eine nötig), `exclusiveTo` (Entweder-oder), `breadcrumbForQuestId`,
  `zoneOrSort` (positiv Area-ID, negativ Kategorie), `startedBy`, `GetAllIds()`, `Exists(id)`.
  Versionsprüfung: `LibQuestieDB.RequireContract(5)`.
- **Lokalisierung:** QuestieDB enthält Übersetzungen (u. a. deDE) für Questnamen und Ziele und
  legt sie beim Laden als Overlay über `QuestDB.name`. Questies eigene Liste ausgeblendeter
  Quests liegt in `QuestieLoader._modules.QuestieCorrections.hiddenQuests`.
- Quelle: Quelltext auf dem PC (`QuestieDB\src\api.lua`, `Types\Quest.t.lua`,
  `src\l10n\overlay.lua`, `src\corrections\enum\expansions.lua`).

### 1.5 Ähnliche Lösungen als Muster
- **Questie selbst** hat ein Party-Sync (QuestieComms) über AceComm/ChatThrottleLib: es teilt
  aktuelle Questlogs in der Gruppe, nicht die Historie, und nur gleichzeitig online.
- **Gilden-Sync-Addons** (Rezept- oder Notiz-Sync) arbeiten üblicherweise mit Versions-Digests
  und Nachfordern: erst „was hast du?“, dann nur die fehlenden Teile. Einzelne Addons habe ich
  nicht im Quelltext geprüft; das Muster übernehmen wir, nur ohne Gilde.
- **WeakAuras Companion** zeigt das Muster einer optionalen Desktop-App: sie liest/schreibt
  SavedVariables-Dateien außerhalb des Spiels und tauscht Daten über das Netz aus. Für
  GruppenStand wäre das die Lösung für „Stand sehen, ohne dass beide gleichzeitig online sind“
  über einen Server (siehe offene Punkte). LP1 kommt ohne aus.

## 2. Owner-Vorgaben (04.12.)
1. **Kein Gildenkanal.** Die Gruppe ist eine ausdrückliche Liste von Charakteren
   (`Name-Realm`), die jeder selbst pflegt (`/gs add`, `/gs remove`, im Fenster sichtbar und
   bearbeitbar).
2. **Sync nur per Addon-Whisper** an die Charaktere der Liste. Kein öffentlicher Kanal. Ein
   privater Kanal mit Passwort wäre möglich, bringt aber gegenüber Whisper nichts, solange die
   Gruppe klein ist, und fällt unter die Kanal-Sperre von 12.0.5 – daher weggelassen.
3. **Gossip nur innerhalb der Liste:** gespeichert, weitergereicht und angezeigt werden nur Stände
   von Charakteren auf der eigenen Liste. Nachrichten von Fremden werden verworfen.
4. **Sprache des Spiels:** Addon-Texte als Locale-Tabellen (enUS als Rückfall, deDE vollständig).
   Quest-, Zonen- und Klassennamen kommen immer aus der Client-API in Spielsprache
   (GetTitleForQuestID, dann QuestieDB-Overlay, sonst Serverabfrage mit Cache). Übertragen werden
   **nur IDs**, nie Texte; damit passen deutsche und englische Clients zusammen.

## 3. Architektur

| Datei | Inhalt |
|---|---|
| `Core.lua` | reine Logik ohne WoW-API: Kodierung, Hash, Diff/Delta, Historie, Gossip-Vergleich, Nachrichtenformat, Zerlegen in Stücke, Catch-up-Klassifikation |
| `Quests.lua` | Client-Daten (erledigt, Log, Ort, Level), lokalisierte Namen, QuestieDB-Anbindung, Zonenindex |
| `Comm.lua` | Warteschlange und Drosselung, Whisper, Offline-Erkennung, Protokoll |
| `Main.lua` | SavedVariables, Gruppenliste, Ereignisse, Gossip-Takt, Slash-Befehle |
| `UI.lua` | Fenster |
| `Locales.lua` | Texte enUS/deDE |

### 3.1 Datenmodell (`GruppenStandDB`, kontoweit)
```
members = { ["Bert-Realm"] = true, ... }      -- meine Liste (ich selbst implizit dabei)
chars   = { ["Name-Realm"] = state }           -- nur Listenmitglieder + ich
seen    = { ["Name-Realm"] = Unixzeit }        -- zuletzt direkt gehört
names   = { deDE = { [questID] = "Name" } }    -- Namens-Cache je Sprache
state   = { v = Version, h = Hash, t = Zeit, lvl, map (uiMapID), race, class, fac,
            q = erledigte Quests (Bereichsliste), log = Questlog (Bereichsliste),
            hist = { {f = von, t = bis, a = hinzu, r = weg}, ... } }  -- max. 30
```
**Bereichsliste:** sortierte IDs als Läufe, je Lauf `Lücke[:Länge-1]` in Basis 36, getrennt
durch `.`. Beispiel {1,2,3,10} → `0:2.6`. 500 aufeinanderfolgende IDs brauchen < 10 Zeichen.

**Version:** nur der Besitzer erhöht sie, und nur wenn sich der Hash über Quests, Log, Level,
Ort, Volk, Klasse, Fraktion ändert. Hält ein Freund eine höhere Version „von mir“ (z. B. nach
verlorenen SavedVariables), springe ich darüber (`BumpPast`).

### 3.2 Protokoll (Präfix `GrpStand1`, nur `WHISPER`)
| Nachricht | Bedeutung |
|---|---|
| `H flag digest` | Hallo/Digest: `Name-Realm,Version,Hash;…` für alle meine Listenmitglieder (ohne Daten: Version 0) |
| `R char version` | „schick mir char ab dieser Version“ (0 = vollständig) |
| `S char v h meta… q` | vollständiger Stand |
| `D char basis v h meta… hinzu weg` | Delta von Basis- auf neue Version |

Ablauf: Wer einen Digest bekommt, vergleicht (`CompareDigest`): Ist der Absender neuer, fordert
er nach (`R`); ist er selbst neuer, schickt er Delta oder Vollstand. Ein einziger Digest reicht
also für beide Richtungen. Deltas werden aus der Historie zusammengesetzt – auch für Stände,
die man nur weiterreicht: A hat C@1, B hat C@3 → B schickt A das Delta 1→3. Reicht die Historie
nicht zurück oder stimmt der Ziel-Hash nach dem Anwenden nicht, gibt es den Vollstand.
Zeichen, die im Digest des Partners fehlen, stehen nicht auf dessen Liste und werden ihm nie
geschickt. Lange Nachrichten werden in Stücke `id:i:n|…` zu höchstens 230 Byte Nutzlast zerlegt.

**Takt:** Digest an alle vermutlich erreichbaren Listenmitglieder beim Login (nach 8 s), alle
120 s, 10 s nach eigener Änderung, 20 s nach neu gelernten Ständen (Weitergabe), 5 s nach
Gruppenänderungen.

**Online-Erkennung und Offline-Whisper:** Gruppe (`UnitIsConnected`) oder Freundesliste
(`C_FriendList.GetFriendInfo`) wenn möglich, sonst einfach anwhispern. Der Server antwortet bei
Offline-Zielen mit der Systemmeldung `ERR_CHAT_PLAYER_NOT_FOUND_S`. Ein Filter auf
`CHAT_MSG_SYSTEM` blendet genau diese Meldung aus, wenn wir den Namen in den letzten 15 s
angewhispert haben, markiert ihn 5 min als offline und leert seine Warteschlange.

**Sperre:** Meldet `InChatMessagingLockdown()` eine Sperre (Bosskampf, M+, PvP), pausiert die
Warteschlange; danach geht es weiter.

**Größenordnung:** Ein Charakter mit ~1000 verstreuten Quests ≈ 3–4 KB ≈ 15–18 Stücke ≈ 15–20 s
beim ersten Abgleich. Danach nur Deltas (eine Quest = 1 Stück).

### 3.3 Catch-up und falsche Differenzen
- **„X hat, ich nicht“** = Quests(X) \ Quests(ich), aber ohne Quests, die ich nie machen kann
  (Volk/Fraktion per `requiredRaces`, Klasse per `requiredClasses`) und ohne Entweder-oder-Quests,
  deren Alternative ich schon habe (`exclusiveTo`, Breadcrumb zu erledigter Quest). Ausgeblendete
  werden gezählt und unten genannt.
- **„Ich habe, X nicht“** = dasselbe aus Sicht von X.
- **„Gemeinsam“** (nur mit QuestieDB): keiner hat sie, beide können sie jetzt annehmen (Level mit
  1 Stufe Toleranz, Volk, Klasse, Vorquests `preQuestGroup`/`preQuestSingle`, keine
  Entweder-oder-Sperre), Questlevel nicht mehr als 6 unter dem niedrigeren Charakter, Quest hat
  einen Startpunkt und ist in Questie nicht ausgeblendet.
- **„Questlog“**: was beide gerade im Log haben; Markierung „in beiden Questlogs“ heißt: jetzt
  zusammen machen.
- Gruppierung je Zone (Questie-`zoneOrSort`), die aktuelle Zone des Freundes und die eigene
  zuerst. Ohne Questie: nur IDs und Namen aus dem Client, eine Gruppe „Unbekannte Zone“.
- Versteckte Hilfsquests ohne Namen werden nicht gelistet, nur gezählt.

## 4. Tests
- `lua tests/test_core.lua` (Lua 5.5 und LuaJIT): 20 Tests für Kodierung, Delta, Historie,
  Weitergabe über einen dritten Knoten, Digest-Vergleich, Stückelung, Catch-up-Filter.
- `lua tests/test_sim.lua`: lädt das ganze Addon in drei nachgebaute Clients plus einen Fremden
  mit Whisper-Bus: Sync A↔B, B lernt C, A bekommt C über B, Delta statt Vollstand, Fremde
  verworfen, Offline-Meldung ausgeblendet, Fenster öffnet ohne Fehler, Sprache deDE/enUS.
- Syntax: `luac -p` und `luajit -bl` für alle Dateien.

## 5. Offene Punkte
- Im Spiel prüfen: Whisper-Drosselung (exakte Grenzen), Sperrzustände, ob Trial-/Veteranen-Konten
  senden können, ob die Offline-Systemmeldung auf Forever genau so lautet.
- Kompression (`C_EncodingUtil`, Deflate + Base64) würde große Erstabgleiche etwa halbieren.
- Stand sehen, ohne je gleichzeitig online zu sein, geht nur über einen Dritten (Weitergabe)
  oder eine Companion-App nach WeakAuras-Muster.
- Quest-Hyperlinks und Questie-Kartenpins aus der Liste heraus; Questie-Kategorienamen für
  negative `zoneOrSort` (Klassen-, Berufsquests) statt „Sonstige“.
- Battle.net-Freunde auf anderen Charakteren sind nicht abgedeckt (bewusst: nur die Liste).
