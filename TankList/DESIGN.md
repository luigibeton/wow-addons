# TankList – Design

Bedienung und Verhalten stehen in [README.md](README.md), Änderungen in [CHANGELOG.md](CHANGELOG.md).

## Nutzungsbedingungen

Jede Änderung wird vor dem Release gegen die Prüfliste in [COMPLIANCE.md](../COMPLIANCE.md) geprüft
(Blizzard-EULA, UI Add-On Development Policy, Forever-Einschränkungen). TankList ist ein Combat-Addon: es zeigt nur, was die Addon-API unter Midnight/Forever freigibt, und baut gesperrte Werte nie nach. Im Zweifel nicht bauen,
sondern den Owner fragen.

## Quellenstand

Alle API-Angaben stammen aus Blizzards UI-Quellen für Forever 1.60.1 (Build 71309),
gespiegelt in [Gethe/wow-ui-source, Zweig `forever`, Commit e52e9b1](https://github.com/Gethe/wow-ui-source/tree/e52e9b10ac9a55e7e3a7956f407da0872bf8a922).
Geprüft am 05.12.2026. Die Mock-Tests (`tests/test_logic.lua`) übernehmen Rückgabe-Reihenfolge,
`NeverSecret`-Felder, `SecretArguments` und `IsProtectedFunction` aus diesen Dateien.
Kein Agent startet oder bedient den Client ([COMPLIANCE.md](../COMPLIANCE.md)). Belege aus dem
echten Client kommen nur über `/tl debug` von Spielern.

## Größenänderung (1.5.1)

**Ursache in 1.4.0–1.5.0:** Leere klickbare Zeilen (`SecureUnitButtonTemplate`) sind nur
unsichtbar (Alpha 0), nehmen aber weiter Mausklicks an. Die Zeile unter der letzten
belegten lag immer über dem Fußbereich mit dem Griff, auf derselben Frame-Ebene wie der
Griff (beide Fenster-Ebene + 1). Der Klick landete in der leeren Zeile. Erst mit zehn
und mehr Gegnern lag der Griff frei. Belegt durch den Code, im Client noch durch
`/tl debug` zu bestätigen.

**Lösung nach Blizzards Muster:** Der Chat-Rahmen von Forever nutzt einen Button mit
`OnMouseDown` → `StartSizing("BOTTOMRIGHT")` und `OnMouseUp` → `StopMovingOrSizing()`
([FloatingChatFrame.xml](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_ChatFrameBase/Mainline/FloatingChatFrame.xml#L464-L502)).
TankList macht es genauso:

- Fenster `SetResizable(true)` und `SetResizeBounds(304, 50, 640, 578)`. Forever 1.60.1 hat
  `SetResizeBounds`, `SetMinResize`/`SetMaxResize` gibt es dort nicht
  ([SimpleFrameAPIDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleFrameAPIDocumentation.lua#L1437-L1458)).
- Griff 16×16 mit `EnableMouse(true)`, Frame-Ebene Fenster + 10 (über Zeile +1, Balken +2,
  Spalten +3/+4), Blizzards Größengriff-Texturen.
- Leere klickbare Zeilen schalten außerhalb des Kampfes `EnableMouse(false)`. Damit blockieren
  sie weder den Griff noch Klicks in die Spielwelt.
- `StartSizing`, `StopMovingOrSizing`, `EnableMouse`, `SetPoint`, `SetWidth`/`SetHeight` sind
  `IsProtectedFunction` ([SimpleFrameAPIDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleFrameAPIDocumentation.lua#L1559-L1578),
  [SimpleScriptRegionResizingAPIDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleScriptRegionResizingAPIDocumentation.lua)).
  Das Fenster ist durch seine sicheren Zeilen geschützt. Deshalb nur außerhalb des Kampfes:
  Der Griff ist nur nach `/tl unlock` und ohne Kampf sichtbar. `PLAYER_REGEN_DISABLED` läuft
  noch vor der Kampfsperre und beendet ein laufendes Ziehen samt Speichern.
- Während des Ziehens folgt das Layout über `OnSizeChanged`. Beim Loslassen werden Breite,
  Höhe und Position in `TankListDB` gespeichert. Ist die Höhe nicht größer als die
  automatische, folgt die Höhe wieder der Liste.

## Gegnerzauber (1.5.1)

**Ursache in 1.5.0:** `UnitCastingInfo`/`UnitChannelInfo` und die `UNIT_SPELLCAST_*`-Events
tragen `SecretWhenUnitSpellCastRestricted`
([UnitDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L828-L892)). Laut Blizzard heißt das:
„Guarded APIs and events produce secret values if the unit being queried for cast
information is not the player or their pet. Individual spells may be flagged as never or
always secret, which takes priority.“
([SecretPredicatesDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicatesDocumentation.lua#L115-L118)).
Gegnerzauber sind in Forever also immer geheim, nicht nur im Kampf. 1.5.0 verwarf geheime
Namen und zeigte deshalb nie einen Zauber.

**Lösung:**

- *Wann:* Ein kleiner Frame je Unit-Token (`target`, `nameplate1`–`40`) registriert mit
  `RegisterUnitEvent` `UNIT_SPELLCAST_START/STOP/FAILED/INTERRUPTED`,
  `CHANNEL_START/STOP` und `EMPOWER_START/STOP`, wie Blizzards Zauberleiste
  ([CastingBarFrame.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_UIPanels_Game/Shared/CastingBarFrame.lua#L229-L250)).
  Der Token kommt aus der Registrierung, die (geheime) Nutzlast wird nicht ausgewertet.
  `NAME_PLATE_UNIT_ADDED`/`REMOVED` ([NamePlateManagerDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/NamePlateManagerDocumentation.lua#L118-L126)),
  `PLAYER_TARGET_CHANGED` und `PLAYER_ENTERING_WORLD` fragen den Stand einmal ab.
  Bis zum ersten Cast-Event einer Sitzung fragen sichtbare Zeilen zusätzlich bei jedem Zeichnen
  ab, falls ein Client die Events nicht liefert.
- *Was:* Zaubername, Start und Ende gehen unverändert an Setter mit
  `SecretArguments = "AllowedWhenTainted"`: `FontString:SetText`
  ([SimpleFontStringAPIDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleFontStringAPIDocumentation.lua#L664-L673)),
  `StatusBar:SetMinMaxValues(start, ende)` und `StatusBar:SetValue(jetzt)`
  ([SimpleStatusBarAPIDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleStatusBarAPIDocumentation.lua#L229-L240)).
  Der Client zeichnet sie, TankList vergleicht, rechnet oder prüft sie nie. Der Balken füllt
  sich beim Wirken und beim Kanalisieren (ein Leerlaufen ginge nur mit Rechnen auf geheimen Zeiten).
- *Unterbrechbar:* `notInterruptible` steht an Position 8 bei Zaubern und 7 bei
  Kanalisierungen. Lesbar `false` ergibt „+“, lesbar `true` „×“, fehlend „?“.
- *Geheime Unterbrechbarkeit (1.5.2, Freigabe Bibi):* Beide Zeichen liegen als eigene kleine
  Frames übereinander. Das geheime Flag geht direkt an `Frame:SetAlphaFromBoolean(flag, 0, 1)`
  für „+“ und `(flag, 1, 0)` für „×“. Der Client blendet das passende Zeichen ein. TankList
  prüft nur `issecretvalue`, nie den Wert. Das Flag wird nicht gespeichert, nicht ins
  Debug-Protokoll geschrieben (dort steht nur „secret“) und nur als Rückgabe von `castFor`
  direkt an den Setter gereicht. Der Fortschrittsbalken bleibt dann neutral grau.
  Belege: [SimpleFrameAPIDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleFrameAPIDocumentation.lua#L1145-L1156)
  (`SecretArguments = "AllowedWhenTainted"`) und Blizzards Hinweis in
  [UnitFrameUtil.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_UnitFrame/Shared/UnitFrameUtil.lua#L487), siehe
  [COMPLIANCE.md](../COMPLIANCE.md). Im Client noch ungeprüft.

## Diagnose `/tl debug`

Ringpuffer mit 400 Einträgen in `TankListDB.debugLog` (`entries`, `next` = nächster
Schreibplatz). Er enthält Client- und Addon-Version, alle Rückgabewerte von
`UnitCastingInfo`/`UnitChannelInfo` je Unit bei Änderung, jedes Cast-Event mit Unit,
Zustand und maskierter Nutzlast, Nameplate- und Zielwechsel, den Resize-Zustand
(Sperre, Kampf, Griff sichtbar, Maus, Ebenen, Größe, `IsResizable`, `GetResizeBounds`) bei
Mausdruck, Start, Ende und Griffwechsel sowie Zeichenfehler. Geheime Werte stehen nur als
`secret` darin. Die Datei schreibt WoW beim `/reload` oder Ausloggen.
