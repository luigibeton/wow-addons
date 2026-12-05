-- TankList texts by client language (GetLocale). English is the fallback for missing keys.
-- Enemy and player names come from the client API in the game's language.
local _, ns = ...

local L = {}
L.enUS = {
  TITLE = "Enemies",
  TITLE_N = "Enemies (%d)",
  HEALER = "+ Healer",
  BAND_MELEE = "melee", BAND_CHARGE = "charge", BAND_30 = "30 yd", BAND_FAR = "far",
  ERROR = "TankList error:",
  COMBAT_LOCKED = "TankList: locked in combat",
  LOCKED = "TankList: locked",
  UNLOCKED = "TankList: unlocked (drag to move, use the bottom-right corner to resize, out of combat)",
  IDLE = "TankList: idle enemies %s",
  ON = "on", OFF = "off",
  HELP = "TankList: /tl lock | unlock | reset | scale 1.2 | all | mode tank|dd|auto | debug",
  DEBUG_SUMMARY = "TankList: %d nameplates, last error: %s",
  DEBUG_ON = "TankList: debug recording on (TankListDB.debugLog)",
  DEBUG_OFF = "TankList: debug recording off",
  MODE_TANK = "Tank", MODE_DD = "DD/Healer", MODE_AUTO_FMT = "%s (auto)",
  MODE_SET = "TankList: mode %s",
  MODE_HELP = "TankList: /tl mode tank | dd | auto  (dd = damage dealer or healer, auto = from your role)",
  MENU_TITLE = "TankList mode", MENU_AUTO = "Automatic (from your role)", MENU_TANK = "I am the tank", MENU_DD = "I am not a tank (DD/healer)",
  LEGEND_TITLE = "Threat and health colours – mode: %s",
  CAST_LEGEND = "Enemy cast: + interruptible, × cannot be interrupted, ? unknown. The thin bar fills up while the cast or channel runs. WoW keeps enemy spell names secret; the game shows them, TankList cannot read them.",
  LEAD_TANK = "Threat gauge: your lead over the closest challenger in your party. A fuller bar means a safer lead. Grey dash: lead unknown. Red dash: aggro lost.",
  LEAD_DD = "Threat gauge: your room before pulling aggro. The bar fades as you get closer. Grey dash: unknown. Red dash: you pulled aggro.",
  LEAD_STRONG = "Strong", LEAD_GOOD = "Good", LEAD_WEAK = "Weak",
  LEAD_LOST = "Lost", LEAD_PULLED = "Pulled", LEAD_UNKNOWN = "Unknown",
  LEGEND_HINT = "Left click: switch mode (auto, tank, DD/healer). Right click: menu. /tl mode tank | dd | auto",
  LEG_MINE = "Green: you have aggro",
  LEG_SHAKY = "Yellow: you have aggro, but someone is catching up",
  LEG_HIGH = "Orange: you are top threat, but it hits someone else",
  LEG_TANK2 = "Teal: another tank of your group has aggro",
  LEG_OTHER = "Red: a group member (not a tank) has aggro",
  LEG_TANKOK = "Green: a tank of your group has aggro",
  LEG_PULL = "Yellow: your threat is high, you are about to pull it",
  LEG_WARN = "Orange: another group member (not a tank) has aggro",
  LEG_DANGER = "Pulsing red: you have aggro – danger",
  LEG_NONE = "Light grey: fighting your group, aggro unknown",
  LEG_IDLE = "Dark grey (only with /tl all): hostile, no link to your group",
}
L.deDE = {
  TITLE = "Gegner",
  TITLE_N = "Gegner (%d)",
  HEALER = "+ Heiler",
  BAND_MELEE = "Nahkampf", BAND_CHARGE = "Sturm", BAND_30 = "30 m", BAND_FAR = "weit",
  ERROR = "TankList-Fehler:",
  COMBAT_LOCKED = "TankList: im Kampf gesperrt",
  LOCKED = "TankList: fixiert",
  UNLOCKED = "TankList: außerhalb des Kampfes verschiebbar und an der rechten unteren Ecke verstellbar",
  IDLE = "TankList: unbeteiligte Gegner %s",
  ON = "an", OFF = "aus",
  HELP = "TankList: /tl lock | unlock | reset | scale 1.2 | all | mode tank|dd|auto | debug  (fixieren, lösen, Position zurück, Größe, unbeteiligte Gegner, Modus, Fehlersuche)",
  DEBUG_SUMMARY = "TankList: %d Namensplaketten, letzter Fehler: %s",
  DEBUG_ON = "TankList: Diagnoseaufzeichnung an (TankListDB.debugLog)",
  DEBUG_OFF = "TankList: Diagnoseaufzeichnung aus",
  MODE_TANK = "Tank", MODE_DD = "DD/Heiler", MODE_AUTO_FMT = "%s (auto)",
  MODE_SET = "TankList: Modus %s",
  MODE_HELP = "TankList: /tl mode tank | dd | auto  (dd = Schadensausteiler oder Heiler, auto = nach deiner Rolle)",
  MENU_TITLE = "TankList-Modus", MENU_AUTO = "Automatisch (nach deiner Rolle)", MENU_TANK = "Ich bin der Tank", MENU_DD = "Ich bin kein Tank (DD/Heiler)",
  LEGEND_TITLE = "Bedrohung und Lebensfarben – Modus: %s",
  CAST_LEGEND = "Gegnerzauber: + unterbrechbar, × nicht unterbrechbar, ? unbekannt. Der schmale Balken füllt sich, während der Zauber gewirkt oder kanalisiert wird. WoW hält gegnerische Zaubernamen geheim; das Spiel zeigt sie an, TankList kann sie nicht lesen.",
  LEAD_TANK = "Bedrohungsbalken: dein Vorsprung vor dem stärksten Verfolger in deiner Gruppe. Je voller, desto sicherer. Grauer Strich: Vorsprung unbekannt. Roter Strich: Aggro verloren.",
  LEAD_DD = "Bedrohungsbalken: dein Abstand zur Aggro. Je näher du ihr kommst, desto blasser wird der Balken. Grauer Strich: unbekannt. Roter Strich: du hast die Aggro gezogen.",
  LEAD_STRONG = "Stark", LEAD_GOOD = "Gut", LEAD_WEAK = "Schwach",
  LEAD_LOST = "Verloren", LEAD_PULLED = "Gezogen", LEAD_UNKNOWN = "Unbekannt",
  LEGEND_HINT = "Linksklick: Modus wechseln (auto, Tank, DD/Heiler). Rechtsklick: Menü. /tl mode tank | dd | auto",
  LEG_MINE = "Grün: du hast die Aggro",
  LEG_SHAKY = "Gelb: du hast die Aggro, aber jemand holt auf",
  LEG_HIGH = "Orange: du hast die höchste Bedrohung, aber er schlägt jemand anderen",
  LEG_TANK2 = "Türkis: ein anderer Tank deiner Gruppe hat die Aggro",
  LEG_OTHER = "Rot: ein Gruppenmitglied (kein Tank) hat die Aggro",
  LEG_TANKOK = "Grün: ein Tank deiner Gruppe hat die Aggro",
  LEG_PULL = "Gelb: deine Bedrohung ist hoch, du ziehst ihn gleich",
  LEG_WARN = "Orange: ein anderes Gruppenmitglied (kein Tank) hat die Aggro",
  LEG_DANGER = "Pulsierendes Rot: du hast die Aggro – Gefahr",
  LEG_NONE = "Hellgrau: kämpft mit deiner Gruppe, Aggro unbekannt",
  LEG_IDLE = "Dunkelgrau (nur mit /tl all): feindlich, ohne Bezug zur Gruppe",
}

local locale = GetLocale and GetLocale() or "enUS"
ns.L = setmetatable({}, {__index = function(_, k)
  local t = L[locale]
  return (t and t[k]) or L.enUS[k] or k
end})
ns.locale = locale
ns.Locales = L   -- raw tables, checked by tests/test_locales.lua
