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
| **FOR** | Forever übernimmt die Addon-Einschränkungen von Midnight: [Blizzards Entwicklerhinweise vom 15.09.2026](https://warcraft.wiki.gg/wiki/Patch_1.60.1/API_changes/notes), archiviert im Warcraft Wiki. [API-Dokumentation zu Zaubern für Forever](https://wowaddons.gg/forever-api/Unit) | 1.60.1 |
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
    Gruppencode; keine Daten Fremder. Feedback geht nur nach Klick, nur abgewählte Anhänge
    bleiben daheim, Codes/Schlüssel/Tokens werden vorher entfernt (Abschnitt „Feedback-Weg“).

## Zugriff durch Agenten

Kein Agent startet, bedient, beendet oder automatisiert den WoW-Client, auch zum Testen
und per Screenshot-Klickerei (EULA 1.C.2). Auf dem PC dürfen Agenten nur unsere
Addon-Ordner und SavedVariables lesen oder schreiben, installierte Versionen prüfen und
Logs lesen. Das ist nur bei geschlossenem WoW oder auf Wunsch des Owners erlaubt.

## Feedback-Weg (Launcher, „Feedback senden“)

Owner 05.12.2026: Hauptweg für Rückmeldungen der Freunde. Design: Questbond/DESIGN.md
Abschnitt 19, Server: [Companion/feedback/README.md](Companion/feedback/README.md).

- **Klickpflicht:** Keine Meldung wird von selbst gesendet. Öffnen des Formulars und „Weiter:
  prüfen“ lesen nur Dateien. Erst der Klick auf „Senden“ im Prüfschritt schickt die Meldung, genau
  mit dem angezeigten Inhalt und höchstens einmal; ein erneuter Klick nach einer
  Zeitüberschreitung schickt dieselbe Meldung (gleiche `rid`), der Worker speichert sie nur einmal.
  Belegt durch `TestFeedbackNothingSentWithoutClick`, `TestUISendsOnlyOnClick`,
  `TestFeedbackRetryAfterLostAnswerIsIdempotent` und `Companion/test_feedback_e2e.sh`.
- **Ohne Klick, offen benannt (Owner-Entscheidung 05.12.):** Ohne Klick fragt der Launcher signiert bei unserem
  eigenen Feedback-Worker, ob die Gruppe zugelassen ist (`/v1/hello`). Zeitpunkte: beim Start des
  Launchers, bei jeder Update-Prüfung (`Launcher.Check`: im Infobereich-Betrieb alle 30 Minuten,
  nach „Nach Updates suchen“ und nach einem Wechsel von WoW-Ordner oder Gruppencode), beim Öffnen
  oder Neuladen des Fensters. Gedrosselt: eine Anfrage nur, wenn seit der letzten mindestens
  10 Minuten vergangen sind oder sich der Gruppencode geändert hat, nie zwei gleichzeitig. Im
  Dauerbetrieb also etwa alle 30 Minuten, dazu höchstens alle 10 Minuten beim Öffnen des Fensters. Nur bei
  „zugelassen“ erscheint der Knopf. Diese Anfrage enthält nur die
  Feedback-Gruppenkennung (aus dem Code abgeleitet, nicht der Code) und die zufällige Geräte-ID
  des Launchers samt Zeit, Nonce und Signatur, keine Inhalte, keine Namen, keine Dateien. Sie
  geht nur an unseren Worker, der dabei nichts speichert.
- **Ohne Klick, neu ab Launcher 0.8.16 (Owner-Entscheidung 06.12., Item 174): Rückfragen abholen.**
  Direkt nach einem `/v1/hello` mit Antwort „zugelassen“, also zu denselben Zeitpunkten und mit
  derselben Drosselung, fragt der Launcher signiert `/v1/rueckfragen`, ob der Owner zu seinen
  eigenen Meldungen eine Rückfrage gestellt hat. Gesendet werden nur die eigenen Feedback-Nummern
  (`FB-…`, höchstens 20, höchstens 60 Tage alt), sonst nichts: kein Text, keine Dateien, keine
  Namen. Dafür merkt sich der Launcher in seiner Konfiguration je gesendeter Meldung Nummer, Art,
  Addon und Zeit (`feedbackSent`, die neuesten 20), nie den Inhalt. Ohne eigene Meldung oder für
  eine nicht zugelassene Gruppe geht diese Anfrage nicht raus. Die Antwort enthält nur IDs aus
  einer festen Liste (und bei „gelöst“ eine Versionsnummer nach Muster); der Launcher zeigt dazu
  eigene, übersetzte Texte, unbekannte IDs ignoriert er. Kein Freitext vom Server an den Launcher.
  Ein Punkt am Knopf „Feedback senden“ zeigt eine offene Rückfrage; **beantwortet wird nur per
  Klick**, als normale Meldung mit Prüfschritt und „Senden“. Rückfragen setzt nur `ADMIN_TOKEN`.
  Belegt durch `TestQuestionsWithoutClickSendOnlyNumbers` (ohne Klick nur `/v1/hello` und genau
  `{"ids": [...]}`), `TestQuestionsNotAskedWithoutReportsOrForForeignGroups`,
  `TestAnswerIsLinkedReport`, die Worker-Tests „follow-up questions …“ und
  `Companion/test_feedback_e2e.sh` Schritt 2–3.
- **Was gesendet wird:** Art, Addon, drei kurze Felder („Was hast du gemacht?“, „Was hast du
  erwartet?“, „Was ist passiert?“, bei einem Wunsch „Was willst du tun?“, „Was soll passieren?“,
  „Wozu?“; bis 0.8.15 ein Freitext), bei einer Antwort die Nummer und die Frage-ID, optional ein vom Spieler gewähltes oder eingefügtes Bild
  (kein automatisches Bildschirmfoto, kein Auslesen des Spielbilds, Punkt 4), dazu als einzeln
  abwählbare, vorher einsehbare Anhänge: Launcher- und Addon-Versionen (installiert und neueste
  laut Katalog, Zeitpunkt und Ergebnis der letzten Update-Prüfung; Fehlertexte ohne WoW-Pfad,
  Benutzerordner und Gruppencode), Betriebssystem, je
  WoW-Konto die SavedVariables von Questbond, TankList und Tavern Hold'em sowie der
  /tl-debug-Mitschnitt von TankList als lesbarer Text. Keine anderen Dateien, keine fremden
  Addons, keine Kontoordner-Namen, keine Pfade.
- **Abwahl:** Jeder Anhang hat einen Haken; ohne Haken geht er nicht mit. Das Bild lässt sich
  entfernen.
- **Filter:** Vor der Anzeige werden aus den SavedVariables die Werte aller Schlüssel entfernt,
  deren Name ein Wort wie code, token, secret, passw…, auth, session, cookie, key, apikey, hmac,
  sig, signature, salt, nonce, psk, bearer, credential oder private enthält (ganze Wörter, also
  nicht „Decoder-Realm“). Gruppencodes in jeder Schreibweise, die der Launcher annimmt (mit oder
  ohne „GS“, Trennzeichen, Groß/klein, O/I/L), werden aus Werten, Tabellenschlüsseln, dem
  Debug-Mitschnitt (auch über Eintragsgrenzen), dem Freitext und dem Feld „Addon“ entfernt
  (Tests in `feedback_test.go` und `feedback_filter_test.go`, je Fall einer). Charakternamen nur,
  soweit sie in unseren SavedVariables stehen.
- **Nur unsere Gruppe:** signiert mit einem aus dem Gruppencode abgeleiteten Schlüssel (eigener
  Kontext `feedback`), der Worker nimmt nur zugelassene Gruppen an; Zeitfenster, Nonce und
  Tageslimits je Gruppe und Gerät atomar in einem Durable Object; Inhalt erst nach den billigen
  Prüfungen und höchstens 12 MB gelesen; Sperren von Gerät oder Gruppe ohne Release.
- **Zulassungsliste (Owner-Entscheidung 05.12.):** Sie enthält den abgeleiteten
  Feedback-Schlüssel, nicht den Code; bei HMAC muss der Prüfer den Schlüssel kennen. Wer KV
  lesen kann, könnte damit Meldungen fälschen, aber weder den Gruppencode noch die
  Sync-Schlüssel ableiten. Abhilfe ist der Code-Wechsel (Schritte in der Server-README).
- **Lesen und Verwalten getrennt (Owner-Entscheidung 05.12.):** Zwei Worker-Secrets.
  `READ_TOKEN` liefert nur die Quarantäne-Sicht (nächster Punkt); ihn hält der Kundendienst-Bot.
  `ADMIN_TOKEN` liest Rohtext, Anhänge und Bild und darf zulassen, entfernen, sperren und
  entsperren; er liegt nur beim Owner (Schlüsselbund `questbond-feedback-admin-token`, genutzt von
  `allow-group.mjs`). Ohne `ADMIN_TOKEN` kann niemand zulassen; gleiche Werte für beide schließen
  beide Rollen. Belegt durch die Worker-Tests „roles“ und „without ADMIN_TOKEN“.
- **Quarantäne (Owner 05.12., Item 171):** Was fremden Text liest, hat keine Werkzeuge; was
  Werkzeuge hat, liest keinen fremden Text. Der Lese-Token liegt im Schlüsselbund desselben
  Mac-Benutzers, jeder Agent kann ihn holen; deshalb liefert er technisch nichts Rohes mehr
  (Rohabruf = 403). Der Worker schwärzt Links, Kartennummern (Luhn), IBANs (Prüfsumme), lange
  Kontonummern, E-Mail-Adressen, Gruppencodes und Pfade, ordnet den geschwärzten Text mit einem
  Workers-AI-Modell ohne Werkzeuge in ein festes JSON-Schema ein, prüft es selbst und verwirft
  alles andere („unlesbar“). Anweisungen, Kauf-, Bestell- und Zahlungsaufforderungen werden nach
  festen Mustern erkannt und enden als „sonstiges“ mit festem Satz. Anhänge wertet nur Code aus
  (Versionen, Feld „hinterher“, Debug-Zähler). Wer was sieht: Modell nur den geschwärzten Text,
  Bot nur die Sicht, Owner alles. Einzelheiten:
  [Companion/feedback/README.md](Companion/feedback/README.md), Abschnitt „Quarantäne“. Tägliche
  Wächter-Probe gegen den echten Worker mit präparierten Meldungen einer Probe-Gruppe (ein Tag
  Lebensdauer, eigenes Tageslimit); echte Meldungen öffnet nur die Quarantäne.
- **KI nicht beim Empfang (frühere Owner-Vorgabe, bleibt):** Annahme und Speichern laufen ohne
  KI. Das Modell läuft erst beim ersten Abruf der Quarantäne-Sicht, einmal je Meldung, Ergebnis
  in KV gecacht, höchstens 80 Aufrufe am Tag (darüber „wartet“, keine Kosten). Workers AI ist im
  Free-Plan enthalten (10.000 Neuronen am Tag; das Standardmodell `@cf/qwen/qwen3.8-27b` braucht
  etwa 96 je Meldung); der Text verlässt Cloudflare dabei nicht. Ein Modell, dessen Antwort auf
  einen externen Anbieter hindeutet (Gemma 4 meldete sich als `…-external`, 06.12.), wird nicht
  Standard, solange das ungeklärt ist ([Messung](docs/research/feedback-quarantaene/modellvergleich.md)).
- **Kein Spieleingriff:** Der Launcher liest dafür nur unsere SavedVariables und Addon-Ordner
  (Punkt 9), startet oder steuert WoW nicht. Der Feedback-Worker berührt das Spiel nie.

## Belege für Setter mit geheimen Werten

Blizzard gibt bestimmte Setter ausdrücklich für geheime Werte aus Addon-Code frei. Nur solche
Setter dürfen geheime Werte erhalten, und nur unverändert.

- **`SetAlphaFromBoolean`** (TankList seit 1.5.2, Unterbrechbarkeit von Gegnerzaubern; seit
  1.6.0 für das Schild-Symbol; seit 1.9.0 für die Gruppenziel-Punkte mit dem geheimen Ergebnis von
  `UnitIsUnit(party1target, nameplateN)`, `SecretWhenUnitComparisonRestricted`, Belege in
  TankList/DESIGN.md, „Gruppenziele“; seit 1.10.0 für die grüne Ebene der Tank-Aggro-Kante mit dem
  geheimen `isTanking` aus `UnitDetailedThreatSituation(Tank, nameplateN)`,
  `SecretWhenUnitThreatValuesRestricted`, Belege in TankList/DESIGN.md, „Tank-Aggro“). Blizzard,
  Forever 1.60.1, [UnitFrameUtil.lua, Zeile 487](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_UnitFrame/Shared/UnitFrameUtil.lua#L487):
  „Tainted callers must apply showRoleIcon with SetAlphaFromBoolean; SetShown does not accept
  secret arguments from tainted execution.“ Dazu die API-Doku
  [SimpleFrameAPIDocumentation.lua, Zeile 1145–1156](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleFrameAPIDocumentation.lua#L1145-L1156)
  und [SimpleRegionAPIDocumentation.lua, Zeile 134–145](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleRegionAPIDocumentation.lua#L134-L145):
  `SetAlphaFromBoolean`, `SecretArguments = "AllowedWhenTainted"`,
  `SecretArgumentsAddAspect = { Enum.SecretAspect.Alpha }`.
- **`SetVertexColorFromBoolean`** (TankList 1.6.0, Füllfarbe der Zauberleiste bei geheimer
  Unterbrechbarkeit; Freigabe Bibi 05.12.2026: reine Anzeige wie `SetAlphaFromBoolean`, kein
  Vergleich, kein Speichern, kein Protokollieren, auch nicht in `/tl debug`, dort nur
  `colour=boolean` bzw. der `pcall`-Fehler; neutral bleibt der Rückfall). Blizzard, Forever 1.60.1,
  [SimpleRegionAPIDocumentation.lua, Zeile 204–216](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleRegionAPIDocumentation.lua#L204-L216):
  `SetVertexColorFromBoolean(value, colorIfTrue, colorIfFalse)`,
  `SecretArguments = "AllowedWhenTainted"`,
  `SecretArgumentsAddAspect = { Enum.SecretAspect.VertexColor, Enum.SecretAspect.Alpha }`.
  Dieselbe Familie wie `SetAlphaFromBoolean` (Zeile 134–145 derselben Datei).
- **`FontString:SetFormattedText`, `StatusBar:SetStatusBarColor`, `FontString:SetTextColor` mit
  Ergebnissen von `UnitPowerPercent`** (TankList 1.8.0, Heiler-Mana bei geheimem Wert). Blizzard,
  Forever 1.60.1, [UnitDocumentation.lua, Zeile 2837–2857](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L2837-L2857):
  `UnitPowerPercent(unitToken, powerType, unmodified, curve)` wertet eine vom Addon übergebene Kurve
  im Client aus („the result of evaluating the curve with the percentage as the input“), das
  Ergebnis ist geheim wie der Wert. Die Setter sind `SecretArguments = "AllowedWhenTainted"`
  ([SimpleFontStringAPIDocumentation.lua, Zeile 539 und 675](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleFontStringAPIDocumentation.lua#L539),
  [SimpleStatusBarAPIDocumentation.lua, Zeile 282](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleStatusBarAPIDocumentation.lua#L282)).
  Dieselbe Art wie `SetVertexColorFromBoolean`: Der Client wählt die Farbe, TankList erfährt den
  Wert nicht. `/tl debug` schreibt nur `text=client colour=client`.
- **`FontString:SetText`, `StatusBar:SetMinMaxValues`, `StatusBar:SetValue`** (TankList 1.5.1):
  ebenfalls `SecretArguments = "AllowedWhenTainted"`, Quellen in
  [TankList/DESIGN.md](TankList/DESIGN.md).

## Stand je Addon (07.12.2026)

Legende: **konform** = nach heutigem Wissen erlaubt; **prüfen** = vermutlich erlaubt, aber
Wortlaut nicht eindeutig; **Risiko** = konkreter Verstoß oder naheliegender Verstoß.

| Teil | Stand | Begründung |
| --- | --- | --- |
| **Questbond** (Addon) | konform | Kostenlos, MIT, offener Code, keine Werbung. Nur Whisper-Addon-Nachrichten an selbst eingetragene Freunde, eigene Drosselung (Vorrat 8, 1/s) unter der Servergrenze, wertet Throttle/Lockdown aus (`Questbond/Comm.lua`). Daten nur aus der offiziellen Quest-API. Neu laden nur per Klick oder `/qb reload`, nie im Kampf (`Questbond/Main.lua`). Bildschirm-Auslesen wurde bewusst verworfen (`Questbond/DESIGN.md` Abschnitt 12.1). 0.9.2 (Prüfliste 1–11 geprüft): Klick auf eine Quest öffnet Questies Journey bzw. die Weltkarte mit Kartenpunkt nur per Klick, nicht im Kampf, Karte nur über `C_Map.OpenWorldMap`/`SetUserWaypoint` (offizielle API, keine Taint-Umgehung); `/qb debug` schreibt nur in die eigenen SavedVariables. |
| **TankList** | konform | 1.10.0: Prüfliste 1–11 geprüft. Neu ist eine reine Anzeige im Modus DD/Heiler: eine schmale Kante je Zeile (grün = ein Tank der Gruppe hat den Gegner, orange = nicht) und ein kurzer Satz statt des Titels („Tank hält alle“, „2 nicht am Tank“, „1 auf dir!“, „1 auf Heiler!“, „Tank tot“). Keine Aktion, kein Link, kein Klick, kein Zielwechsel (1, 3). Gelesen werden nur offizielle Werte: `UnitGroupRolesAssigned` (für Mitglieder lesbar), `UnitIsConnected`, `UnitIsDeadOrGhost`, `UnitThreatSituation` und `UnitDetailedThreatSituation` des Tanks gegen die eigenen Nameplate-Tokens (4). Ist der Wert geheim, geht `isTanking` unverändert an `Texture:SetAlphaFromBoolean` (`AllowedWhenTainted`, Belege unten); der Client zeigt Grün oder nicht. Der Addon-Code vergleicht, zählt, speichert, verzweigt und protokolliert den Wert nicht, `/tl debug` schreibt nur `secret`; eine Zahl im Satz gibt es nur aus lesbaren Werten (4). Zu 5: Blizzards eigene UI zeigt dasselbe ohne Addon: Gruppen- und Schlachtzugsrahmen leuchten, wenn ein Mitglied Aggro hat (`UnitThreatSituation(Mitglied)`, [CompactUnitFrame.lua, Zeile 599–627 und 920–928](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_UnitFrame/Shared/CompactUnitFrame.lua#L599-L627)), und Namensplaketten zeigen die Bedrohung ([Blizzard_NamePlateUnitFrame.lua, Zeile 646–649](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_NamePlates/Blizzard_NamePlateUnitFrame.lua#L646-L649)). Blizzard stuft genau diese Abfrage (Verbündeter gegen Namensplakette) als „generally not secret“ ein (SecretPredicatesDocumentation.lua, Zeile 160–168), gibt sie also zur Anzeige frei. TankList fasst das nur für die gelisteten Gegner zusammen, rät nichts aus geheimen Werten nach (kein Kampflog, keine Tank-Erkennung über Klasse) und löst nichts aus; es gibt also keinen Vorteil über die Standard-UI hinaus. Keine Addon-Nachrichten (6). Kein neues `OnUpdate`: Bedrohungs-Events (nur solange es einen Tank gibt) erhöhen Zähler, der 150-ms-Takt fragt nur bei Änderung neu, höchstens 16 Zeilen × 4 Tanks × 2 Aufrufe; der Satz zählt nur Felder der Zeilen (7). Diagnose lokal im bestehenden 400er-Puffer (11). Im Client ungeprüft. 1.9.0: Prüfliste 1–11 geprüft. Neu ist eine reine Anzeige: kleine Punkte in Klassenfarbe vor dem Gegnernamen, welche Mitglieder der eigenen Gruppe (im Schlachtzug der Untergruppe, höchstens vier) ihn im Ziel haben, dazu Namen im Tooltip. Keine Aktion, kein Klick, kein Zielwechsel (1, 3). Gelesen werden nur offizielle Werte: `UnitExists`, `UnitCanAttack`, `UnitIsConnected`, `UnitIsDeadOrGhost` (ohne Geheim-Flag), `UnitIsUnit` und lesbare GUIDs. Im Dungeon und Schlachtzug ist `UnitIsUnit` mit zusammengesetztem Token geheim; der Boolean geht unverändert an `SetAlphaFromBoolean` (`AllowedWhenTainted`, derselbe Setter wie seit 1.5.2, Belege unten). Der Client zeigt oder verbirgt den Punkt; der Addon-Code vergleicht, speichert, verzweigt und protokolliert den Wert nicht, `/tl debug` schreibt nur `secret`. Ist der Vergleich nicht erlaubt (`CanCompareUnitTokens` falsch) oder scheitert er, bleibt der Punkt weg (4). Zu 5: Die Standard-UI zeigt Ziele der Gruppe nur einzeln (Ziel des Ziels, `/assist`); TankList zeigt nichts, was die API nicht ausdrücklich zur Anzeige freigibt, und trifft keine Entscheidung auf geheimen Werten. „Greift an“ wird nicht gezeigt und nicht nachgebaut (kein Kampflog). Keine Addon-Nachrichten (6). Kein neues `OnUpdate`: Events je Mitglied erhöhen einen Zähler, der 150-ms-Takt vergleicht nur bei Änderung neu (7). Im Client ungeprüft. 1.8.0: Prüfliste 1–11 geprüft. Neu ist eine reine Anzeige, die Heiler-Manaleiste im Modus Tank. Sie hat keine Aktion, keinen Link und keinen Klick (1, 3). Gelesen werden nur offizielle Werte der eigenen Gruppenmitglieder: Rolle, Klasse, Ressourcentyp, tot/offline und die Trink-Aura. Das zeigt Blizzards eigener Gruppenrahmen ebenso (Manabalken in `CompactUnitFrame`, Buffs), es gibt also keinen Vorteil über die Standard-UI hinaus (5). Ist Mana geheim, geht der Wert unverändert an `SetMinMaxValues`/`SetValue`. Prozent und Rot unter 30 % rechnet der Client selbst über `UnitPowerPercent` mit einer Kurve und gibt sie an `SetFormattedText`, `SetStatusBarColor` und `SetTextColor`. Alles ist `AllowedWhenTainted`, der Addon-Code vergleicht, speichert und protokolliert den Wert nicht (4, Belege unten und in TankList/DESIGN.md, „Heiler-Mana“). Die Trink-Aura nutzt `GetAuraDataBySpellName`; unter Kampfsperren liefert sie nichts und bleibt dann leer. Keine Addon-Nachrichten (6). Kein neues `OnUpdate`, Mana kommt nur über Unit-Events der höchstens vier Heiler, die Diagnose nur bei Änderung (7). Im Client ungeprüft. 1.7.0: Prüfliste 1–11 geprüft. Zeilennummern, Fußzeile und Tooltip sind reine Anzeige (1). Neu sind eigene Tasten (`Bindings.xml`) für „nächster/vorheriger Eintrag“ und je Zeile. Jede Taste löst genau einen Zielwechsel aus, nur auf Tastendruck des Spielers, über Blizzards eigenes Gerüst für sichere Knöpfe: `SecureActionButtonTemplate` mit `type = "target"`, dazu ein offen lesbares Schnipsel über `SecureHandlerWrapScript`, das im geschützten Umfeld nur `UnitExists`/`UnitIsDead` und die Attribute der eigenen Zeilen nutzt. Kein Wiederholen, kein Auslösen ohne Taste, kein Zaubern (3). Nur offizielle API. Die Tab-Reihenfolge (`TargetNearestEnemy`, nur für Blizzard-Code) wird weder gelesen noch verändert (4). Im Kampf geht der Tastenweg nur über die Zeilen, die bei Kampfbeginn feststanden. Er nutzt keinen geheimen Wert und keine neue Information, er ersetzt nur den Klick auf eine Zeile (5). Kein neues `OnUpdate`, Tasten werden bei `UPDATE_BINDINGS` gelesen (7). Quellen in TankList/DESIGN.md, „Klicken und Tastenweg“. Im Client ungeprüft. 1.6.3: Prüfliste 1–11 geprüft. Neu gelesen werden nur `IsInInstance` und `UnitAffectingCombat` des Gegners, beide ohne Secret-Flag (Belege in TankList/DESIGN.md, „Gruppenbezug“). Im Dungeon und Schlachtzug zeigt TankList damit nur, dass ein Gegner kämpft, nicht wer die Aggro hat, und baut keine gesperrten Werte nach (4–5). 1.6.2: Prüfliste 1–11 geprüft, nur Fehlerfestigkeit, Hinweiszeile und Diagnose. Kein neuer API-Zugriff. Geheime Größen werden nicht mehr verglichen, sondern über `issecretvalue` übergangen (4–5). Die graue Hinweiszeile ist reiner Text, ohne Link und ohne Aktion (1, 3). Fehler stehen einmal im Chat, höchstens fünf je Sitzung. Neue Diagnosezeilen nur bei Änderung, im bestehenden 400er-Puffer und im 150-ms-Takt (7). 1.6.1: Prüfliste 1–11 geprüft. 1–2 und 8–10 unverändert erfüllt. Größe ändern nur per Mausdruck auf den Griff nach `/tl unlock`, außerhalb des Kampfes, mit Blizzards `StartSizing`/`StopMovingOrSizing`; seit 1.6.1 ab Breite 160, Schrift und Spalten skalieren nur beim Laden und Ziehen, also nie im Kampf (3). Gegnerzauber kommen aus `UnitCastingInfo`/`UnitChannelInfo` und den `UNIT_SPELLCAST_*`-Events der eigenen Nameplate-Tokens. Forever hält sie für Gegner immer geheim. Ob ein Zauber läuft, entscheiden nur Start-/End-Events und das nie geheime `isTradeskill`, kein geheimer Wert. Name und Zeiten gehen unverändert an Setter, die Blizzard für geheime Werte aus Addon-Code freigibt (`AllowedWhenTainted`), der Client zeichnet sie. Der Addon-Code wertet sie nie aus. Geheime Unterbrechbarkeit geht unverändert an `Texture:SetVertexColorFromBoolean` (Füllfarbe) und `Frame:SetAlphaFromBoolean` (Schild), der Client wählt (Belege unten). Kein Verzweigen, Speichern oder Protokollieren des Werts (4–5). Keine Addon-Nachrichten (6). Bestehender 150-ms-Takt, Diagnose nur auf Befehl, auf 400 Einträge begrenzt, geheime Werte nur als Marker (7). Das Protokoll liegt lokal in TankListDB, der Spieler gibt seine Datei selbst weiter (11). Quellen in [TankList/DESIGN.md](TankList/DESIGN.md). Im Client durch den Owner oder Freunde mit `/tl debug` zu bestätigen (MID, FOR). |
| **Tavern Hold'em** | prüfen | Nur Spielchips in den SavedVariables, kein Gold, kein Echtgeld, kostenloses Nachkaufen (`/poker rebuy`), keine Rangliste. EULA 1.C.3 (v) verbietet Wetten auf den Ausgang „of Blizzard's Games“ auch ohne Echtgeld. Ein Pokerspiel im Addon ist kein Ereignis eines Blizzard-Spiels, die Chips haben keinen Wert; nach heutigem Wortlaut also kein Verstoß. Unklar: (a) ob Blizzard simuliertes Glücksspiel unter AOP 6 (Altersfreigabe) anders sieht, (b) wenn Spieler privat Gold auf Chipstände setzen, wäre das ihr Verstoß; das Addon darf das nie erleichtern (kein Gold-Feld, kein Handel, keine Auszahlung). Nachrichten über `PARTY`/`RAID`/`WHISPER` mit Byte-Drosselung (`TavernHoldem/Net.lua`). 0.5.0/0.5.1 (Tisch-Layout, Menü, Rebuy-Knopf, Blinds-Knopf, Minimap-Knopf ohne Bibliothek, Fenstergröße per Griff nur außerhalb des Kampfes): Prüfliste 1–11 geprüft, kein neues Risiko. Jeder Menüeintrag und Knopf handelt nur nach Klick und ruft dieselbe Funktion wie der Befehl (3), keine neue Addon-Nachricht (6), kein neues `OnUpdate` (7), weiter nur Spielchips (8). |
| **Questbond Launcher** (`Companion/`) | prüfen | Liest SavedVariables (vom Addon selbst geschrieben) und schreibt `QuestbondData/Data.lua` sowie die Addon-Ordner unter `Interface/AddOns`. Ändert keine Spieldateien, liest keinen Spielspeicher, startet oder steuert WoW nicht, beendet nur eigene alte Apps (`KillOldApps`). Gleiches Muster wie WeakAuras Companion, Raider.IO-Client, CurseForge. Unklar: EULA 1.C.2.d und 1.C.6 verbieten „nicht ausdrücklich erlaubte“ Software, die Informationen „reads“ bzw. Gameplay „facilitates“. Blizzard hat solche Companion-Apps nie ausdrücklich erlaubt, duldet sie aber seit Jahren. Deshalb „prüfen“, nicht „konform“. „Feedback senden“ (Prüfliste 1–11 geprüft): liest nur dieselben Dateien, sendet nur nach Klick, nur an unseren Worker, nur für die zugelassene Gruppe, ohne Bildschirmfoto und ohne Codes (Abschnitt „Feedback-Weg“); ändert an der Einstufung nichts. 0.8.15 (Prüfliste 1–11 geprüft, kein neues Risiko): „Inhalt anzeigen“ als eigener Dialog mit Escape/Schließen (reine Anzeige, liest und sendet nichts Neues); `versions.txt` nennt zusätzlich die neuesten Versionen laut Katalog und die letzte Update-Prüfung des Launchers, nur eigener Launcher-Zustand, weiter erst nach Klick auf „Senden“. Feedback-Quarantäne im Worker (Prüfliste 1–11 geprüft, kein neues Risiko für die Spielregeln): betrifft nur unseren Server und wer dort was lesen darf, Launcher und Addons unverändert; Punkt 11 gestärkt (Bot sieht keine Rohtexte mehr). 0.8.16 (Prüfliste 1–11 geprüft, Item 174): drei kurze Felder statt eines Freitexts, wieder erst nach Klick auf „Senden“; neu ohne Klick das Abholen von Rückfragen zusammen mit `/v1/hello` (nur die eigenen Feedback-Nummern gehen raus, nur feste Frage-IDs kommen zurück, Antworten nur per Klick; Owner-Entscheidung 06.12., Abschnitt „Feedback-Weg“). Berührt das Spiel nicht (3, 4, 9 unverändert), kein neues Risiko für die Spielregeln; für Punkt 11 ein offen benannter neuer Datenfluss ohne Inhalt. Quarantäne-Schema `qb-quarantaene/2` mit Modell Qwen 3.8 27B, Tageslimit 80. |
| **Release-Notizen für alle drei Addons und den Launcher** | konform | Prüfliste 1–11 für die Änderung geprüft. Die Pipeline erzeugt aus Versionsabschnitten reine Veröffentlichungs- und Anzeigetexte. Sie greift weder auf den Client noch auf Feedback-Inhalte zu. Ein öffentlicher Client-Beleg enthält nur die zugehörige Feedback-Nummer, ohne Namen, Anhänge oder Berichtstext (11). Die Einstufungen der Produkte oben gelten weiterhin. |

## Wächter (automatische Prüfungen)

Die Prüfliste oben bleibt Handarbeit. Zwei Regeln des öffentlichen Repos prüft die Maschine:

| Regel | Wächter | Wo |
| --- | --- | --- |
| Nur die noreply-Adresse `351628527+luigibeton@users.noreply.github.com` als Autor und Committer jedes Commits und als Tagger annotierter Tags (keine private Mail-Adresse öffentlich) | lokal: pre-push-Hook (Commits); CI: Workflow `Waechter` bei jedem Push (alle Zweige und Tags) und Pull Request, prüft `before..after` bzw. neue Zweige/Tags gegen `origin/main`, dazu den Tagger | `.git/hooks/pre-push`, [.github/workflows/waechter.yml](.github/workflows/waechter.yml), [.github/waechter.sh](.github/waechter.sh) |
| Keine Secrets (Tokens, Schlüssel, Passwörter) im Repo | CI: gitleaks 8.21.2 (feste Version, Prüfsumme) über denselben gepushten Bereich | dieselben Dateien |

Release: `release.yml` ruft den Wächter als ersten Job im selben Lauf auf (`uses:
./.github/workflows/waechter.yml`), `test` und damit alle Build- und Release-Jobs hängen per
`needs` davon ab. Grund: `needs` wirkt nur innerhalb eines Laufs; ein getrennter Workflow über
`workflow_run` oder eine Statusabfrage hätte Wettlauf und Lücken (Tag-Push, Neustart einzelner Jobs).
Lokaler Test: `GITLEAKS=/pfad/zu/gitleaks tests/test_waechter.sh` (falscher Autor, Committer,
Tagger, Fake-Secret → rot; sauberer Commit/Tag → grün).

Der Wächter prüft mit erzeugten Probe-Releases auch die Regel für Client-Belege. Ein fehlender
oder ungültiger Beleg erzeugt je Version das Etikett „im Client ungeprüft“ und lässt das Release
weiterlaufen. Die Probe läuft lokal mit `python3 -I tests/test_release_notes.py`.

## Offene Punkte

- Eine eigene Forever-Regelseite von Blizzard gibt es (Stand 05.12.2026) nicht. Die
  Entwicklerhinweise zu den API-Einschränkungen sind im Warcraft Wiki archiviert (FOR).
- Die AOP ist alt (2009). Sie gilt laut Blizzard-Forum weiter, ein neueres Dokument wurde nicht gefunden.
- Die TSA ist von 2016; maßgeblich ist die EULA von 2024.
