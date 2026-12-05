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
  UNLOCKED = "TankList: unlocked (drag with left mouse button, out of combat)",
  IDLE = "TankList: idle enemies %s",
  ON = "on", OFF = "off",
  HELP = "TankList: /tl lock | unlock | reset | scale 1.2 | all | debug",
  DEBUG_SUMMARY = "TankList: %d nameplates, last error: %s",
}
L.deDE = {
  TITLE = "Gegner",
  TITLE_N = "Gegner (%d)",
  HEALER = "+ Heiler",
  BAND_MELEE = "Nahkampf", BAND_CHARGE = "Sturm", BAND_30 = "30 m", BAND_FAR = "weit",
  ERROR = "TankList-Fehler:",
  COMBAT_LOCKED = "TankList: im Kampf gesperrt",
  LOCKED = "TankList: fixiert",
  UNLOCKED = "TankList: verschiebbar (mit der linken Maustaste ziehen, außerhalb des Kampfes)",
  IDLE = "TankList: unbeteiligte Gegner %s",
  ON = "an", OFF = "aus",
  HELP = "TankList: /tl lock | unlock | reset | scale 1.2 | all | debug  (fixieren, lösen, Position zurück, Größe, unbeteiligte Gegner, Fehlersuche)",
  DEBUG_SUMMARY = "TankList: %d Namensplaketten, letzter Fehler: %s",
}

local locale = GetLocale and GetLocale() or "enUS"
ns.L = setmetatable({}, {__index = function(_, k)
  local t = L[locale]
  return (t and t[k]) or L.enUS[k] or k
end})
ns.locale = locale
ns.Locales = L   -- raw tables, checked by tests/test_locales.lua
