-- TankList 1.1: enemy list like the enmity list in FFXIV.
-- Shows enemies fighting you or your group: health, your threat, who has them.
-- Click a row to target that enemy. WoW blocks reassigning clickable rows in combat:
-- the assignment is frozen when combat starts; enemies joining mid-combat appear in the
-- extra rows below (visible but not clickable; Tab-targeting still works).
-- /tl lock | unlock | reset | scale <0.5-2> | all (toggle idle enemies) | debug
-- Grey rows (only with /tl all): hostile enemies in view with no link to your group,
-- e.g. not pulled yet or fighting other players.
-- Listed by default: only enemies with a proven link to your group (its threat table
-- holds a group member, it targets a group member, or a group member in combat targets it).
-- Red only when a group member (not you, not another tank) provably has it. A value the
-- client keeps secret or does not return never counts: then the row is neutral, not red.
local CLICK_ROWS, EXTRA_ROWS, ROW_H, WIDTH = 10, 6, 18, 240
local C = {
  mine  = {0.05, 0.82, 0.62}, -- you have aggro
  shaky = {0.95, 0.80, 0.20}, -- you have aggro, someone is catching up
  high  = {1.00, 0.55, 0.00}, -- you are top threat, but it hits someone else
  other = {1.00, 0.22, 0.17}, -- a group member (not a tank) has aggro
  tank2 = {0.19, 0.76, 0.81}, -- another tank of your group has aggro
  none  = {0.80, 0.80, 0.80}, -- fighting your group, but who has aggro is unknown (neutral)
  idle  = {0.55, 0.55, 0.55}, -- hostile, no link to your group (only with /tl all)
}
-- WoW Forever (Interface 16001) has Midnight's secret values: tainted addon code must not
-- compare them or boolean-test secret booleans (Lua error). Check before every use.
local secret = issecretvalue or function() return false end
local function open(v) return v ~= nil and not secret(v) end
local function yes(v) return open(v) and v == true end                   -- readable true
local function num(v) if open(v) and type(v) == "number" then return v end end
local function str(v) if open(v) and type(v) == "string" and v ~= "" then return v end end
local db, lastErr

local f = CreateFrame("Frame", "TankListFrame", UIParent, "BackdropTemplate")
f:SetSize(WIDTH, 22 + (CLICK_ROWS + EXTRA_ROWS) * ROW_H)
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
f:SetScript("OnDragStart", function(s) if not db.locked and not InCombatLockdown() then s:StartMoving() end end)
f:SetScript("OnDragStop", function(s)
  s:StopMovingOrSizing(); local p, _, rp, x, y = s:GetPoint(); db.pos = {p, rp, x, y}
end)
if f.SetBackdrop then
  f:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1})
  f:SetBackdropColor(0, 0, 0, 0.45); f:SetBackdropBorderColor(0, 0, 0, 0.8)
end
local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
title:SetPoint("TOPLEFT", 4, -3); title:SetText("Enemies")

local function makeRow(i, clickable)
  local r
  if clickable then
    r = CreateFrame("Button", "TankListRow" .. i, f, "SecureUnitButtonTemplate")
    r:RegisterForClicks("AnyUp", "AnyDown")
    r:SetAttribute("type1", "target")
  else
    r = CreateFrame("Frame", nil, f)
  end
  r:SetSize(WIDTH - 8, ROW_H - 2); r:SetPoint("TOPLEFT", 4, -18 - (i - 1) * ROW_H)
  r.bar = CreateFrame("StatusBar", nil, r); r.bar:SetAllPoints()
  r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar"); r.bar:SetMinMaxValues(0, 1)
  r.bg = r.bar:CreateTexture(nil, "BACKGROUND"); r.bg:SetAllPoints(); r.bg:SetColorTexture(0, 0, 0, 0.5)
  r.mark = r.bar:CreateTexture(nil, "OVERLAY"); r.mark:SetSize(5, ROW_H - 2); r.mark:SetPoint("LEFT")
  r.name = r.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.name:SetPoint("LEFT", 8, 0); r.name:SetWidth(118); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
  r.who = r.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.who:SetPoint("LEFT", 128, 0); r.who:SetWidth(50); r.who:SetJustifyH("LEFT"); r.who:SetWordWrap(false)
  r.pct = r.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.pct:SetPoint("RIGHT", -3, 0); r.pct:SetJustifyH("RIGHT")
  r.dist = r.bar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.dist:SetPoint("RIGHT", -30, 0); r.dist:SetJustifyH("RIGHT")
  -- Target highlight: bright border and arrow on the left.
  r.hl = CreateFrame("Frame", nil, r, "BackdropTemplate"); r.hl:SetPoint("TOPLEFT", -2, 2); r.hl:SetPoint("BOTTOMRIGHT", 2, -2)
  if r.hl.SetBackdrop then
    r.hl:SetBackdrop({edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2}); r.hl:SetBackdropBorderColor(1, 0.95, 0.4, 1)
  end
  r.arrow = r.hl:CreateFontString(nil, "OVERLAY", "GameFontNormal"); r.arrow:SetPoint("RIGHT", r, "LEFT", -2, 0); r.arrow:SetText(">")
  r.hl:Hide()
  -- Healer alert: blinking magenta border and cross on the right.
  r.heal = CreateFrame("Frame", nil, r, "BackdropTemplate"); r.heal:SetPoint("TOPLEFT", -1, 1); r.heal:SetPoint("BOTTOMRIGHT", 1, -1)
  if r.heal.SetBackdrop then
    r.heal:SetBackdrop({edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2}); r.heal:SetBackdropBorderColor(1, 0.2, 0.9, 1)
  end
  r.healIcon = r.heal:CreateFontString(nil, "OVERLAY", "GameFontNormal"); r.healIcon:SetPoint("LEFT", r, "RIGHT", 3, 0)
  r.healIcon:SetText("|cffff33e6+ Healer|r")
  r.heal:Hide()
  r:SetAlpha(0)
  return r
end
local rows, extras = {}, {}
for i = 1, CLICK_ROWS do rows[i] = makeRow(i, true) end
for i = 1, EXTRA_ROWS do extras[i] = makeRow(CLICK_ROWS + i, false) end

local function groupUnits()
  local t = {"player"}
  if UnitExists("pet") then t[#t + 1] = "pet" end
  if IsInRaid() then for i = 1, GetNumGroupMembers() do t[#t + 1] = "raid" .. i end
  elseif IsInGroup() then
    for i = 1, GetNumSubgroupMembers() do
      t[#t + 1] = "party" .. i
      if UnitExists("partypet" .. i) then t[#t + 1] = "partypet" .. i end
    end
  end
  return t
end
-- Same unit? UnitIsUnit returns nothing for enemy targets on Forever and GUIDs of
-- non-group units can be secret, so: UnitIsUnit, then GUID (readable values only).
-- No name fallback for enemies: many mobs share a name ("Defias Thug").
local function same(a, b)
  if yes(UnitIsUnit(a, b)) then return true end
  local ga, gb = str(UnitGUID(a)), str(UnitGUID(b))
  if ga and gb then return ga == gb end
  return false
end
-- Is unit u (an enemy's target) the group unit g? Like same(), plus a name fallback
-- that only applies to players and pets (player names are unique; on Forever
-- UnitName gives first name and surname, e.g. "Luigi", "Beton").
local function isMember(u, g)
  if same(u, g) then return true end
  if not (yes(UnitIsPlayer(u)) or yes(UnitPlayerControlled(u))) then return false end
  local n1, s1 = UnitName(u); local n2, s2 = UnitName(g)
  n1, n2 = str(n1), str(n2)
  if not (n1 and n2 and n1 == n2) then return false end
  s1, s2 = str(s1), str(s2)
  return s1 == s2 -- both nil (no surname/realm) or equal
end
local function memberOf(u, group)
  if not yes(UnitExists(u)) then return nil end
  for _, g in ipairs(group) do if isMember(u, g) then return g end end
end
local function isPlayer(g) return g == "player" end

local function isOtherTank(u)
  if isPlayer(u) or not UnitGroupRolesAssigned then return false end
  local r = UnitGroupRolesAssigned(u)
  return open(r) and r == "TANK"
end

-- Distance via spell ranges (WoW does not expose enemy positions to addons).
-- Bands: 1 melee, 2 Charge range (8-25 yd), 3 up to 30 yd, 4 farther, nil unknown.
local RANGE_SPELLS = {
  {band = 1, ids = {23922, 6572, 78, 772, 1464, 20243}}, -- Shield Slam, Revenge, Heroic Strike, Rend, Slam, Devastate
  {band = 2, ids = {100}},                               -- Charge
  {band = 3, ids = {57755, 355, 2764, 3018}},            -- Heroic Throw, Taunt, Throw, Shoot
}
local known
local function rangeSpells()
  if known then return known end
  known = {}
  for _, grp in ipairs(RANGE_SPELLS) do
    for _, id in ipairs(grp.ids) do
      if IsPlayerSpell and IsPlayerSpell(id) then known[#known + 1] = {band = grp.band, id = id}; break end
    end
  end
  return known
end
local function inRange(id, u)
  local r
  if C_Spell and C_Spell.IsSpellInRange then r = C_Spell.IsSpellInRange(id, u)
  elseif IsSpellInRange then
    local name = GetSpellInfo and GetSpellInfo(id); if name then r = IsSpellInRange(name, u) end
  end
  if not open(r) then return nil end
  return r == true or r == 1
end
local function rangeBand(u)
  local sp = rangeSpells(); local any = false
  for _, s in ipairs(sp) do
    local ok = inRange(s.id, u)
    if ok ~= nil then any = true; if ok then return s.band end end
  end
  return any and 4 or nil
end
local BAND_TXT = {"melee", "charge", "30 yd", "far"}
local BAND_ALPHA = {1.0, 0.9, 0.7, 0.4}

-- Threat status (0-3) of group unit g on enemy u, or nil if not on its threat table
-- or not readable (secret). Also: is g tanking it (readable true only)?
local function threat(g, u)
  local tanking, st, pct = UnitDetailedThreatSituation(g, u)
  st = num(st)
  if st == nil then st = num(UnitThreatSituation(g, u)) end
  if st and (st < 0 or st > 3) then st = nil end
  return st, yes(tanking), num(pct)
end

-- One enemy: does it have a proven link to our group, who has it, what is my threat?
-- Links (readable values only): a group member is on its threat table; it targets a
-- group member; a group member in combat targets it. Distance and the enemy's own
-- combat state do not matter. Not linked: nil, or a grey idle row with /tl all.
local function info(u, group)
  if not (yes(UnitExists(u)) and yes(UnitCanAttack("player", u))) or yes(UnitIsDead(u)) then return nil end
  local linked, holder, why = false, nil, nil
  local myst, mypct
  for _, g in ipairs(group) do
    local st, tanking, pct = threat(g, u)
    if isPlayer(g) then myst, mypct = st, pct end
    -- On a threat table means in combat; a 0 from someone out of combat is no proof.
    if st and (st > 0 or yes(UnitAffectingCombat(g))) then linked = true; why = why or "threat" end
    if not holder and (tanking or st == 3) then holder = g end
  end
  -- Its target is one of us: we have a link and know who it hits.
  local victim = memberOf(u .. "target", group)
  if victim then
    linked = true; why = why or "target"
    holder = holder or victim
  end
  -- A group member who is in combat targets it.
  if not linked then
    for _, g in ipairs(group) do
      if yes(UnitAffectingCombat(g)) and yes(UnitExists(g .. "target")) and same(g .. "target", u) then
        linked = true; why = "focus"; break
      end
    end
  end
  if not linked then
    if db and db.all == true then
      local r = UnitReaction and num(UnitReaction(u, "player"))
      if r and r <= 3 then return {u = u, idle = true, why = "idle"} end
    end
    return nil
  end
  -- My own state: from my threat status; if unreadable, from who it hits.
  local st = myst
  if st == nil and holder then st = isPlayer(holder) and 3 or 0 end
  return {u = u, st = st, pct = mypct, holder = holder, why = why}
end

-- Colour of a row. Red only if a group member (not me, not a tank) provably has it.
local function colorFor(e)
  if e.idle then return C.idle end
  if e.st == 2 then return C.shaky end
  if e.st == 3 or (e.holder and isPlayer(e.holder)) then return C.mine end
  if e.st == 1 then return C.high end
  if e.holder then return isOtherTank(e.holder) and C.tank2 or C.other end
  return C.none
end
-- Sort order: mine, shaky, high, other/tank2, unknown, idle.
local function rank(e)
  if e.idle then return 9 end
  if e.st then return e.st end
  return e.holder and 0 or 5
end

local function paint(r, e)
  if not e then r:SetAlpha(0); r.hl:Hide(); r.heal:Hide(); return end
  local c = colorFor(e)
  r.bar:SetMinMaxValues(0, UnitHealthMax(e.u)); r.bar:SetValue(UnitHealth(e.u))
  r.bar:SetStatusBarColor(c[1] * 0.55, c[2] * 0.55, c[3] * 0.55, 0.9)
  r.mark:SetColorTexture(c[1], c[2], c[3], 1)
  r.name:SetText(UnitName(e.u))
  -- Is it attacking a healer in the group? Then blink the border.
  local victim = e.holder
  if victim and UnitGroupRolesAssigned and UnitGroupRolesAssigned(victim) == "HEALER" then
    r.heal:Show(); r.heal:SetAlpha(0.45 + 0.55 * math.abs(math.sin(GetTime() * 4)))
  else r.heal:Hide() end
  -- Who is it attacking? Group member from threat data, else its current target (not you).
  if e.holder and not isPlayer(e.holder) then r.who:SetText(UnitName(e.holder))
  elseif not e.holder and yes(UnitExists(e.u .. "target")) then r.who:SetText(UnitName(e.u .. "target"))
  else r.who:SetText("") end
  if e.idle then r.pct:SetText("–") elseif e.pct then r.pct:SetText(string.format("%d%%", math.floor(e.pct + 0.5))) else r.pct:SetText("") end
  if yes(UnitExists("target")) and same(e.u, "target") then r.hl:Show() else r.hl:Hide() end
  local band = rangeBand(e.u)
  r.dist:SetText(band and BAND_TXT[band] or "")
  r:SetAlpha(band and BAND_ALPHA[band] or 1)
end

local assigned = {}  -- row -> unit (nameplateN), reassigned only out of combat
local function draw()
  local group, found = groupUnits(), {}
  for i = 1, 40 do
    local e = info("nameplate" .. i, group)
    if e then e.idx = i; found[#found + 1] = e end
  end
  for _, e in ipairs(found) do e.rank = rank(e) end
  table.sort(found, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.idx < b.idx end)
  local byUnit = {}
  for _, e in ipairs(found) do byUnit[e.u] = e end
  if not InCombatLockdown() then
    for i = 1, CLICK_ROWS do
      local e = found[i]
      local u = e and e.u or nil
      if assigned[i] ~= u then assigned[i] = u; rows[i]:SetAttribute("unit", u) end
    end
  end
  local used = {}
  for i = 1, CLICK_ROWS do
    local e = assigned[i] and byUnit[assigned[i]]
    paint(rows[i], e); if e then used[e.u] = true end
  end
  local k = 0
  for _, e in ipairs(found) do
    if not used[e.u] and k < EXTRA_ROWS then k = k + 1; paint(extras[k], e) end
  end
  for i = k + 1, EXTRA_ROWS do paint(extras[i], nil) end
  title:SetText(#found > 0 and ("Enemies (" .. #found .. ")") or "Enemies")
end

local acc = 0
f:SetScript("OnUpdate", function(_, dt)
  acc = acc + dt; if acc < 0.15 then return end; acc = 0
  local ok, err = pcall(draw)
  if not ok and err ~= lastErr then lastErr = err; print("|cffff5555TankList error:|r " .. tostring(err)) end
end)

if TankList_TEST then TankList_TEST.info, TankList_TEST.colorFor, TankList_TEST.C, TankList_TEST.rank = info, colorFor, C, rank
  TankList_TEST.setdb = function(t) db = t end end
f:RegisterEvent("ADDON_LOADED"); f:RegisterEvent("SPELLS_CHANGED")
f:SetScript("OnEvent", function(_, ev, name)
  if ev == "SPELLS_CHANGED" then known = nil; return end
  if name ~= "TankList" then return end
  TankListDB = TankListDB or {}; db = TankListDB
  if db.all ~= true then db.all = false end -- default: only enemies linked to your group
  f:ClearAllPoints()
  if db.pos then f:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
  else f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 80) end
  f:SetScale(db.scale or 1)
end)

local function show(v) if secret(v) then return "SECRET" end return tostring(v) end
SLASH_TANKLIST1 = "/tl"
SlashCmdList.TANKLIST = function(msg)
  local cmd, arg = msg:match("^(%S*)%s*(.*)$")
  if InCombatLockdown() and (cmd == "reset" or cmd == "scale") then print("TankList: locked in combat"); return end
  if cmd == "lock" then db.locked = true; print("TankList: locked")
  elseif cmd == "unlock" then db.locked = false; print("TankList: unlocked (drag with left mouse button, out of combat)")
  elseif cmd == "reset" then db.pos = nil; f:ClearAllPoints(); f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 80)
  elseif cmd == "scale" and tonumber(arg) then db.scale = math.max(0.5, math.min(2, tonumber(arg))); f:SetScale(db.scale)
  elseif cmd == "all" then db.all = not db.all; print("TankList: idle enemies " .. (db.all and "on" or "off"))
  elseif cmd == "debug" then
    local n = 0
    for i = 1, 40 do
      local u = "nameplate" .. i
      if yes(UnitExists(u)) then
        n = n + 1
        local _, st, pct = UnitDetailedThreatSituation("player", u)
        local e = info(u, groupUnits())
        local c = e and colorFor(e)
        local cname = "hidden"
        for k, v in pairs(C) do if v == c then cname = k end end
        print(string.format("%s attackable=%s combat=%s st=%s pct=%s target=%s guid=%s -> %s (%s, holder=%s)", u,
          show(UnitCanAttack("player", u)), show(UnitAffectingCombat(u)), show(st), show(pct),
          yes(UnitExists(u .. "target")) and show(UnitName(u .. "target")) or "no", show(UnitGUID(u .. "target")),
          cname, e and tostring(e.why) or "-", e and tostring(e.holder) or "-"))
        for _, g in ipairs(groupUnits()) do
          if g ~= "player" then
            local _, gs = UnitDetailedThreatSituation(g, u)
            local gs2 = UnitThreatSituation(g, u)
            print("   " .. g .. " detail=" .. show(gs) .. " simple=" .. show(gs2) .. " guid=" .. show(UnitGUID(g)))
          end
        end
      end
    end
    print("TankList: " .. n .. " nameplates, last error: " .. tostring(lastErr))
  else print("TankList: /tl lock | unlock | reset | scale 1.2 | all | debug") end
end
