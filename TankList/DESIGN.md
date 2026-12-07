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

- Fenster `SetResizable(true)` und `SetResizeBounds(160, 50, 640, 578)` (Mindestbreite seit
  1.6.1 160 statt 304, siehe „Breite und Skalierung“). Forever 1.60.1 hat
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

## Klicken und Tastenweg (1.7.0)

Owner-Rückmeldung: Man weiß nicht, in welcher Reihenfolge Tab die Gegner wählt, und nicht, wann
eine Zeile anklickbar ist. Belege aus den Forever-Quellen (Basis-URL wie unter „Zauberleiste“).

**Tab-Reihenfolge.** `TargetNearestEnemy(reverse)` hat keinen Rückgabewert und ist
`SecretArguments = "AllowedWhenUntainted"`, also nur für Blizzard-Code; `TargetUnit` trägt
`HasRestrictions` (`Blizzard_APIDocumentationGenerated/TargetScriptDocumentation.lua`, Zeile
118–126 und 197–205). Die Reihenfolge bestimmt der Client, ein Addon kann sie weder lesen noch
ändern. Erlaubt ist ein eigener Weg über sichere Knöpfe: `SecureActionButtonTemplate` mit
`type = "target"` ruft `TargetUnit(unit)` im sicheren Code auf (`Blizzard_FrameXML/SecureTemplates.lua`,
Zeile 506–520), ausgelöst durch einen Klick oder eine Taste des Spielers.

**Klick-Sperre.** Die anklickbaren Zeilen 1–10 sind `SecureUnitButtonTemplate` (`makeRow`).
Ihr Gegner steht im Attribut `unit`, das `draw()` nur außerhalb des Kampfes neu setzt, ebenso
`EnableMouse` (Block `if not InCombatLockdown()`). Attribute und Maus geschützter Frames darf
Addon-Code im Kampf nicht ändern (`EnableMouse` ist `IsProtectedFunction`,
`SimpleScriptRegionAPIDocumentation.lua`, Zeile 73; Blizzards eigener Hinweis zum Setzen von
Attributen geschützter Frames im Kampf: `Blizzard_RestrictedAddOnEnvironment/SecureHandlers.lua`,
Zeile 435–438). Deshalb friert die Zuordnung bei Kampfbeginn ein. Neue Gegner kommen in die
Zusatzzeilen 11–16 (einfache Frames, nicht anklickbar), ebenso außerhalb des Kampfes jeder
Gegner nach dem zehnten. Bis 1.6.3 war das unsichtbar.

**Anzeige.** Links neben jeder anklickbaren Zeile steht ihre Nummer (grau, Kopfzeilen-Schrift),
neben den übrigen ein Strich. Der Zielpfeil steht links neben der Nummer. Gibt es Zeilen mit
Strich, sagt eine graue Fußzeile „Strich: nach dem Kampf anklickbar“ bzw. „Strich: nur Zeilen
1–10 anklickbar“. Der Tooltip einer Zeile nennt Nummer, Klick und belegte Taste,
die Tasten für nächsten und vorherigen Eintrag (oder wo man sie belegt) und im Kampf, dass die
Nummern ihren Gegner bis Kampfende behalten. Über einer Strich-Zeile sagt er, warum sie nicht
anklickbar ist (Kampf: nach dem Kampf; sonst: nur 10 Zeilen) und dass Tab oder ein Klick auf die
Namensplakette weiter geht. Strich-Zeilen nehmen nur Mausbewegung an, keine Klicks
(`SetMouseClickEnabled(false)` beim Laden, `SetMouseMotionEnabled` nur bei belegter Zeile);
sie sind nicht geschützt, also auch im Kampf erlaubt.

**Tastenweg.** `Bindings.xml` legt in der Kategorie „AddOns“ zwölf Tasten an:
„TankList: nächster Eintrag“, „vorheriger Eintrag“ und „Zeile 1“ bis „Zeile 10“. Jede klickt
einen sicheren Knopf (`CLICK TankListNext:LeftButton`, `TankListPrev`, `TankListRowN`). Der
Spieler belegt sie selbst (Optionen > Tastaturbelegung). Die Namen setzt `TankList.lua` aus den
Sprachtexten (`BINDING_NAME_…`).

- `TankListNext`/`TankListPrev` sind `SecureActionButtonTemplate` mit `type = "target"`. Ein
  Schnipsel über `SecureHandlerWrapScript` (`SecureHandlers.lua`, Zeile 602; Ablauf
  `Wrapped_Click`, Zeile 272) läuft vor dem Zielen im geschützten Umfeld, auch im Kampf. Es geht
  vom Zeiger `tl-index` (Attribut an `TankListNext`) eine Zeile weiter bzw. zurück, mit
  Umlauf, und nimmt die erste Zeile, deren `unit` existiert und nicht tot ist
  (`UnitExists`, `UnitIsDead`: `RestrictedEnvironment.lua`, Zeile 81–92; Rahmenzugriff über
  `GetFrameRef`/`GetAttribute`/`SetAttribute`: `RestrictedFrames.lua`, Zeile 192, 205, 522).
  Findet es keine, bricht es den Klick ab (`return false`).
- Eine Taste schickt Drücken und Loslassen. Nur das Drücken geht weiter; das Loslassen nutzt
  dieselbe Unit. So zielt die Taste genau einmal, egal ob `ActionButtonUseKeyDown` an ist
  (`SecureActionButton_OnClick`, `SecureTemplates.lua`, Zeile 802–822).
- Klick oder Taste auf Zeile N setzt den Zeiger auf N (Schnipsel an jeder Zeile). Außerhalb des
  Kampfes setzt `draw()` ihn auf die Zeile des aktuellen Ziels, also auch nach Tab.
- Das Schnipsel sieht nur die Attribute der zehn sicheren Zeilen. Im Kampf läuft der Tastenweg
  deshalb genau über die nummerierten Zeilen in ihrer eingefrorenen Reihenfolge, nie über Strich-Zeilen.
- Ist „nächster Eintrag“ belegt, färbt `draw()` die Nummer gelb, die als Nächstes kommt (gleiche
  Regel mit lesbaren Werten). Ohne Belegung bleiben alle Nummern grau.
- Wrapping und Rahmenverweise geschehen beim Laden; die SecureHandlers-API selbst geht im
  Kampf nicht (`SecureHandlers.lua`, Zeile 435–438).

**Grenzen.** Nicht machbar: Tab umsortieren, Strich-Zeilen im Kampf anklickbar machen,
Zeilen im Kampf neu nummerieren. Eine Nummer, deren Gegner im Kampf verschwindet, bleibt bis
Kampfende leer; bekommt ein neuer Gegner dasselbe Namensplaketten-Token, zielt sie auf ihn.

**Tests** (`tests/test_logic.lua`, Mock nach den genannten Quellen; das Schnipsel läuft dort in
einer Umgebung, die nur die erlaubten Funktionen kennt): Reihenfolge vor und zurück mit Umlauf,
leere und tote Zeilen übersprungen, ein Schritt je Tastendruck in beiden Einstellungen, Zeilenklick setzt
den Zeiger, Ziel außerhalb des Kampfes setzt ihn, im Kampf nie Strich-Zeilen und keine
geschützten Aufrufe, gelbe Nummer nur mit Taste, Fußzeile und Tooltips, `Bindings.xml` klickt
nur vorhandene sichere Knöpfe. Im Client ungeprüft.

## Heiler-Mana (1.8.0)

Owner-Wunsch: Im Tank-Modus soll man das Mana der Heiler sehen, damit man weiß, wann der Heiler
kein Mana mehr hat und sich in Ruhe zum Trinken hinsetzen kann. Belege aus den Forever-Quellen
(Basis-URL wie unter „Quellenstand“, Pfade unter `Interface/AddOns/`). Im Client ungeprüft.

**Ist Mana fremder Spieler geheim?** Die Quellen legen es nicht fest, der Client entscheidet zur
Laufzeit:

- `UnitPower(unitToken, powerType, unmodified)` trägt `SecretWhenUnitPowerRestricted`
  (`Blizzard_APIDocumentationGenerated/UnitDocumentation.lua`, Zeile 2731–2748). Laut
  `SecretPredicatesDocumentation.lua`, Zeile 150–153, ist der Wert damit geheim „for power types not
  explicitly flagged as being never secret“. Ob Mana so markiert ist, steht in keiner Lua-Datei.
  Abfragen lässt es sich mit `C_Secrets.GetPowerTypeSecrecy(powerType)` und
  `C_Secrets.ShouldUnitPowerBeSecret(unit, powerType)` (`SecretPredicateAPIDocumentation.lua`,
  Zeile 29–43 und 321–336). `/tl debug` protokolliert beide.
- `UnitPowerMax` trägt `SecretWhenUnitPowerMaxRestricted` (`UnitDocumentation.lua`, Zeile 2800–2817).
  Der Wert ist nur geheim, wenn die Unit nicht spielergesteuert ist (`SecretPredicatesDocumentation.lua`,
  Zeile 145–148). Für Gruppenmitglieder ist er also lesbar.
- `UnitPowerPercent(unitToken, powerType, unmodified, curve)` ist geheim wie `UnitPower` und liefert
  0–1 oder, mit Kurve, das vom Client ausgewertete Ergebnis (`UnitDocumentation.lua`, Zeile 2837–2857).
  Kurven: `C_CurveUtil.CreateCurve`/`CreateColorCurve` (`CurveUtilDocumentation.lua`, Zeile 11–29),
  `Step` rastet ohne Übergang ein (`LuaCurveObjectConstantsDocumentation.lua`, Zeile 13–16). Blizzards
  eigene 0–100-Kurve: `CurveConstants.ScaleTo100` (`Blizzard_SharedXMLBase/CurveConstants.lua`, Zeile 8–12).
- Blizzards Gruppenrahmen geben `UnitPower`/`UnitPowerMax` unverändert an die Leiste
  (`Blizzard_UnitFrame/Shared/CompactUnitFrame.lua`, Zeile 749–758). TankList macht es genauso.

**Anzeige ohne Rechnen mit Geheimem.** TankList fragt Mana immer ausdrücklich ab (`Enum.PowerType.Mana`),
auch beim Druiden in Katzengestalt.

- Lesbar: Prozent `⌊Mana · 100 / Max⌋` (abgerundet, damit ein roter Balken nie „30%“ zeigt),
  niedrig bei `Mana · 100 < Max · 30`.
- Geheim: Der Wert geht unverändert an `StatusBar:SetMinMaxValues`/`SetValue`
  (`SimpleStatusBarAPIDocumentation.lua`, Zeile 229 und 355). Den Text formatiert der Client aus
  `UnitPowerPercent(…, ScaleTo100)` über `FontString:SetFormattedText` (`SimpleFontStringAPIDocumentation.lua`,
  Zeile 539). Die Farbe kommt aus `UnitPowerPercent(…, Farbkurve)`, einer Stufenkurve (rot unter 0,30,
  blau ab 0,30), und geht an `SetStatusBarColor`/`SetTextColor` (Zeile 282 bzw. 675). Alle diese
  Setter sind `SecretArguments = "AllowedWhenTainted"`. TankList vergleicht, speichert und protokolliert
  den Wert nicht; `/tl debug` schreibt nur `secret` und `text=client colour=client`. Schlägt ein Aufruf
  fehl (`pcall`), bleibt der Text leer und die Farbe neutral blau.

**Schwelle 30 %.** Ein Dungeon-Pull kostet einen Heiler grob ein Viertel bis ein Drittel seines Manas.
Unter 30 % ist der nächste Pull also knapp. Ab da wird Balken und Zahl rot: „jetzt trinken lassen“.
Eine Zwischenstufe gibt es nicht, damit die Leiste ruhig bleibt.

**Wer ist Heiler?** `UnitGroupRolesAssigned(unit) == "HEALER"` (`UnitDocumentation.lua`, Zeile
1317–1332). Die Rolle trägt `SecretWhenUnitIdentityRestricted` und ist nur für Units außerhalb der
Gruppe geheim (`SecretPredicatesDocumentation.lua`, Zeile 130–133). Hat niemand in der Gruppe eine Rolle
(Gruppe von Hand gebildet), gilt ersatzweise jedes Mitglied einer heilfähigen Klasse (Priester, Druide,
Paladin, Schamane, Mönch, Rufer), dessen Hauptressource Mana ist (`UnitClass`, Zeile 910–928;
`UnitPowerType`, Zeile 2858–2878, ohne Geheim-Flag). Hat jemand eine Rolle, entscheiden nur die Rollen.
Die Spezialisierung fremder Spieler (`GetInspectSpecialization`) braucht eine Betrachtung („Inspect“)
und bleibt außen vor. Geheime oder fehlende Werte machen niemanden zum Heiler. Der Spieler selbst
zählt nicht mit, er tankt.

**Gruppe.** In der Gruppe sind es die anderen Mitglieder (`party1`–`party4`). Im Schlachtzug sind es
nur die anderen Mitglieder der eigenen Untergruppe, wie bei der Gegnerliste (`groupUnits`).
Begründung: Die Leiste soll kompakt bleiben (höchstens vier Zellen), und die Pause vor dem nächsten
Pull plant im Schlachtzug der Leiter, nicht der Tank allein. Solo gibt es keine Leiste.

**Tot, offline, trinkt.** `UnitIsDeadOrGhost` und `UnitIsConnected` haben kein Geheim-Flag (Zeile
1930–1944 und 1854–1868). Tot oder offline zeigt die Zelle blass „tot“ bzw. „offline“ und einen leeren
Balken. Trinken: `C_UnitAuras.GetAuraDataBySpellName(unit, Name, "HELPFUL")` mit den Namen der Zauber
430 (Trinken), 167152 (Erfrischung) und 192002 (Essen & Trinken) in der Spielsprache (`C_Spell.GetSpellName`).
Die Funktion trägt `RequiresNonSecretAura` und gibt unter Kampfsperren nichts zurück
(`UnitAuraDocumentation.lua`, Zeile 245–262; `SecretPredicatesDocumentation.lua`, Zeile 28–31 und 80–83).
Trinken geht ohnehin nur außerhalb des Kampfes. Im Kampf zeigt die Zelle deshalb nie einen Becher, und
nichts geht kaputt. Der Becher ist das Symbol der Aura selbst.

**Aktualisierung nur über Events.** Jede Zelle hat einen eigenen Rahmen mit `RegisterUnitEvent` für
ihren Heiler: `UNIT_POWER_UPDATE` (nur Payload `MANA`), `UNIT_MAXPOWER`, `UNIT_DISPLAYPOWER`,
`UNIT_AURA`, `UNIT_HEALTH` (Tod), `UNIT_CONNECTION`, `UNIT_NAME_UPDATE` (`UnitDocumentation.lua`,
Zeile 4551–4561, 4406–4416, 4234–4243, 4317–4327, 4182–4192; `UnitAuraDocumentation.lua`, Zeile 645–655).
`UNIT_POWER_FREQUENT` (Zeile 4529–4539) wäre feiner, als die Leiste braucht. Die Heilerliste wird bei
`GROUP_ROSTER_UPDATE`, `PLAYER_ROLES_ASSIGNED` (`PartyInfoDocumentation.lua`, Zeile 677–682 und 826–831),
`PLAYER_ENTERING_WORLD` und beim Laden neu gebaut, die alten Unit-Events werden abgemeldet. Der
bestehende 150-ms-Takt prüft nur, ob der Modus gewechselt hat (Tank-Modus an oder aus). Er liest kein
Mana. Neue Zellen werden nur bei geänderter Anzahl oder Fenstergröße neu angeordnet.

**Aussehen.** Die Leiste liegt direkt unter der letzten Gegnerzeile bzw. der Hinweiszeile der leeren
Liste, getrennt durch eine feine Linie, über der Fußzeile. Sie ist eine Zeilenhöhe hoch, je Heiler eine
Zelle nebeneinander. Links steht der Name in Klassenfarbe, rechts die Prozentzahl, darunter ein dünner
Manabalken im Stil der Zauberleiste. Der Becher steht links neben der Zahl. Passt eine Zelle nicht mehr
in acht Schriftbreiten, bricht die Leiste in eine zweite Zeile um (vier Heiler bei Breite 160: zwei mal
zwei). Die Prozentspalte ist so breit wie ihr längstes Wort („100%“, „tot“, „offline“). Die Rahmen sind
nicht geschützt und ändern sich auch im Kampf. Im DD-Modus ist die Leiste weg, ebenso ohne Heiler.

**Diagnose.** `/tl debug` schreibt bei jedem Neubau `healers <Anlass> raid=… n=… party1:role …` und je
Heiler bei jeder Änderung `healer party1 by=role role=HEALER class=PRIEST mana=2000/10000 pct=20 low=true
drink=false secrecy=0/false`. Bei geheimem Mana steht dort `mana=secret/10000 text=client colour=client`.
`secrecy` nennt `GetPowerTypeSecrecy`/`ShouldUnitPowerBeSecret`, so belegt ein Mitschnitt von Freunden,
was der Client tatsächlich tut. Der Schnappschuss nennt `healers=n shown=…`.

**Tests** (`tests/test_logic.lua`, Mock nach den genannten Quellen): Rolle, Klassen-Ersatz ohne Rollen,
kein Heiler, Rolle geheim, Solo, Schlachtzug nur Untergruppe, Gruppenwechsel mit Abmelden der Events,
Modus DD/Tank ohne Event, tot, offline, trinkt, Auren unter Kampfsperre, Schwelle 29/30 %, andere
Ressource im Payload, geheimes Mana (Wert, Text und Farbe nur über Setter, rot/blau aus der Kurve),
geheimes Maximum, Kampf ohne geschützte Aufrufe, Umbruch und ungekürzte Wörter bei Breite 160,
Diagnosezeilen. Bilder: `render_mock.sh` erzeugt `heiler-mana`, `heiler-mana-geheim`,
`heiler-mana-schmal` und `heiler-tot-offline`, je dunkel und hell.

## Gruppenziele (1.9.0)

Owner-Wunsch: „Und kann man iwie sichtbar machen welchen Gegner teammates anvisiert haben oder
attacken?“ Belege aus den Forever-Quellen (Basis wie unter „Quellenstand“). Im Client ungeprüft.

**Was die Quellen hergeben.**

- Das Ziel eines Mitglieds ist der zusammengesetzte Token `party1target` bzw. `raid5target`.
  `UnitExists` hat kein Geheim-Flag ([UnitDocumentation.lua, Zeile 1192–1204](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L1192-L1204)),
  ebenso `UnitCanAttack` (Zeile 763–776), `UnitIsConnected` (1855–1867) und `UnitIsDeadOrGhost`
  (1931–1943). Diese Werte sind also auch im Kampf lesbar.
- Ob dieses Ziel der Gegner einer Zeile ist (`nameplateN`), sagt `UnitIsUnit(unit1, unit2)`. Die
  Funktion trägt `RequiresComparableUnitTokens` und `SecretWhenUnitComparisonRestricted`
  ([UnitDocumentation.lua, Zeile 2410–2425](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L2410-L2425)). Laut
  [SecretPredicatesDocumentation.lua, Zeile 120–123](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicatesDocumentation.lua#L120-L123)
  sind „Comparisons involving compound unit tokens (eg. 'boss1target') … always secret“, aber nur
  „when the player is on an addon-restricted map“. In der offenen Welt ist die Antwort also lesbar,
  im Dungeon und Schlachtzug ein geheimer Boolean. `RequiresComparableUnitTokens`: Liefert
  `C_Secrets.CanCompareUnitTokens` `false`, „APIs guarded by the RequiresComparableUnitTokens predicate
  will fail“ ([SecretPredicateAPIDocumentation.lua, Zeile 12–27](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicateAPIDocumentation.lua#L12-L27)).
- `UnitGUID` trägt `SecretWhenUnitIdentityRestricted` (UnitDocumentation.lua, Zeile 1241–1254): geheim für
  Units, die nicht spielergesteuert oder in der Gruppe sind, bei zusammengesetzten Tokens, wenn ein
  Glied der Kette das nicht erfüllt (SecretPredicatesDocumentation.lua, Zeile 130–133). Die GUID eines
  gegnerischen Ziels ist also oft geheim; ein GUID-Vergleich geht nur, wenn beide lesbar sind.
- Einen geheimen Boolean darf Addon-Code nicht prüfen, aber unverändert an
  `Frame:SetAlphaFromBoolean(value, alphaIfTrue, alphaIfFalse)` geben (`SecretArguments =
  "AllowedWhenTainted"`, [SimpleFrameAPIDocumentation.lua, Zeile 1145–1156](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleFrameAPIDocumentation.lua#L1145-L1156)).
  Blizzard empfiehlt genau das für Addons: „Tainted callers must apply showRoleIcon with
  SetAlphaFromBoolean; SetShown does not accept secret arguments from tainted execution“
  ([Blizzard_UnitFrame/Shared/UnitFrameUtil.lua, Zeile 487](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_UnitFrame/Shared/UnitFrameUtil.lua#L487)).
  TankList nutzt denselben Weg seit 1.5.2 für den Unterbrechungs-Schild.
- Wann das Ziel wechselt, meldet `UNIT_TARGET` mit dem Token des Mitglieds
  ([UnitDocumentation.lua, Zeile 4869–4876](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L4869-L4876)).

Ergebnis: Es geht auf Forever, auch im Kampf und im Dungeon. Außerhalb von Instanzen entscheidet
TankList selbst, in Instanzen zeichnet der Client die Punkte aus dem geheimen Wert.

**Zuordnung zur Zeile.** Die Liste führt ihre Gegner seit 1.0 über die Nameplate-Tokens
`nameplate1`–`nameplate40` (`info`, `draw`), nicht über GUIDs. Für jedes Mitglied und jede
sichtbare Zeile fragt TankList in dieser Reihenfolge:

1. `C_Secrets.CanCompareUnitTokens(party1target, nameplateN)` ist lesbar `false`: `blocked`, kein Punkt.
2. `UnitIsUnit` in `pcall` (scheitert der Aufruf: `blocked`). Geheim: der Boolean geht unverändert an
   `SetAlphaFromBoolean(wert, 1, 0)` des Punkts (`secret`). Lesbar `true`/`false`: `yes`/`no`.
3. Keine Antwort (auf Forever bei Gegnerzielen beobachtet, siehe `same` in TankList.lua): GUIDs, nur wenn
   beide lesbar sind, sonst `unknown` ohne Punkt.

TankList vergleicht, speichert, verzweigt oder protokolliert den geheimen Wert nie; gespeichert wird
nur das Wort `secret`. Keine Arithmetik und kein Vergleich auf geheimen Werten.

**„Angreifen“ wird nicht gezeigt, nur „im Ziel“.** Keine Funktion sagt, welchen Gegner ein Mitglied
gerade schlägt. `UnitAffectingCombat(Mitglied)` sagt nur „im Kampf“, gegen wen auch immer.
`UnitDetailedThreatSituation(Mitglied, Gegner)` sagt nur, dass das Mitglied auf der Bedrohungsliste
steht (UnitDocumentation.lua, Zeile 1086–1106); Heiler stehen durch Heilung auf der Liste jedes
Gegners, ohne ihn anzugreifen. Der Kampflog (`COMBAT_LOG_EVENT_UNFILTERED`) trägt `HasRestrictions`
([CombatLogDocumentation.lua, Zeile 130–136](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/CombatLogDocumentation.lua#L130-L136)) und wäre ein
neuer, großer Datenweg nur für diese Anzeige. Das Ziel ist im Spiel fast immer der Gegner, den man
angreift (Fernkampf, Zauber, Auto-Angriff gehen aufs Ziel). Darum nur „im Ziel“, und das ehrlich so benannt.

**Wer zählt, und wie viele.** Die anderen Mitglieder der Gruppe (`party1`–`party4`), im Schlachtzug
nur die eigene Untergruppe, wie bei der Gegnerliste und der Heiler-Leiste (`otherMembers`). Ohne
Begleiter. Begründung: höchstens vier Punkte passen ruhig vor einen Namen; 39 Punkte für einen
ganzen Schlachtzug wären eine Punktwand, und die Untergruppe ist die Gruppe, mit der man zusammen
zieht. Der Spieler selbst bekommt keinen Punkt: Sein Ziel hat schon den hellen Rahmen und den Pfeil.
Solo gibt es keine Punkte und keinen reservierten Platz.

**Alle Modi.** Die Punkte erscheinen in Tank- und DD/Heiler-Modus. Der Tank sieht, wen die Gruppe
schlägt und welcher Gegner frei läuft; DD und Heiler sehen, auf wen der Tank und die anderen gehen
(gemeinsames Ziel, Fokus). Die Information hängt nicht von der Rolle ab.

**Aussehen.** Vor dem Gegnernamen steht ein 2×2-Block aus kleinen Quadraten in Klassenfarbe mit
dunklem Rand (Seite `max(3, ⌊Schrift/2⌋)`, 5 bei Standardgröße), je Mitglied ein fester Platz: 1 oben
links, 2 oben rechts, 3 unten links, 4 unten rechts, in Gruppenreihenfolge. Ein Platz bleibt leer,
wenn das Mitglied den Gegner nicht im Ziel hat. Der Block braucht `2·(Seite+1)+1` Breite; `layout`
rechnet ihn wie die anderen Spalten ein, der Name beginnt dahinter. So passt auch bei Breite 160 der
Name beim Zaubern noch (zwei Schriftbreiten, Test). Ändert sich solo ↔ Gruppe im Kampf, kommt der
Platz erst nach dem Kampf (Zeilen sind geschützt); bis dahin keine Punkte. Mouseover über die Zeile:
„Im Ziel von: Bert, Anna“ in Klassenfarbe (lesbar). Bei geheimem Wert kennt TankList die Treffer
nicht; der Tooltip nennt dann die Reihenfolge der Punkte („Punkte von links: …“). Die Kopfzeilen-Legende
erklärt die Punkte, sobald man in einer Gruppe ist.

**Aktualisierung nur über Events.** Je Mitglied ein eigener Rahmen mit `RegisterUnitEvent` für
`UNIT_TARGET`, `UNIT_HEALTH` (nur der Wechsel tot ↔ lebendig zählt), `UNIT_CONNECTION` und
`UNIT_NAME_UPDATE`. Dazu `NAME_PLATE_UNIT_ADDED/REMOVED`, `GROUP_ROSTER_UPDATE`,
`PLAYER_ROLES_ASSIGNED`, `PLAYER_ENTERING_WORLD` und `PLAYER_REGEN_DISABLED/ENABLED` (Kampfsperren
wechseln). Jedes Event erhöht nur einen Zähler. Der bestehende 150-ms-Takt vergleicht je Zeile
Zähler und Nameplate-Token. Nur wenn sich eines geändert hat (neues Event oder ein anderer Gegner in der
Zeile), fragt er neu, höchstens 16 Zeilen × 4 Mitglieder. Ohne Änderung ruft er nichts auf (Test:
null Vergleiche bei zwei weiteren Zeichnungen). Neu platziert werden die Punkte nur bei
Layout- oder Gruppenwechsel.

**Diagnose.** `/tl debug` schreibt bei Gruppenwechsel `targets members <Anlass> n=… party1 party2`, bei
Events `targets bump <Event> <Unit>` und bei jeder Änderung der Zuordnung eine Zeile wie
`targets party1->row2/nameplate2 party2->notlisted party3->secret rows=1,2,3 party4->notarget`.
Mögliche Werte: `rowN/nameplateM` (lesbarer Treffer), `secret rows=…` (Client entscheidet in diesen
Zeilen), `notlisted` (feindliches Ziel, aber keine Zeile), `notarget`, `friendly`, `dead`, `offline`,
`blocked`, `failed`, `unknown`. Der Snapshot nennt `targets=n` und je Mitglied
`target secrecy party1 identity=… compare[nameplateN]=<CanCompareUnitTokens>/<ShouldUnitComparisonBeSecret>`
([SecretPredicateAPIDocumentation.lua, Zeile 272–287 und 305–319](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicateAPIDocumentation.lua#L272-L287)).
So belegt ein Mitschnitt, was der Client tatsächlich tut.

**Tests** (`tests/test_logic.lua`, Mock nach den genannten Quellen): Mitglieder und Events je Mitglied,
Platz und Klassenfarbe, kein Ziel, Ziel freundlich, Ziel nicht in der Liste, zwei Mitglieder auf einem
Gegner, Zielwechsel, tot und wieder lebendig, `UNIT_HEALTH` ohne Wechsel, offline, Namensplakette weg,
geheimer Vergleich (Wert nur an `SetAlphaFromBoolean`, der Client zeigt nur die richtige Zeile),
`CanCompareUnitTokens` falsch, `UnitIsUnit` scheitert, offene Welt lesbar, keine Antwort und GUID geheim,
DD-Modus, Legende, solo, Schlachtzug nur Untergruppe, Kampf ohne geschützte Aufrufe, Gruppe im Kampf
gebildet, Breite 160, Diagnosezeilen. Bilder: `render_mock.sh` erzeugt `gruppenziele`,
`gruppenziele-geheim` und `gruppenziele-schmal`, je dunkel und hell.

## Tank-Aggro (1.10.0)

Owner-Wunsch: „In DPS healer Modus mach ne Anzeige: hat mein tank aggro? Visuelle Gestaltung zu
entscheiden“. Belege aus den Forever-Quellen (Basis wie unter „Quellenstand“). Im Client ungeprüft.

**Was TankList bisher nutzt.** `threat(g, u)` fragt für jedes Gruppenmitglied
`UnitDetailedThreatSituation(g, nameplateN)` und, wenn der Status fehlt, `UnitThreatSituation`. Lesbare
Werte ergeben den Aggro-Halter `holder` (Status 2/3 oder `isTanking`), sonst das lesbare Ziel des Gegners
(„Gruppenbezug“). Daraus färbt der Modus DD/Heiler die Zeile: grün beim Tank, rot bei dir, orange bei
einem anderen. Geheime Werte geben keinen Halter, die Zeile bleibt hellgrau. Im Schlachtzug fragt TankList
nur die eigene Untergruppe; ein Tank in einer anderen Untergruppe kam darin bisher gar nicht vor.

**Was die Quellen hergeben.**

- `UnitThreatSituation(unit, mobGUID)` gibt eine Zahl 0–3 oder nichts zurück und trägt
  `SecretWhenUnitThreatStateRestricted` ([UnitDocumentation.lua, Zeile 3278–3294](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L3278-L3294)).
  Laut [SecretPredicatesDocumentation.lua, Zeile 160–163](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicatesDocumentation.lua#L160-L163)
  sind Abfragen, bei denen „one unit token is the player, their pet, or an ally while the other is a
  nameplate, boss, target, etc.“, „generally not secret“. `UnitThreatSituation(party2, nameplate3)` ist
  also in der Regel lesbar, auch im Dungeon und Schlachtzug. „Generally“ heißt nicht immer.
- `UnitDetailedThreatSituation(unit, mobGUID)` gibt `isTanking, status, scaledPercentage, rawPercentage,
  rawThreat` zurück, darf nichts zurückgeben (`MayReturnNothing`) und trägt
  `SecretWhenUnitThreatValuesRestricted` ([UnitDocumentation.lua, Zeile 1085–1106](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L1085-L1106)).
  Gleicher Wortlaut, aber nur gegen „a non-boss or nameplate target“
  ([SecretPredicatesDocumentation.lua, Zeile 165–168](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicatesDocumentation.lua#L165-L168)).
  Bei Bossen kann das also geheim sein, `isTanking` ist ein Boolean.
- `UnitIsUnit(nameplateNtarget, Tank)` hilft nicht weiter. Der Vergleich mit einem zusammengesetzten Token
  ist auf Dungeon- und Schlachtzugskarten immer geheim (Abschnitt „Gruppenziele“,
  SecretPredicatesDocumentation.lua, Zeile 120–123), in der offenen Welt lesbar. Zudem sagt er nur
  „Ziel“, nicht „Aggro“: Gegner wenden sich für Zauber kurz anderen zu. TankList nutzt ihn dafür nicht.
- Den Tank kennt `UnitGroupRolesAssigned(unit)` (`SecretWhenUnitIdentityRestricted`,
  [UnitDocumentation.lua, Zeile 1317–1332](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L1317-L1332)). Geheim ist das nur für
  Einheiten außerhalb von Gruppe und Schlachtzug, für Mitglieder ist der Wert lesbar.
  `UnitIsConnected` und `UnitIsDeadOrGhost` haben kein Geheim-Flag (Zeile 1855 und 1931).
- Änderungen melden `UNIT_THREAT_LIST_UPDATE` (Nutzlast: der Gegner) und `UNIT_THREAT_SITUATION_UPDATE`
  (Nutzlast: die Einheit, deren Lage sich ändert)
  ([UnitDocumentation.lua, Zeile 4888–4908](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L4888-L4908)) sowie
  `UNIT_TARGET` (Zeile 4869–4876).
- Für den Mitschnitt gibt es `C_Secrets.ShouldUnitThreatStateBeSecret(unit, mobUnit)` und
  `ShouldUnitThreatValuesBeSecret` ([SecretPredicateAPIDocumentation.lua, Zeile 398–430](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicateAPIDocumentation.lua#L398-L430)).
- Ein geheimer Boolean geht unverändert an `Texture:SetAlphaFromBoolean(value, alphaIfTrue, alphaIfFalse)`
  (`AllowedWhenTainted`, [SimpleRegionAPIDocumentation.lua, Zeile 134–145](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleRegionAPIDocumentation.lua#L134-L145)),
  derselbe Weg wie beim Unterbrechungs-Schild (1.5.2) und den Gruppenziel-Punkten (1.9.0).

- Blizzards eigene Rahmen zeigen dasselbe: Gruppen- und Schlachtzugsrahmen leuchten bei Aggro eines Mitglieds
  (`UnitThreatSituation(Mitglied)`, [CompactUnitFrame.lua, Zeile 599–627 und 920–928](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_UnitFrame/Shared/CompactUnitFrame.lua#L599-L627)), Namensplaketten zeigen die Bedrohung ([Blizzard_NamePlateUnitFrame.lua, Zeile 646–649](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_NamePlates/Blizzard_NamePlateUnitFrame.lua#L646-L649)). Kein Vorteil über
  die Standard-UI hinaus (COMPLIANCE.md, Punkt 5).

Ergebnis: Es geht auf Forever. Meist ist der Status lesbar, dann entscheidet TankList selbst. Ist er geheim,
zeichnet der Client die Antwort aus `isTanking`. Eine Zahl („2 nicht am Tank“) gibt es nur aus lesbaren Werten.

**Entscheidung je Zeile** (nur Modus DD/Heiler, nur mit Tank, nicht für graue Zeilen). Je Tank, bis einer
die Aggro hat:

1. Tank lesbar tot oder offline: hat ihn nicht (`dead`/`offline`), keine Abfrage.
2. `UnitThreatSituation(Tank, nameplateN)` lesbar: Status 2 oder 3 heißt Tank hat ihn (2 = tankt, aber
   jemand holt auf, wie in TankLists `holder`). 0, 1 oder nichts (nicht auf der Bedrohungsliste) heißt hat ihn nicht.
3. Status geheim: `isTanking` aus `UnitDetailedThreatSituation`. Lesbar wird entschieden, nichts heißt nein.
   Geheim: Der Boolean geht unverändert an `SetAlphaFromBoolean(wert, 1, 0)` einer grünen Ebene über der
   orangen Kante (`secret`). Scheitert der Setter, bleibt die Kante weg (`unknown`), statt falsch orange.

Ergebnis `tank` (grüne Kante), `loose` (orange), `secret` (orange, der Client legt Grün darüber, wo der Tank
ihn hat) oder `unknown`. TankList vergleicht, zählt, speichert, verzweigt oder protokolliert den geheimen
Wert nie; gespeichert wird nur das Wort `secret`.

**Tank bestimmen.** Nur über die lesbare Gruppenrolle `TANK`, ohne Raten. Gruppe: `party1`–`party4`. Schlachtzug:
der ganze Schlachtzug, denn Tanks stehen oft in einer anderen Untergruppe. Die Liste selbst bleibt bei der
eigenen Untergruppe. Höchstens vier Tanks, je Tank eine grüne Ebene.
- *Kein Tank* (keine Rollen, Rolle geheim, nur DD): Die Frage „hat mein Tank Aggro“ hat keine Antwort. Keine
  Kante, kein Satz, keine Bedrohungs-Events. Klasse oder Haltung zu raten wäre oft falsch (Bärendruide als
  DD, Krieger in Verteidigung beim Questen).
- *Mehrere Tanks:* Hat irgendein Tank ihn, ist die Kante grün (Haupt- und Nebentank). Bei geheimen Werten
  liegen die grünen Ebenen übereinander. Der Client zeichnet Grün, sobald eine sichtbar ist, also ein
  ODER ohne Addon-Logik.
- *Tank tot oder offline:* Er hält nichts. Die Kanten werden orange, die Kopfzeile sagt „Tank tot“ bzw.
  „Tank offline“ in Rot, solange kein Tank lebt.
- *Solo:* keine Gruppe, kein Tank, nichts. *Du selbst* zählst nie als Tank. Hast du die Rolle Tank, ist der Modus
  ohnehin Tank. Im Modus Tank ändert sich nichts.

**Gestaltung.** Zwei Stellen, beide ohne neue Spalte und ohne Textwand:
- *Kante je Zeile:* ein senkrechter Streifen am linken Rand der Zeile (3 breit bei Standardschrift,
  `max(2, ⌊Schrift·0,3⌋)`), grün = beim Tank, orange = nicht beim Tank. Die Farben sind die der
  Lebensfarben im Modus DD/Heiler (`tankok`, `warn`). Bei lesbaren Werten bestätigt die Kante die Zeilenfarbe.
  Bei geheimen Werten bleibt die Zeile hellgrau, und die Kante ist die einzige Antwort. Sie liegt
  links von Marke und Punkten, ändert kein Layout und braucht im Kampf keinen geschützten Aufruf.
- *Kopfzeile:* Im Modus DD/Heiler mit Tank ersetzt ein kurzer Satz den Titel „Gegner (n)“, in derselben
  Farbe wie die Kanten, aufgehellt für kleine Schrift: „Tank hält alle“ (grün), „2 nicht am Tank“
  (orange), „1 auf dir!“ (rot), „1 auf Heiler!“ (Magenta wie der Heiler-Rahmen), „Tank tot/offline“ (rot).
  Vorrang: Tank tot > auf dir > auf Heiler > Anzahl nicht am Tank > alle. Die Gefahr für dich und den
  Heiler steht also vor der Anzahl. Zeilen auf dir pulsieren weiter rot, Zeilen auf dem Heiler blinken weiter
  magenta. Ohne Satz steht der Titel wie bisher.
- *Warum keine Zahl bei geheimen Werten:* Der Satz zählt nur Zeilen mit lesbarer Entscheidung. Ist eine
  sichtbare Zeile `secret`, nennt er nur, was lesbar ist („auf dir“ aus der eigenen Bedrohung oder dem Ziel,
  „auf Heiler“ aus dem lesbaren Halter). Sonst bleibt der Titel. Eine Summe aus geheimen Werten müsste der
  Addon-Code auswerten, und das ist verboten.
- Tooltip der Zeile: „Aggro: Tank Anna“, „Aggro: nicht beim Tank“ oder „WoW hält das hier geheim; das Spiel
  färbt die Kante“. Die Kopfzeilen-Legende erklärt Kante und Satz, wenn sie gelten.
- Der Satz zählt die gezeichneten Zeilen (höchstens 16), nicht Gegner außerhalb der Liste.

**Aktualisierung nur über Events.** Ein Rahmen registriert `UNIT_THREAT_LIST_UPDATE`,
`UNIT_THREAT_SITUATION_UPDATE` und `UNIT_TARGET`, nur solange es einen Tank gibt. Ein Gegner-Token
(`nameplateN`) in der Nutzlast erhöht nur dessen Zähler. `UNIT_THREAT_SITUATION_UPDATE` und andere Tokens
erhöhen den gemeinsamen Zähler. `UNIT_TARGET` eines Mitglieds zählt nicht. Je Tank meldet `RegisterUnitEvent`
`UNIT_HEALTH` (nur der Wechsel tot ↔ lebendig) und `UNIT_CONNECTION`. Dazu kommen `NAME_PLATE_UNIT_ADDED/REMOVED`
(Token-Zähler), `GROUP_ROSTER_UPDATE`, `PLAYER_ROLES_ASSIGNED`, `PLAYER_ENTERING_WORLD` (neue Tankliste) und
`PLAYER_REGEN_DISABLED/ENABLED`. Der 150-ms-Takt vergleicht je Zeile Token, beide Zähler und Modus und fragt
nur bei einer Änderung neu, höchstens 16 Zeilen × 4 Tanks × 2 Aufrufe. Ohne Änderung fragt er nichts (Test:
null Tank-Abfragen bei zwei weiteren Zeichnungen). Der Kopfzeilen-Satz zählt nur Felder der Zeilen.
Einschränkung: Außerhalb des Kampfes sortiert die Liste um. Wandert ein Gegner in eine andere Zeile, fragt
diese Zeile neu, denn ein geheimer Wert darf nicht zwischengespeichert werden.

**Diagnose.** `/tl debug` schreibt bei Gruppenwechsel `aggro tanks <Anlass> n=1 party2:alive` und bei jeder
Änderung einer Zeile `aggro row2 nameplate2 party2:status=0 -> loose`, `party2:status=3 -> tank`,
`party2:status=secret detail=false -> loose` oder `party2:status=secret detail=secret -> secret`
(`dead`/`offline` statt der Werte, `failed` bei gescheitertem Setter). Bei jeder Änderung des Satzes steht
`aggro summary <me|healer|loose|all|secret|notank|empty|off> rows=… tank=… loose=… secret=… me=… healer=…`
im Mitschnitt, bei Tod oder Wiederbelebung eines Tanks `aggro bump tank party2 dead`. Der Snapshot nennt
`tanks=n(party2:alive)` und je Tank
`aggro secrecy party2 nameplateN state=<ShouldUnitThreatStateBeSecret> values=<ShouldUnitThreatValuesBeSecret>`.

**Tests** (`tests/test_logic.lua`, Mock nach den genannten Quellen): Tank aus der Rolle, Events registriert,
alle beim Tank, Kante und Breite, kein Neufragen ohne Event, nur eine Zeile bei `UNIT_THREAT_LIST_UPDATE`,
`UNIT_TARGET` eines Mitglieds ohne Wirkung, alle Zeilen bei `UNIT_THREAT_SITUATION_UPDATE`, Gegner auf dem
Heiler, auf mir (Vorrang), auf anderem DD (Zahl), Tooltip, geheim (Wert nur an `SetAlphaFromBoolean`, der
Client zeigt Grün nur beim Tank, keine Summe), nur Status geheim, zwei Tanks geheim und lesbar, Tank tot,
wiederbelebt, offline, kein Tank, Rolle geheim, solo, Schlachtzug mit Tanks in anderen Untergruppen, graue
Zeile, Modus Tank unverändert (keine Kante, Titel, keine Abfrage), Legende, Kampf ohne geschützte Aufrufe und
Diagnosezeilen. Der 1.6.2-Test „Dungeon (dd)“ erwartet jetzt „1 on you!“ statt „Enemies (4)“, denn
dort hat der Spieler Gegner 1. Bilder: `render_mock.sh` erzeugt `tank-aggro`, `tank-aggro-alle`,
`tank-aggro-geheim` und `tank-aggro-schmal`, je dunkel und hell.

## Zeile

Zeilenabstand 20 (vorher 18), Zeilenhöhe 18. Oben die Textzeile: Bedrohungsmarke, Gegnername,
Aggroziel, Bedrohungsstufe bzw. Zaubername, Bedrohungsbalken, Entfernung. Darunter liegt die
Zauberleiste über die volle Zeilenbreite (1 Einheit Abstand links, rechts und unten), Höhe
`max(4, ⌊Abstand/4⌋)`, also 5 bei Standardgröße. Alle Texte sitzen um die halbe Leistenhöhe
höher, damit die Leiste nichts verdeckt. Die Leiste hat immer diesen Platz, auch beim
Vergrößern. Ohne Zauber ist sie unsichtbar.

Der Bedrohungsbalken (Spur in derselben helleren Farbe wie die Zauberleiste) erscheint nur mit
einem Wert. Ein unbekannter Vorsprung zeigt nur den grauen Strich links und **kein Wort**.

## Breite und Skalierung (1.6.1)

Meldung aus dem Feedback-Knopf (1.6.0, Windows): Das Fenster ließ sich nicht schmaler machen,
Text und Anzeige sollen mitskalieren. In den SavedVariables stand `width = 304`, die damalige
Mindestbreite.

- **Mindestbreite 160** (vorher 304), Höchstbreite 640.
- **Schrift** `⌊min(16, max(8, Breite/29), 10 + (Abstand − 16)/3)⌋`: 8 bei 160, 10 bei 304, 11 bei
  340. Die Zeilenhöhe begrenzt sie nach oben; ein höheres Fenster erlaubt größere Schrift.
  Kopfzeile (Titel, Modus) gleich, höchstens 10. Der Modusknopf ist so breit wie sein längster
  Text (gemessen).
- **Spalten** von links: Marke (`12 + Schrift`), Gegnername, Aggroziel (30 % des Namensbereichs),
  Bedrohungswort, Bedrohungsbalken (`max(12, 12 % der Breite)`), Entfernung. Bedrohungswort und
  Entfernung sind genau so breit wie ihr längstes Wort in der Spielsprache bei dieser Schrift
  (gemessen mit einer unsichtbaren Schriftzeile), werden also nie abgeschnitten.
- **Wegfallen bei Platzmangel:** Der Namensbereich braucht mindestens 12 Schriftbreiten (Name,
  Ziel und beim Zaubern der Zaubername). Reicht der Platz nicht, entfällt zuerst das
  Bedrohungswort (Balken und Strich zeigen es weiter), dann das Entfernungswort (die Zeile wird
  mit der Entfernung weiter blasser). Ohne Bedrohungswort nimmt der Zaubername 45 % statt 24 %
  des Namensbereichs.
- **Namen** von Gegner und Ziel kürzt TankList bei lesbaren Namen mit „…“ an Zeichengrenzen;
  geheime Namen und Zaubernamen kürzt der Client in der festen Spaltenbreite.
- **Kampf:** Die Größe ändert sich wie bisher nur außerhalb des Kampfes (Griff nach `/tl unlock`).
  Forever 1.60.1: `SetScale` (SimpleFrameAPIDocumentation.lua, Zeile 1472–1474), `SetSize` und
  `SetWidth` (SimpleScriptRegionResizingAPIDocumentation.lua, Zeile 163–177) sind
  `IsProtectedFunction`; `SetResizeBounds` (SimpleFrameAPIDocumentation.lua, Zeile 1447–1449) und
  `FontString:SetFont` (SimpleFontStringAPIDocumentation.lua, Zeile 500–504) nicht. TankList ruft
  das Layout nur beim Laden und beim Ziehen auf, beides außerhalb des Kampfes.
- **Test:** Bei 160, 200, 250, 304, 340, 480 und 640 überlappt keine Spalte (auch nicht beim
  Zaubern), alles liegt in der Zeile, kein Wort wird abgeschnitten, Kopfzeile passt
  (`test_logic.lua`, enUS und deDE). Bilder: `render_mock.sh` erzeugt `breite-160-minimal`,
  `breite-260-mittel` und `breite-440-breit`, je dunkel und hell.

## Zauberleiste (1.6.0)

### Befund aus dem Spiel (Owner, Forever 1.60.1, mit 1.5.2)

1. Die Leiste war fast schwarz, merkwürdig platziert und auf dunklem Grund kaum lesbar. Ob sie
   sich am Ende weiß füllt, war unklar.
2. Im Nahkampf ohne Zauber stand „unknown“.

### Ursachen in 1.5.2

- **„unknown“ im Nahkampf:** Die Bedrohungsstufe zeigte bei unbekanntem Vorsprung das Wort
  `LEAD_UNKNOWN` („Unknown“/„Unbekannt“), genau in der Spalte, die ein Zauber übernahm. Im
  Tankmodus ist der Vorsprung ohne Gruppenmitglied mit lesbarer Bedrohung immer unbekannt, also
  solo und bei geheimer Bedrohung stets. Das Wort hatte mit Zaubern nichts zu tun.
- **Schwarze Fläche:** Daneben lag die leere Spur des Bedrohungsbalkens (Farbe 0,06, 90 %
  Deckung), auch ohne Wert. Die Zauberleiste selbst war 2 Einheiten hoch auf derselben
  fast schwarzen Spur, in der Stufenspalte statt an festem Platz. Bei geheimer
  Unterbrechbarkeit war die Füllung hellgrau (0,8): Lief ein Zauber über sein Ende, ohne dass ein
  End-Event ankam, stand sie voll hellgrau („weiß“) bis zum nächsten Abfragen.
- **Zauberzustand zu weich:** Ein *geheimer* Name zählte als „es wird gezaubert“ (beim Erscheinen
  einer Nameplate, nach `/reload` und bis zum ersten Cast-Event der Sitzung bei jedem Zeichnen).
  Ein geheimer Rückgabewert belegt aber keinen laufenden Zauber.

### Was die Quellen hergeben (Forever 1.60.1, e52e9b1)

Basis-URL: `https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/`

- *Geheim:* `UnitCastingInfo` und `UnitChannelInfo` (`Blizzard_APIDocumentationGenerated/UnitDocumentation.lua`,
  Zeile 828–852 und 870–894) sowie alle `UNIT_SPELLCAST_*`-Events mit Nutzlast (Zeile 4613–4857)
  tragen `SecretWhenUnitSpellCastRestricted`. Bedeutung (`SecretPredicatesDocumentation.lua`,
  Zeile 115–118): geheim für jede Unit außer Spieler und Begleiter, einzelne Zauber können nie
  oder immer geheim sein. Für Gegner über `nameplateN`, `target`, `mouseover` und `bossN` ist also
  alles geheim, was nicht `NeverSecret` ist. `C_Secrets.ShouldUnitSpellCastingBeSecret(unit)`
  (`SecretPredicateAPIDocumentation.lua`, Zeile 372–386) sagt das vorab.
- *Nie geheim:* `isTradeskill` (6. Rückgabe beider Funktionen, `Nilable = false`, Zeile 845 und
  887), `castBarID`, `delayTimeMs`, `isEmpowered`, `numEmpowerStages` sowie `castBarID` in der
  Event-Nutzlast. Der Event-Name selbst und das registrierte Unit-Token sind lesbar.
- *Existenz und Ende:* Ein Zauber beginnt mit `UNIT_SPELLCAST_START`/`CHANNEL_START`/
  `EMPOWER_START` und endet mit `STOP`, `SUCCEEDED`, `FAILED`, `INTERRUPTED` bzw.
  `CHANNEL_STOP`/`EMPOWER_STOP`. Blizzards eigene Leiste (`Blizzard_UIPanels_Game/Shared/CastingBarFrame.lua`)
  registriert diese Events je Unit (Zeile 237–250), wertet `STOP` nur für Zauber und
  `CHANNEL_STOP`/`EMPOWER_STOP` nur für Kanalisierungen aus (Zeile 449–450) und `FAILED` nur für
  Zauber (Zeile 542). Sie liest beim Start `UnitCastingInfo` und zeigt nichts, wenn kein Name kommt
  (Zeile 371). Für Gegner-Nameplates (`Blizzard_UnitFrame/Shared/CompactUnitFrame.lua`, Zeile 267)
  und Ziel/Boss (`Blizzard_UnitFrame/Mainline/TargetFrame.lua`, Zeile 720) nutzt sie dasselbe.
  Also liefert die API für zaubernde Gegner Werte, und `isTradeskill` ist dann lesbar nicht nil.
  Läuft nichts, kommt nichts zurück: lesbar nil.
- *Unit-Wechsel:* `NAME_PLATE_UNIT_ADDED`/`REMOVED` mit lesbarem Token
  (`NamePlateManagerDocumentation.lua`, Zeile 118–147), `PLAYER_TARGET_CHANGED` (UnitDocumentation.lua,
  Zeile 3974–3978), `UPDATE_MOUSEOVER_UNIT` (Zeile 4917–4921), `INSTANCE_ENCOUNTER_ENGAGE_UNIT`
  (`InstanceEncounterDocumentation.lua`, Zeile 73–77), alle ohne geheime Nutzlast. TankList
  listet nur Nameplates und braucht deshalb nur die ersten beiden.
- *Nicht nutzbar:* `UnitCastingDuration`/`UnitChannelDuration` (UnitDocumentation.lua, Zeile
  811–826, `SecretReturns = true`) und `StatusBar:SetTimerDuration` (`SimpleStatusBarAPIDocumentation.lua`,
  Zeile 334–344) sind `SecretArguments = "AllowedWhenUntainted"`, also nur für Blizzard-Code.

### Regeln

- **Aktiv** ist ein Zauber nur zwischen einem Start-Event für dieses Nameplate-Token und seinem
  End-Event: Zauber enden mit `STOP`, `SUCCEEDED`, `FAILED` oder `INTERRUPTED`, Kanalisierungen
  mit `CHANNEL_STOP`, `EMPOWER_STOP` oder `INTERRUPTED`. `SUCCEEDED` beendet keine Kanalisierung,
  weil es bei Kanalisierungen am Anfang kommt; `STOP` und `FAILED` beenden keine Kanalisierung
  wie bei Blizzard.
- Ein **geheimer Rückgabewert allein** startet nie etwas. Ohne Event-Vorgeschichte (Nameplate
  erscheint mitten im Zauber, `/reload` über `PLAYER_ENTERING_WORLD`) zählt nur der lesbare Beleg
  `isTradeskill ~= nil`. Derselbe Beleg beendet einen Zauber, dessen End-Event verpasst wurde
  (lesbar nil). Ist er geheim oder der Aufruf scheitert, bleibt der Zustand, wie er ist.
- `NAME_PLATE_UNIT_REMOVED` vergisst den Zauber des Tokens sofort, ohne Ausblenden, weil das Token
  danach einem anderen Gegner gehören kann. Wechselt eine Zeile den Gegner, während der alte Zauber
  ausblendet, zeigt sie keinen fremden Balken.

### Darstellung

- Zaubername weiß mit Kontur (`OUTLINE`) in der Textzeile, an der Stelle der Bedrohungsstufe und
  ein Stück in die Namensspalte hinein. Davor ein Platz für das Schild-Symbol (Atlas
  `nameplates-InterruptShield` wie in `Blizzard_NamePlates/Blizzard_NamePlateCastingBar.xml`,
  Zeile 47). Den Namen zeichnet der Client aus dem geheimen Wert. „Unbekannt“ steht nur, wenn ein
  Zauber belegt läuft, der Name aber lesbar fehlt.
- Leiste: dünner dunkler Rand (0, 0, 0, 95 %), darin die Spur (0,32/0,33/0,36, 95 %), heller als
  das Fenster auf dunklem wie auf hellem Grund, darin die Füllung als glatte, helle Fläche.
- Farben nach Blizzards Leistentypen (`CastingBarFrame.lua`, `CastingBarTypeInfo`, Zeile 27–84:
  Standard gelb, Uninterruptable grau, Interrupted rot): unterbrechbar gelb-orange (1/0,7/0),
  nicht unterbrechbar grau (0,62) mit Schild, unterbrochen oder fehlgeschlagen rot (1/0,22/0,18),
  neutral hellblau (0,7/0,84/1), wenn das Flag fehlt oder der Boolean-Setter scheitert.
- Geheime Unterbrechbarkeit (Freigabe Bibi, 05.12.): Das Flag geht unverändert an
  `Texture:SetVertexColorFromBoolean(flag, grau, gelb-orange)` für die Füllung und an
  `Frame:SetAlphaFromBoolean(flag, 1, 0)` für das Schild. Der Client wählt Farbe und Schild.
  TankList vergleicht, speichert und protokolliert den Wert nie; `pcall` fängt einen API-Fehler ab,
  dann neutral. Belege in [COMPLIANCE.md](../COMPLIANCE.md).
- Fortschritt: Start und Ende gehen unverändert an `StatusBar:SetMinMaxValues`, die Zeit jedes
  Bild an `SetValue` (`SimpleStatusBarAPIDocumentation.lua`, Zeile 229–240 und 355–365,
  `AllowedWhenTainted`). So wächst die Füllung flüssig, beim Zaubern wie beim Kanalisieren.
- Ende: Die Füllung bleibt auf ihrem letzten Stand stehen (rot nach Unterbrechung oder
  Fehlschlag), hält 0,2 s und blendet in 0,3 s aus wie Blizzards `FadeOutAnim`
  (`Blizzard_UIPanels_Game/Shared/CastingBarFrameTemplates.xml`, Zeile 5–7). Sie springt nie
  auf voll.

### Bilder ohne Client

`TankList/tests/render_mock.sh [Zielordner]` (Standard `build/tanklist-mock`) lädt
`Locales.lua` und `TankList.lua` in eine Mock-API mit Geometrie, spielt Gegner und Cast-Events
durch und zeichnet mit ImageMagick je Zustand ein Bild auf dunklem und hellem Hintergrund, dazu
eine Übersicht. Der Mock-„Client“ kennt die geheimen Werte, der Addon-Code nicht. Näherungen:
Arial Narrow statt Friz Quadrata, flache Texturen, einfaches Schild statt Atlas.

### Vorbilder

- Blizzards Zauberleiste und Nameplate-Leiste (Forever 1.60.1, Dateien oben): Event-Logik, Farben,
  Schild, Ausblenden. Übernommen. Nicht übernommen: Leerlaufen beim Kanalisieren (bräuchte
  Rechnen auf geheimen Zeiten) und `castID`-Abgleich (geheim).
- Blizzards Hinweis zu geheimen Booleans
  ([UnitFrameUtil.lua, Zeile 487](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_UnitFrame/Shared/UnitFrameUtil.lua#L487)):
  `SetAlphaFromBoolean` statt `SetShown`. Übernommen, ebenso die Schwester `SetVertexColorFromBoolean`.

## Gruppenbezug (wer in die Liste kommt)

Gelistet wird nur ein angreifbarer, lebender Gegner mit nachweisbarem Bezug zur eigenen Gruppe.
Gegner, die mit fremden Spielern kämpfen, erscheinen nie (mit `/tl all` grau). Belege, in
dieser Reihenfolge, nur lesbare Werte:

1. `threat`: Ein Gruppenmitglied steht auf der Bedrohungsliste (`UnitDetailedThreatSituation`,
   sonst `UnitThreatSituation`). Laut [SecretPredicatesDocumentation.lua, Zeile 160–168](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicatesDocumentation.lua#L160-L168)
   ist das bei Spieler oder Verbündetem gegen Namensplakette „generally not secret“, nicht immer.
2. `target`: Sein Ziel ist ein Gruppenmitglied (`UnitIsUnit`, sonst GUID, sonst Spielername).
   Im Dungeon geheim: Vergleiche mit zusammengesetzten Tokens wie `nameplate1target` sind auf
   Dungeon- und Schlachtzugskarten immer geheim (`SecretWhenUnitComparisonRestricted`, Zeile 120–123),
   GUIDs fremder Einheiten ebenso (`SecretWhenUnitIdentityRestricted`, Zeile 130–133).
3. `focus`: Ein Gruppenmitglied im Kampf hat ihn als Ziel (gleiche Einschränkung).
4. `instance` (1.6.3): In einem Dungeon oder Schlachtzug (`IsInInstance()` mit Typ `party` oder
   `raid`) kämpft niemand außer der eigenen Gruppe. Dort reicht `UnitAffectingCombat(Gegner)`.
   Beide tragen kein Secret-Flag ([UnitDocumentation.lua, Zeile 614](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L614-L627),
   [InstanceDocumentation.lua, Zeile 170](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/InstanceDocumentation.lua#L170-L178)).
   Nicht in Schlachtfeldern, Arenen und Szenarien. Wer die Aggro hat, bleibt damit unbekannt:
   Die Zeile ist hellgrau, bis Bedrohung oder Ziel lesbar werden.

Anlass FB-TSN0 (1.6.1, Dungeon): Die Gruppe kämpfte, der Spieler noch nicht. Gegner zauberten
(Namen geheim), alle standen auf `listed=false`. Regressionstest in `tests/test_logic.lua`: Party
im Kampf, Spieler nicht, Bedrohung, GUIDs und Namen geheim, ein Gegner zaubert, einer kämpft
nicht. Gelistet werden die drei kämpfenden Gegner, im Schlachtzug ebenso. Außerhalb von Dungeon
und Schlachtzug (offene Welt, PvP, Arena, Szenario) bleiben sie verborgen.

## Fehlerfestigkeit und leere Liste (1.6.2)

**Ursache FB-JZZ8 (Owner im Dungeon mit 1.6.1: „zeigt nichts an“), aus dem Code und der
Forever-Dokumentation abgeleitet, im Client noch durch `/tl debug` zu bestätigen:** Auf
Dungeon- und Schlachtzugskarten sind Gegnernamen geheim (`UnitName`:
`SecretWhenUnitNameIdentityRestricted`). Eine Schriftzeile mit geheimem Text hat geheime
Ausmaße, und `GetWidth()` liefert dann einen geheimen Wert
([SimpleScriptRegionAPIDocumentation.lua](https://github.com/Gethe/wow-ui-source/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleScriptRegionAPIDocumentation.lua#L323-L327),
`SecretWhenAnchoringSecret`). Bis 1.6.1 verglich das Zeichnen der Namen `GetWidth()` mit der
Sollbreite. Ab der zweiten Zeichnung war das ein Lua-Fehler, und zwar noch bevor die erste Zeile
sichtbar geschaltet wurde. Die Liste blieb leer, der Fehler stand nur einmal im Chat. Der Fehler
steckt seit den gekürzten Namen (vor 1.5.0) im Code, ein Rückschritt auf 1.5.2 hätte nicht geholfen.

**Regeln seit 1.6.2:**
- Kein Vergleich mit einer gelesenen Größe von Elementen, die geheimen Text tragen können. Die
  Namensbreite merkt sich TankList selbst. Fenster- und Hintergrundhöhe gehen durch `num()`, ein
  geheimer Wert zählt dort als „anders“ statt als Fehler.
- Jede Zeile wird einzeln in `pcall` gezeichnet. Scheitert eine, zeichnen die übrigen weiter, und
  der Gegner bleibt mit dem Gezeichneten sichtbar. Die Zauberanimation pro Bild und die
  Diagnose laufen ebenfalls in `pcall`.
- Jede neue Fehlermeldung erscheint einmal rot im Chat („TankList-Fehler: row|cast|draw|debug: …“),
  höchstens fünf verschiedene je Sitzung. Die letzte steht im `/tl debug`-Snapshot.
- Leere Liste: eine dezente graue Zeile in Spielsprache, „Keine Gegner mit Gruppenbezug. /tl all
  zeigt alle.“ (mit `/tl all`: „Keine Gegner in Sicht.“). Sie verschwindet, sobald ein Gegner
  gelistet ist. Ungepullte Gegner stehen absichtlich nicht in der Liste (siehe „Gruppenbezug“).
  Im Mitschnitt von FB-JZZ8 standen außerhalb des Kampfes fünf Namensplaketten, keine gelistet.

Regressionstest in `tests/test_logic.lua`: Dungeon mit geheimen Namen und GUIDs, vier Gegner in
der Gruppe, ein Zauber, beide Modi (`tank`, `dd`), mehrere Zeichnungen vor und im Kampf. Der Mock
wirft bei `GetWidth()` auf geheimem Text, weil reines Lua `geheim ~= Zahl` nicht abfangen kann.

## Diagnose `/tl debug`

Ringpuffer mit 400 Einträgen in `TankListDB.debugLog` (`entries`, `next` = nächster
Schreibplatz). Er enthält Client- und Addon-Version, alle Rückgabewerte von
`UnitCastingInfo`/`UnitChannelInfo` je Nameplate bei Änderung neben TankLists Zustand
(`state=cast|channel|ended <wie>|none`), jedes Cast-Event mit Unit, Zustand und maskierter
Nutzlast, je Zauber `cast start <unit> kind=… by=<Event|Beleg>` und
`cast end <unit> kind=… how=done|interrupted|failed|gone by=…`, je Zeile den Anzeigezustand bei
Änderung (`cast show row=<n> <unit> active kind=… name=secret|text|unknown times=… colour=… shield=…`,
`… fade how=…`, `… none`), Nameplate-Wechsel, einen fehlgeschlagenen Boolean-Setter mit
`pcall`-Fehler, den Resize-Zustand (Sperre, Kampf, Griff sichtbar, Maus, Ebenen, Größe,
`IsResizable`, `GetResizeBounds`) bei Mausdruck, Start, Ende und Griffwechsel sowie
Fehler (`error row|cast|draw|debug: …`). Bei Änderung und in jedem Snapshot steht der Listenstand
`list total=<Namensplaketten> shown=<gelistet> nolink=… secret=… friendly=… dead=…`: `nolink` =
lesbare Werte, aber kein Gruppenbezug; `secret` = kein Bezug nachweisbar, weil Bedrohung oder
Ziel geheim waren. Die Entfernung ist kein Grund, sie blendet nichts aus. Der Snapshot endet mit
`instance=<Dungeon oder Schlachtzug>` und `lastError=<letzter Fehler oder nil>`. Die Zeile je Namensplakette
(`nameplateN listed=… why=… state=… cast[…] channel[…]`) wird bei jedem Wechsel neu geschrieben.
`why` ist der Grund fürs Ausblenden oder, wenn gelistet, Bezug und Farbe (etwa `threat:mine`,
`target:other`, `instance:none`, `idle`). `cast[true]` ohne weitere Werte heißt: Der Aufruf gelang, kein Zauber
läuft. Ein geheimer Wert stünde dort als `secret`. Geheime Werte stehen nur als `secret` darin; bei geheimer Unterbrechbarkeit steht
nur `colour=boolean shield=boolean`. Gruppenziele (1.9): Abschnitt „Gruppenziele“. Tank-Aggro (1.10): Abschnitt „Tank-Aggro“.
