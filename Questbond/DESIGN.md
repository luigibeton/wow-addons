# Questbond – Design

Stand 05.12.2026, Version 0.9.2 (nur wer weiter ist zählt, Startort, „In Questie öffnen“ repariert, /qb debug, Abschnitt 20); 0.9.1 (Abschnitte und Punkte statt Wörtern, Abschnitt 18); 0.9.0 (alle drei eigenen Stände, Log der Freunde, Abschnitt 17); 0.8.1 (Liste „Nachzügler“, Markierung „Nur du“ / „2 voraus“, Abschnitt 16); 0.8.0 (mindestens einer als Standard, Zonen-Startseite, Minimap-Knopf, Sprache, Abschnitt 16); 0.7.1 (Tracker wieder schlicht, Abschnitt 15); 0.7.0 Abgabeort (Abschnitt 13); 0.5.0 Zonen-Tracker (Abschnitt 8); 0.4.0: umbenannt von GruppenStand in **Hearthbound** (App: **Hearthbound Companion**), siehe Abschnitt 7. Vorher: 0.2.0 Begleit-App (Phase C), App 0.3.0 Infobereich, Addon 0.3.0 / App 0.3.1 Forever-Namen. Ziel: Freunde, die nicht immer gleichzeitig spielen,
sehen, wer welche Quest schon hat, wo der andere steht, was man aufholen muss und was man
gemeinsam nachholen kann. Optional mit Questie.

## 1. Recherche (Phase A)

### 1.1 Client und Interface-Version
- Installiert auf dem PC: `D:\Gaming\World of Warcraft\_forever_`, `.build.info` meldet Produkt
  `wowf`, Version `1.60.1.71139`. Die vorhandenen Addons (TankList, Questie_Forever.toc,
  QuestieDB_Forever.toc) tragen `## Interface: 16001`. Hearthbound nutzt dieselbe Nummer.
- Forever erbt die Addon-Einschränkungen von Midnight (12.0): *secret values* (`issecretvalue`),
  SavedVariables dürfen keine Secrets enthalten (werden zu nil), im Instanzkampf werden
  Chat-Nachrichten zu Secrets. TankList behandelt das mit `open(v) = v ~= nil and not issecretvalue(v)`;
  Hearthbound übernimmt das Muster für alle Werte aus der Client-API und für eingehende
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
  Hearthbound wäre das die Lösung für „Stand sehen, ohne dass beide gleichzeitig online sind“
  über einen Server (siehe offene Punkte). LP1 kommt ohne aus.

### 1.6 Namen auf WoW Forever (Vorname Nachname)
Jeder Forever-Charakter hat Vor- und Nachnamen (je 2–12 Buchstaben, keine Bindestriche, keine
Leerzeichen innerhalb eines Teils; die Kombination ist in der Region eindeutig, der Vorname
allein nicht). Auf Live-Realms gilt laut übereinstimmenden Berichten von Addon-Autoren:

| API / Ort | Retail | WoW Forever (live) |
|---|---|---|
| `GetRealmName()`, `GetNormalizedRealmName()` | Realm | `""` (`GetRealmID()` = 0) |
| `UnitName("player")`, `UnitFullName("player")` | Name (, Realm) | `"Luigi", "Beton"` – Nachname an Stelle des Realms |
| `GetUnitName("player", true)` | Name | `"Luigi Beton"` |
| Absender in `CHAT_MSG_ADDON` | `Name-Realm` | `"Luigi Beton"` (Leerzeichen, kein Realm) |
| Whisper-Ziel | `Name` / `Name-Realm` | `"Luigi Beton"` erreicht den Charakter |
| `UnitGUID("player")` | `Player-<Server>-…` | `Player-6941-…` (einziger realm-ähnlicher Wert) |
| WTF-Ordner | `<Realm>/<Name>` | `93/Luigi-Beton` (Zahl, Bindestrich) |

In der Beta lieferte der Client noch einen Realm (z. B. `ClassicBetaPvE2`), der Absender kam
trotzdem ohne Realm. Quellen: [Warcraft Tavern: Namensregeln](https://www.warcrafttavern.com/forever/guides/names/),
[Lore Forever: Namensregeln](https://loreforeverwow.com/guides/wow-forever-character-name-rules),
[forever-core #999 (Realm leer, WTF `93/Hel-Io`)](https://github.com/cjber/forever-core/issues/999),
[AllTheThings #2630 (API-Tabelle)](https://github.com/ATTWoWAddon/AllTheThings/issues/2630),
[Guild-Finder-Forever #29](https://github.com/PhenomDevel/Guild-Finder-Forever/pull/29) und
[#82 (Whisper an „Phenom Shira“)](https://github.com/PhenomDevel/Guild-Finder-Forever/pull/82),
[innkeepers-ledger #75 (Absender „First Surname“)](https://github.com/jprons02/innkeepers-ledger/issues/75),
[dgks #27](https://github.com/linman0x90/dgks/pull/27), [WoWForeverRace #34](https://github.com/Offroads/WoWForeverRace/pull/34).
Befund auf dem PC des Owners (Bibi): Realm-Ordner `93`, Charakterordner `Luigi-Beton`,
`Martini-Bierpong`, `Schoten-Oliver`.

**Folge für 0.1/0.2:** `UnitName` lieferte nur „Luigi“, der Realm war leer, `NormalizeName` gab
`nil` – `ns.me` war leer und das Addon brach beim Login ab. `/gs add Luigi-Beton` speicherte
„Luigi“ mit Realm „Beton“ (Schlüssel `Luigi-Beton`), `/gs add Luigi Beton` wurde abgelehnt.

**Regel ab 0.3.0 (`Core.ParseName`, `Core.Identity`):**
- Eigene Identität: `GetUnitName("player", true)` mit Leerzeichen → Nachnamen-Client; sonst
  `UnitFullName`: ist der zweite Wert nicht der Realm, ist er der Nachname. Realm getrennt aus
  `GetNormalizedRealmName()` (Rückfall `GetRealmName()`), auf Forever `""`.
- Kanonischer Schlüssel = Form des Absenders: Forever `Luigi Beton` (bzw. `Luigi Beton-<Realm>`,
  falls ein Client doch einen Realm meldet), Retail `Name-Realm` wie bisher.
- Eingaben (`/hb add`, `/hb remove`, Absender, Systemmeldungen): der eigene Realm wird von
  hinten abgeglichen und abgetrennt (auch Realms mit Bindestrich); `Luigi-Beton`, `luigi beton`,
  `LUIGI-BETON` → `Luigi Beton`; ein Vorname allein wird abgelehnt (mehrdeutig).
- Whisper an `Core.WhisperTarget`: Schlüssel ohne eigenen Realm (`Luigi Beton`, `Bert`).
- **Migration** (SavedVariables-Schema 2, einmalig beim Login): Einträge in Liste, Ständen,
  `seen` und `own`, die nach der alten Regel gespeichert wurden, werden repariert, wo es eindeutig
  ist (`Luigi-Beton` → `Luigi Beton`), sonst entfernt (z. B. ein Vorname plus eigener Realm); jede
  Änderung der Liste steht als Chatzeile da. `/hb clear` leert Liste und fremde Stände (eigene
  Charaktere bleiben), `/hb remove` nimmt jede Schreibweise.
- App: Charakterordner werden ohne Leerzeichen/Bindestriche verglichen, `93/Luigi-Beton` passt zu
  `Luigi Beton`.

## 2. Owner-Vorgaben (04.12.)
1. **Kein Gildenkanal.** Die Gruppe ist eine ausdrückliche Liste von Charakteren
   (`Name-Realm`), die jeder selbst pflegt (`/hb add`, `/hb remove`, im Fenster sichtbar und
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

### 3.1 Datenmodell (`HearthboundDB`, kontoweit)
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

### 3.2 Protokoll (Präfix `Hearthbound1`, nur `WHISPER`)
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
- ~~Stand sehen, ohne je gleichzeitig online zu sein~~: gelöst mit der Begleit-App (Abschnitt 6).
- Quest-Hyperlinks und Questie-Kartenpins aus der Liste heraus; Questie-Kategorienamen für
  negative `zoneOrSort` (Klassen-, Berufsquests) statt „Sonstige“.
- Battle.net-Freunde auf anderen Charakteren sind nicht abgedeckt (bewusst: nur die Liste).

## 6. Begleit-App (Phase C, 0.2.0)

Ziel: Freunde sehen ihre Stände auch dann, wenn sie **nie** gleichzeitig online sind. Kein Zwang:
Ohne App läuft alles wie in 0.1.0 (Whisper-Gossip). Code: `Companion/` (Server, App, E2E-Test).

### 6.1 Recherche
- **WeakAuras Companion** (Quelltext `src/libs/write-addon-data.ts`): schreibt einen eigenen
  Addon-Ordner `Interface/AddOns/WeakAurasCompanion` mit `.toc` (`## DefaultState: Enabled`,
  Interface-Nummer aus dem installierten WeakAuras-`.toc` übernommen), `data.lua` mit einer
  globalen Tabelle `WeakAurasCompanionData` und einem `init.lua`, das bei `ADDON_LOADED` die Daten
  an WeakAuras übergibt. Ordnernamen werden ohne Rücksicht auf Groß-/Kleinschreibung gesucht. Wirkt
  erst nach Login/`/reload`; beim allerersten Mal muss das Spiel neu gestartet werden, damit der
  neue Addon-Ordner erkannt wird. HearthboundData folgt genau diesem Muster (ohne init.lua:
  Hearthbound liest die globale Tabelle selbst bei `PLAYER_LOGIN`).
  Quelle: [WeakAuras-Companion auf GitHub](https://github.com/WeakAuras/WeakAuras-Companion).
- **SavedVariables:** kontoweit `WTF/Account/<KONTO>/SavedVariables/<Addon>.lua`, je Charakter
  `WTF/Account/<KONTO>/<Realm>/<Charakter>/SavedVariables/<Addon>.lua`. Hearthbound nutzt nur
  die kontoweite Datei. Der Client schreibt sie beim Ausloggen, Verbindungsabbruch, Beenden und
  `/reload` (nach `PLAYER_LOGOUT`), nicht während des Spiels; ein Absturz verliert die Sitzung.
  Quelle: [Saving variables between game sessions](https://warcraft.wiki.gg/wiki/Saving_variables_between_game_sessions).
  Forum-Berichte zur Forever-Beta über SavedVariables, die nicht wieder geladen wurden
  ([Blizzard-Forum](https://us.forums.blizzard.com/en/wow/t/2356559)), betreffen das Lesen,
  nicht das Schreiben; im Spiel beobachten.
- **Cloudflare Workers KV (Free):** 100 000 Lesevorgänge/Tag, 1 000 Schreibvorgänge/Tag (auf
  verschiedene Schlüssel), 1 Schreibvorgang/s je Schlüssel, 1 000 List/Delete pro Tag, Wert bis
  25 MiB, 1 GB Speicher. Eventuell konsistent: Lesevorgänge können bis ~60 s alt sein (cacheTtl
  Minimum seit 01/2026 30 s). Quellen: [KV-Limits](https://developers.cloudflare.com/kv/platform/limits),
  [KV-Preise](https://developers.cloudflare.com/kv/platform/pricing),
  [Wie KV funktioniert](https://developers.cloudflare.com/kv/concepts/how-kv-works/),
  [cacheTtl-Changelog](https://developers.cloudflare.com/changelog/2026-01-30-kv-reduced-minimum-cachettl/).
- **D1 (Free)** wäre stark konsistent: 5 Mio. Zeilen lesen, 100 000 schreiben pro Tag, 5 GB; seit
  01.09.2026 harte Sperre bei Überschreitung ([D1-Preise](https://developers.cloudflare.com/d1/platform/pricing/)).
  Entscheidung für **KV** (Vorgabe): eine Gruppe = ein Schlüssel, ein GET = ein Lesevorgang,
  geschrieben wird nur bei wirklich neuer Version. Folge der Eventual Consistency: Zwei Uploads
  derselben Gruppe innerhalb ~1 min können sich überschreiben; die App merkt das beim nächsten
  Abruf (Server-Version < eigene) und lädt erneut hoch (Selbstheilung, getestet).

### 6.2 Ablauf
```
WoW (Logout//reload) ─► SavedVariables/Hearthbound.lua ─► App: eigene Charaktere ─► PUT (verschlüsselt)
Server (KV) ─► App: GET alle 5 min + beim Start ─► Interface/AddOns/HearthboundData/Data.lua
WoW (nächster Login//reload) ─► Hearthbound: MergeExternal wie Gossip (nur eigene Liste)
```
- **Eigene Charaktere** = `db.own` (das Addon trägt ab 0.2.0 jeden eingeloggten Charakter ein)
  plus die Charakterordner `WTF/Account/<KONTO>/<Realm>/<Name>` als Rückfall. Gossip-Kopien von
  Freunden werden **nicht** hochgeladen. Mehrere Konten auf einem PC werden alle gelesen.
- **Data.lua:** `HearthboundData = {t = Unixzeit, chars = {["Name-Realm"] = "<S-Nachricht>"}}`,
  also genau das Vollstand-Format aus 3.2 (`Core.EncodeFull`). Das Addon prüft Hash und Version
  mit `Core.ApplyFull`, übernimmt nur Charaktere der eigenen Liste und springt bei einem neueren
  „ich“ auf dem Server darüber (`BumpPast`, z. B. nach verlorenen SavedVariables). Die Datei wird
  nur bei neuem Inhalt geschrieben (atomar über `.tmp` + Umbenennen).
- **Versionen:** Nur der Besitzer erhöht (das Addon). Der Server behält die höhere Version; ein
  PUT mit gleicher oder kleinerer Version ändert nichts und kostet keinen KV-Schreibvorgang.

### 6.3 Server `gruppenstand-sync` (Cloudflare Worker + KV `gruppenstand-sync-STATE`)
URL: **https://gruppenstand-sync.baeblade.workers.dev** (getrennt vom plaerrerlord-Relay).

| Anfrage | Antwort |
|---|---|
| `GET /g/<gid>` | `{chars: {<cid>: {v, ct, t}}, now}` |
| `PUT /g/<gid>/<cid>` Body `{v, ct}` | `{stored, v}` (v = Version jetzt auf dem Server) |
| `GET /health` | `{ok: true}` |

Grenzen: Blob ≤ 64 KB (ein Charakter mit 1000 Quests ≈ 5 KB), ≤ 40 Charaktere je Gruppe, 60
angenommene Schreibvorgänge je Gruppe und Stunde (im Datensatz gezählt), 240 PUT und 60 GET je
10 min und Gruppe (im Speicher des Workers, nach bestem Bemühen). Gruppen ohne Schreibvorgang
verfallen nach 180 Tagen (KV-TTL). Kosten bei 5 Freunden: ~1 500 Lesevorgänge/Tag (GET alle
5 min, solange die App läuft), wenige Dutzend Schreibvorgänge – weit im Free-Tier.

### 6.4 Gruppencode und Verschlüsselung
- Gruppencode: 160 Zufallsbit, `GS-XXXX-…` (8 Blöcke Crockford-Base32, Verwechslungen O/0, I/L/1
  werden toleriert). Wird einmal erzeugt und nur unter den Freunden geteilt.
- Abgeleitet mit HKDF-SHA256 (Salt `GruppenStand/sync/v1`): Gruppen-ID (URL), Schlüssel für
  Charakter-IDs (HMAC-SHA256 über den kleingeschriebenen Namen, 128 bit) und AES-256-GCM-Schlüssel.
  Zusatzdaten (AAD) `gs1|gid|cid|v` binden den Blob an Gruppe, Charakter und Version: Der Server
  kann weder lesen noch Blobs vertauschen noch Versionen fälschen, ohne dass die App sie verwirft.
- **Was der Server sieht:** zwei zufällig aussehende IDs je Eintrag, die Versionsnummer, die
  Blobgröße, Zeitpunkt und IP-Adresse der Anfragen (Cloudflare-üblich). **Nicht:** Charakter-
  namen, Realm, Quests, Level, Ort, Gruppencode.
- Wer den Gruppencode hat, sieht alle hochgeladenen Charaktere der Gruppe und könnte auch Einträge
  schreiben. Das Addon zeigt trotzdem nur Charaktere der eigenen Liste (Owner-Regel).

### 6.5 App (`Companion/app`, Go, 0.3.0)
Eine Datei: `Hearthbound.exe` (Windows, GUI-Programm ohne Konsole, `-H=windowsgui`) bzw.
`Hearthbound-mac-*` (Menüleiste). Fremdpakete: `fyne.io/systray` (Infobereich, auf Windows
ohne cgo) und `github.com/ncruces/zenity` (native Dialoge: Eingabe, Ordnerwahl, Hinweise).
- **Standard: Symbol im Infobereich** (goldenes „!“ auf dunkelblauer Scheibe, im Code gezeichnet,
  `icon.go`; als ICO mit 16/32-px-DIB, auf dem Mac als PNG). Das exe-Symbol kommt aus
  `rsrc_windows_amd64.syso` (erzeugt mit `go run github.com/akavel/rsrc@v0.10.2 -ico icon.ico -arch amd64`).
- **Kontextmenü:** Zuletzt hochgeladen / Zuletzt geholt / Freunde (Anzahl, die ersten drei Namen),
  bei Fehlern eine Fehlerzeile; Jetzt abgleichen; Gruppencode kopieren (Win32-Zwischenablage bzw.
  `pbcopy`); Gruppencode eingeben …; WoW-Ordner wählen …; Protokoll öffnen; Mit Windows starten
  (Häkchen; Mac: Bei Anmeldung starten); Beenden.
- **Erster Start:** Ohne Code fragt ein Eingabedialog nach dem Code oder „Neuen erzeugen“ (der neue
  Code wird gezeigt und gleich in die Zwischenablage kopiert). WoW-Ordner: gespeicherte
  Konfiguration → `D:\Gaming\World of Warcraft\_forever_` → Registry
  (`HKLM\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft`, InstallPath) → übliche
  Ordner auf allen Laufwerken → Ordner der exe → Ordner-Auswahldialog. Abbrechen beendet die App.
- **Autostart:** `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\Hearthbound = "<exe>"`
  (kein Admin), beim ersten Start an, im Menü abschaltbar; bei jedem Start wird der Pfad
  aufgefrischt (exe verschoben). Mac: LaunchAgent `~/Library/LaunchAgents/de.hearthbound.companion.plist`.
- **Nur eine Instanz:** benannter Mutex `Local\HearthboundCompanion` (Mac: `flock` auf
  `companion.lock`). Ein zweiter Start beendet sich still (Logzeile).
- **Log:** `companion.log` neben der Konfiguration, höchstens 1 MB, dann nach `companion.log.1`
  (eine alte Generation). Geschrieben werden Start/Ende, Uploads, neue Data.lua, Fehler und eine
  Zeile, wenn sich die Zahl eigener Charaktere oder Freunde ändert.
- Konfiguration: `%APPDATA%\Hearthbound\config.json` (bzw. `hearthbound-config.json` neben der
  exe, falls vorhanden), Feld `autostart`. Schalter: `-console` (altes Konsolenfenster mit
  Statuszeile), `-once`, `-wow`, `-code`, `-server`, `-every`, `-newcode`, `-showcode`.
- Beobachtet die SavedVariables-Dateien alle 3 s (Änderungszeit + Größe, 2 s Wartezeit), holt die
  Gruppe beim Start und alle 5 min (nach Fehlern nach 1 min).

### 6.6 Tests
- Server: `cd Companion/server && node --test test/` (6 Tests: Versionsregel, Validierung,
  Größen, Charakterzahl, Schreib- und Lese-Limit).
- App: `cd Companion/app && go test ./...` (Lua-Leser, Gruppencode, Verschlüsselung inkl.
  Vertauschen/Fremdgruppe, nachgebauter WoW-Ordner mit zwei Konten – eines ohne `db.own`, über
  den Charakterordner – und einem Freund, Gossip-Kopien werden nicht hochgeladen, Leerlauf schreibt
  nichts, Logout-Erkennung, verlorene SavedVariables, Selbstheilung nach verlorenem Schreibvorgang,
  Server sieht keine Namen; ab 0.3.0 außerdem ICO/PNG-Symbol, Log-Rotation, Einzelinstanz,
  Menütexte).
- Addon: `test_core.lua` (+3: MergeExternal), `test_sim.lua` (+6: Daten der App beim Login, Fremde
  ignoriert, `db.own`, ohne App unverändert).
- Ende-zu-Ende: `Companion/test_e2e.sh` (lokal mit `wrangler dev`) bzw.
  `SERVER=https://gruppenstand-sync.baeblade.workers.dev Companion/test_e2e.sh`: Anna spielt und
  loggt aus, Bert spielt danach, App B holt Anna, Bert sieht Anna beim nächsten Login, App A holt
  Bert, Anna sieht Bert. Nie gleichzeitig online. Beides grün.

### 6.7 Offene Punkte
- Im Spiel prüfen: ob Forever einen neuen Addon-Ordner erst nach Spielneustart erkennt (bei
  WeakAuras Companion ja) und ob HearthboundData standardmäßig aktiv ist.
- Die exe ist nicht signiert: SmartScreen warnt beim ersten Start („Trotzdem ausführen“).
- Tray, Dialoge, Zwischenablage, Mutex und Run-Schlüssel sind auf Windows nur gebaut und per
  `GOOS=windows go vet` geprüft, nicht auf einem Windows-Rechner ausgeführt (der PC war belegt).
  Auf dem Mac lief der Tray-Modus im Rauchtest (Start, Abgleich, zweiter Start beendet sich).
- Forever-Namen im Spiel bestätigen: `/dump GetUnitName("player", true)`, `/dump UnitFullName("player")`,
  `/dump GetNormalizedRealmName()`, `/hb status`; ein Whisper-Abgleich mit einem Freund.
- Die Mac-Binärdateien sind keine .app-Bundles; als Menüleisten-App laufen sie, aus dem Finder
  öffnet macOS aber ein Terminal dazu. Hauptziel ist Windows.
- KV ist eventuell konsistent; bei vielen gleichzeitigen Uploads wäre D1 oder ein Durable Object
  sauberer. Für eine Freundesgruppe reicht die Selbstheilung.

## 7. Umbenennung in Hearthbound (0.4.0)
Owner-Entscheidung 04.12.: Addon **Hearthbound**, App **Hearthbound Companion**, Befehl `/hb`
(Alias `/gs` und `/hearthbound`).

| Was | vorher | jetzt |
|---|---|---|
| Addon-Ordner | `GruppenStand`, `GruppenStandData` | `Hearthbound`, `HearthboundData` |
| SavedVariables / Globale | `GruppenStandDB`, `GruppenStandData`, `GruppenStandFrame` | `HearthboundDB`, `HearthboundData`, `HearthboundFrame` |
| Addon-Präfix | `GrpStand1` | `Hearthbound1` (12 Zeichen) |
| exe / Mac | `GruppenStand-App.exe`, `GruppenStand-App-mac-*` | `Hearthbound.exe`, `Hearthbound-mac-*` |
| Konfiguration, Log | `%APPDATA%\GruppenStand\` | `%APPDATA%\Hearthbound\` (alte `config.json` wird beim ersten Start übernommen: Gruppencode, WoW-Ordner, Autostart) |
| Mutex | `Local\GruppenStandCompanion` | `Local\HearthboundCompanion` |
| Autostart | `HKCU\…\Run\GruppenStand` | `HKCU\…\Run\Hearthbound` (alter Eintrag wird entfernt); Mac `de.hearthbound.companion` |

**Bewusst nicht umbenannt** (Daten bleiben kompatibel, nichts neu deployt): der Worker
`gruppenstand-sync` mit URL und KV-Namespace sowie der HKDF-Salt `GruppenStand/sync/v1` (aus ihm
werden Gruppen-ID und Schlüssel abgeleitet; ein neuer Salt würde jeden Gruppencode zu einer neuen,
leeren Gruppe machen). Eine Migration von `GruppenStandDB` gibt es nicht (auf dem PC leer). Wegen
des neuen Präfixes sprechen 0.3 und 0.4 nicht miteinander per Whisper; über die App schon.
Alte Ordner GruppenStand/GruppenStandData müssen gelöscht werden, sonst laufen beide Addons und
beide beanspruchen `/gs`.

## 8. Zonen-Tracker (0.5.0)
Owner 04.12.: „ein kleines sichtbares Ding, das die Quests in der aktuellen Area listet, die alle
anderen aus der Gruppe schon haben, aber man selber nicht“. Datei `Tracker.lua`.

- **Auswahl** (`Core.ZoneCatchUp`, rein und getestet): Kandidaten sind die Quests der aktuellen
  Zone aus Questies Zonenindex (`zoneOrSort` = Area-ID). Gelistet wird, was ich nicht erledigt habe
  und **alle** anderen Listenmitglieder mit bekanntem Stand erledigt haben (umschaltbar: mindestens
  einer). Mit Questie nur, was ich jetzt machen kann (`Core.Doable`: Stufe, Volk/Fraktion über
  `requiredRaces`, Klasse, Vorquests, Entweder-oder/Breadcrumb) und was einen Startpunkt hat
  (`Q.Obtainable`). Mein Stand kommt live aus dem Client, der der Freunde aus den gespeicherten
  Ständen (Gossip oder App). Sortiert nach Questlevel.
- **Aktuelle Zone** (`Q.CurrentArea`): zuerst `QuestiePlayer:GetCurrentZoneId()` (Questie
  behandelt Höhlen und Instanzeingänge), dann `ZoneDB:GetAreaIdByUiMapId(C_Map.GetBestMapForUnit)`,
  sonst Namensvergleich mit dem Zonenindex. Wechsel über `ZONE_CHANGED_NEW_AREA`.
  Quelle: Questie-Quelltext (`Modules/QuestiePlayer.lua`, `Database/Zones/zoneDB.lua`).
- **Anzeige:** schlicht wie der Quest-Tracker, ohne Hintergrund: Kopfzeile mit Zone und Zahl,
  Zeilen „[Stufe] Questname“ (Stufe in Schwierigkeitsfarbe, Name lokalisiert, grüner Punkt =
  im eigenen Questlog), höchstens 12 Zeilen plus „+ n weitere“. Tooltip: Name, Stufe, wer sie hat
  und wann („bis 04.12. 21:03“ aus dem Verlauf, „vor …“, wenn sie schon im ältesten bekannten
  Stand war; dafür tragen Verlaufseinträge jetzt die Zeit `w` des Stands, `Core.WhenAdded`).
- **Bedienung:** Ziehen an Kopf oder Zeilen (Position in `HearthboundDB.tracker.pos`), Linksklick
  auf den Kopf klappt ein/aus, Rechtsklick öffnet das Menü (`MenuUtil.CreateContextMenu`): sperren,
  einklappen, „alle haben sie“ / „mindestens einer“, ausblenden wenn leer, ausblenden. Klick auf
  eine Quest öffnet Questies Journey auf ihrer Zone mit der Quest ausgewählt (`Q.OpenInQuestie`, Wege und Belege in
  Abschnitt 20). `/hb tracker [on|off|lock|unlock|all|any|empty|reset]`.
- **Leer:** „Nichts aufzuholen hier“, oder ausgeblendet (Option). Ohne Questie: „Braucht Questie
  für Zonen“; während der Zonenindex in Scheiben gebaut wird: „Lade Questdaten …“.
- **Kampf:** keine Neuberechnung und kein Neuaufbau, solange `InCombatLockdown()`; danach
  (`PLAYER_REGEN_ENABLED`) einmal. Aktualisierungen werden 0,3 s gebündelt; Questsets der Freunde
  werden je Hash zwischengespeichert. Die Rahmen sind nicht geschützt (kein Taint-Risiko).
- **Tests:** `test_core.lua` (+4: alle/mindestens einer, Ausschlüsse Stufe, Volk, Klasse,
  Vorquest, Entweder-oder, Filter, ohne Questie, Zeitpunkt), `test_sim.lua` (+16 mit nachgebautem
  QuestieDB: Zone, Ausschlüsse, Modus, Zonenwechsel, Kampfsperre, eigene Erledigung, an/aus,
  Tooltip, Menü, ohne Questie).
- **Offen:** im Spiel prüfen, dass `MenuUtil` auf Forever vorhanden ist (sonst Hinweis auf
  `/hb tracker`) und wie die Kopfzeile neben Questies Tracker aussieht.

## 9. Umbenennung in Questbond (0.6.0, App 0.6.0)
Owner-Entscheidung 04.12.: auf CurseForge war „Hearthbound“ belegt, daher überall **Questbond**
(Addon, App **Questbond Companion**, Paket). Befehl `/qb`, Aliasse `/hb`, `/gs`, `/questbond`.
Kurz danach entschieden: kein CurseForge, die App ist der Launcher (Abschnitt 10).

| Was | vorher | jetzt |
|---|---|---|
| Addon-Ordner | `Hearthbound`, `HearthboundData` | `Questbond`, `QuestbondData` |
| SavedVariables / Globale | `HearthboundDB`, `HearthboundData`, `HearthboundFrame`, `HearthboundTracker` | `QuestbondDB`, `QuestbondData`, `QuestbondFrame`, `QuestbondTracker` |
| Addon-Präfix | `Hearthbound1` | `Questbond1` |
| exe / Mac | `Hearthbound.exe`, `Hearthbound-mac.zip` | `Questbond.exe`, `Questbond-mac.zip` |
| Konfiguration, Log | `%APPDATA%\Hearthbound\` | `%APPDATA%\Questbond\` (Übernahme beim ersten Start aus Hearthbound, sonst aus GruppenStand; portabel `questbond-config.json`) |
| Mutex | `Local\HearthboundCompanion` | `Local\QuestbondCompanion` |
| Autostart | `HKCU\…\Run\Hearthbound` | `HKCU\…\Run\Questbond` (Einträge `Hearthbound` und `GruppenStand` werden bei jedem Start entfernt); Mac `de.questbond.companion` (alte LaunchAgents werden gelöscht) |

**Bewusst nicht umbenannt:** Worker `gruppenstand-sync` (URL, KV) und HKDF-Salt
`GruppenStand/sync/v1`, damit Gruppencodes und Daten gültig bleiben.

**SavedVariables übernehmen – was geht und was nicht:** SavedVariables gehören zum Addon. Der
Client lädt `WTF/Account/<Konto>/SavedVariables/Hearthbound.lua` nur, solange das Addon
Hearthbound installiert und aktiv ist. Ohne den alten Ordner kommt das Addon Questbond an diese
Daten **nicht** heran (eine Zeile `## SavedVariables: HearthboundDB` in Questbond.toc hilft nicht:
sie würde aus `Questbond.lua` lesen). Deshalb zwei Wege:
1. **Addon** (`Main.lua init`): Ist `HearthboundDB` beim Login vorhanden (Hearthbound noch
   geladen) und `QuestbondDB` leer, wird es einmal tief kopiert. Test in `test_sim.lua`.
2. **App** (`wow.go MigrateSavedVariables`, bei jedem Abgleich je Konto): Fehlt `Questbond.lua`
   und gibt es `Hearthbound.lua`, schreibt die App eine Kopie mit `QuestbondDB = …`. Wirkt nur,
   wenn die App **vor dem ersten Login mit Questbond** läuft; hat der Client `Questbond.lua` schon
   angelegt, wird nichts überschrieben (dann Freunde neu mit `/qb add` eintragen; ihre Stände
   kommen über App oder Gossip zurück). Läuft das Spiel mit geladenem Questbond, überschreibt der
   Client die Kopie beim Ausloggen. Test in `app_test.go`.
Eigene Charaktere und Tracker-Position hängen ebenfalls an der Datei; die Freundesstände selbst
kommen ohnehin wieder. Wegen des neuen Präfixes sprechen 0.5 und 0.6 im Spiel nicht miteinander
per Whisper; über die App schon. Alte Ordner müssen gelöscht werden, sonst laufen beide Addons.

## 10. Questbond Launcher (App 0.6.0 ohne Fenster, 0.7.0 mit Fenster)
Owner 04.12.: zuerst „eigener Launcher ohne das Rumgetue“ statt CurseForge, dann „ein Launcher wie
CurseForge, der unsere Plugins installiert, sich auch selbst updaten kann“. Name **Questbond
Launcher**, Datei `QuestbondLauncher.exe`, fester Link
`https://github.com/luigibeton/wow-addons/releases/latest/download/QuestbondLauncher.exe`.

**GUI-Wahl** (Recherche 04.12.): Ziel war ein Windows-Build ohne cgo (Cross-Build auf Linux wie bisher).
- `jchv/go-webview2`: WebView2 (Edge) aus reinem Go, lädt `WebView2Loader.dll` eingebettet über
  go-winloader, kein C-Compiler; dieselbe Bindung nutzt Wails intern auf Windows. WebView2 ist auf
  Windows 10/11 vorinstalliert. **Gewählt.**
- Wails v2: braucht eigenes Build-Werkzeug, hat keine Tray-API (Issue wailsapp/wails#4990), Tray
  daneben nur mit Umwegen; v3 noch Alpha.
- `lxn/walk`: nativ ohne cgo, aber seit Jahren unverändert (Fork xackery/wlk nennt es aufgegeben),
  nur Windows.
Aufbau: Die Oberfläche ist eine eingebettete Seite (`ui/index.html`) mit JSON-API auf
`127.0.0.1:<zufälliger Port>` (`launcher.go`). Windows zeigt sie im WebView2-Fenster auf einem
eigenen OS-Thread neben dem Tray (`window_windows.go`); ohne WebView2-Laufzeit und auf macOS im
Standardbrowser. Schutz: zufälliger Token in der Seiten-URL und im Header `X-Token`, Host muss
`127.0.0.1` sein (gegen DNS-Rebinding), CSP nur `self`. Klick aufs Tray-Symbol oder „Launcher öffnen“
öffnet das Fenster, Schließen lässt die App weiterlaufen. Deutsch/Englisch nach Systemsprache,
hell/dunkel nach System.

- **Katalog:** `addons.json` im Release (`Companion/tools/catalog.py` aus TOC und CHANGELOG):
  Name (= Ordner), Titel, Notes/Notes-deDE, Version, Changelog zur TOC-Version mit erzeugtem
  Client-Prüfstatus, Datei, SHA-256,
  Größe. Gilt nur, wenn die Prüfsummen zu `SHA256SUMS` passen; Namen nur `[A-Za-z0-9_.-]`, nie
  `QuestbondData`. Release ohne Katalog (v0.6.0): Katalog aus `Questbond.zip`/`TankList.zip`.
  Format und Probe stehen im [Launcher-Design](../Companion/DESIGN.md#release-notizen-und-client-beleg).
- **Status je Addon** (Katalog-Version gegen TOC-Version im Ordner): nicht installiert, aktuell,
  Update verfügbar, neuer als Release (kein Downgrade), Entwicklerordner (`.git` oder Verknüpfung,
  wird nie angefasst). Knöpfe Installieren, Aktualisieren, Entfernen, oben „Alle aktualisieren“ und
  „Nach Updates suchen“.
- **Wann automatisch:** beim Start, alle 30 Minuten, nach Wechsel von WoW-Ordner/Gruppencode. Der
  allererste Start installiert alle Katalog-Addons (auch bei abgeschaltetem Auto-Update) und öffnet
  das Fenster; danach aktualisiert die Option „Addons automatisch aktualisieren“ (Standard an) nur
  installierte Addons, ein entferntes bleibt entfernt (`AddonsInit` in der Konfiguration).
- **Atomar:** entpacken nach `Interface/.questbond-update/<Addon>-…`, alten Ordner dorthin, neuen
  nach `AddOns`; scheitert der zweite Schritt, kommt der alte zurück. Entfernen: erst wegbenennen,
  dann löschen. Gesperrte Dateien (Windows): Fehlermeldung, nichts halb.
- **Selbst-Update:** Release neuer als `Version`: Datei der Plattform laden, gegen `SHA256SUMS`
  prüfen, als `<exe>.new` (+ `.sha256`, `.ver`) ablegen. Das Fenster zeigt „Launcher x.y.z ist
  geladen – Jetzt neu starten“; beim Start (nach der Einzelinstanz-Sperre) Prüfsumme erneut prüfen,
  `<exe>` → `<exe>.old`, `.new` → `<exe>`, Sperre freigeben, neu starten; `.old` löscht der nächste
  Start. 0.6.0 sucht `Questbond.exe`/`Questbond-mac.zip`: das Release legt dieselben Binaries
  zusätzlich unter diesen Namen ab, so aktualisiert sich 0.6.0 auf den Launcher.
- **Grenzen, ehrlich:** `SHA256SUMS` stammt aus demselben Release und schützt vor kaputten
  Downloads, nicht vor einem übernommenen GitHub-Konto (exe unsigniert). Apps vor 0.6.0 haben keinen
  Updater. Auf macOS gibt es kein eigenes Fenster (Browser). GitHub erlaubt ohne Token 60 Abfragen je
  Stunde und IP; der Launcher braucht 2 plus Klicks.
- **Tests:** `catalog_test.go` (Katalog, Status, Installieren/Aktualisieren/Entfernen, entferntes
  bleibt weg, Entwicklerordner, kein Downgrade, Prüfsummen, fremde Pfade, Katalog ohne
  `addons.json`, API: Token, Host, Aktionen, erster Start), `update_test.go` (Selbst-Update),
  Workflow-Job `screenshot-windows`: echte exe auf Windows, installiert aus dem aktuellen Release in
  einen Test-Ordner, Edge macht Bilder der Seite (Artefakt `screenshots`). Seit Launcher 0.8.12
  blockiert er den Release nicht mehr (`release` braucht ihn nicht, `continue-on-error`, 15 min
  Zeitlimit), nachdem ein flackernder Lauf v0.8.11 vier Stunden aufgehalten hat.
- **CurseForge:** Workflow und `.pkgmeta` entfernt, keine Projekt-IDs in den TOCs. Vorher war schon
  `tanklist-v1.1.0` hochgeladen (Projekt 1852182). Aufgegeben seit 09.12.: Secret `CF_API_KEY` in
  GitHub gelöscht; die Projekte auf CurseForge löscht der Owner von Hand (die API bietet kein Löschen).

## 11. Alte Reste aufräumen (Launcher 0.7.1)
Owner 05.12.: „wie werden die Freunde das alte Hearthbound los?“ Der Launcher räumt selbst auf
(`cleanup.go`), nach der Übernahme: die Konfiguration beim Start, die SavedVariables im ersten
Abgleich; danach läuft das Aufräumen einmal je Start.
- **Prozesse:** laufende `Hearthbound.exe` / `GruppenStand-App.exe` werden beendet (Windows:
  Toolhelp-Snapshot und TerminateProcess, nie der eigene Prozess; macOS: `pkill -x` auf die alten
  Binary-Namen), sonst schriebe die alte App ihr Daten-Addon weiter.
- **Autostart:** Run-Einträge `Hearthbound` / `GruppenStand` (macOS: alte LaunchAgents); erfasst
  vor `SetAutostart`, das sie sonst stumm entfernt.
- **AddOns:** nur `Hearthbound`, `HearthboundData`, `GruppenStand`, `GruppenStandData`, und nur,
  wenn ihre `.toc` unsere ist (Titel „Hearthbound“, „Hearthbound Data“, „GruppenStand“,
  „GruppenStand Data“, Farbcodes ignoriert, oder Autor Bibi mit dem Namen im Titel). Kein `.git`,
  keine Verknüpfung. Die Addons selbst erst, wenn `Questbond` installiert ist; die Daten-Addons
  sofort. Erst wegbenennen (`Interface/.questbond-update`), dann löschen.
- **SavedVariables:** `Hearthbound.lua`, `GruppenStand.lua` und `.bak` je Konto, nur wenn dort
  `Questbond.lua` existiert (Übernahme gelaufen) und das alte Addon nicht mehr installiert ist.
- **Einstellungen:** `%APPDATA%\Hearthbound` und `\GruppenStand` (Konfiguration, Protokoll), nur
  neben der normalen Konfiguration `%APPDATA%\Questbond\config.json` mit gültigem Gruppencode, nie
  im portablen Modus.
- **Anzeige:** Fenster „Altes Hearthbound entfernt“ mit Details und dem Hinweis, dass die alte exe
  liegen bleibt (ihr Ort ist unbekannt); Protokoll je entfernte Sache.
- **Tests:** `cleanup_test.go` mit nachgebautem WoW- und AppData-Ordner (vor/nach Questbond,
  fremde `.toc`, `.git`, Konto ohne Übernahme, portable Konfiguration, ohne Code, zweiter Lauf).

## 12. Abgleich während des Spielens (Addon 0.6.1, Launcher 0.7.2)
Owner 05.12.: „Questbond soll auch während dem Spielen die Quests updaten, nicht nur wenn man
schließt.“ Online-Freunde gleichen schon live per Whisper ab (Abschnitt 3.2). Offen war der
App-Weg (Freunde, die offline sind).

### 12.1 Recherche: Gibt es einen sauberen Live-Weg zwischen App und Addon?
**Nein.** Ein Austausch braucht zwei Richtungen, und keine geht während der Sitzung sauber:
- **App → Addon (Stände der Freunde ins Spiel):** Ein Addon kann zur Laufzeit keine Dateien
  lesen. Lua-Dateien und SavedVariables lädt der Client nur beim Login bzw. `/reload`; neue
  Dateien erst nach Spielneustart. `C_UI.Reload`: „updates any addon files previously loaded by
  the game. In order to load new files (or addons), the game must be restarted.“
  ([C_UI.Reload](https://warcraft.wiki.gg/wiki/API_ReloadUI)). Es gibt keinen Weg von außen ins
  Spiel ohne Eingaben zu simulieren (= Automatisierung, verboten).
- **Addon → App (eigener Stand hinaus):** SavedVariables schreibt der Client nur bei Logout,
  Verbindungsabbruch, Beenden und `/reload`
  ([Saving variables](https://warcraft.wiki.gg/wiki/Saving_variables_between_game_sessions)).
- **`/chatlog` / `Logs/WoWChatLog.txt`:** `LoggingChat()` schaltet das Protokoll; es enthält „text
  received via the chat system (but not necessarily all text displayed in chat windows)“ und wird
  laut Doku erst beim Logout geschrieben ([LoggingChat, wowprogramming](https://wowprogramming.com/docs/api/LoggingChat.html),
  [API LoggingChat](https://warcraft.wiki.gg/wiki/API_LoggingChat)). Addon-Nachrichten
  (`CHAT_MSG_ADDON`, auch `SendAddonMessageLogged`) landen dort nicht
  ([CHAT_MSG_ADDON_LOGGED](https://warcraft.wiki.gg/wiki/Event:CHAT_MSG_ADDON_LOGGED)); Daten
  hineinzubekommen hieße, sichtbare Chatnachrichten über den Server zu schicken (Spam, Drosselung,
  im Instanzkampf Secrets). Selbst dann ginge nur eine Richtung. Kein sauberer Weg.
- **`Logs/WoWCombatLog.txt`:** nur Kampfereignisse des Clients; Addons können nichts hineinschreiben.
- **Bildschirm auslesen** (Pixel-/OCR-Brücken) ist ausgeschlossen (Vorgabe, und Grauzone der ToS).
- **Wie es andere machen:** WeakAuras Companion holt Updates stündlich und sagt „Restart World of
  Warcraft or reload your UI“ ([README](https://github.com/WeakAuras/WeakAuras-Companion)). Die
  Raider.IO-App aktualisiert die Datenbank-Addons; wirksam nach `/reload` bzw. Neustart
  ([Raider.IO Hilfe](https://support.raider.io/articles/how-to-fix-conflict-with-curseforge-and-raiderio-client)).
  Details! hat keine Begleit-App, Export nur per Kopieren/Einfügen. ForeverSVBridge (Forever-Beta)
  stellt nur SavedVariables beim Login wieder her ([CurseForge](https://www.curseforge.com/wow/addons/foreversvbridge)).
  Alle bekannten Lösungen setzen auf `/reload`.

### 12.2 Umsetzung: Knopf „Jetzt synchronisieren“
- **Fenster** (oben rechts, `UIPanelButtonTemplate`) und **Tracker** (Symbol im Kopf rechts,
  geht auch bei gesperrtem Tracker), dazu `/qb reload` (`/qb now`). `ns.SyncNow()`: im Kampf nur
  Hinweis „Nicht im Kampf …“; sonst eigenen Stand auffrischen, Chatzeile „Bildschirm lädt kurz
  neu“, `C_UI.Reload()` (Rückfall `ReloadUI`). Reload ist eingeschränkt und braucht ein
  Hardware-Ereignis: Klick und getippter Befehl sind das; automatisch wird nie neu geladen.
- **Kampf:** Beide Knöpfe sind im Kampf gesperrt (Tracker-Symbol grau). `PLAYER_REGEN_DISABLED`
  kommt vor `InCombatLockdown()`, daher wird der Zustand beim Ereignis direkt gesetzt.
- **Erinnerung** (`Core.SyncHint`, Takt 60 s): Nur mit App (`QuestbondData` geladen). Ab 15 min
  nach Login/Reload wird der Knopf markiert (Fenster „•“, Tracker gold, Tooltip „Letzter Abgleich
  vor N min“). Eine Chatzeile nur, wenn ich seit dem Laden neue Quests/Stufe habe (die App kann sie
  noch nicht haben), nicht im Kampf, höchstens alle 30 min.
- **Abweichung von der Vorgabe „App schreibt Zeitstempel“:** `QuestbondData.t` gibt es schon
  (Zeit der letzten neuen Data.lua), aber das Addon sieht eine während der Sitzung neu geschriebene
  Data.lua nicht (12.1). „Die App hält seit > 15 min Neues bereit“ ist daher nicht messbar; die
  Markierung nimmt an: App läuft, holt alle 5 min, nach 15 min ist Neues wahrscheinlich. Die
  App bleibt unverändert.
- **Tests:** `test_core.lua` (+1: ohne App nichts, 15-min-Grenze, nur eigene Änderung erinnert,
  nicht im Kampf, 30-min-Abstand), `test_sim.lua` (+10: Sperre im Kampf, Kampfbeginn, Reload
  außerhalb mit frischem Stand, `/qb reload` mit `ReloadUI`, Erinnerung nach 15 min genau einmal,
  ohne App keine, deutsche Texte).

## 13. Abgabeort und „Hier abgeben“ (Addon 0.7.0)

### 13.1 Befund „Detonation at a Distance“
- Owner (05.12.): Die Quest wird „zum Abgeben in Westfall angezeigt“, abgegeben wird sie in
  Stormwind; Questie zeigt sie auch unter Westfall.
- Es sind zwei Forever-Quests (Patch 1.60.1) mit gleichem Namen, beide Allianz, Stufe 16, ab 9:
  **92750** Sprite Jumpsprocket → Jasper Fel, **92751** Jasper Fel → Sprite Jumpsprocket.
- QuestieDB 1.1.10 (Kopie vom PC des Owners, Baked-Modus: Werte stehen als `## X-Quest-<id>-<feld>`
  in `QuestieDB_Forever.toc`, Base64 + CBOR, Feldnummern aus `src/meta/questMeta.lua`; deshalb
  findet ein `grep` auf den Namen nichts): beide Quests `zoneOrSort = 40` (Westfall),
  `finishedBy` 1325 bzw. 11026; NPC 1325 Jasper Fel <Shady Dealer>, Zone 1519 (Stormwind) bei
  80.3/70.1 (SI:7, Altstadt), NPC 11026 Sprite Jumpsprocket, Zone 1519 bei 61.9/30.6
  (Zwergendistrikt). Keine Korrektur in Questie oder QuestieDB zu diesen IDs.
- warcraft.wiki.gg ([Teil 1](https://warcraft.wiki.gg/wiki/Detonation_at_a_Distance),
  [Teil 2](https://warcraft.wiki.gg/wiki/Detonation_at_a_Distance_(2)),
  [Jasper Fel](https://warcraft.wiki.gg/wiki/Jasper_Fel),
  [Sprite Jumpsprocket](https://warcraft.wiki.gg/wiki/Sprite_Jumpsprocket)): dieselben NPCs, beide
  in Stormwind, Kategorie Westfall, Wowhead-IDs 92750/92751.
- **Ergebnis:** kein Datenfehler in Questie. „Westfall“ ist die Questkategorie (die Kette führt
  zu den Todesminen). Der Questlog des Clients sortiert danach, Questies Tracker übernimmt die
  Überschrift des Clients (`TrackerUtils._GetZoneName`, `nativeHeader`), und Questbonds Tracker
  ordnete Quests bisher ebenfalls nur nach `zoneOrSort`. Abgabeort und Kategorie sind verschiedene
  Dinge; das zeigt bisher keiner der Tracker. Kein Issue an Questie (Vorgabe Owner).

### 13.2 Umsetzung
- **Quellen, Client zuerst** (`Quests.lua`, `Q.LogTurnIns`): Für fertige Quests die Kartenmarkierung
  (`C_QuestLog.GetQuestsOnMap` auf der Karte der Questie-Abgabezone und der aktuellen Karte;
  eine fertige Quest zeigt dort ihren Abgabeort) und der NPC-Name im Abschlusstext
  (`GetQuestLogCompletionText`, nur als Bestätigung eines Questie-Namens, lokalisierte Sätze
  werden nicht zerlegt). `C_QuestLog.GetNextWaypoint` bewusst nicht: Das ist eine Route und kann auf
  eine Nachbarzone zeigen (so auch Questies `QuestieCompat.GetQuestUiMapID`). Danach QuestieDB:
  `finishedBy` → `NpcDB`/`ObjectDB` `zoneID` (Rückfall: Spawns). Offene Ziele hier: Kartenmarkierung
  der offenen Quest auf der aktuellen Karte, sonst QuestieDB-Ziele (Kreaturen, Objekte,
  Gegenstandsquellen, `triggerEnd`); welches Ziel noch offen ist, unterscheidet die QuestieDB-Seite nicht.
- **Zusammenführen** (`Core.TurnIn`, rein, getestet): Der Client gewinnt. Widerspricht seine Zone
  der Questie-Zone, wird Questies NPC verworfen und ein Warnsymbol gezeigt (Tooltip: „Questie
  sagt …“). `elsewhere` = Abgabezone ≠ Überschrift, unter der die Quest im Log steht.
- **Tracker** (`Core.TurnInSections`): oben „Hier abgeben“ (Abgabe hier oder offenes Ziel hier;
  fertige zuerst, höchstens 6), dann „Abgabe woanders“ (fertige Quests unter dieser Überschrift mit
  Abgabe anderswo, höchstens 4), dann wie bisher „Aufholen“. Funktioniert auch ohne Freunde und
  ohne Questie (dann nur Client-Daten). Aktualisiert bei `QUEST_LOG_UPDATE` (gebündelt, nie im Kampf).
- **Chatzeile** (`Core.TurnInHints`): einmal je fertiger Quest und Sitzung, sobald ich in ihrer
  Abgabezone bin („Hier abgeben: … bei Jasper Fel.“).
- **Tooltips:** „Abgabe: <NPC> in <Zone>“ auf allen Tracker-Zeilen; für Quests außerhalb meines
  Logs aus QuestieDB samt „Annahme: …“. Im Fenster (Reiter Questlog) steht bei eigenen Quests
  „· Abgabe in <Zone>“, wenn die Abgabe nicht in der Zone der Überschrift liegt.
- **Tests:** `test_core.lua` (+9: Zusammenführen, Konflikt, Abschlusstext, Zonenvergleich,
  Abschnitte Stormwind/Westfall, Chatzeile einmal), `test_sim.lua` (+11: Westfall → Stormwind mit
  Abschnitten, Chatzeile genau einmal, Tooltip, Abschlusstext als Client-Quelle, Client-Markierung
  gewinnt mit Warnung, abgegebene Quest verschwindet).

## 14. Katalog sofort aktuell (Launcher 0.8.1)
- Owner: „Der Launcher soll automatisch die Addons halt zeigen.“ Bisher holte der Launcher den
  Katalog (`addons.json` des neuesten Releases) nur beim Start, alle 30 min und per „Nach Updates
  suchen“.
- **Neu:** `Launcher.Refresh()` holt nur den Katalog (keine Installation, kein App-Update) alle
  5 min (`catalogEvery`, tray.go) und beim Öffnen des Fensters (`GET /`, höchstens alle 20 s,
  `RefreshSoon`); beim Start weiterhin über `Check`. Das Selbst-Update bleibt bei `Check` (Start,
  30 min, Knopf).
- **Frische:** Der Launcher fragt die GitHub-API (`/releases/latest`), nicht den CDN-Link
  `releases/latest/download/…`; jede Anfrage trägt `Cache-Control: no-cache` und `If-None-Match`
  (ETag, `ReleaseCache` in update.go). Ein unverändertes Release antwortet mit 304: zählt nicht
  gegen das API-Limit (60/h ohne Anmeldung), `SHA256SUMS` und `addons.json` werden nicht neu geladen.
  Die Dateien eines Tags (`releases/download/<tag>/…`) ändern sich nie, dort ist Cache egal.
- **Neu-Markierung und Benachrichtigung** (`applyCatalog`): Addons, die nicht in `KnownAddons`
  stehen, sind sofort „Neu“. Jedes davon wird einmal per Infobereich gemeldet („Neues Addon
  verfügbar / new addon available: Tavern Hold'em“), gemerkt in `AnnouncedAddons` (überlebt den
  Neustart); nur wenn es noch nicht installiert ist. Der erste Katalog überhaupt bleibt die
  Grundlinie (nichts ist neu, keine Meldung).
- **Tests** (`catalog_test.go`): `TestLatestUsesETag` (no-cache, 304 gibt dasselbe Release,
  neues Tag wird geholt), `TestLauncherRefreshShowsNewAddon` (304 ohne Katalog-Download, neues
  Addon nach Refresh „Neu“, nicht installiert, genau eine Meldung auch nach Neustart),
  `TestLauncherWindowOpenRefreshes` (Fenster öffnen holt den Katalog, gedrosselt).

## 15. Tracker wieder schlicht (Addon 0.7.1, Launcher 0.8.3)
- Owner zu 0.7.0: zu unübersichtlich; er will im Tracker nur sehen, was er im Vergleich zur
  Gruppe aufholen muss. Die Abschnitte „Hier abgeben“ und „Abgabe woanders“ (13.2) sind daher
  wieder raus: Kopf = Zone, darunter die Aufhol-Quests, Modus alle/einer wie in 0.5/0.6.
- **Bleibt dezent:** Tooltip jeder Aufhol-Quest „Abgabe: <NPC> in <Zone>“ (Client vor
  QuestieDB, Warnsymbol bei Abweichung, unverändert aus 13.2). Ist eine Aufhol-Quest in meinem
  Log fertig und wird in dieser Zone abgegeben, steht das Abgabe-„?“
  (`Interface\GossipFrame\ActiveQuestIcon`) hinter dem Namen und im Tooltip „Fertig, hier abgeben“.
  Der Hinweis „· Abgabe in <Zone>“ im Fenster (Reiter Questlog) ist ebenfalls entfernt.
- **Chatzeile** beim Betreten der Abgabezone: Option `db.tracker.turninHint`, Standard aus;
  `/qb abgabe an|aus` (`/qb turnin on|off`) oder Rechtsklick-Menü des Trackers.
- `Core.TurnIn`, `Core.TurnInSections` (nur noch für die Markierung und die Chatzeile) und
  `Q.LogTurnIns` bleiben. Tests: `test_sim.lua` angepasst (Aufhol-Layout ohne Abschnitte,
  Markierung, Tooltip mit Abgabe und Warnung, Chatzeile standardmäßig aus, an/aus per Befehl).

## 16. Mindestens einer, Zonen-Startseite, Minimap-Knopf, Sprache (Addon 0.8.0, Launcher 0.8.6)
- Owner (05.12.): „Default sollen alle angezeigt werden, die mindestens einer abgeschlossen hat,
  gern mit einer Markierung zwischen alle und mindestens einer.“ Dazu: ein Knopf, der die UI
  öffnet, und eine erste Seite, die klar sagt, was mindestens einer bzw. alle haben.
- **Standard „any“:** `Core.ZoneCatchUp` ohne `opts.mode` = mindestens einer; „all“ nur noch auf
  Wunsch. **Migration** in `T.Defaults`: `db.tracker.modeChosen` setzt nur `T.SetMode` (Menü,
  `/qb tracker all|any`). Ohne das Flag wird der Modus „any“, auch ein gespeichertes „all“ (das
  war bis 0.7.1 nur der Standard; eine bewusste Wahl „all“ ließ sich damals nicht unterscheiden).
- **Markierung** `T.CountMark(n, m)`: „n/m“ rechts in der Zeile (eigener FontString, damit
  lange Namen sie nicht abschneiden), gold `ffd100` bei n = m, grau `8a8f98` sonst; leer bei nur
  einem anderen (dann sind alle und mindestens einer gleich). Tooltip: „Erledigt von n von m:“,
  die Namen mit Zeit, dazu „Noch nicht: …“.
- **Startseite** (Reiter „Diese Zone“, Standard; `T.Overview()` = Zonenliste mit „any“ ohne
  Chat-Nebenwirkung, geteilt in `all`/`some`): eine Zeile Erklärung, „Alle haben sie
  abgeschlossen (n)“, „Mindestens einer hat sie abgeschlossen (n)“ (nur bei ≥ 2 anderen), je
  Quest Stufe, Name, Markierung, wer, „im Questlog von du“. Klick auf einen Freund links öffnet
  dessen Vergleich, Klick auf sich selbst wieder die Startseite. Fenster 760 breit (5 Reiter).
- **Öffnen:** Minimap-Knopf (`Minimap.lua`, ohne Bibliothek im Stil von LibDBIcon: Rand der
  Minimap, Winkel in `db.minimap.angle`, `db.minimap.hide`; Linksklick Fenster, Rechtsklick
  Tracker-Menü, Ziehen verschiebt; Tooltip mit `M.Summary()` „3 Quests hier aufzuholen“ und
  „alle: x, mindestens einer: y“). Klick auf den Tracker-Kopf öffnet das Fenster (`UI.Open`,
  immer auf der Startseite), „+/–“ links ist jetzt ein eigener Knopf zum Einklappen.
- **Sprache:** alle sichtbaren Texte über `ns.L` (Locales.lua, `GetLocale`, Englisch als
  Rückfall), auch Debug-, Status- und Minimap-Zeilen. `tests/test_locales.lua` (Repo-Wurzel)
  prüft alle drei Addons: fehlende/überzählige Schlüssel je Sprache, Platzhalter, `L.X` im Code
  ohne Eintrag und Text direkt in `print`/`SetText`/`AddLine`/Menü-Aufrufen.
- Tests: `test_core.lua` (Standard any), `test_sim.lua` +12 (Standard, Markierung, Übersicht und
  Text, Minimap-Kurzstand und an/aus, Tooltip „Noch nicht“, Migration alt/gewählt, deDE).
- **0.8.1 (Launcher 0.8.7):** Owner: „3/3 in Gold, wenn alle die Quest haben, ist sie kein
  Catch-up mehr.“ Die Zahl las sich wie „alle inklusive mir“. `T.CountMark` zeigt jetzt Text.
  Namen vom Owner (deDE/enUS): Liste „Nachzügler“/„Straggler“ (Tracker- und Fenster-Kopf
  `TR_TITLE` „<Zone> – Nachzügler“, Reiter), Abschnitt A „Nur du fehlst“/„Only You Left“ mit gold
  `MARK_ONLY_YOU` „Nur du“/„Only you“ (alle Freunde haben sie, auch bei nur einem Freund),
  Abschnitt B „Freunde voraus“/„Friends Ahead“ mit grau `MARK_FRIENDS` „2 voraus“/„2 ahead“
  (Zahl = Freunde, die sie haben). Tooltip „Erledigt von n von m Freunden:“, „Noch nicht: du, …“.
  `tests/test_locales.lua` verlangt die Schlüssel und diese Wortwahl.

## 17. Alle drei Fälle: nicht angenommen, im Log, fertig (Addon 0.9.0, Item 124)
- Owner (05.12.): Hat ein Freund eine Quest, die ich nicht angenommen, nicht fertig oder fertig,
  aber nicht abgegeben habe, soll sie in allen Fällen im Fenster und im Tracker stehen, auch eine
  noch nicht angenommene Quest, die andere in der Zone schon gemacht haben. Dazu (Bibi): UI
  simpel, eine Zeile je Quest, eigener Stand als Questie-Symbol, keine Erklärsätze in der Liste.
- **Befund 0.8.1** (belegt mit `test_sim.lua` vor der Änderung, 19 Fehlschläge):
  „hat“ hieß bei Freunden nur „abgegeben“ (`questSet` las `st.q`, nie `st.log`), eine Quest nur im
  Log eines Freundes fehlte ganz. Mein Stand war nur „abgegeben ja/nein“: (a), (b), (c) erschienen,
  wenn ein Freund sie abgegeben hatte, aber ohne erkennbaren Stand (grüner Punkt nur für „im Log“,
  „?“ nur für „fertig und hier abzugeben“). Kandidaten kamen nur aus Questies `zoneOrSort`: Quests
  ohne Questie-Daten, mit Kategorie statt Zone oder mit Questgeber in einer anderen Zone fehlten;
  ohne Questie gab es gar nichts, und ein Ort ohne eigene Questie-Quests ergab „Zone unbekannt“.
  Questie-Filter (Stufe, Vorquest, Startpunkt) konnten eine Quest aus meinem Log ausblenden.
- **Auswahl** (`Core.ZoneCatchUp`): nur Freunde, die in der Quest weiter sind als ich (Stufen, Abschnitt 21; `inLog` merkt
  „im Log“); mein Stand `state` = `new` / `log` / `ready` aus dem Questlog (`Q.LogDetails`,
  `complete`). Quests in meinem Log überspringen Doable/Obtainable. „alle“: alle sind weiter.
  Offline-Freunde: ihr gespeicherter Stand (`db.chars`, auch aus der App) wie bisher.
- **Kandidaten der Zone** (`Tracker.zoneList`): Questies Zone; nicht angenommene Quests der
  Freunde, deren Questgeber (`Q.StarterDB`) hier steht (gecacht je Zone, Freundes-Hash, eigener
  Zahl); Quests meines Logs unter der Überschrift dieser Zone (Client, auch ohne Questie-Daten),
  fertige mit Abgabe hier, offene mit Zielen hier (`Core.TurnInSections`). Ohne Questie nur das
  eigene Log; „Braucht Questie“ nur noch, wenn nichts da ist. Nicht angenommene Quests ohne
  Questie-Daten lassen sich keiner Zone zuordnen und erscheinen nicht.
- **Anzeige:** vor jeder Zeile das Questie-Symbol (`AvailableQuestIcon` gelbes „!“,
  `IncompleteQuestIcon` graues „?“, `ActiveQuestIcon` gelbes „?“), dahinter die Markierung aus
  0.8.1 (gold „Nur du“, grau „2 voraus“). Fenster-Startseite: eine Zeile je Quest (Symbol, Stufe,
  Name, Markierung), keine Namen und keine Einleitung mehr in der Liste; wer sie hat, zeigt der
  Tooltip beim Überfahren (Link `qbquest:<id>`, `OnHyperlinkEnter` des Scroll-Inhalts, derselbe
  Tooltip wie im Tracker), Einleitung und Legende der Tooltip des „i“ neben der Überschrift.
  Tooltip: Stand in Worten („nicht angenommen“, „im Log“, „fertig – abgeben“ bzw. „Fertig, hier
  abgeben“), „n von m Freunden sind weiter:“, je Freund Zeit oder „im Questlog“.
- Tests: `test_core.lua` +1, `test_sim.lua` +27 (alle drei Fälle in Tracker, Tooltip und Fenster,
  Freund offline nur im Log, Questgeber hier, ohne Questie-Daten, Questie-Filter, Modus alle,
  live annehmen/fertig/abgeben, deDE, ohne Questie; Stormwind zeigt jetzt die dort abzugebende
  fertige Westfall-Quest).

## Nutzungsbedingungen

Jede Änderung wird vor dem Release gegen die Prüfliste in [COMPLIANCE.md](../COMPLIANCE.md) geprüft
(Blizzard-EULA, UI Add-On Development Policy, Forever-Einschränkungen). Im Zweifel nicht bauen,
sondern den Owner fragen.

## 18. Abschnitte und Punkte statt Wörtern (Addon 0.9.1, Item 124)
- Owner (05.12., nach dem Mock zu 0.9.0): „Nur du“ und „1 voraus“ als Text ergeben keinen Sinn; es
  soll UI-technisch wirken (Farbe, kleiner Tag, Sortierung): oben ein Abschnitt „alle anderen haben
  das schon gemacht“, unten „mindestens ein anderer“, kleine Punkte, wie viele es schon gemacht
  haben, wer, sieht man beim Überfahren.
- **Abschnitte** (`Core.Sections`, rein, getestet): „Alle anderen“ = jeder Freund mit **bekanntem**
  Stand ist weiter als ich (Abschnitt 21), sonst „Einige“. Freunde ohne Stand (kein Addon, nie
  abgeglichen, kein Snapshot) zählen nie mit, auch nicht als „hat sie nicht“ (Gegenprüfung durch
  das Orakel: ein leerer Punkt für „unbekannt“ wäre eine falsche Aussage). Reihenfolge innerhalb:
  abgeben (`ready`), in Arbeit (`log`), aufnehmen (`new`), dann Stufe, dann ID. Überschriften kurz
  und grau: „Alle anderen (n)“ / „Einige (n)“ (`OV_ALL`, `OV_SOME`); im Tracker eigene Zeilen,
  Modus „alle“ zeigt nur den oberen Abschnitt. Leere Abschnitte entfallen.
- **Punkte** (`T.Dots`, `T.FriendStates`): ein Punkt je Freund mit bekanntem Stand, feste
  Reihenfolge nach Namen; runde Textur `Interface\CHARACTERFRAME\TempPortraitAlphaMask`, per
  `|T…|t` eingefärbt: gold (abgeschlossen), hell (im Log), dunkel (noch nicht). Ohne Stand: kein
  Punkt. Mehr als 5 Freunde: Zahl „n/m“ (gold, wenn alle). Im Fenster hinter dem Namen, im Tracker
  rechtsbündig.
- **Tooltip:** je Freund Punkt, Name und Stand („bis 04.12. 21:03“ bzw. „abgeschlossen“, „im
  Questlog“, „noch nicht“), Freunde ohne Stand grau mit „kein Stand“. Legende (Symbole, Punkte,
  „kein Punkt“) nur im Tooltip des Tracker-Kopfs und des „i“.
- Entfernt: `T.CountMark`, `MARK_ONLY_YOU`, `MARK_FRIENDS`, `TR_NOT_YET`, `LEG_ALL`, `LEG_SOME`.
  `tests/test_locales.lua` verbietet `MARK_*` (neue Liste `forbidden`) und verlangt „Alle
  anderen“/„Einige“.
- Tests: `test_core.lua` +1 (Abschnitte, Reihenfolge, 0/1/2 bekannte Freunde), `test_sim.lua` +8
  netto (Punkte und Reihenfolge, Abschnittsköpfe im Tracker, Fenster ohne Wörter, Reihenfolge im
  Fenster, Freund ohne Stand: kein Punkt, zählt nicht, Tooltip „kein Stand“, Zahl ab 6 Freunden).
- Im Spiel prüfen: Textur `TempPortraitAlphaMask` auf Forever vorhanden und als Punkt lesbar.

## 19. Feedback senden (Launcher, Stufe 1 und feste Rückfragen)
Owner 05.12.: Hauptweg für Rückmeldungen der Freunde, jede Meldung mit Beleg aus dem echten
Spiel. Nachtrag: Der Launcher ist öffentlich, senden dürfen nur Mitglieder unserer Gruppe.
Item 174 (06.12., Launcher 0.8.16): Aus einer Meldung soll ein Worker ohne Rückfrage beim Owner
entscheiden können, was zu tun ist (vorher: „Benutzer wünscht Funktion“). Deshalb drei kurze
Felder statt eines Freitexts, eine reichere Quarantäne-Sicht und als Stufe 2 Rückfragen aus einer
festen Liste. Ein freier Rückkanal und ein Knopf im plaerrerlord kommen später.

**Recherche** (05.12.), übernommen bzw. bewusst nicht:
- VS Code „Report Issue“ ([issue reporter](https://github.com/microsoft/vscode/tree/main/src/vs/workbench/contrib/issue)):
  Systemdaten und Erweiterungsliste als einzeln abwählbare, vorher einsehbare Blöcke. Übernommen:
  jeder Anhang mit Haken und „Inhalt anzeigen“. Nicht übernommen: Senden über das GitHub-Konto
  des Nutzers (die Freunde haben keins).
- Sentry User Feedback ([Doku](https://docs.sentry.io/product/user-feedback/)): Screenshot als
  optionaler Anhang, vom Nutzer gewählt. Übernommen: Datei wählen oder einfügen, kein
  automatisches Bildschirmfoto (auch wegen COMPLIANCE.md Punkt 4).
- AWS Signature V4 ([Doku](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sigv.html)):
  kanonische Anfrage mit Pfad, Zeit und Hash des Inhalts, HMAC, Zeitfenster. Übernommen in
  vereinfachter Form (eine Zeile je Feld, Nonce statt Header-Liste).
- Cloudflare KV ([Grenzen](https://developers.cloudflare.com/kv/platform/limits/),
  [Konsistenz](https://developers.cloudflare.com/kv/concepts/how-kv-works/)): Wert bis 25 MiB,
  TTL ab 60 s, `get`/`put` nicht atomar, Schreiben an anderen Standorten erst nach bis zu 60 s
  sichtbar. Folge: der Screenshot (höchstens 5 MB) passt in KV, R2 ist nicht nötig; Nonces und
  Zähler gehören nicht in KV (Prüfung von 996a4ff: parallele Wiederholungen kamen durch).
- Cloudflare [Durable Objects mit SQLite](https://developers.cloudflare.com/durable-objects/api/sql-storage/)
  (auch im Free-Plan): ein Objekt bearbeitet eine Anfrage nach der anderen, SQL läuft synchron.
  Übernommen für Nonce, Tageszähler und Wiederholung (`Guard`, eines je Gruppe).
- Cloudflare [Worker-Secrets](https://developers.cloudflare.com/workers/configuration/secrets/):
  Lese- und Admin-Token nur als Secrets, nie in `wrangler.toml`.
- Mozilla [Bug Writing Guidelines](https://bugzilla.mozilla.org/page.cgi?id=bug-writing.html)
  (06.12.): „Steps to reproduce, Expected results, Actual results“. Übernommen als die drei
  Felder; für Wünsche nach dem User-Story-Muster umformuliert. Modellwahl der Quarantäne:
  [docs/research/feedback-quarantaene/modellvergleich.md](../docs/research/feedback-quarantaene/modellvergleich.md).

**Ablauf im Fenster** (`ui/index.html`, `launcher_feedback.go`):
1. Knopf „Feedback senden“ oben rechts, nur wenn der Worker die Gruppe kennt (signiertes
   `POST /v1/hello` → 204). Angestoßen beim Start, bei jedem `Launcher.Check` (im Infobereich alle
   30 Minuten, „Nach Updates suchen“, Wechsel von WoW-Ordner oder Code) und beim Öffnen oder
   Neuladen des Fensters; gesendet nur, wenn die letzte Anfrage mindestens 10 Minuten her ist
   oder der Code wechselte, nie zwei gleichzeitig. Fehler oder fremder Code: kein Knopf.
   Diese Anfrage geht ohne Klick (Owner-Entscheidung 05.12.), enthält aber nur
   Feedback-Gruppenkennung und Geräte-ID samt Zeit, Nonce, Signatur und geht nur an unseren Worker.
   Gleich danach, nur bei „zugelassen“ und nur wenn der Launcher eigene Meldungen gesendet hat,
   fragt er ebenso signiert `POST /v1/rueckfragen` nach offenen Rückfragen (Owner 06.12.): Inhalt
   genau `{"ids": [...]}` mit den eigenen Feedback-Nummern (höchstens 20, höchstens 60 Tage alt,
   aus `feedbackSent` in der Konfiguration: Nummer, Art, Addon, Zeit, nie Inhalt). Die Antwort
   enthält nur Frage-IDs der festen Liste (`fbQuestionIDs` in `feedback_questions.go`, gleich
   `RUECKFRAGEN` im Worker, Test `TestQuestionIDsMatchWorker`) und bei `geloest` eine Version nach
   Muster; das Fenster zeigt dazu eigene, übersetzte Texte (`q_<ID>`), unbekannte IDs und Nummern,
   nach denen nicht gefragt wurde, fallen weg. Ein Punkt am Knopf zeigt eine offene Rückfrage.
2. Formular: Rückfragen oben, je mit Nummer, festem Text und „Antworten“; „Antworten“ stellt Art
   und Addon der eigenen Meldung ein und zeigt „Deine Antwort auf FB-…“ (abwählbar mit „Keine
   Antwort“). Art (Fehler/Wunsch/Sonstiges als Umschalter) und Addon (Katalog, „Launcher“,
   „Allgemein“) in einer Zeile, darunter **drei kurze Felder** (je zwei Zeilen, höchstens 1000
   Zeichen, Beispiel als Platzhalter, Zähler ab 800): bei Fehler und Sonstiges „Was hast du
   gemacht?“, „Was hast du erwartet?“, „Was ist passiert?“, bei Wunsch „Was willst du tun?“, „Was
   soll passieren?“, „Wozu?“. Die Schlüssel bleiben gleich (`gemacht`, `erwartet`, `passiert`).
   Ohne Feld und ohne Bild: „Bitte fülle mindestens ein Feld aus.“ Screenshot optional (Datei
   wählen oder Strg/Cmd+V, PNG/JPEG/WebP/GIF, 5 MB).
   Anhänge (`POST /api/feedback/preview`, liest nur, sendet nichts), jeder mit Haken und Knopf
   „Inhalt anzeigen“: `versions.txt`, `system.txt` (Betriebssystem, Architektur), je WoW-Konto
   `kontoN-<Addon>.lua` für Questbond, TankList, TavernHoldem und `kontoN-tanklist-debug.txt`.
   `versions.txt` zeigt dem Kundendienst sofort, ob ein Gerät hinterherhinkt: Launcher
   „installiert X, neueste laut Katalog Y“, je Ordner (Questbond, QuestbondData, TankList,
   TavernHoldem) dasselbe, „– VERALTET“ wenn der Katalog neuer ist, dazu Zeitpunkt und Ergebnis
   der letzten Update-Prüfung (`Launcher.Check`: „aktualisiert: …“, „nichts zu tun“ mit Hinweis
   „Addon-Auto-Update aus“ bzw. „kein WoW-Ordner“, „Fehler: …“), ein Ladefehler des Katalogs und
   die Interface-Version. Fehlertexte verlieren WoW-Pfad, Benutzerordner und Gruppencodes.
   „Inhalt anzeigen“ öffnet den Anhang in einem eigenen Dialog über dem Formular (Titel,
   Dateiname, Größe, Text umbrochen und scrollbar, „Schließen“). Escape schließt immer den
   obersten Dialog: erst den Inhalt, dann das Formular (nicht während „Senden“ läuft).
   Befund FB-E0C9-7XY6-74TP-14ZV (Launcher 0.8.14, Windows): Der Inhalt stand vorher
   aufklappbar im Formular; eine lange Zeile in den Questbond-SavedVariables machte die Spalte
   der Überlagerung so breit, dass das zentrierte Formular seitlich aus dem Fenster rutschte und
   nur die dunkle Fläche blieb. Seit 0.8.15 ist die Spalte höchstens 720 px und nie breiter als
   das Fenster.
3. „Weiter: prüfen“ (`POST /api/feedback/prepare`, sendet nichts) baut den genauen Inhalt
   (Meldungsformat `v: 2` mit `felder` und ggf. `antwort: {auf, frage}`) und zeigt ihn: Art, Addon,
   ggf. „Antwort auf“ mit Nummer und Frage, die drei Felder nach dem Filter mit ihren Fragen,
   Launcher/System, Anhänge mit Größe, Bild, Gesamtgröße.
4. „Senden“ (`POST /api/feedback/send`) ist der einzige Weg, eine Meldung zu schicken; er
   schickt genau den geprüften Inhalt, jeden vorbereiteten höchstens einmal (Doppelklick sendet
   nicht doppelt). Ein Fehler, auch eine Zeitüberschreitung, lässt „Senden“ erneut zu: derselbe
   Inhalt mit derselben `rid` (zufällig je vorbereiteter Meldung) und neuer Nonce; der Worker
   antwortet mit derselben Nummer und speichert nur einmal. Vorher prüft der Launcher die Grenzen
   des Workers selbst (höchstens 32 Anhänge, zusammen 3 MB Text, Bild 5 MB, Anfrage 12 MB) und
   meldet „zu groß“ mit dem Hinweis, Anhänge abzuwählen.
5. Bestätigung bleibt stehen, bis man sie schließt: „Danke, angekommen!“ mit Feedback-Nummer
   `FB-XXXX-XXXX-XXXX-XXXX` und „Nummer kopieren“. Das Launcher-Log enthält nur die Nummer, nie den
   Inhalt. Die Nummer kommt mit Art, Addon und Zeit nach `feedbackSent` (die neuesten 20); eine
   gesendete Antwort schließt ihre Rückfrage im Fenster sofort, der Worker markiert sie als
   beantwortet.

**Datenschutz** (`feedback.go`):
- Gelesen werden nur `WTF/Account/<Konto>/SavedVariables/{Questbond,TankList,TavernHoldem}.lua`
  und die TOC-Dateien unserer Addon-Ordner. Kontoordner und Pfade gehen nicht mit (Konten heißen
  „Konto 1“, „Konto 2“ in Namensreihenfolge).
- Die SavedVariables werden geparst und neu geschrieben, nie roh gesendet. Ein Schlüssel wird in
  Wörter zerlegt (camelCase, Ziffern, jedes andere Zeichen trennt); enthält er eines der Wörter
  code, codes, groupcode, token, secret, pass, pw, pwd, auth, authorization, session, sessionid,
  cookie, apikey, key, keys, privatekey, hmac, sig, signature, salt, nonce, psk, bearer,
  credential, private oder ein Wort, das mit `passw` beginnt, wird sein Wert `"[entfernt]"`
  (ganze Teiltabellen mit). Ganze Wörter: „Decoder-Realm“, „Codex“, „monkey“ bleiben, „groupCode“,
  „api_key“, „sessionId“ gehen.
- Gruppencodes werden `[Gruppencode entfernt]`: alles in Code-Form (mit „GS“; ohne „GS“ in acht
  Vierergruppen mit Trennzeichen; 32 Zeichen am Stück in Großbuchstaben) und der eigene Code in
  jeder Schreibweise, die `ParseGroupCode` annimmt (Groß/klein, Trennzeichen, O für 0, I und L für
  1, mit oder ohne „GS“). Das gilt für Werte, Tabellenschlüssel, den Freitext, das Feld „Addon“
  und den Debug-Mitschnitt, dort über Eintragsgrenzen hinweg (die Nachrichten ohne Zeitstempel
  werden als ein Text geprüft). Kleingeschriebene Hex-Kennungen (32 Zeichen) bleiben stehen.
- Eine unlesbare Datei geht nur als Hinweis mit, ohne Inhalt und ohne Parser-Meldung.
- Charakternamen gehen nur mit, soweit sie in unseren SavedVariables stehen.
- Der /tl-debug-Ringpuffer (`TankListDB.debugLog`, 400 Einträge) wird als eigene Textdatei
  geschrieben, älteste Zeile zuerst (ab `next`, dann von vorn); in der Lua-Kopie steht an seiner
  Stelle ein Verweis.

**Nur unsere Gruppe** (Signatur, gleiche Ableitung in `feedback.go` und
`Companion/feedback/tools/derive.mjs`, fester Testvektor in beiden Tests):
- Gruppenkennung = HKDF(Code, Salz `GruppenStand/sync/v1`, `"feedback-id"`)[:16] hex,
  Schlüssel = HKDF(…, `"feedback"`). Getrennt von den Sync-Schlüsseln (`group-id`, `content`,
  `char-id`): wer den Feedback-Schlüssel hat, kann keine Quest-Stände lesen.
- Kopfzeilen `X-QB-Group`, `X-QB-Device` (zufällige Gerätekennung, `device` in der Konfiguration),
  `X-QB-Time`, `X-QB-Nonce`, `X-QB-Sig` = HMAC-SHA256(Schlüssel,
  `qbfb1\n<Pfad>\n<Gruppe>\n<Gerät>\n<Zeit>\n<Nonce>\n<SHA-256 des Inhalts>`).
- Der Worker kennt den Schlüssel nur für Gruppen auf seiner Zulassungsliste (KV `allow:<Gruppe>`),
  die der Owner mit `tools/allow-group.mjs` füllt; ein selbst erzeugter Code reicht nicht. Der
  Code selbst steht nie im Repo, in Tests (nur Wegwerf-Codes) oder Logs.
- Die Zulassungsliste enthält den abgeleiteten Feedback-Schlüssel, nicht den Code (bei HMAC
  unvermeidbar, Owner-Entscheidung 05.12.): wer KV lesen kann, kann Meldungen fälschen, aber
  weder den Code noch die Sync-Schlüssel ableiten; Abhilfe ist der Code-Wechsel.
- Reihenfolge im Worker: Kopfzeilen, Zeitfenster ±5 Minuten, `Content-Length`, Zulassung und
  Sperren (KV); erst dann der Inhalt, als Strom, der bei 12 MB abbricht (auch chunked), dann die
  Signatur. Danach im Durable Object `Guard` der Gruppe in einem Schritt: Nonce nur einmal
  (15 Minuten), bekannte `rid` → dieselbe Nummer, Tageszähler je Gruppe (60) und Gerät (10).
  Inhaltliche Grenzen: Text, Anhänge, Bild. Alles vor der geprüften Signatur und jede
  Wiederholung bekommt ein leeres 403. Restrisiko: Sperren und Zulassung (KV) wirken an anderen
  Standorten erst nach bis zu 60 s.
  Sperren von Gerät oder Gruppe über KV bzw. den Admin-Endpunkt mit `ADMIN_TOKEN`, ohne Release.
  Code-Wechsel nach einem Leck: [Companion/feedback/README.md](../Companion/feedback/README.md).

**Server** `questbond-feedback` (`Companion/feedback`, Muster wie `gruppenstand-sync`): Meldung
als JSON in KV `f:<Nummer>`, Bild als Bytes in `s:<Nummer>`, ein Jahr TTL; Nummer
`FB-XXXX-XXXX-XXXX-XXXX` mit 80 Zufallsbits, vom Worker nur vergeben, wenn `f:<Nummer>` frei ist
(nie überschrieben, auch nicht von einer anderen Gruppe); Nonces, Zähler und
`rid` im Durable Object `Guard` (SQLite, Migration `v1` in `wrangler.toml`). Der Empfang ist frei
von KI und verarbeitet nichts. Zwei Worker-Secrets, vom Owner gesetzt, gleiche Werte schließen
beide Rollen: `READ_TOKEN` (Kundendienst-Bot) liest nur die **Quarantäne-Sicht**
(`GET /v1/admin/quarantine…`): geschwärzt, von einem Workers-AI-Modell ohne Werkzeuge in ein
festes JSON-Schema eingeordnet, Anhänge nur maschinell ausgewertet (`versions.txt` mit Feld
`hinterher`, TankList-Debug als Zähler). Schema `qb-quarantaene/2`: je Feld eine geschwärzte
Paraphrase (≤ 300 Zeichen), dazu `kurz`, `konkreter_vorschlag`, `betroffene_funktion` (≤ 80),
`reproduzierbar` (ja/nein/unbekannt); Modell `@cf/qwen/qwen3.8-27b`. Sie entsteht beim ersten
Abruf und liegt danach in KV `q:<Nummer>`; höchstens 80 Modellaufrufe am Tag, darüber `wartet`.
Rückfragen (`r:<Nummer>`) setzt nur `ADMIN_TOKEN` (`tools/rueckfrage.mjs`). Rohtext, Anhänge und Bild
(`GET /v1/admin/feedback…`) sowie Zulassen, Entfernen und Sperren nur mit `ADMIN_TOKEN`.
Einzelheiten: [Companion/feedback/README.md](../Companion/feedback/README.md), Abschnitt
„Quarantäne“.

**Tests:** `feedback_test.go` (Testvektor, Filter, Debug-Log-Reihenfolge, nur unsere Dateien, kein
Kontoname/Pfad/Code, ohne Klick nichts gesendet, kein Doppelversand, kein Knopf für fremde oder
ungültige Codes, Grenzen, Senden nur aus dem Klick-Handler), `feedback_filter_test.go` (ganze
Wörter in Schlüsseln, „Decoder-Realm“ bleibt, Code-Schreibweisen, Code als Schlüssel, Code über
Debug-Einträge, Feld „Addon“, „zu groß“ vor dem Senden, Wiederholung nach verlorener Antwort),
`Companion/feedback/test` (ohne Code, fremder Code, gefälschte Signatur, Wiederholung auch
parallel, Zeitfenster, übergroß, chunked über der Grenze, Inhalt fremder Gruppen ungelesen,
Ratenlimit auch parallel, gleiche Nummer bei gleicher `rid`, Sperren, Code-Wechsel, Rollen von Lese- und Admin-Token), `Companion/test_feedback_e2e.sh` (echter Launcher gegen den
Worker-Code mit Wegwerf-Code: Anhänge, lesbarer Mitschnitt, Bild, kein Code, `versions.txt`,
fremde Gruppe; dazu das Fenster in Chrome/Chromium/Edge headless über `Companion/tools/ui_check.py`
mit echten Klicks und Tasten: „Inhalt anzeigen“ öffnet den Dialog im Fenster, keine leere
Überlagerung, Escape und „Schließen“ an jeder Stelle, Bilder vor/nach dem Klick nach `$SHOTS`),
`TestFeedbackVersionsFollowUpdateCheck` (`versions.txt` nach echten Update-Prüfungen: veraltet,
nichts zu tun, aktualisiert, Fehler). Seit 0.8.16 `feedback_questions_test.go` (ohne Klick nur
hello und die Nummernliste, nie Inhalt; nur eigene Nummern ≤ 60 Tage; unbekannte IDs, fremde
Nummern und Freitext in der Antwort fallen weg; Drosselung; keine Abfrage ohne eigene Meldungen
oder für fremde Gruppen; Antwort verknüpft, schließt die Frage; Felder, Grenze 1000 = Worker),
und das Ende-zu-Ende-Skript setzt eine Rückfrage mit `ADMIN_TOKEN` (mit `READ_TOKEN`: 403),
startet den Launcher neu, prüft den Punkt und beantwortet sie im Browser per Klick; `ui_check.py`
prüft dabei das Formular im DOM (drei kurze Felder, Fragen je Art, leeres Formular abgewiesen,
Prüfschritt, keine Überbreite; Bilder `feedback-formular.png`, `feedback-pruefen.png`).

## 20. „In Questie öffnen“ repariert, Startort, /qb debug (Addon 0.9.2, im Client ungeprüft)
- **Befund** (Owner aus dem Spiel, 05.12.: Klick tut nichts). Geprüft gegen Questie auf GitHub,
  Release `bundle/v12.18.0+v1.1.10` (Commit `6c70af1`, 02.12.2026, die aktuelle Forever-Version,
  `Questie_Forever.toc` Zeile 1 `Interface: 16001`, Zeile 25 `Version: 12.18.0`) und `master`
  (`84fb343`, 05.12.2026):
  - Questbond 0.5.0 rief `QuestieJourney.OpenSource("zone:<id>")`. Das gibt es nur auf `master`
    (`Modules/Journey/QuestieJourney.lua:139`), nicht im Release 12.18.0: dort hat
    `QuestieJourney.lua` nur `Initialize`, `BuildMainFrame`, `IsShown` (184),
    `ToggleJourneyWindow` (189) und die Quest-Ereignisse; `OpenSource` kommt im ganzen Release nicht vor.
  - `QuestieLoader:ImportModule` legt für jeden Namen eine leere Tabelle an und gibt nie `nil`
    zurück (`Modules/Libs/QuestieLoader.lua:165–178`). Der alte Code fand also immer ein Modul,
    sah `OpenSource == nil` und gab still `false` zurück.
  - Im Fenster gab es gar keinen Klick: der Tooltip versprach „Klick: Zone in Questie öffnen“,
    aber der Scroll-Inhalt hatte nur `OnHyperlinkEnter/Leave`.
  - Erreichbarkeit und Ladereihenfolge sind in Ordnung: `QuestieLoader` ist global
    (`QuestieLoader.lua:3`), `Questie` ebenso (`Modules/VersionCheck.lua:45`, AceAddon),
    `Questie.started` wird in `Modules/QuestieInit.lua:376` gesetzt. Questbonds TOC lädt nach
    `QuestieDB, Questie` (`## OptionalDeps`), aufgerufen wird ohnehin erst beim Klick.
  - Kein Taint- oder Secure-Thema: die Journey ist ein AceGUI-Fenster ohne geschützte Aufrufe;
    Questie öffnet sie selbst aus einem `MenuUtil`-Eintrag (`Modules/QuestieMenu/QuestieMenu.lua:537–543`).
- **Umsetzung** (`Q.OpenInQuestie(area, questID)`, `Q.QuestieState`, `T.OpenQuest`, `UI.LinkClick`;
  Tracker-Zeile und Fenster-Startseite nutzen denselben Weg). Zone ist die Questie-Zone der
  Quest (`zoneOrSort` > 0), sonst die aktuelle.
  1. hat Questie `QuestieJourney.OpenSource` (künftiges Release), dann `OpenSource("zone:<id>")`;
     dort gibt es nur Zonen und Fraktionen, keine einzelne Quest (`Modules/Journey/Data/JourneyPlaces.lua`).
  2. sonst wie Questies eigener Menüeintrag „Quests by Zone“: Zone und Quest vorwählen, dann
     `QuestieJourney.tabGroup:SelectTab("zone")` und `ToggleJourneyWindow()`, falls nicht offen.
     Vorwahl über die private Auswahl `QuestieJourney.private.lastZoneSelection =
     {Kategorie, Area, "a\001<questID>"}` (`QuestsByZoneTab.lua:118–131`, Kategorie aus
     `QuestieJourney.zones`). Der dritte Eintrag lässt den Reiter die Quest auswählen und Questies
     Questdetails zeigen (`QuestsByZone.lua:33–97`, aufgerufen in Zeile 115; die Quest wird in
     allen Kategorien der Zone gesucht). Kennt die Journey die Zone nicht, wird die alte Auswahl
     gelöscht, dann zeigt der Reiter die Zone des Spielers (`QuestsByZoneTab.lua:98–129`).
     Achtung: `presetZone` schreibt dabei innerhalb des `pcall` direkt in Questies privaten
     Zustand `lastZoneSelection` (kein öffentlicher Aufruf). Ändert Questie diese Struktur, fängt
     der `pcall` Fehler ab, eine falsche Vorwahl aber nicht; der Mitschnitt hält die Vorwahl fest.
  3. geht beides nicht (kein Questie, lädt noch, kein Weg) und ist die Quest nicht angenommen:
     Weltkarte auf der Zone des Questgebers, mit Kartenpunkt an seinem Standort (`Q.ShowOnMap`).
     Nur über den Client wie Questie auf Forever: `C_Map.OpenWorldMap(uiMapID)`, nie
     `WorldMapFrame:SetMapID` (Questie `Modules/QuestieCompat.lua:301–320`: das würde die Karte
     für die Sitzung tainten); Kartenpunkt mit `C_Map.CanSetUserWaypointOnMap` und
     `C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(uiMapID, x/100, y/100))`, alle drei
     in der Forever-API vorhanden ([C_Map](https://wowaddons.gg/forever-api/C_Map)). Erst die Karte,
     dann der Kartenpunkt: schlägt `OpenWorldMap` fehl („noapi“), wird kein Punkt gesetzt. uiMapID aus
     Questies `ZoneDB:GetUiMapIdByAreaId` (`Database/Zones/zoneDB.lua:142`), sonst die Karte des
     Spielers, wenn er in der Zone steht. Nicht im Kampf. Für angenommene Quests nicht: Questie
     selbst öffnet dafür auf Forever das Questlog über den Client (`Modules/Tracker/TrackerUtils.lua:86–96`).
  4. sonst eine Chatzeile statt Stille: Questie nicht geladen, lädt noch, Version ohne passenden
     Weg (mit Versionsnummer), Fehler von Questie (Text), im Kampf.
- **Startort im Tooltip** (nicht angenommene Quests): „Start: <NPC> in <Zone> (x, y)“ aus
  QuestieDB (`startedBy` → `NpcDB`/`ObjectDB`, erster Fundort in der Hauptzone aus `spawns`,
  Koordinaten 0–100 wie in Questie, nur übernommen, wenn x und y beide in 0–100 liegen,
  `T.StartText`). Angenommene Quests behalten „Abgabe: …“.
- **/qb debug [an|aus]** schreibt in `QuestbondDB.debugLog` (Ringpuffer 200, Einträge
  „<GetTime> <Text>“; ist die Schreibposition `next` keine ganze Zahl in 1–200, beginnt ein neues
  Protokoll): beim Einschalten Addon-, Client- und Questie-Version sowie die gefundenen
  Teile (`loader`, `addon`, `started`, `openSource`, `tabGroup`, QuestieDB). Jeder Klick auf eine
  Quest wird auch ohne Debug festgehalten: Zone, Quest, Ergebnis-Code, gefundene Teile, beim
  Kartenweg Startort, Koordinaten, uiMapID und ob der Kartenpunkt gesetzt wurde.
  Auf die Platte kommt das bei /reload oder Ausloggen; „Feedback senden“ im Launcher nimmt
  `QuestbondDB` ganz mit.
- **Tests:** `test_sim.lua` +30 (Release-Weg mit Vorwahl von Zone und Quest, schon offen,
  unbekannte Zone, `master`-Weg, nicht geladen, lädt noch, kein Weg, Fehler, Kampf, Klick im
  Fenster, Start-Tooltip mit Koordinaten, Kartenweg mit und ohne Kartenpunkt, Karte schlägt fehl ohne
  stehenden Punkt, angenommene Quest ohne Karte, Kampf, /qb debug an/aus mit Kopfzeile, Ringpuffer,
  kaputte Schreibposition 0/201/1,5/−3/NaN/Text).
- **Im Spiel prüfen:** Owner: `/qb debug`, auf eine Quest im Tracker und im Fenster klicken,
  `/qb debug aus`, `/reload`, dann im Launcher „Feedback senden“.

## 21. Nur wer weiter ist, zählt (Addon 0.9.2, Owner 05.12.)
- **Befund** (Fotos des Owners): „… and that note you found“ stand im Tracker, obwohl er sie fertig
  hatte und beide Freunde sie nur im Log; ebenso die Deadmines-Quests, die alle im Log hatten.
  Grund: „hat sie“ hieß „im Log oder abgegeben“, unabhängig vom eigenen Stand.
- **Regel** (`Core.STAGE`, `Core.MyStage`, `Core.FriendStage`, `Core.ZoneCatchUp`): Stufen
  nicht angenommen 0 < im Log 1 < fertig 2 < abgegeben 3. Eine Quest erscheint nur, wenn
  mindestens ein Freund in ihr weiter ist als ich. Wer gleich weit oder hinter mir ist, zählt
  nicht. `holders` sind nur die Freunde, die weiter sind; `has` hält für Punkte und Tooltip jeden
  Freund, der sie hat. „Alle anderen“ (`Core.Sections`, Modus „alle“) heißt: alle mit bekanntem
  Stand sind weiter. Ein unbekannter Stand ist kein leerer Punkt und zählt nie. Tooltip:
  „n von m Freunden sind weiter:“, darunter jeder Freund mit seinem Stand.
- **Bekannte Lücke:** Das Protokoll überträgt von Freunden nur „abgegeben“ (`q`) und „im Log“
  (`log`), nicht „fertig“. Ein fertiger Freund zählt wie „im Log“. Darum erscheint „Freund fertig,
  ich im Log“ noch nicht. Ein optionales Protokollfeld „fertig“, das ältere Clients ignorieren,
  kommt als eigenes Item; dann `FRIEND_READY_KNOWN` in `tests/test_core.lua` auf `true` setzen.
- **Tests:** `test_core.lua` +4: alle 16 Stufenpaare (ich × Freund), die Lücke als markierter
  Test (`PROTOKOLL-LUECKE`), der Wächter für die Fotos (ich fertig, Freunde nur im Log; ich im
  Log, Freunde im Log: nicht angezeigt), „Alle anderen“ nur, wenn alle weiter sind.
