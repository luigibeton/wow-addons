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
function UnitGroupRolesAssigned(t) local u = rec(t); return u and val(u.role) or "NONE" end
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
local frameMethods = {}
local function frame()
  return setmetatable({scripts = {}}, {__index = function(_, k) return frameMethods[k] or function() end end})
end
function frameMethods:SetScript(event, callback) self.scripts[event] = callback end
function frameMethods:GetScript(event) return self.scripts[event] end
function frameMethods:SetSize(w, h) self.width, self.height = w, h end
function frameMethods:SetWidth(w) self.width = w end
function frameMethods:SetHeight(h) self.height = h end
function frameMethods:SetClipsChildren(clips) self.clips = clips end
function frameMethods:SetMaxLines(lines) self.lines = lines end
function frameMethods:GetWidth() return self.width end
function frameMethods:GetHeight() return self.height end
function frameMethods:SetPoint(...) self.point = {...} end
function frameMethods:GetPoint() return unpack(self.point) end
function frameMethods:GetLeft() return 100 end
function frameMethods:GetTop() return 500 end
function frameMethods:GetEffectiveScale() return 2 end
function frameMethods:GetFont() return "Fonts/mock.ttf", 10 end
function frameMethods:SetFont(_, size) self.fontSize = size end
function frameMethods:SetText(value) self.text = value end
function frameMethods:SetValue(value) self.value = value end
function frameMethods:GetStringWidth()
  assert(not issecretvalue(self.text))
  local _, chars = self.text:gsub("[^\128-\191]", "")
  return chars * self.fontSize * 0.6
end
function frameMethods:Hide() self.visible = false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
function frameMethods:Show() self.visible = true end
frameMethods.CreateTexture, frameMethods.CreateFontString = frame, frame
CreateFrame = frame
UIParent = frame(); SlashCmdList = {}
local combat, cursorX, cursorY = false, 0, 0
function InCombatLockdown() return combat end
function GetCursorPosition() return cursorX, cursorY end
function GetTime() return 0 end
function UnitHealthMax() return 100 end
function UnitHealth() return 60 end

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
local mode = "tank" -- mode of the following cases (1.3+: tank or dd)
local function case(name, want, setup)
  W = base(); setup(W); T.setdb({all = W.all == true, mode = mode})
  local ok, e = pcall(T.info, "nameplate1", group)
  local got
  if not ok then got = "ERROR(" .. tostring(e):sub(1, 60) .. ")"
  elseif not e then got = "hidden" else
    ok, got = pcall(function() return colorName(T.colorFor(e, mode)) end)
    if not ok then got = "ERROR(" .. tostring(got):sub(1, 60) .. ")" end
  end
  name = (T.classify and mode .. ": " or "") .. name
  local pass = got == want
  if not pass then fails = fails + 1 end
  print(string.format("%-4s %-62s want=%-6s got=%s", pass and "ok" or "FAIL", name, want, got))
end

case("Mob kämpft mit Fremdem, Threat lesbar", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threat["stranger>nameplate1"] = {true, 3, 100} end)
case("Mob kämpft mit Fremdem, Threat geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret" end)
case("Mob kämpft mit Fremdem, Threat geheim, GUID geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.guidSecret = true end)
case("Mob kämpft mit Fremdem, Client meldet 0 statt nil", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "zero" end)
case("Mob kämpft mit Fremdem 'Luigi Anders' (gleicher Vorname)", "hidden", function(w) w.tgt.nameplate1 = "stranger2"; w.threatMode = "nil"; w.guidSecret = true end)
case("Mob kämpft mit Fremdem, mit /tl all", "idle", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.all = true end)
case("Ich habe Aggro, Threat lesbar", "mine", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 3, 100} end)
case("Ich habe Aggro, Threat geheim, GUID geheim (Name)", "mine", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true end)
case("Ich habe Aggro, Threat nil", "mine", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "nil" end)
case("Heiler (party1) hat Aggro, Threat lesbar", "other", function(w) w.tgt.nameplate1 = "party1"; w.threat["party1>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 40} end)
case("Heiler hat Aggro, Threat geheim", "other", function(w) w.tgt.nameplate1 = "party1"; w.threatMode = "secret" end)
case("Aggro-Ziel hat unbekannte Rolle", "none", function(w) w.tgt.nameplate1 = "party1"; w.units.party1.role = "SECRET"; w.threatMode = "secret" end)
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
if T.classify then
  -- Mode dd (I am a damage dealer or healer): party2 is the tank, party1 the healer.
  mode = "dd"
  case("Tank hat Aggro, Threat lesbar", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 40} end)
  case("Tank hat Aggro, Threat geheim", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threatMode = "secret" end)
  case("Tank hat Aggro, Threat nil", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threatMode = "nil" end)
  case("Tank hat Aggro, meine Bedrohung 85 %", "pull", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 85} end)
  case("Tank hat Aggro, meine Bedrohung 79 %", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 79} end)
  case("Tank hat Aggro, meine Bedrohung geheim", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, "SECRET"} end)
  case("Ich knapp vorn (st 1), Tank wird noch gehauen", "pull", function(w) w.tgt.nameplate1 = "party2"; w.threat["player>nameplate1"] = {false, 1, 105}; w.threat["party2>nameplate1"] = {true, 2, 100} end)
  case("Ich habe Aggro, Threat lesbar", "danger", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 3, 100} end)
  case("Ich habe Aggro, wackelig (st 2)", "danger", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 2, 100} end)
  case("Ich habe Aggro, Threat geheim, GUID geheim (Name)", "danger", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true end)
  case("Ich habe Aggro, Threat nil", "danger", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "nil" end)
  case("Heiler hat Aggro, Threat lesbar", "warn", function(w) w.tgt.nameplate1 = "party1"; w.threat["party1>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 40} end)
  case("Heiler hat Aggro, Threat geheim", "warn", function(w) w.tgt.nameplate1 = "party1"; w.threatMode = "secret" end)
  case("Heiler hat Aggro, Threat nil", "warn", function(w) w.tgt.nameplate1 = "party1"; w.threatMode = "nil" end)
  case("Gruppe auf Threat-Liste, Ziel unbekannt (geheim)", "none", function(w) w.threat["player>nameplate1"] = {false, 0, 30}; w.tgt.nameplate1 = "stranger"; w.guidSecret = true; w.nameSecret = true end)
  case("Ich ziele im Kampf drauf, Threat geheim", "none", function(w) w.tgt.player = "nameplate1"; w.threatMode = "secret" end)
  case("Alles geheim (Threat, GUID, Namen): kein Rot", "hidden", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true; w.nameSecret = true; w.tgt.player = "nameplate1" end)
  case("Mob kämpft mit Fremdem, Threat geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret" end)
  case("Mob kämpft mit Fremdem, mit /tl all", "idle", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.all = true end)

  local function check(name, ok)
    if not ok then fails = fails + 1 end
    print(string.format("%-4s %s", ok and "ok" or "FAIL", name))
  end
  local function lead(mode, my, first, second, victim)
    W = base()
    W.tgt.nameplate1 = victim or (mode == "tank" and "player" or "party2")
    local holder = W.tgt.nameplate1
    for i, g in ipairs(group) do
      local pct = ({[1] = my, [2] = first, [3] = second})[i]
      if pct ~= nil then
        local owns = g == holder
        W.threat[g .. ">nameplate1"] = {owns, owns and 3 or 0, pct}
      end
    end
    local e = assert(T.info("nameplate1", group))
    return T.leadFor(e, mode, T.classify(e, mode))
  end
  for _, m in ipairs{"tank", "dd"} do
    local function sample(pct)
      if m == "tank" then return lead(m, 100, 10, pct) end
      return lead(m, pct, 15, 100)
    end
    local function near(actual, expected) return actual and math.abs(actual - expected) < 1e-8 end
    for _, sampleCase in ipairs{{40, "strong", 0.6}, {41, "good", 0.59}, {75, "good", 0.25},
      {76, "weak", 0.24}, {100, "weak", 0}, {125, "weak", 0}} do
      local state, value = sample(sampleCase[1])
      check(m .. ": Stufe und Füllung bei " .. sampleCase[1], state == sampleCase[2] and near(value, sampleCase[3]))
    end
    local _, a = sample(52.4)
    local _, b = sample(52.5)
    check(m .. ": stufenlos innerhalb derselben Stufe", near(a - b, 0.001))
    local state, value = sample("SECRET")
    check(m .. ": geheimer Wert bleibt neutral", state == "unknown" and value == nil)
    check(m .. ": fehlender Wert bleibt neutral", (m == "tank" and lead(m, 100) or lead(m, nil, 15, 100)) == "unknown")
  end
  check("tank: belegter Aggroverlust auch ohne Bedrohungswerte", lead("tank", nil, nil, nil, "party1") == "lost")
  check("dd: selbst gezogene Aggro auch ohne Bedrohungswerte", lead("dd", nil, nil, nil, "player") == "lost")
  check("tank: andere Tanks lösen kein Rot aus", lead("tank", 50, 20, 100, "party2") == "unknown")
  local oldRaid = IsInRaid
  IsInRaid = function() return true end
  UnitInRaid = function() return 1 end
  GetRaidRosterInfo = function(i)
    local subgroups = {1, 2, 1, mk()}
    return nil, nil, subgroups[i]
  end
  check("Schlachtzug: nur nachweislich eigene Untergruppe", table.concat(T.groupUnits(), ",") == "player,raid3")
  IsInRaid, UnitInRaid, GetRaidRosterInfo = oldRaid, nil, nil
  -- Sort order dd: me, about to pull, other member, tank, unknown, idle.
  local order = {"danger", "pull", "warn", "tankok", "none", "idle"}
  local fake = {danger = {st = 3}, pull = {st = 1}, warn = {st = 0, holder = "party1"}, tankok = {st = 0, holder = "party2"}, none = {}, idle = {idle = true}}
  W = base()
  local okOrder = true
  for i = 2, #order do
    local a, b = fake[order[i - 1]], fake[order[i]]
    if T.classify(a, "dd") ~= order[i - 1] or T.rank(a, "dd") >= T.rank(b, "dd") then okOrder = false end
  end
  check("dd: Reihenfolge Ich > ziehe gleich > Mitglied > Tank > unbekannt > unbeteiligt", okOrder)
  check("tank: Reihenfolge unverändert (st 0 vor st 3)", T.rank({st = 0, holder = "party1"}, "tank") < T.rank({st = 3}, "tank"))
  -- Legend: every colour of a mode has a text in enUS and deDE.
  local loc = ns.Locales
  local okLeg = true
  for m, list in pairs(T.LEGEND) do for _, it in ipairs(list) do
    if not (T.C[it[1]] and loc.enUS[it[2]] and loc.deDE[it[2]]) then okLeg = false; print("   fehlt: " .. m .. " " .. it[2]) end
  end end
  check("Legende: alle Farben beider Modi mit Text (enUS, deDE)", okLeg)

  -- Automatic mode: group role, spec role, class and stance; secret values are skipped.
  local function auto(name, want, role, env)
    W = base(); W.units.player.role = role
    local saved = {}
    for k, v in pairs(env or {}) do saved[k] = _G[k]; _G[k] = v end
    T.setdb({mode = "auto"})
    local ok, got = pcall(T.currentMode)
    for k in pairs(env or {}) do _G[k] = saved[k] end
    if not ok then got = "ERROR(" .. tostring(got):sub(1, 60) .. ")" end
    check(string.format("auto: %-52s want=%-4s got=%s", name, want, got), got == want)
  end
  local function class(c) return function() return "x", c end end
  local function form(id) return function() return id end end
  auto("Gruppenrolle TANK", "tank", "TANK")
  auto("Gruppenrolle HEALER", "dd", "HEALER")
  auto("Gruppenrolle DAMAGER, Krieger in Verteidigung", "dd", "DAMAGER", {UnitClass = class("WARRIOR"), GetShapeshiftFormID = form(18)})
  auto("Rolle geheim, Spezialisierung TANK", "tank", "SECRET", {GetSpecialization = function() return 3 end, GetSpecializationRole = function() return "TANK" end})
  auto("keine Rolle, Spezialisierung geheim, Krieger Verteidigung", "tank", "NONE", {GetSpecialization = function() return mk() end, GetSpecializationRole = function() return "DAMAGER" end, UnitClass = class("WARRIOR"), GetShapeshiftFormID = form(18)})
  auto("keine Rolle, Krieger in Kampfhaltung", "dd", "NONE", {UnitClass = class("WARRIOR"), GetShapeshiftFormID = form(17)})
  auto("keine Rolle, Krieger, Haltung geheim", "dd", "NONE", {UnitClass = class("WARRIOR"), GetShapeshiftFormID = function() return mk() end})
  auto("keine Rolle, Druide in Bärengestalt", "tank", "NONE", {UnitClass = class("DRUID"), GetShapeshiftFormID = form(5)})
  auto("keine Rolle, Paladin mit Zorn der Gerechtigkeit", "tank", "NONE", {UnitClass = class("PALADIN"), C_UnitAuras = {GetPlayerAuraBySpellID = function(id) return id == 25780 and {} or nil end}})
  auto("keine Rolle, Paladin ohne Aura", "dd", "NONE", {UnitClass = class("PALADIN"), C_UnitAuras = {GetPlayerAuraBySpellID = function() return nil end}})
  auto("keine Rolle, Magier", "dd", "NONE", {UnitClass = class("MAGE")})
  auto("keine Rolle, Klasse unbekannt (keine API)", "dd", "NONE")
  -- Saved choice wins over the role; /tl mode switches and saves it.
  W = base(); W.units.player.role = "TANK"
  local db = {mode = "dd"}; T.setdb(db)
  check("gespeichert dd schlägt Rolle TANK", T.currentMode() == "dd")
  local realPrint = print; print = function() end
  T.slash("mode tank"); local m1 = db.mode
  T.slash("mode heiler"); local m2 = db.mode
  T.slash("mode auto"); local m3 = db.mode
  T.slash("mode quatsch"); local m4 = db.mode
  print = realPrint
  check("/tl mode tank | heiler | auto | quatsch -> tank, dd, auto, auto", m1 == "tank" and m2 == "dd" and m3 == "auto" and m4 == "auto")

  local window, grip = T.window, T.grip
  local function event(name) window:GetScript("OnEvent")(window, name, "TankList") end
  local function drag(name) grip:GetScript(name)(grip) end
  TankListDB = {scale = 2}
  event("ADDON_LOADED")
  local row = T.rows[1]
  local w, h = window:GetWidth(), window:GetHeight()
  local oldFont, oldLead, oldPitch = row.stage.fontSize, row.track.width, -T.rows[2].point[3]
  drag("OnDragStart")
  cursorX, cursorY = 400, -720
  drag("OnDragStop")
  check("Fenster: skaliertes Ziehen speichert Breite und Höhe", TankListDB.width == w + 200 and TankListDB.height == h + 360)
  check("Fenster: Schrift, Balken und Zeilenhöhe wachsen", row.stage.fontSize > oldFont and row.track.width > oldLead and -T.rows[2].point[3] > oldPitch)
  check("Fenster: Stufentext und Balken liegen nebeneinander", row.stage.point[2] + row.stage.width < row.track.point[2])
  event("ADDON_LOADED")
  check("Fenster: gespeicherte Größe nach Laden", window:GetWidth() == w + 200 and window:GetHeight() == h + 360)
  drag("OnDragStart")
  cursorX, cursorY = -3000, 3000
  drag("OnDragStop")
  check("Fenster: Mindestbreite und automatische Höhe", window:GetWidth() == 304 and window:GetHeight() == h and TankListDB.height == nil)
  local function displayedRight(text, name, column)
    -- Approximate raw glyph widths; the clip frame is the hard pixel limit.
    return column.point[2] + math.min(#name * text.fontSize * 0.6, text.width, column.width)
  end
  check("Mindestbreite: langer Gegnername und Zielname bleiben in ihren Spalten",
    row.nameColumn.clips and row.whoColumn.clips and row.name.lines == 1 and row.who.lines == 1
    and displayedRight(row.name, "Defias-Wachposten", row.nameColumn) < row.whoColumn.point[2]
    and displayedRight(row.who, "Bert", row.whoColumn) < row.stage.point[2])
  T.paintNames(row, "Defias-Schläger", "Bert")
  check("Mindestbreite: UTF-8-Name endet mit Ellipse und passt neben das Ziel",
    row.name.text == "Defias-Schl…" and row.name:GetStringWidth() <= row.shortNameWidth and row.who.text == "Bert")
  T.paintNames(row, "Defias-Schläger", nil)
  check("Mindestbreite: freie Zielspalte zeigt den vollen Gegnernamen",
    row.name.width == row.longNameWidth and row.name.text == "Defias-Schläger" and row.who.text == "")
  local secretName = mk()
  T.paintNames(row, secretName, secretName)
  check("Geheime Namen: direkt darstellen und Zielspalte reservieren",
    row.name.width == row.shortNameWidth and issecretvalue(row.name.text) and issecretvalue(row.who.text))
  T.paintNames(row, "Defias-Schläger", nil)
  check("Leere Zielspalte löscht auch einen vorherigen geheimen Namen", row.who.text == "")
  W = base()
  W.tgt.nameplate1 = "party1"
  T.draw()
  check("Fenster: eine Gegnerzeile braucht keinen Leerraum", T.panel:GetHeight() == h)
  if rawget(row, "cast") then
    local cast, channel
    function UnitCastingInfo(unit)
      assert(unit == "nameplate1")
      if cast then return val(cast.name), nil, nil, val(cast.start), val(cast.finish), false, "castID", val(cast.blocked) end
    end
    function UnitChannelInfo(unit)
      assert(unit == "nameplate1")
      if channel then return val(channel.name), nil, nil, val(channel.start), val(channel.finish), false, val(channel.blocked), 123 end
    end
    cast = {name = "Überlanger Frostzauber", start = -500, finish = 1500, blocked = false}
    for _, m in ipairs{"tank", "dd"} do
      TankListDB.mode = m
      T.draw()
      check(m .. ": Gegnerzauber gekürzt, unterbrechbar und zu 25 % gewirkt",
        row.cast.visible and not row.stage.visible and row.castName.text:match("…$") and
        row.castMark.text == "+" and row.castProgress.value == 0.25 and row.castProgress.visible)
      check(m .. ": Platz für Gegner, Aggroziel, Zauber und Bedrohungsbalken",
        row.name.width > 0 and row.whoColumn.point[2] + row.who.width < row.cast.point[2] and
        row.cast.point[2] + row.cast.width < row.track.point[2])
    end
    cast = nil
    channel = {name = "Blizzard", start = -500, finish = 1500, blocked = true}
    T.draw()
    check("Kanalisierung: nicht unterbrechbar, 75 % verbleibend",
      row.castName.text == "Blizzard" and row.castMark.text == "×" and row.castProgress.value == 0.75)
    channel.blocked, channel.start = "SECRET", "SECRET"
    T.draw()
    check("Geheime Details: neutral und ohne Fortschritt",
      row.cast.visible and row.castMark.text == "?" and not row.castProgress.visible)
    channel.blocked, channel.start, channel.finish = nil, 500, 500
    T.draw()
    check("Fehlendes Flag und ungültiges Zeitintervall bleiben neutral",
      row.cast.visible and row.castMark.text == "?" and not row.castProgress.visible)
    channel.start, channel.finish = -1000, 0
    T.draw()
    check("Abgelaufen: Bedrohungsstufe und volle Namensbreite wieder da",
      not row.cast.visible and row.stage.visible and row.name.width == row.shortNameWidth)
    channel.start, channel.finish = -500, 1500
    cast = {name = "SECRET"}
    T.draw()
    check("Geheimer Zaubername: keine Anzeige und kein Ersatz durch Kanalisierung", not row.cast.visible)
    UnitCastingInfo = function() error("restricted unit token") end
    T.draw()
    check("Gesperrter Unit-Token: übrige Zeile wird gezeichnet", not row.cast.visible and row.stage.visible)
    UnitCastingInfo, UnitChannelInfo = nil, nil
  end
  for i = 2, 5 do
    local token = "nameplate" .. i
    W.units[token] = {guid = "Creature-0-" .. i, enemy = true}
    W.tgt[token] = "party1"
  end
  T.draw()
  check("Fenster: wächst automatisch auf fünf Gegnerzeilen", T.panel:GetHeight() == h + 4 * 18)
  print = function() end
  T.slash("lock")
  drag("OnDragStart")
  cursorX, cursorY = 0, 0
  drag("OnDragStop")
  print = realPrint
  check("Fenster: gesperrter Griff verändert Größe nicht", grip.visible == false and window:GetWidth() == 304)
  print = function() end
  T.slash("unlock")
  print = realPrint
  drag("OnDragStart")
  combat = true
  event("PLAYER_REGEN_DISABLED")
  W.units.nameplate6 = {guid = "Creature-0-6", enemy = true}
  W.tgt.nameplate6 = "party1"
  T.draw()
  check("Fenster: Kampfnachzügler wächst nur im Hintergrund", T.panel:GetHeight() == h + 5 * 18 and window:GetHeight() == h + 4 * 18)
  cursorX, cursorY = 500, -500
  drag("OnDragStop")
  check("Fenster: Kampfbeginn bricht Ziehen ab", grip.visible == false and window:GetWidth() == 304)
  combat = false
  event("PLAYER_REGEN_ENABLED")
  check("Fenster: Griff nach dem Kampf wieder sichtbar", grip.visible == true)
end
print(label .. ": " .. (fails == 0 and "ALLE OK" or (fails .. " Fehler")))
if fails > 0 then os.exit(1) end
