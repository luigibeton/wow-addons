# TankList – Design

Bedienung und Verhalten stehen in [README.md](README.md), Änderungen in [CHANGELOG.md](CHANGELOG.md).

## Nutzungsbedingungen

Jede Änderung wird vor dem Release gegen die Prüfliste in [COMPLIANCE.md](../COMPLIANCE.md) geprüft
(Blizzard-EULA, UI Add-On Development Policy, Forever-Einschränkungen). TankList ist ein Combat-Addon: es zeigt nur, was die Addon-API unter Midnight/Forever freigibt, und baut gesperrte Werte nie nach. Im Zweifel nicht bauen,
sondern den Owner fragen.

## Gegnerzauber (1.5.0)

Die Forever-API (1.60.1) liefert für `UnitCastingInfo(unit)` und `UnitChannelInfo(unit)` den
lokalisierten Zaubernamen und Start- und Endzeit in Millisekunden. `notInterruptible` steht
an Position 8 bei Zaubern und an Position 7 bei Kanalisierungen. Nur ein lesbares `false`
steht für unterbrechbar, ein lesbares `true` für nicht unterbrechbar.
[UnitCastingInfo](https://wowlua.dev/api/global/UnitCastingInfo) ·
[UnitChannelInfo](https://wowlua.dev/api/global/UnitChannelInfo)

Für `nameplateN`, `target` und `mouseover` gelten die Schutzregeln der jeweiligen Einheit
und Spielsituation. Beide Funktionen sind als `SecretWhenUnitSpellCastRestricted` dokumentiert.
In geschützten Situationen können gegnerische Zauberwerte geheim sein; einzelne Zauber können
abweichend als immer oder nie geheim markiert werden. Die Unit-Token unterliegen zusätzlich
PvP-Einschränkungen. Der Token allein belegt daher keine Lesbarkeit, auch außerhalb des Kampfes.
TankList fragt nur `nameplateN` der sichtbaren Zeile ab. Ziel und Mouseover dienen nicht als
Ausweichquelle. Die Prüfung basiert auf API-Dokumentation und Lua-Stubs.
[Forever-API](https://wowaddons.gg/forever-api/Unit) ·
[Blizzards dokumentierte Geheimhaltungsregeln](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/SecretPredicatesDocumentation.lua)

In beiden Modi nutzt der Zauber während des Wirkens den Platz der Bedrohungsstufe. Der
Bedrohungsbalken bleibt sichtbar. Ein Teil der Namensbreite geht an die Zauberanzeige, deren
Text bei Bedarf mit „…“ endet. Ein lesbarer Zaubername aktiviert die Anzeige. Ohne
verwertbare Zeitwerte entfällt der Fortschritt. Der Balken füllt sich beim Wirken und leert
sich beim Kanalisieren. Die Unterbrechbarkeit steht als cyanfarbenes „+“, orangefarbenes „×“
oder neutrales graues „?“. Der Tooltip der Kopfzeile erklärt die Zeichen auf Deutsch und
Englisch. Die Abfrage läuft im vorhandenen 150-ms-Zeichentakt.
