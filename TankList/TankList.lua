-- TankList 1.0: enemy list like the enmity list in FFXIV.
-- Shows enemies fighting you or your group: health, your threat, who has them.
-- Click a row to target that enemy. WoW blocks reassigning clickable rows in combat:
-- the assignment is frozen when combat starts; enemies joining mid-combat appear in the
-- extra rows below (visible but not clickable; Tab-targeting still works).
-- /tl lock | unlock | reset | scale <0.5-2> | all (toggle idle enemies) | debug
-- Grey rows: hostile enemies in view that are not fighting you yet (to target before the pull).
local CLICK_ROWS, EXTRA_ROWS, ROW_H, WIDTH = 10, 6, 18, 240
local C = {
  mine  = {0.05, 0.82, 0.62}, -- you have aggro
  shaky = {0.95, 0.80, 0.20}, -- you have aggro, someone is catching up
  high  = {1.00, 0.55, 0.00}, -- you are top threat, but it hits someone else
  other = {1.00, 0.22, 0.17}, -- someone else has aggro
  tank2 = {0.19, 0.76, 0.81}, -- another tank has aggro
  idle  = {0.55, 0.55, 0.55}, -- hostile, not yet fighting your group
}
local secret = issecretvalue or function() return false end
local function open(v) return v ~= nil and not secret(v) end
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
local function same(a, b)
  -- Same unit? UnitIsUnit returns nothing for enemy targets in some clients,
  -- so also compare GUID and, as a fallback, name (non-secret values only).
  local ok = UnitIsUnit(a, b)
  if open(ok) and ok then return true end
  local ga, gb = UnitGUID(a), UnitGUID(b)
  if open(ga) and open(gb) then return ga == gb end
  local na, nb = UnitName(a), UnitName(b)
  if open(na) and open(nb) then return na == nb end
  return false
end

local function isOtherTank(u)
  return UnitGroupRolesAssigned and UnitGroupRolesAssigned(u) == "TANK" and not UnitIsUnit(u, "player")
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

-- One enemy: is it fighting us, who has it, what is my threat?
local function info(u, group)
  if not (UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u)) then return nil end
  local engaged, holder = false, nil
  for _, g in ipairs(group) do
    local tanking, st = UnitDetailedThreatSituation(g, u)
    if st == nil then st = UnitThreatSituation(g, u) end
    if st ~= nil then engaged = true end
    if open(tanking) and tanking then holder = g end
    -- A group member targets it and is in combat: counts as engaged by your group.
    if not engaged and UnitExists(g .. "target") and same(g .. "target", u) then
      local gc = UnitAffectingCombat(g)
      if open(gc) and gc then engaged = true end
    end
  end
  local tgt = u .. "target"
  if not holder and UnitExists(tgt) then
    for _, g in ipairs(group) do if same(tgt, g) then holder = g; engaged = true; break end end
  end
  if not engaged then
    if db and db.all == true and UnitReaction and (UnitReaction(u, "player") or 4) <= 3 then
      return {u = u, st = 9, idle = true}
    end
    return nil
  end
  local _, st, pct = UnitDetailedThreatSituation("player", u)
  local stn = open(st) and st or (holder and same(holder, "player") and 3) or 0
  return {u = u, st = stn, pct = open(pct) and pct or nil, holder = holder}
end

local function colorFor(e)
  if e.idle then return C.idle end
  if e.st == 3 then return C.mine elseif e.st == 2 then return C.shaky elseif e.st == 1 then return C.high
  elseif e.holder and isOtherTank(e.holder) then return C.tank2 end
  return C.other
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
  if not victim and UnitExists(e.u .. "target") then
    for _, g in ipairs(groupUnits()) do if same(e.u .. "target", g) then victim = g; break end end
  end
  if victim and UnitGroupRolesAssigned and UnitGroupRolesAssigned(victim) == "HEALER" then
    r.heal:Show(); r.heal:SetAlpha(0.45 + 0.55 * math.abs(math.sin(GetTime() * 4)))
  else r.heal:Hide() end
  -- Who is it attacking? Group member from threat data, else its current target (not you).
  if e.holder and not same(e.holder, "player") then r.who:SetText(UnitName(e.holder))
  elseif not e.holder and UnitExists(e.u .. "target") and not same(e.u .. "target", "player") then r.who:SetText(UnitName(e.u .. "target"))
  else r.who:SetText("") end
  if e.idle then r.pct:SetText("–") elseif e.pct then r.pct:SetText(string.format("%d%%", math.floor(e.pct + 0.5))) else r.pct:SetText("") end
  if same(e.u, "target") then r.hl:Show() else r.hl:Hide() end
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
  table.sort(found, function(a, b) if a.st ~= b.st then return a.st < b.st end return a.idx < b.idx end)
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

f:RegisterEvent("ADDON_LOADED"); f:RegisterEvent("SPELLS_CHANGED")
f:SetScript("OnEvent", function(_, ev, name)
  if ev == "SPELLS_CHANGED" then known = nil; return end
  if name ~= "TankList" then return end
  TankListDB = TankListDB or {}; db = TankListDB
  f:ClearAllPoints()
  if db.pos then f:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
  else f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 80) end
  f:SetScale(db.scale or 1)
end)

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
      if UnitExists(u) then
        n = n + 1
        local _, st, pct = UnitDetailedThreatSituation("player", u)
        print(string.format("%s attackable=%s combat=%s st=%s pct=%s target=%s", u, tostring(UnitCanAttack("player", u)),
          tostring(UnitAffectingCombat(u)), secret(st) and "SECRET" or tostring(st),
          secret(pct) and "SECRET" or tostring(pct), UnitExists(u .. "target") and tostring(UnitName(u .. "target")) or "no"))
        for _, g in ipairs(groupUnits()) do
          if g ~= "player" then
            local _, gs = UnitDetailedThreatSituation(g, u)
            local gs2 = UnitThreatSituation(g, u)
            print("   " .. g .. " detail=" .. (secret(gs) and "SECRET" or tostring(gs)) .. " simple=" .. (secret(gs2) and "SECRET" or tostring(gs2)))
          end
        end
      end
    end
    print("TankList: " .. n .. " nameplates, last error: " .. tostring(lastErr))
  else print("TankList: /tl lock | unlock | reset | scale 1.2 | all | debug") end
end
