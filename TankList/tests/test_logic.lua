-- Test der reinen Logik von TankList mit nachgebauter WoW-API (Forever / 12.0 Secrets).
-- Aufruf: lua TankList/tests/test_logic.lua TankList/TankList.lua neu   (auch luajit)
local file, label = arg[1], arg[2]
local SECRET_MT = {}
for _, k in ipairs{"__lt","__le","__add","__sub","__mul","__div","__concat","__index","__newindex","__call","__len","__unm"} do
  SECRET_MT[k] = function() error("operation on secret value", 2) end
end
local function S() return setmetatable({}, SECRET_MT) end -- geheimer Wert
local secrets = setmetatable({}, {__mode = "k"})
local function mk() local s = S(); secrets[s] = true; return s end
function issecretvalue(v) return type(v) == "table" and secrets[v] == true end

W = nil -- Welt
local function U(t) return W.units[t] or (t:match("target$") and W.units[W.tgt[t:gsub("target$","")] or ""]) end
local function val(x) if x == "SECRET" then return mk() end return x end
local function resolve(t) local base = t:match("^(.-)target$"); if base then return W.tgt[base] end; return t end
local function rec(t) local r = resolve(t); return r and W.units[r] end
function UnitExists(t) return rec(t) ~= nil end
function UnitCanAttack(_, t) local u = rec(t); return u and val(u.enemy) or false end
function UnitIsDead() return false end
function UnitIsUnit(a, b) -- Forever: nichts für Gegnerziele
  local ra, rb = resolve(a), resolve(b)
  if not ra or not rb then return nil end
  if rec(a).enemy or rec(b).enemy or a:find("target") or b:find("target") then return nil end
  return ra == rb
end
function UnitGUID(t) local u = rec(t); if not u then return nil end
  if t:find("nameplate") or u.enemy then return W.guidSecret and mk() or u.guid end
  return u.guid end
function UnitName(t) local u = rec(t); if not u then return nil end
  if W.nameSecret and (t:find("nameplate") or u.enemy) then return mk(), mk() end
  return u.name, u.surname end
function UnitIsPlayer(t) local u = rec(t); return u and u.player or false end
function UnitPlayerControlled(t) local u = rec(t); return u and (u.player or u.pet) or false end
function UnitAffectingCombat(t) local u = rec(t); return u and val(u.combat) or false end
function UnitReaction(t) local u = rec(t); return u and val(u.reaction or 2) end
function UnitGroupRolesAssigned(t) local u = rec(t); return u and u.role or "NONE" end
local function th(g, t) local r = W.threat[resolve(g) .. ">" .. resolve(t)]; return r end
function UnitDetailedThreatSituation(g, t) local r = th(g, t)
  if W.threatMode == "secret" then return mk(), mk(), mk() end
  if W.threatMode == "nil" then return nil end
  if not r then return W.threatMode == "zero" and false or nil, W.threatMode == "zero" and 0 or nil end
  return val(r[1]), val(r[2]), val(r[3]) end
function UnitThreatSituation(g, t) local r = th(g, t)
  if W.threatMode == "secret" then return mk() end
  if W.threatMode == "nil" then return nil end
  if not r then return W.threatMode == "zero" and 0 or nil end
  return val(r[2]) end
function IsInRaid() return false end
function IsInGroup() return true end
function GetNumSubgroupMembers() return 2 end
-- Frame-Stubs
local dummy; dummy = setmetatable({}, {__index = function() return function() return dummy end end})
function CreateFrame() return dummy end
UIParent = dummy; SlashCmdList = {}
function InCombatLockdown() return false end
function GetTime() return 0 end

TankList_TEST = {}
local src = io.open(file):read("a")
if not src:find("TankList_TEST") then -- alte Version: Hook anhängen
  src = src .. "\nTankList_TEST.info, TankList_TEST.colorFor, TankList_TEST.C = info, colorFor, C\nTankList_TEST.setdb = function(t) db = t end\n"
end
-- Locales.lua next to TankList.lua (1.2+): same ns as in the client (GetLocale stubbed).
local ns = {}
local locFile = file:gsub("[^/\\]*$", "") .. "Locales.lua"
local lf = io.open(locFile)
if lf then
  lf:close()
  GetLocale = function() return os.getenv("TL_LOCALE") or "enUS" end
  assert(loadfile(locFile))("TankList", ns)
end
assert(load(src, "=" .. file))("TankList", ns)
local T = TankList_TEST
local function colorName(c) for k, v in pairs(T.C) do if v == c then return k end end return "?" end

local group = {"player", "party1", "party2"}
local function base()
  return {
    units = {
      player = {guid = "Player-6941-01", name = "Luigi", surname = "Beton", player = true, combat = true},
      party1 = {guid = "Player-6941-02", name = "Bert", surname = "Stein", player = true, combat = true, role = "HEALER"},
      party2 = {guid = "Player-6941-03", name = "Anna", surname = "Fels", player = true, combat = true, role = "TANK"},
      stranger = {guid = "Player-6941-99", name = "Kurt", surname = "Fremd", player = true, combat = true},
      stranger2 = {guid = "Player-6941-98", name = "Luigi", surname = "Anders", player = true, combat = true},
      nameplate1 = {guid = "Creature-0-1", name = "Defias Thug", enemy = true, combat = true},
    },
    tgt = {}, threat = {}, threatMode = "open",
  }
end
local results, fails = {}, 0
local function case(name, want, setup)
  W = base(); setup(W); T.setdb({all = W.all == true})
  local ok, e = pcall(T.info, "nameplate1", group)
  local got
  if not ok then got = "ERROR(" .. tostring(e):sub(1, 60) .. ")"
  elseif not e then got = "hidden" else got = colorName(T.colorFor(e)) end
  local pass = got == want
  if not pass then fails = fails + 1 end
  print(string.format("%-4s %-62s want=%-6s got=%s", pass and "ok" or "FAIL", name, want, got))
end

case("Mob kämpft mit Fremdem, Threat lesbar", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threat["stranger>nameplate1"] = {true, 3, 100} end)
case("Mob kämpft mit Fremdem, Threat geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret" end)
case("Mob kämpft mit Fremdem, Threat geheim, GUID geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.guidSecret = true end)
case("Mob kämpft mit Fremdem, Client meldet 0 statt nil", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "zero"; for _, g in ipairs{"player","party1","party2"} do w.units[g].combat = false end end)
case("Mob kämpft mit Fremdem 'Luigi Anders' (gleicher Vorname)", "hidden", function(w) w.tgt.nameplate1 = "stranger2"; w.threatMode = "nil"; w.guidSecret = true end)
case("Mob kämpft mit Fremdem, mit /tl all", "idle", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.all = true end)
case("Ich habe Aggro, Threat lesbar", "mine", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 3, 100} end)
case("Ich habe Aggro, Threat geheim, GUID geheim (Name)", "mine", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true end)
case("Ich habe Aggro, Threat nil", "mine", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "nil" end)
case("Heiler (party1) hat Aggro, Threat lesbar", "other", function(w) w.tgt.nameplate1 = "party1"; w.threat["party1>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 40} end)
case("Heiler hat Aggro, Threat geheim", "other", function(w) w.tgt.nameplate1 = "party1"; w.threatMode = "secret" end)
case("Mob läuft auf Heiler zu, selbst nicht im Kampf", "other", function(w) w.tgt.nameplate1 = "party1"; w.units.nameplate1.combat = false; w.threatMode = "nil" end)
case("Anderer Tank hat Aggro", "tank2", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 50} end)
case("Ich knapp vorn (st 1), Heiler wird gehauen", "high", function(w) w.tgt.nameplate1 = "party1"; w.threat["player>nameplate1"] = {false, 1, 110}; w.threat["party1>nameplate1"] = {true, 2, 100} end)
case("Ich habe Aggro, wackelig (st 2)", "shaky", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 2, 100} end)
case("Ich ziele im Kampf drauf, kein Ziel, Threat geheim", "none", function(w) w.tgt.player = "nameplate1"; w.threatMode = "secret" end)
case("Ich ziele drauf, kein Kampf (Pull-Vorbereitung)", "hidden", function(w) w.tgt.player = "nameplate1"; w.units.player.combat = false; w.threatMode = "nil" end)
case("Gruppe auf Threat-Liste, Ziel unbekannt (geheim)", "none", function(w) w.threat["player>nameplate1"] = {false, 0, 30}; w.tgt.nameplate1 = "stranger"; w.guidSecret = true; w.nameSecret = true end)
case("Alles geheim (Threat, GUID, Namen): kein Beleg", "hidden", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true; w.nameSecret = true; w.tgt.player = "nameplate1" end)
case("UnitCanAttack geheim", "hidden", function(w) w.units.nameplate1.enemy = "SECRET"; w.tgt.nameplate1 = "party1" end)
case("Idle-Mob, Reaktion geheim, /tl all", "hidden", function(w) w.all = true; w.units.nameplate1.reaction = "SECRET" end)
case("Idle-Mob ohne Bezug, Standard", "hidden", function(w) end)
print(label .. ": " .. (fails == 0 and "ALLE OK" or (fails .. " Fehler")))
if fails > 0 then os.exit(1) end
