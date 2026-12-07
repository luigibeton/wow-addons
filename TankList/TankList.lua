-- TankList: enemy list like the enmity list in FFXIV. Texts in the client language
-- (Locales.lua, English fallback).
-- Shows enemies fighting you or your group: health, your threat, who has them.
-- Click a row to target that enemy. WoW blocks reassigning clickable rows in combat:
-- the assignment is frozen when combat starts; enemies joining mid-combat appear in the
-- extra rows below (visible but not clickable; Tab-targeting still works).
-- 1.7: clickable rows carry their number (1-10), the others a dash; a footer line and a
-- hover tooltip say why. Own keys (Bindings.xml): one per row, next/previous entry.
-- 1.8: tank mode shows a strip below the list with the mana of your group's healers.
-- 1.9: dots in class colour before an enemy's name: which members of your group target it.
-- 1.10: DD/healer mode with a tank in the group: a thin edge on each row's left (green = the
-- tank has it, orange = not), and the title says "Tank holds all", "N on you!" and the like.
-- /tl lock | unlock | reset | scale <0.5-2> | all (toggle idle enemies) | mode tank|dd|auto
-- /tl debug [off|threat]: records what the API returns into TankListDB.debugLog (see README).
-- Mode (1.3): colours from a tank's view ("tank") or a DD's/healer's view ("dd"). "auto"
-- (default) follows the assigned group role, else the specialization, else class and stance.
-- Switch with the button in the header (left click cycles, right click menu) or /tl mode.
-- Grey rows (only with /tl all): hostile enemies in view with no link to your group,
-- e.g. not pulled yet or fighting other players.
-- Listed by default: only enemies with a proven link to your group (its threat table
-- holds a group member, it targets a group member, a group member in combat targets it, or
-- (1.6.3) it is in combat inside a dungeon or raid instance, where only your group fights).
-- Red requires proof of a group member holding aggro (a non-tank in tank mode,
-- the player in DD mode). Unreadable values cannot provide that proof.
local _, ns = ...
local L = ns.L
local CLICK_ROWS, EXTRA_ROWS = 10, 6
local ROW_COUNT, HEADER_H, FOOTER_H = CLICK_ROWS + EXTRA_ROWS, 20, 14
-- 1.6: rows are 20 px apart (was 18): the text line plus a thin cast bar below it.
local ROW_PITCH = 20
local WIDTH, HEIGHT = 340, HEADER_H + FOOTER_H + ROW_COUNT * ROW_PITCH
local MIN_PITCH = 16
local C = {
  -- mode "tank": you are the tank
  mine  = {0.05, 0.82, 0.62}, -- you have aggro
  shaky = {0.95, 0.80, 0.20}, -- you have aggro, someone is catching up
  high  = {1.00, 0.55, 0.00}, -- you are top threat, but it hits someone else
  other = {1.00, 0.22, 0.17}, -- a group member (not a tank) has aggro
  tank2 = {0.19, 0.76, 0.81}, -- another tank of your group has aggro
  -- mode "dd": you are not a tank (damage dealer or healer)
  tankok = {0.05, 0.82, 0.62}, -- a tank of your group has aggro (good)
  danger = {1.00, 0.10, 0.10}, -- you have aggro (danger, blinks)
  warn   = {1.00, 0.55, 0.00}, -- another group member (not a tank) has aggro
  pull   = {0.95, 0.85, 0.20}, -- your threat is high, you are about to pull it
  -- both modes
  none  = {0.80, 0.80, 0.80}, -- fighting your group, but who has aggro is unknown (neutral)
  idle  = {0.55, 0.55, 0.55}, -- hostile, no link to your group (only with /tl all)
}
-- WoW Forever (Interface 16001) has Midnight's secret values: tainted addon code must not
-- compare them or boolean-test secret booleans (Lua error). Check before every use.
local secret = issecretvalue or function() return false end
local function open(v) return not secret(v) and v ~= nil end
local function yes(v) return open(v) and v == true end                   -- readable true
local function num(v) if open(v) and type(v) == "number" then return v end end
local function str(v) if open(v) and type(v) == "string" and v ~= "" then return v end end
local db, lastErr
local debugLast
local function show(v) if secret(v) then return "secret" end return tostring(v) end
-- Every returned value in order, secrets as the word "secret" (never their content).
local function dump(...)
  local out = {}
  for i = 1, select("#", ...) do out[i] = show((select(i, ...))) end
  return table.concat(out, ",")
end
-- /tl debug: ring buffer in TankListDB.debugLog (saved on /reload or logout).
local LOG_SIZE = 400
local function trace(message)
  if not debugLast then return end
  local log = db.debugLog
  log.entries[log.next] = ("%.3f %s"):format(GetTime(), message)
  log.next = log.next % LOG_SIZE + 1
end
-- 1.6.2: a Lua error in the update shows once in the chat instead of leaving the list
-- silently empty (each distinct message once per session, at most ERR_PRINTS of them).
-- /tl debug keeps the last one in its snapshot.
local ERR_PRINTS = 5
local errSeen, errPrinted = {}, 0
local function reportError(where, err)
  local text = where .. ": " .. show(err)
  lastErr = text
  if errSeen[text] then return end
  errSeen[text] = true
  trace("error " .. text)
  if errPrinted >= ERR_PRINTS then return end
  errPrinted = errPrinted + 1
  print("|cffff5555" .. L.ERROR .. "|r " .. text)
end
local PULL_PCT = 80 -- mode dd: own threat (100 = pulls it) from which the row turns yellow
local MIN_WIDTH, MAX_WIDTH = 160, 640 -- 1.6.1: was 304; text and bars scale with the width
local MIN_FONT = 8
local MIN_HEIGHT, MAX_HEIGHT = HEADER_H + FOOTER_H + MIN_PITCH, 578
local function bounded(value, fallback, low, high)
  if type(value) ~= "number" or value ~= value then return fallback end
  return math.max(low, math.min(high, value))
end
local function windowSize(width, height)
  return bounded(width, WIDTH, MIN_WIDTH, MAX_WIDTH), bounded(height, HEIGHT, MIN_HEIGHT, MAX_HEIGHT)
end

local f = CreateFrame("Frame", "TankListFrame", UIParent)
f:SetSize(WIDTH, HEIGHT)
f:SetMovable(true); f:SetClampedToScreen(true)
-- Resizing like Blizzard's chat frames: resizable frame with bounds, the grip calls
-- StartSizing/StopMovingOrSizing (Forever 1.60.1 has SetResizeBounds, not SetMinResize).
f:SetResizable(true)
f:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT)
local moving, resizing
local function savePosition()
  local p, _, rp, x, y = f:GetPoint()
  db.pos = {p, rp, x, y}
end
f:SetScript("OnDragStart", function(s)
  if db and not db.locked and not resizing and not InCombatLockdown() then s:StartMoving(); moving = true end
end)
f:SetScript("OnDragStop", function(s)
  if moving then s:StopMovingOrSizing(); moving = nil; savePosition() end
end)
-- The backdrop can follow the rows in combat without moving their secure parent.
local panel = CreateFrame("Frame", nil, f, "BackdropTemplate")
panel:SetPoint("TOPLEFT"); panel:SetPoint("TOPRIGHT")
panel:SetFrameLevel(f:GetFrameLevel())
panel:EnableMouse(true); panel:RegisterForDrag("LeftButton")
panel:SetScript("OnDragStart", function() f:GetScript("OnDragStart")(f) end)
panel:SetScript("OnDragStop", function() f:GetScript("OnDragStop")(f) end)
if panel.SetBackdrop then
  panel:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1})
  panel:SetBackdropColor(0, 0, 0, 0.45); panel:SetBackdropBorderColor(0, 0, 0, 0.8)
end
local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
title:SetPoint("TOPLEFT", 4, -3); title:SetText(L.TITLE)
title:SetJustifyH("LEFT"); title:SetWordWrap(false) -- 1.10: may carry the tank-aggro phrase
-- 1.6.2: a quiet grey line in the empty list explains why it is empty (owner: the UI
-- explains itself). It goes away as soon as an enemy is listed.
local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hint:SetJustifyH("LEFT"); hint:SetWordWrap(false)
hint:Hide()
-- 1.7: footer line while some rows cannot be clicked (combat, or more enemies than numbers).
local lockHint = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
lockHint:SetPoint("BOTTOMLEFT", 8, 2); lockHint:SetJustifyH("LEFT"); lockHint:SetWordWrap(false)
lockHint:Hide()
-- Header strip: tooltip with the colour legend, right click menu; dragging moves the frame.
-- Mode button on its right (current mode, small): left click switches, right click menu.
local header = CreateFrame("Button", nil, f)
header:SetPoint("TOPLEFT", 0, 0); header:SetPoint("TOPRIGHT", 0, 0); header:SetHeight(17)
header:RegisterForClicks("RightButtonUp"); header:RegisterForDrag("LeftButton")
header:SetScript("OnDragStart", function() f:GetScript("OnDragStart")(f) end)
header:SetScript("OnDragStop", function() f:GetScript("OnDragStop")(f) end)
local modeBtn = CreateFrame("Button", nil, header)
modeBtn:SetPoint("TOPRIGHT", 0, 0); modeBtn:SetSize(96, 17)
modeBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
local modeText = modeBtn:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
modeText:SetPoint("TOPRIGHT", -4, -4); modeText:SetJustifyH("RIGHT")

local function clippedName(bar)
  local column = CreateFrame("Frame", nil, bar)
  column:SetClipsChildren(true)
  local text = column:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("LEFT")
  text:SetJustifyH("LEFT")
  text:SetWordWrap(false)
  text:SetMaxLines(1)
  return text, column
end

-- Cast bar look (1.6). Colours follow Blizzard's cast bars (CastingBarFrame.lua,
-- CastingBarTypeInfo): yellow/orange = can be interrupted, grey with a shield = cannot,
-- red = interrupted or failed. Neutral pale blue: TankList cannot tell (flag missing).
local CAST_COLOR = {
  interruptible = {1.00, 0.70, 0.00},
  blocked = {0.62, 0.62, 0.62},
  neutral = {0.70, 0.84, 1.00},
  interrupted = {1.00, 0.22, 0.18},
}
local CAST_EDGE = {0, 0, 0, 0.95}            -- thin dark border around the bar
local CAST_TRACK = {0.32, 0.33, 0.36, 0.95}  -- bar background, a bit lighter than the window
local SHIELD_ATLAS = "nameplates-InterruptShield" -- Blizzard_NamePlateCastingBar.xml
-- ColorMixin objects for Texture:SetVertexColorFromBoolean (needs CreateColor, SharedXML).
local function colorObject(c) return CreateColor and CreateColor(c[1], c[2], c[3], 1) end
local BLOCKED_RGBA, INTERRUPTIBLE_RGBA = colorObject(CAST_COLOR.blocked), colorObject(CAST_COLOR.interruptible)

local function makeRow(i, clickable)
  local r
  if clickable then
    r = CreateFrame("Button", "TankListRow" .. i, f, "SecureUnitButtonTemplate")
    r:RegisterForClicks("AnyUp", "AnyDown")
    r:SetAttribute("type1", "target")
  else
    r = CreateFrame("Frame", nil, f)
  end
  r.bar = CreateFrame("StatusBar", nil, r); r.bar:SetAllPoints()
  r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar"); r.bar:SetMinMaxValues(0, 1)
  r.bg = r.bar:CreateTexture(nil, "BACKGROUND"); r.bg:SetAllPoints(); r.bg:SetColorTexture(0, 0, 0, 0.5)
  r.mark = r.bar:CreateTexture(nil, "OVERLAY")
  r.track = r.bar:CreateTexture(nil, "ARTWORK", nil, 1)
  r.track:SetColorTexture(CAST_TRACK[1], CAST_TRACK[2], CAST_TRACK[3], CAST_TRACK[4]) -- 1.6: lighter than the window
  r.lead = r.bar:CreateTexture(nil, "OVERLAY")
  r.lead:SetPoint("LEFT", r.track, "LEFT")
  r.stage = r.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.stage:SetJustifyH("LEFT"); r.stage:SetWordWrap(false)
  r.name, r.nameColumn = clippedName(r.bar)
  r.who, r.whoColumn = clippedName(r.bar)
  -- Cast (1.6): spell name in white with an outline in the text line, a shield for casts
  -- that cannot be interrupted, and a thin bar across the full row below the names.
  -- The bar always has the same place; without a running cast nothing of it shows.
  r.cast = CreateFrame("Frame", nil, r.bar)
  r.castName, r.castColumn = clippedName(r.cast)
  r.castName:SetTextColor(1, 1, 1)
  -- Secret notInterruptible: the client shows or hides the shield (SetAlphaFromBoolean).
  r.castShield = CreateFrame("Frame", nil, r.cast)
  local shield = r.castShield:CreateTexture(nil, "OVERLAY")
  shield:SetAllPoints()
  shield:SetAtlas(SHIELD_ATLAS)
  r.castShield:Hide()
  r.castBar = CreateFrame("Frame", nil, r.bar)
  r.castBar:SetPoint("BOTTOMLEFT", 1, 1)
  r.castBar:SetPoint("BOTTOMRIGHT", -1, 1)
  local edge = r.castBar:CreateTexture(nil, "BACKGROUND")
  edge:SetAllPoints()
  edge:SetColorTexture(CAST_EDGE[1], CAST_EDGE[2], CAST_EDGE[3], CAST_EDGE[4])
  local track = r.castBar:CreateTexture(nil, "BORDER")
  track:SetPoint("TOPLEFT", 1, -1)
  track:SetPoint("BOTTOMRIGHT", -1, 1)
  track:SetColorTexture(CAST_TRACK[1], CAST_TRACK[2], CAST_TRACK[3], CAST_TRACK[4])
  r.castProgress = CreateFrame("StatusBar", nil, r.castBar)
  r.castProgress:SetPoint("TOPLEFT", 1, -1)
  r.castProgress:SetPoint("BOTTOMRIGHT", -1, 1)
  r.castProgress:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
  r.castProgress:SetMinMaxValues(0, 1)
  r.castFill = r.castProgress:GetStatusBarTexture()
  r.casting = false
  r.cast:Hide(); r.castBar:Hide()
  r.dist = r.bar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.dist:SetJustifyH("RIGHT"); r.dist:SetWordWrap(false)
  -- Target highlight: bright border and arrow on the left.
  r.hl = CreateFrame("Frame", nil, r, "BackdropTemplate"); r.hl:SetPoint("TOPLEFT", -2, 2); r.hl:SetPoint("BOTTOMRIGHT", 2, -2)
  if r.hl.SetBackdrop then
    r.hl:SetBackdrop({edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2}); r.hl:SetBackdropBorderColor(1, 0.95, 0.4, 1)
  end
  -- 1.7: row number left of the row (clickable rows 1-10, matching their key bindings);
  -- rows that cannot be clicked show a dash. The target arrow sits left of the number.
  r.key = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.key:SetPoint("RIGHT", r, "LEFT", -2, 0); r.key:SetJustifyH("RIGHT")
  r.arrow = r.hl:CreateFontString(nil, "OVERLAY", "GameFontNormal"); r.arrow:SetPoint("RIGHT", r.key, "LEFT", -1, 0); r.arrow:SetText(">")
  r.hl:Hide()
  -- Healer alert: blinking magenta border and cross on the right.
  r.heal = CreateFrame("Frame", nil, r, "BackdropTemplate"); r.heal:SetPoint("TOPLEFT", -1, 1); r.heal:SetPoint("BOTTOMRIGHT", 1, -1)
  if r.heal.SetBackdrop then
    r.heal:SetBackdrop({edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2}); r.heal:SetBackdropBorderColor(1, 0.2, 0.9, 1)
  end
  r.healIcon = r.heal:CreateFontString(nil, "OVERLAY", "GameFontNormal"); r.healIcon:SetPoint("LEFT", r, "RIGHT", 3, 0)
  r.healIcon:SetText("|cffff33e6" .. L.HEALER .. "|r")
  r.heal:Hide()
  r:SetAlpha(0)
  r.index = i
  return r
end
local rows, extras = {}, {}
for i = 1, CLICK_ROWS do rows[i] = makeRow(i, true) end
for i = 1, EXTRA_ROWS do extras[i] = makeRow(CLICK_ROWS + i, false) end
local allRows = {}
for i = 1, CLICK_ROWS do allRows[i] = rows[i] end
for i = 1, EXTRA_ROWS do allRows[CLICK_ROWS + i] = extras[i] end

-- 1.8 (owner: "in tank mode show the mana of the group's healers, so I can see when he
-- is out of mana and can sit down and drink"): a strip below the enemy rows, tank mode
-- only. One cell per healer of your group: name in class colour, mana bar, percent, a
-- drink icon while drinking. Plain frames (not secure): shown, filled and moved in combat.
-- Details and API sources: DESIGN.md, "Heiler-Mana".
local HEAL_SLOTS = 4      -- party: up to 4 others; raid: the others of your subgroup
local LOW_PCT = 30        -- below 30 % the bar and percent turn red (DESIGN.md: why 30)
local LOW_MANA = LOW_PCT / 100
local MANA_COLOR = {0.30, 0.55, 1.00}     -- Blizzard's mana blue (0, 0, 1) lightened for the dark window
local MANA_LOW_COLOR = {1.00, 0.22, 0.17} -- same red as C.other
local MANA_OFF_COLOR = {0.55, 0.55, 0.55} -- dead or offline
local healStrip = CreateFrame("Frame", nil, panel)
healStrip:SetPoint("TOPLEFT", 4, -HEADER_H - ROW_PITCH)
healStrip:Hide()
local healLine = healStrip:CreateTexture(nil, "BACKGROUND") -- thin separator above the strip
healLine:SetPoint("TOPLEFT", 0, 1); healLine:SetPoint("TOPRIGHT", 0, 1); healLine:SetHeight(1)
healLine:SetColorTexture(1, 1, 1, 0.12)
local healCells = {}
for i = 1, HEAL_SLOTS do
  local cell = CreateFrame("Frame", nil, healStrip)
  cell.name, cell.nameColumn = clippedName(cell)
  cell.pct = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cell.pct:SetJustifyH("RIGHT"); cell.pct:SetWordWrap(false)
  cell.drink = cell:CreateTexture(nil, "OVERLAY")
  cell.drink:SetTexture("Interface\\Icons\\INV_Drink_07")
  cell.drink:Hide()
  -- Mana bar like the cast bar: dark edge, lighter track, fill.
  cell.barFrame = CreateFrame("Frame", nil, cell)
  cell.barFrame:SetPoint("BOTTOMLEFT", 0, 1); cell.barFrame:SetPoint("BOTTOMRIGHT", 0, 1)
  local edge = cell.barFrame:CreateTexture(nil, "BACKGROUND")
  edge:SetAllPoints(); edge:SetColorTexture(CAST_EDGE[1], CAST_EDGE[2], CAST_EDGE[3], CAST_EDGE[4])
  local track = cell.barFrame:CreateTexture(nil, "BORDER")
  track:SetPoint("TOPLEFT", 1, -1); track:SetPoint("BOTTOMRIGHT", -1, 1)
  track:SetColorTexture(CAST_TRACK[1], CAST_TRACK[2], CAST_TRACK[3], CAST_TRACK[4])
  cell.bar = CreateFrame("StatusBar", nil, cell.barFrame)
  cell.bar:SetPoint("TOPLEFT", 1, -1); cell.bar:SetPoint("BOTTOMRIGHT", -1, 1)
  cell.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
  cell.bar:SetMinMaxValues(0, 1); cell.bar:SetValue(0)
  cell.events = CreateFrame("Frame") -- per-unit events of this cell (RegisterUnitEvent)
  cell:Hide()
  healCells[i] = cell
end
local healLines = 0 -- lines the strip takes (0 = hidden), read by updatePanel
local healGeom = {rowWidth = WIDTH - 8, font = 10, pitch = ROW_PITCH, barHeight = 5} -- set by layout
local placeHealCells -- defined with the healer logic below

-- 1.9 (owner: "can you somehow show which enemy teammates have targeted or attack?"): small
-- dots in class colour before the enemy name, one fixed place per member of your group (party,
-- or your raid subgroup like the healer strip; not you: your own target has the bright frame).
-- All modes. Plain frames, changed in combat too. Details and API sources: DESIGN.md, "Gruppenziele".
-- State and functions in one table (the main chunk is near Lua's 200-locals limit):
-- members {unit, name, label, color} in group order, rebuilt on roster changes; stamp, bumped
-- by events (a row repaints its dots only when it changed); pre: slot -> readable member state
-- "ok"|"notarget"|"friendly"|"dead"|"offline"; dirty: some row repainted (for /tl debug).
local TG = {slots = 4, members = {}, stamp = 0, pre = {}, preStamp = -1, dirty = false, events = {}}
-- 1.10: tank aggro in DD/healer mode (edge per row, header phrase), filled in further below.
local TA = {slots = 4, tanks = {}, stamp = 0, unit = {}, events = {}}
for _, r in ipairs(allRows) do
  r.dots, r.dotState = {}, {}
  for k = 1, TG.slots do
    local d = CreateFrame("Frame", nil, r.bar)
    d.edge = d:CreateTexture(nil, "OVERLAY")
    d.edge:SetAllPoints(); d.edge:SetColorTexture(0, 0, 0, 0.9) -- dark rim, visible on every bar colour
    d.dot = d:CreateTexture(nil, "OVERLAY", nil, 1)
    d.dot:SetPoint("TOPLEFT", 1, -1); d.dot:SetPoint("BOTTOMRIGHT", -1, 1)
    d:Hide()
    r.dots[k] = d
  end
end

-- 1.7 (owner: "no idea what the tab order is", "I can't tell when I can click"). Forever
-- 1.60.1, TargetScriptDocumentation.lua: TargetNearestEnemy has no return value and is
-- SecretArguments = "AllowedWhenUntainted" (Blizzard code only), TargetUnit has
-- restrictions. Tab's order can be neither read nor changed by an addon. TankList offers
-- its own way through the list in list order instead: each clickable row has a number and
-- a key binding (Bindings.xml: "CLICK TankListRowN:LeftButton"), plus "next"/"previous
-- entry" (TankListNext/TankListPrev). These are SecureActionButtons (type "target"); a
-- secure snippet (SecureHandlerWrapScript, Blizzard_RestrictedAddOnEnvironment) picks the
-- next numbered row whose unit exists and is alive. The snippet runs in combat too, but it
-- can only see the secure rows' "unit" attributes, which WoW freezes in combat: so only the
-- numbered rows take part, exactly the ones that can be clicked.
local KEY_NEXT, KEY_PREV = "CLICK TankListNext:LeftButton", "CLICK TankListPrev:LeftButton"
local function rowBinding(i) return "CLICK TankListRow" .. i .. ":LeftButton" end
BINDING_HEADER_TANKLIST = "TankList"
_G["BINDING_NAME_" .. KEY_NEXT], _G["BINDING_NAME_" .. KEY_PREV] = L.KEY_NEXT, L.KEY_PREV
for i = 1, CLICK_ROWS do _G["BINDING_NAME_" .. rowBinding(i)] = L.KEY_ROW:format(i) end
-- Restricted environment: only UnitExists/UnitIsDead (RestrictedEnvironment.lua) and frame
-- handles (RestrictedFrames.lua: GetAttribute, SetAttribute, GetFrameRef). "owner" is the
-- header (TankListNext), "self" the pressed button. A key sends a down and an up click;
-- only the down click steps, the up click reuses the unit (whichever one targets,
-- depending on ActionButtonUseKeyDown, SecureTemplates.lua SecureActionButton_OnClick).
-- Returning false cancels the click (SecureHandlers.lua, Wrapped_Click).
local STEP_SNIPPET = ([[
  if not down then
    if self:GetAttribute("unit") then return end
    return false
  end
  local step, n = self:GetAttribute("tl-step"), owner:GetAttribute("tl-index") or 0
  for _ = 1, %d do
    n = n + step
    if n > %d then n = 1 elseif n < 1 then n = %d end
    local u = owner:GetFrameRef("row" .. n):GetAttribute("unit")
    if u and UnitExists(u) and not UnitIsDead(u) then
      owner:SetAttribute("tl-index", n)
      self:SetAttribute("unit", u)
      return
    end
  end
  self:SetAttribute("unit", nil)
  return false
]]):format(CLICK_ROWS, CLICK_ROWS, CLICK_ROWS)
local function stepButton(name, step)
  local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
  b:RegisterForClicks("AnyUp", "AnyDown")
  b:SetAttribute("type", "target")
  b:SetAttribute("tl-step", step)
  return b
end
local keyNext, keyPrev = stepButton("TankListNext", 1), stepButton("TankListPrev", -1)
local okKeys, keysErr = pcall(function()
  for i = 1, CLICK_ROWS do
    SecureHandlerSetFrameRef(keyNext, "row" .. i, rows[i])
    -- A click or key on a row makes it the current one: "next" continues below it.
    SecureHandlerWrapScript(rows[i], "OnClick", keyNext, ("owner:SetAttribute(\"tl-index\", %d)"):format(i))
  end
  SecureHandlerWrapScript(keyNext, "OnClick", keyNext, STEP_SNIPPET)
  SecureHandlerWrapScript(keyPrev, "OnClick", keyNext, STEP_SNIPPET)
end)
-- Keys bound to TankList (UPDATE_BINDINGS); nil = not bound.
local keys = {}
local function readKeys()
  keys.next, keys.prev = str(GetBindingKey(KEY_NEXT)), str(GetBindingKey(KEY_PREV))
  for i = 1, CLICK_ROWS do keys[i] = str(GetBindingKey(rowBinding(i))) end
end
if not okKeys then reportError("keys", keysErr) end
-- Hover tooltip: why a row can or cannot be clicked, and which keys go through the list.
local function rowTip(r)
  if not GameTooltip or not r.enemy then return end
  GameTooltip:SetOwner(r, "ANCHOR_LEFT")
  local fight = InCombatLockdown()
  if r.index <= CLICK_ROWS then
    GameTooltip:AddLine(L.TIP_ROW:format(r.index))
    GameTooltip:AddLine(keys[r.index] and L.TIP_CLICK_KEY:format(keys[r.index]) or L.TIP_CLICK, 1, 1, 1, true)
    if keys.next or keys.prev then
      GameTooltip:AddLine(L.TIP_STEP:format(keys.next or "–", keys.prev or "–"), 1, 1, 1, true)
    else
      GameTooltip:AddLine(L.TIP_BIND, 0.7, 0.7, 0.7, true)
    end
    if fight then GameTooltip:AddLine(L.TIP_FROZEN, 1, 0.7, 0.3, true) end
  else
    GameTooltip:AddLine(L.TIP_NOCLICK, 1, 0.7, 0.3)
    GameTooltip:AddLine(fight and L.TIP_EXTRA_COMBAT or L.TIP_EXTRA_FULL, 1, 1, 1, true)
  end
  -- 1.9: who of the group has it targeted (readable), or which dot is whose (secret).
  local named, anySecret = {}, false
  for k, m in ipairs(TG.members) do
    local s = r.dotState[k]
    if s == "yes" then named[#named + 1] = m.label elseif s == "secret" then anySecret = true end
  end
  if #named > 0 then GameTooltip:AddLine(L.TIP_TARGETED:format(table.concat(named, ", ")), 1, 1, 1, true) end
  -- 1.10: tank aggro (DD/healer mode), as the edge shows it.
  if r.aggro == "tank" then
    GameTooltip:AddLine(L.TIP_AGGRO_TANK:format(str(UnitName(r.aggroBy)) or ""), C.tankok[1], C.tankok[2], C.tankok[3], true)
  elseif r.aggro == "loose" then GameTooltip:AddLine(L.TIP_AGGRO_LOOSE, C.warn[1], C.warn[2], C.warn[3], true)
  elseif r.aggro == "secret" then GameTooltip:AddLine(L.TIP_AGGRO_SECRET, 0.7, 0.7, 0.7, true) end
  if anySecret then
    local order = {}
    for k, m in ipairs(TG.members) do order[k] = m.label end
    GameTooltip:AddLine(L.TIP_TARGET_DOTS:format(table.concat(order, ", ")), 0.7, 0.7, 0.7, true)
  end
  GameTooltip:Show()
end
local function rowTipHide(r) if GameTooltip and GameTooltip:IsOwned(r) then GameTooltip:Hide() end end
-- Secure rows keep Blizzard's OnClick; tooltips only hook OnEnter/OnLeave.
for _, r in ipairs(allRows) do r:HookScript("OnEnter", rowTip); r:HookScript("OnLeave", rowTipHide) end
-- Rows that cannot be clicked take mouse motion only while they show an enemy (draw),
-- never clicks: those still go to the window (dragging) or the world.
for i = 1, EXTRA_ROWS do extras[i]:SetMouseClickEnabled(false); extras[i].key:SetText("–") end
for i = 1, CLICK_ROWS do rows[i].key:SetText(tostring(i)) end

local function setFontSize(text, size, outline)
  local font, _, flags = text:GetFont()
  if type(font) == "string" then text:SetFont(font, size, outline and "OUTLINE" or flags or "") end
end

local nameRuler = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nameRuler:Hide()
local function setName(text, value, width)
  -- The renderer can receive a secret name, but addon code cannot measure or slice it.
  if secret(value) then
    text.fullName, text.nameWidth = nil, nil
    text:SetText(value)
    return
  end
  if text.fullName == value and text.nameWidth == width then return end
  text.fullName, text.nameWidth = value, width
  if not value or value == "" then text:SetText(""); return end
  local font, size, flags = text:GetFont()
  nameRuler:SetFont(font, size, flags or "")
  nameRuler:SetText(value)
  if nameRuler:GetStringWidth() <= width then text:SetText(value); return end
  local ends = {0}
  -- Record UTF-8 character ends so a name is never cut in the middle of a character.
  for after in value:gmatch("[%z\1-\127\194-\244][\128-\191]*()") do ends[#ends + 1] = after - 1 end
  local low, high = 1, #ends - 1
  while low <= high do
    local mid = math.floor((low + high) / 2)
    nameRuler:SetText(value:sub(1, ends[mid]) .. "…")
    if nameRuler:GetStringWidth() <= width then low = mid + 1 else high = mid - 1 end
  end
  text:SetText(value:sub(1, ends[math.max(1, high)]) .. "…")
end

local function paintNames(r, enemy, target)
  local hasTarget = secret(target) or (target ~= nil and target ~= "")
  local inset = r.casting and r.castInset or 0
  local width = (hasTarget and r.shortNameWidth or r.longNameWidth) - inset
  if r.nameInset ~= inset then
    r.nameInset = inset
    r.whoColumn:SetPoint("LEFT", r.whoX - inset, r.textY)
  end
  -- 1.6.2: compare with the width we set, never with GetWidth(). In dungeons the name is
  -- secret, and a font string with secret text answers GetWidth() with a secret value
  -- (SecretWhenAnchoringSecret); comparing it was a Lua error that left the list empty.
  if r.nameWidth ~= width then
    r.nameWidth = width
    r.nameColumn:SetWidth(width)
    r.name:SetWidth(width)
  end
  setName(r.name, enemy, width)
  setName(r.who, target, r.targetNameWidth)
end

local pitch, occupied, manualHeight = ROW_PITCH, 0, 0
local function updatePanel()
  -- 1.8: the healer strip sits right below the last row (or the empty-list hint).
  local rowsHeight = math.max(1, occupied) * pitch
  local stripY = -HEADER_H - rowsHeight - 2
  if healLines > 0 and healStrip.y ~= stripY then healStrip.y = stripY; healStrip:SetPoint("TOPLEFT", 4, stripY) end
  local height = math.max(manualHeight, HEADER_H + FOOTER_H + rowsHeight + healLines * pitch)
  -- num(): a secret size (never expected here) counts as "differs" instead of a Lua error.
  if num(panel:GetHeight()) ~= height then panel:SetHeight(height) end
  -- While the mouse sizes the frame, the client owns its size.
  if not resizing and not InCombatLockdown() and num(f:GetHeight()) ~= height then f:SetHeight(height) end
end

-- Widest of the given texts at this font size (measured like the client draws them).
local function widest(texts, size)
  local font, _, flags = nameRuler:GetFont()
  nameRuler:SetFont(font, size, flags or "")
  local w = 0
  for _, s in ipairs(texts) do nameRuler:SetText(s); w = math.max(w, nameRuler:GetStringWidth()) end
  return math.ceil(w) + 2
end
local layoutInfo = {} -- last layout, for tests and /tl debug
-- 1.6.1: everything scales with the width (font, columns, bars). Narrow windows drop
-- the threat word first, then the distance word (the gauge, the dash and the row's
-- fading by distance still show both). Columns never overlap and are as wide as their
-- longest word, so nothing is cut off; only enemy, target and spell names end with "…".
local function layout(width, height)
  if not resizing then f:SetWidth(width) end
  manualHeight = height or 0
  pitch = math.max(MIN_PITCH, ((height or HEIGHT) - HEADER_H - FOOTER_H) / ROW_COUNT)
  local font = math.floor(math.min(16, math.max(MIN_FONT, width / 29), 10 + (pitch - 16) / 3))
  local rowWidth = width - 8
  -- 1.9: in a group the target dots (TG.room) sit before the name; the columns get what is left.
  local dotX = 12 + font
  local dots = TG.room and TG.room(font) or 0
  local nameX = dotX + dots
  local leadWidth = math.max(12, math.floor(width * 0.12))
  local distanceWidth = widest({L.BAND_MELEE, L.BAND_CHARGE, L.BAND_30, L.BAND_FAR}, font)
  local stageWidth = widest({L.LEAD_STRONG, L.LEAD_GOOD, L.LEAD_WEAK, L.LEAD_LOST, L.LEAD_PULLED}, font)
  -- Room between the name start and the gauge (gauge 4 from the next column, 3 at the edge).
  local free = rowWidth - 3 - leadWidth - 4 - nameX
  local minNames = font * 12 -- enemy name, its target and (while casting) the spell name
  local showDist = free - distanceWidth - 4 >= minNames
  if not showDist then distanceWidth = 0 end
  free = free - (showDist and distanceWidth + 4 or 0)
  local showStage = free - stageWidth - 4 >= minNames
  if not showStage then stageWidth = 0 end
  local leadX = rowWidth - 3 - (showDist and distanceWidth + 4 or 0) - leadWidth
  local stageX = showStage and leadX - 4 - stageWidth or leadX
  local nameArea = stageX - 4 - nameX
  local whoWidth = math.floor(nameArea * 0.30)
  local whoX = stageX - 4 - whoWidth
  local castInset = math.floor(nameArea * (showStage and 0.24 or 0.45))
  local castWidth = (showStage and stageWidth or -4) + castInset
  -- Header: title and mode follow the font, the mode button is as wide as its longest label.
  local headerFont = math.min(10, font)
  setFontSize(title, headerFont); setFontSize(modeText, headerFont)
  local modeWidth = widest({L.MODE_AUTO_FMT:format(L.MODE_TANK), L.MODE_AUTO_FMT:format(L.MODE_DD), L.MODE_TANK, L.MODE_DD}, headerFont)
  modeBtn:SetWidth(modeWidth + 8)
  title:SetWidth(width - 16 - modeWidth) -- 1.10: never under the mode button
  layoutInfo.font, layoutInfo.showDist, layoutInfo.showStage = font, showDist, showStage
  layoutInfo.dots = dots
  layoutInfo.titleWidth = widest({L.TITLE_N:format(ROW_COUNT)}, headerFont)
  layoutInfo.modeWidth = modeWidth + 8
  -- Fixed cast bar at the bottom of every row (border included); the text line sits above it.
  local castHeight = math.max(4, math.floor(pitch / 4))
  local textHeight = pitch - 2 - castHeight
  local textY = castHeight / 2
  local shieldSize = math.min(textHeight, font + 2)
  hint:SetPoint("TOPLEFT", 8, -HEADER_H); hint:SetSize(rowWidth - 8, pitch - 2)
  setFontSize(hint, font)
  lockHint:SetWidth(rowWidth - 24); setFontSize(lockHint, headerFont) -- clear of the size grip
  for _, r in ipairs(allRows) do setFontSize(r.key, headerFont) end
  for i = 1, ROW_COUNT do
    local r = rows[i] or extras[i - CLICK_ROWS]
    r:SetPoint("TOPLEFT", 4, -HEADER_H - (i - 1) * pitch)
    r:SetSize(rowWidth, pitch - 2)
    r.textY = textY
    r.leadWidth, r.markScale = leadWidth, math.min(pitch / ROW_PITCH, font / 10)
    r.track:SetPoint("LEFT", leadX, textY); r.track:SetSize(leadWidth, math.max(2, textHeight / 4))
    r.lead:SetHeight(math.max(2, textHeight / 4))
    local nameWidth = whoX - nameX - 4
    r.shortNameWidth, r.longNameWidth, r.targetNameWidth = nameWidth, stageX - nameX - 4, whoWidth
    r.whoX, r.castInset, r.nameInset = whoX, castInset, nil
    r.dotX, r.dotsWidth = dotX, dots -- 1.9: the target dots start here, the name after them
    r.showDist, r.showStage = showDist, showStage
    r.name.nameWidth, r.who.nameWidth = nil, nil
    r.nameColumn:SetPoint("LEFT", nameX, textY); r.nameColumn:SetSize(nameWidth, textHeight)
    r.name:SetWidth(nameWidth); r.nameWidth = nameWidth
    r.whoColumn:SetPoint("LEFT", whoX, textY); r.whoColumn:SetSize(whoWidth, textHeight)
    r.who:SetWidth(whoWidth)
    r.stage:SetPoint("LEFT", stageX, textY); r.stage:SetWidth(stageWidth)
    r.cast:SetPoint("LEFT", stageX - castInset, textY)
    r.cast:SetSize(castWidth, textHeight)
    r.castShield:SetPoint("LEFT", 0, 0); r.castShield:SetSize(shieldSize, shieldSize)
    r.castNameWidth = castWidth - shieldSize - 3
    r.castColumn:SetPoint("LEFT", shieldSize + 3, 0)
    r.castColumn:SetSize(r.castNameWidth, textHeight)
    r.castName:SetWidth(r.castNameWidth)
    r.castName.nameWidth = nil
    r.castBar:SetHeight(castHeight)
    r.dist:SetPoint("RIGHT", -3, textY); r.dist:SetWidth(distanceWidth)
    setFontSize(r.name, font); setFontSize(r.who, font)
    setFontSize(r.stage, font); setFontSize(r.dist, font)
    setFontSize(r.castName, font, true)
  end
  healGeom.rowWidth, healGeom.font, healGeom.pitch, healGeom.barHeight = rowWidth, font, pitch, castHeight
  if placeHealCells then placeHealCells() end
  if TG.place then TG.place() end
  if TA.place then TA.place() end
  updatePanel()
end

-- Layout at the saved size (load; 1.9: when the group's target dots appear or go).
function TG.relayout()
  local width, height = windowSize(db.width, db.height)
  layout(width, db.height and height)
end

-- Size grip like Blizzard's chat frame (FloatingChatFrame.xml, ResizeButton): a Button with
-- a real 16x16 area, mouse enabled, frame level above every row and its children (the
-- invisible clickable rows used to take the clicks), OnMouseDown -> StartSizing("BOTTOMRIGHT"),
-- OnMouseUp -> StopMovingOrSizing. Shown only after /tl unlock and out of combat.
local grip = CreateFrame("Button", nil, panel)
grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -1, 1)
grip:EnableMouse(true)
grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
grip:Hide()
local function resizeState()
  return ("locked=%s combat=%s moving=%s sizing=%s grip=%s gripSize=%sx%s mouse=%s level=%s/%s strata=%s window=%sx%s panelHeight=%s resizable=%s bounds=%s"):format(
    show(db.locked == true), show(InCombatLockdown()), show(moving == true), show(resizing == true),
    show(grip:IsVisible()), show(grip:GetWidth()), show(grip:GetHeight()), show(grip:IsMouseEnabled()),
    show(grip:GetFrameLevel()), show(f:GetFrameLevel()), show(grip:GetFrameStrata()),
    show(f:GetWidth()), show(f:GetHeight()), show(panel:GetHeight()), show(f:IsResizable()),
    dump(f:GetResizeBounds()))
end
-- Ends a resize and stores the size. Called on mouse up, when the grip hides (lock) and
-- from PLAYER_REGEN_DISABLED, which runs before the combat lockdown starts.
local function finishResize()
  if not resizing then return end
  if InCombatLockdown() then resizing = nil; return end -- protected call not allowed now
  f:StopMovingOrSizing()
  resizing = nil
  local width, height = windowSize(f:GetWidth(), f:GetHeight())
  local autoHeight = HEADER_H + FOOTER_H + (math.max(1, occupied) + healLines) * ROW_PITCH
  db.width = width
  db.height = height > autoHeight and height or nil
  local left, top = f:GetLeft(), f:GetTop()
  if left and top then
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    savePosition()
  end
  layout(width, db.height)
  trace("resize stop " .. resizeState())
end
-- PLAYER_REGEN_DISABLED fires before InCombatLockdown() turns true: pass it as entering.
local function updateGrip(entering)
  if db.locked or entering or InCombatLockdown() then grip:Hide() else grip:Show() end
  -- Above all row levels (row +1, bar +2, cast/name columns +3/+4).
  grip:SetFrameLevel(f:GetFrameLevel() + 10)
  trace("grip " .. resizeState())
end
grip:SetScript("OnMouseDown", function(_, button)
  if button ~= "LeftButton" or not db then return end
  trace("resize mouse down " .. resizeState())
  if db.locked or moving or resizing or InCombatLockdown() then return end
  -- Pin the top left corner so only the bottom right edge follows the mouse.
  local left, top = f:GetLeft(), f:GetTop()
  if left and top then
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
  end
  resizing = true
  f:StartSizing("BOTTOMRIGHT")
  trace("resize start " .. resizeState())
end)
grip:SetScript("OnMouseUp", function(_, button) if button == "LeftButton" then finishResize() end end)
grip:SetScript("OnHide", finishResize)
-- Live layout while sizing: rows, fonts and bars follow the mouse.
f:SetScript("OnSizeChanged", function(_, width, height)
  if resizing then layout(windowSize(width, height)) end
end)

local function groupUnits()
  local t = {"player"}
  if UnitExists("pet") then t[#t + 1] = "pet" end
  if IsInRaid() then
    local index = UnitInRaid and num(UnitInRaid("player"))
    local subgroup = index and GetRaidRosterInfo and num(select(3, GetRaidRosterInfo(index)))
    if subgroup then
      for i = 1, MAX_RAID_MEMBERS or 40 do
        if i ~= index and num(select(3, GetRaidRosterInfo(i))) == subgroup then
          t[#t + 1] = "raid" .. i
          if yes(UnitExists("raidpet" .. i)) then t[#t + 1] = "raidpet" .. i end
        end
      end
    end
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
  if secret(s1) or secret(s2) then return false end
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

local function memberRole(u)
  return UnitGroupRolesAssigned and str(UnitGroupRolesAssigned(u))
end

-- 1.8: healers of your group and their mana (strip frames above, DESIGN.md "Heiler-Mana").
-- Forever 1.60.1 (UnitDocumentation.lua): UnitPower is SecretWhenUnitPowerRestricted, i.e.
-- secret unless the power type is flagged never secret; UnitPowerMax is secret only for units
-- that are not player-controlled. Whether mana of a party member is secret is decided by the
-- client (C_Secrets.GetPowerTypeSecrecy / ShouldUnitPowerBeSecret; /tl debug logs both).
-- Readable values: TankList computes percent and the low-mana red itself. Secret values go
-- unmodified into StatusBar:SetMinMaxValues/SetValue and FontString:SetFormattedText
-- (SecretArguments = "AllowedWhenTainted"), the percent and the colour come from
-- UnitPowerPercent with a curve, evaluated by the client. No arithmetic on secrets.
local MANA = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
-- Classes that can heal: only used when nobody in the group has an assigned role.
local HEAL_CLASSES = {PRIEST = true, DRUID = true, PALADIN = true, SHAMAN = true, MONK = true, EVOKER = true}
-- Drinking: auras named like these spells (names come from the client in its language).
-- 430 Drink, 167152 Refreshment, 192002 Food & Drink; unknown IDs are skipped.
local DRINK_SPELLS = {430, 167152, 192002}
local healers = {}   -- {unit, by = "role"|"class"} in group order
local healShown      -- strip visible (tank mode and at least one healer)
local healLog = {}   -- /tl debug: last logged state per unit

-- Others in your group (party, or your raid subgroup like groupUnits), no pets, not you.
local function otherMembers()
  local t = {}
  for _, g in ipairs(groupUnits()) do
    if g ~= "player" and not g:find("pet") then t[#t + 1] = g end
  end
  return t
end
-- Healer detection: the assigned group role (readable "HEALER"). Without any assigned role
-- in the whole group (e.g. a group formed by hand), a member of a class that can heal and
-- uses mana counts as a possible healer. Secret or missing values never make a healer.
local function findHealers()
  local list, members = {}, otherMembers()
  local function hasRole(u) local role = memberRole(u); return role ~= nil and role ~= "NONE" end
  local anyRole = hasRole("player")
  for _, u in ipairs(members) do anyRole = anyRole or hasRole(u) end
  for _, u in ipairs(members) do
    if #list >= HEAL_SLOTS then break end
    if memberRole(u) == "HEALER" then
      list[#list + 1] = {unit = u, by = "role"}
    elseif not anyRole then
      local class = UnitClass and str(select(2, UnitClass(u)))
      local power = UnitPowerType and num(UnitPowerType(u))
      if class and HEAL_CLASSES[class] and power == MANA then list[#list + 1] = {unit = u, by = "class"} end
    end
  end
  return list
end

-- Curves the client evaluates for secret percentages (LuaCurveObject, CurveUtilDocumentation.lua):
-- 0-1 to 0-100 for the text, and a step colour curve: red below LOW_MANA, blue from it.
local pctCurve, colorCurve
local function makeCurves()
  if pctCurve ~= nil or not (C_CurveUtil and Enum and Enum.LuaCurveType) then return end
  pctCurve, colorCurve = false, false
  local ok = pcall(function()
    local c = CurveConstants and CurveConstants.ScaleTo100
    if not c then
      c = C_CurveUtil.CreateCurve(); c:SetType(Enum.LuaCurveType.Linear)
      c:AddPoint(0, 0); c:AddPoint(1, 100)
    end
    pctCurve = c
    if CreateColor and C_CurveUtil.CreateColorCurve then
      local cc = C_CurveUtil.CreateColorCurve(); cc:SetType(Enum.LuaCurveType.Step)
      cc:AddPoint(0, CreateColor(MANA_LOW_COLOR[1], MANA_LOW_COLOR[2], MANA_LOW_COLOR[3], 1))
      cc:AddPoint(LOW_MANA, CreateColor(MANA_COLOR[1], MANA_COLOR[2], MANA_COLOR[3], 1))
      colorCurve = cc
    end
  end)
  if not ok then pctCurve, colorCurve = false, false end
end

local drinkNames = {}
local function isDrinking(unit)
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName) then return nil end
  for i, id in ipairs(DRINK_SPELLS) do
    if not drinkNames[i] then
      local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id) or GetSpellInfo and GetSpellInfo(id)
      drinkNames[i] = str(name) or nil
    end
    -- RequiresNonSecretAura: under combat restrictions the call returns nothing (not drinking).
    if drinkNames[i] then
      local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName, unit, drinkNames[i], "HELPFUL")
      if ok and open(aura) then return true, aura end
    end
  end
  return false
end

local function colour(target, method, c) target[method](target, c[1], c[2], c[3]) end
-- One healer cell. Returns a short state for /tl debug (never the value of a secret).
local function paintHealer(cell, h)
  local unit = h.unit
  setName(cell.name, UnitName(unit), cell.nameWidth)
  local class = UnitClass and str(select(2, UnitClass(unit)))
  local cc = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
  if cc then cell.name:SetTextColor(cc.r, cc.g, cc.b) else cell.name:SetTextColor(1, 1, 1) end
  local connected = UnitIsConnected and UnitIsConnected(unit)
  local offline = open(connected) and connected == false
  local dead = UnitIsDeadOrGhost and yes(UnitIsDeadOrGhost(unit))
  if offline or dead then
    cell.bar:SetMinMaxValues(0, 1); cell.bar:SetValue(0)
    cell.pct:SetText(offline and L.MANA_OFFLINE or L.MANA_DEAD); colour(cell.pct, "SetTextColor", MANA_OFF_COLOR)
    cell.drink:Hide(); cell:SetAlpha(0.6)
    return offline and "offline" or "dead"
  end
  cell:SetAlpha(1)
  local drinking, aura = isDrinking(unit)
  if drinking then
    if aura and num(aura.icon) then cell.drink:SetTexture(aura.icon) end
    cell.drink:Show()
  else
    cell.drink:Hide()
  end
  local cur, max = UnitPower(unit, MANA), UnitPowerMax(unit, MANA)
  cell.bar:SetMinMaxValues(0, max); cell.bar:SetValue(cur)
  local c, m = num(cur), num(max)
  local state
  if c and m then
    if m <= 0 then
      cell.pct:SetText(""); colour(cell.bar, "SetStatusBarColor", MANA_COLOR)
      state = "nomana"
    else
      -- Whole percent rounded down (a red bar never reads "30%"), compared without fractions.
      local whole = math.max(0, math.min(100, math.floor(c * 100 / m)))
      local low = c * 100 < m * LOW_PCT
      local look = low and MANA_LOW_COLOR or MANA_COLOR
      colour(cell.bar, "SetStatusBarColor", look); colour(cell.pct, "SetTextColor", look)
      cell.pct:SetFormattedText(L.MANA_PCT, whole)
      state = ("mana=%d/%d pct=%d low=%s"):format(c, m, whole, tostring(low))
    end
  else
    -- Secret mana: the client turns it into text and colour; TankList never reads it.
    makeCurves()
    local text, painted = "none", "neutral"
    local ok, value = false, nil
    if pctCurve and UnitPowerPercent then ok, value = pcall(UnitPowerPercent, unit, MANA, false, pctCurve) end
    if ok and value ~= nil then
      ok = pcall(cell.pct.SetFormattedText, cell.pct, L.MANA_PCT_SECRET, value)
      text = ok and "client" or "failed"
    end
    if not ok then cell.pct:SetText("") end
    local okColour = false
    if colorCurve and UnitPowerPercent then
      okColour = pcall(function()
        local col = UnitPowerPercent(unit, MANA, false, colorCurve)
        cell.bar:SetStatusBarColor(col.r, col.g, col.b)
        cell.pct:SetTextColor(col.r, col.g, col.b)
      end)
    end
    if okColour then painted = "client" else
      colour(cell.bar, "SetStatusBarColor", MANA_COLOR); colour(cell.pct, "SetTextColor", MANA_COLOR)
    end
    state = ("mana=%s/%s text=%s colour=%s"):format(show(cur), show(max), text, painted)
  end
  return state .. " drink=" .. tostring(drinking)
end

-- /tl debug: one line per healer whenever its state changes (readable mana in whole percent).
local function powerSecrecy(unit)
  if not C_Secrets then return "-" end
  local okA, a = pcall(C_Secrets.GetPowerTypeSecrecy, MANA)
  local okB, b = pcall(C_Secrets.ShouldUnitPowerBeSecret, unit, MANA)
  return ("%s/%s"):format(okA and show(a) or "-", okB and show(b) or "-")
end
local function logHealer(h, state)
  if not debugLast then return end
  local line = ("by=%s role=%s class=%s %s secrecy=%s"):format(h.by, show(memberRole(h.unit)),
    show(UnitClass and select(2, UnitClass(h.unit))), state, powerSecrecy(h.unit))
  if healLog[h.unit] == line then return end
  healLog[h.unit] = line
  trace("healer " .. h.unit .. " " .. line)
end

local function safePaintHealer(i)
  local h, cell = healers[i], healCells[i]
  if not (h and cell and healShown) then return end
  local ok, state = pcall(paintHealer, cell, h)
  if not ok then reportError("healer", state); return end
  logHealer(h, state)
end

-- Cells side by side, as many per line as fit (at least 8 font widths each).
placeHealCells = function()
  local n = #healers
  local g = healGeom
  local key = ("%d %s %s %s"):format(n, g.rowWidth, g.font, g.pitch)
  if g.placed == key then return g.lines end -- draw asks every 150 ms; place only on change
  local perLine = math.max(1, math.min(n, math.floor((g.rowWidth + 4) / (g.font * 8 + 4))))
  local lines = n > 0 and math.ceil(n / perLine) or 0
  local cellWidth = math.floor((g.rowWidth - (perLine - 1) * 4) / perLine)
  local cellHeight = g.pitch - 2
  local textY = g.barHeight / 2
  healStrip:SetSize(g.rowWidth, math.max(1, lines * g.pitch))
  for i, cell in ipairs(healCells) do
    local line, col = math.floor((i - 1) / perLine), (i - 1) % perLine
    cell:SetPoint("TOPLEFT", col * (cellWidth + 4), -line * g.pitch)
    cell:SetSize(cellWidth, cellHeight)
    cell.barFrame:SetHeight(g.barHeight)
    setFontSize(cell.name, g.font); setFontSize(cell.pct, g.font)
    -- As wide as the longest word at this font ("100%", dead, offline), never cut off.
    local pctWidth = widest({L.MANA_PCT:format(100), L.MANA_DEAD, L.MANA_OFFLINE}, g.font)
    local icon = g.font + 2
    cell.pct:SetPoint("RIGHT", -1, textY); cell.pct:SetWidth(pctWidth)
    cell.drink:SetSize(icon, icon); cell.drink:SetPoint("RIGHT", cell.pct, "LEFT", -2, 0)
    cell.nameWidth = math.max(g.font, cellWidth - pctWidth - icon - 6)
    cell.nameColumn:SetPoint("LEFT", 1, textY); cell.nameColumn:SetSize(cell.nameWidth, cellHeight - g.barHeight)
    cell.name:SetWidth(cell.nameWidth); cell.name.nameWidth = nil
  end
  g.placed, g.lines = key, lines
  return lines
end

-- Visibility: tank mode with at least one healer. Called from draw (mode can change any
-- time) and after roster changes. Repaints every cell when the strip appears.
local function showHealers(mode)
  local want = mode == "tank" and #healers > 0
  local lines = want and placeHealCells() or 0
  if want == (healShown == true) and lines == healLines then return end
  healShown, healLines = want, lines
  if want then
    healStrip:Show()
    for i = 1, HEAL_SLOTS do
      if healers[i] then healCells[i]:Show(); safePaintHealer(i) else healCells[i]:Hide() end
    end
  else
    healStrip:Hide()
  end
  updatePanel()
  if debugLast then trace(("healers shown=%s mode=%s n=%d"):format(tostring(want), tostring(mode), #healers)) end
end

-- Per-unit events of each cell (RegisterUnitEvent: only this healer's updates arrive).
local HEAL_UNIT_EVENTS = {"UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER", "UNIT_AURA",
  "UNIT_HEALTH", "UNIT_CONNECTION", "UNIT_NAME_UPDATE"}
for i, cell in ipairs(healCells) do
  cell.events:SetScript("OnEvent", function(_, ev, _, powerType)
    -- Mana changes only (the payload's powerType token is "MANA"; other powers are skipped).
    if (ev == "UNIT_POWER_UPDATE") and open(powerType) and powerType ~= "MANA" then return end
    safePaintHealer(i)
  end)
end
-- Rebuild after GROUP_ROSTER_UPDATE, PLAYER_ROLES_ASSIGNED, entering the world, load.
local function rebuildHealers(why, mode)
  local list = findHealers()
  for i = 1, HEAL_SLOTS do
    local new, cell = list[i], healCells[i]
    cell.events:UnregisterAllEvents()
    if new then for _, ev in ipairs(HEAL_UNIT_EVENTS) do cell.events:RegisterUnitEvent(ev, new.unit) end end
  end
  healers = list
  healLog = {}
  if debugLast then
    local parts = {}
    for _, h in ipairs(list) do parts[#parts + 1] = h.unit .. ":" .. h.by end
    trace(("healers %s raid=%s n=%d %s"):format(why, show(IsInRaid()), #list, table.concat(parts, " ")))
  end
  healShown = nil -- showHealers repaints every cell of the new list
  showHealers(mode)
end

-- 1.9: which enemy do the members of your group have targeted (dots before the name).
-- Forever 1.60.1 (DESIGN.md "Gruppenziele"): "party1target" is a compound unit token.
-- UnitIsUnit is SecretWhenUnitComparisonRestricted (always secret with a compound token on an
-- addon-restricted map, i.e. in dungeons and raids) and RequiresComparableUnitTokens (fails when
-- C_Secrets.CanCompareUnitTokens is false). A readable answer decides here; a secret boolean
-- goes unmodified to Frame:SetAlphaFromBoolean (AllowedWhenTainted), the client shows or hides
-- the dot. TankList never tests, stores or logs it. GUIDs only when both are readable.
-- "Attacking" is not shown: no API says which enemy a member hits (DESIGN.md: why).
do
local TARGET_UNIT_EVENTS = {"UNIT_TARGET", "UNIT_HEALTH", "UNIT_CONNECTION", "UNIT_NAME_UPDATE"}
local function bumpTargets(why, quiet)
  TG.stamp = TG.stamp + 1
  if debugLast and not quiet then trace(("targets bump %s stamp=%d"):format(tostring(why), TG.stamp)) end
end
local function memberLabel(m)
  local c = m.color
  return ("|cff%02x%02x%02x%s|r"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5),
    math.floor(c[3] * 255 + 0.5), m.name)
end
-- Readable state of a member before any comparison. A secret value never hides a dot on its own:
-- only a readable false (offline, no target, cannot attack) or a readable true (dead) does.
local function memberState(u)
  local connected = UnitIsConnected and UnitIsConnected(u)
  if open(connected) and connected == false then return "offline" end
  if UnitIsDeadOrGhost and yes(UnitIsDeadOrGhost(u)) then return "dead" end
  local t = u .. "target"
  local exists = UnitExists(t)
  if not secret(exists) and exists ~= true then return "notarget" end
  local hostile = UnitCanAttack("player", t)
  if open(hostile) and hostile == false then return "friendly" end
  return "ok"
end
-- Is the member's target a (compound token, e.g. "party1target") the listed enemy b ("nameplateN")?
-- "yes"/"no"; "secret" plus the secret boolean; "blocked" (comparison not permitted or failed);
-- "unknown" (no answer, GUIDs not both readable).
local function compareTarget(a, b)
  if C_Secrets and C_Secrets.CanCompareUnitTokens then
    local ok, can = pcall(C_Secrets.CanCompareUnitTokens, a, b)
    if ok and open(can) and can == false then return "blocked" end
  end
  local ok, same = pcall(UnitIsUnit, a, b)
  if not ok then return "blocked" end
  if secret(same) then return "secret", same end
  if same == true then return "yes" end
  if same == false then return "no" end
  local ga, gb = str(UnitGUID(a)), str(UnitGUID(b))
  if ga and gb then return ga == gb and "yes" or "no" end
  return "unknown"
end
local function refreshMembers()
  if TG.preStamp == TG.stamp then return end
  TG.preStamp = TG.stamp
  for k, m in ipairs(TG.members) do TG.pre[k] = memberState(m.unit) end
  for k = #TG.members + 1, TG.slots do TG.pre[k] = nil end
end
-- One row: only when its enemy or the stamp changed (draw runs every 150 ms).
local function paintDots(r, u)
  if r.dotUnit == u and r.dotStamp == TG.stamp then return end
  r.dotUnit, r.dotStamp = u, TG.stamp
  TG.dirty = true
  for k, d in ipairs(r.dots) do
    local state = "none"
    -- (r.dotsWidth 0: joined a group in combat, the room comes with the layout after the fight)
    if u and TG.members[k] and TG.pre[k] == "ok" and (r.dotsWidth or 0) > 0 then
      local value
      state, value = compareTarget(TG.members[k].unit .. "target", u)
      if state == "yes" then
        d:SetAlpha(1); d:Show()
      elseif state == "secret" then
        if pcall(d.SetAlphaFromBoolean, d, value, 1, 0) then d:Show() else d:Hide(); state = "failed" end
      else
        d:Hide()
      end
    else
      d:Hide()
    end
    r.dotState[k] = state
  end
end
-- Room before the name for the dots: a 2x2 block (slot 1 top left, 2 top right, 3 bottom
-- left, 4 bottom right), only in a group. layout() asks for it when it places the columns.
local function dotSize(font) return math.max(3, math.floor(font * 0.5)) end
local function room(font) return #TG.members > 0 and 2 * (dotSize(font) + 1) + 1 or 0 end
-- Dot places and colours (layout, roster). Never protected: also in combat.
local function placeDots()
  local size = dotSize(layoutInfo.font or 10)
  for _, r in ipairs(allRows) do
    for k, d in ipairs(r.dots) do
      local m = TG.members[k]
      local col, line = (k - 1) % 2, math.floor((k - 1) / 2)
      d:SetSize(size, size)
      d:SetPoint("TOPLEFT", r.bar, "LEFT", (r.dotX or 22) + col * (size + 1), (r.textY or 0) + size + 0.5 - line * (size + 1))
      if m then d.dot:SetColorTexture(m.color[1], m.color[2], m.color[3], 1) end
    end
    r.dotUnit = false -- repaint on the next draw
  end
end
for i = 1, TG.slots do
  local w = CreateFrame("Frame")
  w:SetScript("OnEvent", function(_, ev)
    local m = TG.members[i]
    if not m then return end
    if ev == "UNIT_HEALTH" then
      -- Fires on every hit: only dying or coming back to life changes anything.
      local dead = UnitIsDeadOrGhost and yes(UnitIsDeadOrGhost(m.unit)) or false
      if dead == (TG.pre[i] == "dead") then return end
    elseif ev == "UNIT_NAME_UPDATE" then
      m.name = str(UnitName(m.unit)) or m.unit; m.label = memberLabel(m)
      return
    end
    bumpTargets(ev .. " " .. m.unit)
  end)
  TG.events[i] = w
end
-- Members: the others of your party or raid subgroup (otherMembers, like the healer strip).
local function rebuildTargets(why)
  local list = {}
  for _, u in ipairs(otherMembers()) do
    if #list >= TG.slots then break end
    local class = UnitClass and str(select(2, UnitClass(u)))
    local cc = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    local m = {unit = u, name = str(UnitName(u)) or u, color = cc and {cc.r, cc.g, cc.b} or {0.85, 0.85, 0.85}}
    m.label = memberLabel(m)
    list[#list + 1] = m
  end
  for i, w in ipairs(TG.events) do
    w:UnregisterAllEvents()
    if list[i] then for _, ev in ipairs(TARGET_UNIT_EVENTS) do w:RegisterUnitEvent(ev, list[i].unit) end end
  end
  TG.members = list
  TG.logged = nil
  if debugLast then
    local parts = {}
    for _, m in ipairs(list) do parts[#parts + 1] = m.unit end
    trace(("targets members %s n=%d %s"):format(why, #list, table.concat(parts, " ")))
  end
  bumpTargets(why)
  -- Solo <-> group changes the room before the name: new layout (protected calls: after combat).
  if layoutInfo.font and room(layoutInfo.font) ~= (layoutInfo.dots or 0) then
    if InCombatLockdown() then TG.pendingLayout = true else TG.relayout() end
  end
  placeDots()
end
-- /tl debug: member -> row (and its nameplate), "notlisted", "secret rows=..", or why not.
local function targetSummary()
  local parts = {}
  for k, m in ipairs(TG.members) do
    local pre, result = TG.pre[k] or "?", nil
    if pre ~= "ok" then result = pre
    else
      local secretRows, other = {}, nil
      for _, r in ipairs(allRows) do
        local s = r.enemy and r.dotState[k]
        if s == "yes" then result = ("row%d/%s"):format(r.index, tostring(r.dotUnit)); break end
        if s == "secret" then secretRows[#secretRows + 1] = r.index
        elseif s == "blocked" or s == "failed" or s == "unknown" then other = other or s end
      end
      if not result then
        result = #secretRows > 0 and "secret rows=" .. table.concat(secretRows, ",") or other or "notlisted"
      end
    end
    parts[#parts + 1] = m.unit .. "->" .. result
  end
  return table.concat(parts, " ")
end
local function logTargets()
  if not (debugLast and TG.dirty) then return end
  TG.dirty = false
  local line = targetSummary()
  if line == TG.logged then return end
  TG.logged = line
  trace("targets " .. (line ~= "" and line or "none"))
end
-- /tl debug snapshot: what the client says about secrecy for each member's target.
local function targetSecrecy()
  local first
  for _, r in ipairs(allRows) do if r.enemy and r.dotUnit then first = r.dotUnit; break end end
  for _, m in ipairs(TG.members) do
    local t = m.unit .. "target"
    local function ask(fn, ...) if not (C_Secrets and C_Secrets[fn]) then return "-" end
      local ok, v = pcall(C_Secrets[fn], ...); return ok and show(v) or "error" end
    trace(("target secrecy %s identity=%s compare[%s]=%s/%s"):format(m.unit, ask("ShouldUnitIdentityBeSecret", t),
      tostring(first), first and ask("CanCompareUnitTokens", t, first) or "-", first and ask("ShouldUnitComparisonBeSecret", t, first) or "-"))
  end
end
TG.bump, TG.refresh, TG.paint, TG.place, TG.room = bumpTargets, refreshMembers, paintDots, placeDots, room
TG.rebuild, TG.log, TG.secrecy = rebuildTargets, logTargets, targetSecrecy
end

-- 1.10 (owner: "in DPS/healer mode show: does my tank have aggro?"). DD/healer mode only, with at
-- least one member whose assigned group role is TANK. Each row gets a thin edge on its left:
-- green = a tank of your group has it, orange = not on the tank. The header title then says it in
-- one phrase: "Tank holds all", "N not on tank", "N on you!", "N on healer!", "Tank dead".
-- Forever 1.60.1 (DESIGN.md "Tank-Aggro"): UnitThreatSituation(tank, nameplateN) is
-- SecretWhenUnitThreatStateRestricted, "generally not secret" for an ally against a nameplate;
-- UnitDetailedThreatSituation is SecretWhenUnitThreatValuesRestricted (same wording, "non-boss or
-- nameplate target"). Readable status 2/3 = tanking, 0/1 or nothing = not. A secret status falls back
-- to isTanking; a secret isTanking goes unmodified to Texture:SetAlphaFromBoolean (AllowedWhenTainted)
-- of a green layer above the orange edge: the client shows green if that tank has it. One layer per
-- tank, so several tanks need no OR in addon code. Never compared, counted, stored or logged.
-- The header counts only readable rows; with a secret row it names only what is readable (you,
-- a healer), never a total. Updated through events only (stamps), like the 1.9 dots.
-- State in one table (main chunk near Lua's 200-locals limit): tanks {unit, state}; stamp (global)
-- and per-unit stamps bumped by events; summary/logged for /tl debug.
do
local GREEN, ORANGE = C.tankok, C.warn
-- Header text: the row colours, lightened for small text on the dark window (DESIGN.md "Tank-Aggro").
local TEXT = {all = {0.35, 1.00, 0.78}, loose = {1.00, 0.65, 0.20}, danger = {1.00, 0.35, 0.30},
  healer = {1.00, 0.45, 0.95}} -- healer: the magenta of the healer alert (r.heal)
for _, r in ipairs(allRows) do
  r.edge = r.bar:CreateTexture(nil, "OVERLAY", nil, 2)
  r.edge:SetPoint("TOPLEFT", r.bar, "TOPLEFT", 0, 0); r.edge:SetPoint("BOTTOMLEFT", r.bar, "BOTTOMLEFT", 0, 0)
  r.edge:Hide()
  r.edgeTank, r.aggro, r.aggroBy, r.aggroUnit, r.aggroStamp, r.aggroLogged = {}, false, false, false, -1, false
  r.ddKey, r.onHealer = false, false
  for k = 1, TA.slots do
    local t = r.bar:CreateTexture(nil, "OVERLAY", nil, 3)
    t:SetPoint("TOPLEFT", r.edge, "TOPLEFT", 0, 0); t:SetPoint("BOTTOMRIGHT", r.edge, "BOTTOMRIGHT", 0, 0)
    t:SetColorTexture(GREEN[1], GREEN[2], GREEN[3], 1)
    t:Hide()
    r.edgeTank[k] = t
  end
end
local function bump(why, unit)
  if unit then TA.unit[unit] = (TA.unit[unit] or 0) + 1 else TA.stamp = TA.stamp + 1 end
  if debugLast and why then trace(("aggro bump %s"):format(why)) end
end
-- Tanks: members with the readable role TANK. Party: party1-4. Raid: the whole raid (the tanks are
-- often in another subgroup than you), not you. At most TA.slots (one green layer each).
local function findTanks()
  local list = {}
  local function add(u) if #list < TA.slots and memberRole(u) == "TANK" then list[#list + 1] = {unit = u} end end
  if IsInRaid() then
    local me = UnitInRaid and num(UnitInRaid("player"))
    for i = 1, MAX_RAID_MEMBERS or 40 do
      if i ~= me and yes(UnitExists("raid" .. i)) then add("raid" .. i) end
    end
  elseif IsInGroup() then
    for i = 1, GetNumSubgroupMembers() do add("party" .. i) end
  end
  return list
end
-- Readable: "alive", "dead", "offline". A secret value never makes a tank dead or offline.
local function tankState(u)
  local connected = UnitIsConnected and UnitIsConnected(u)
  if open(connected) and connected == false then return "offline" end
  if UnitIsDeadOrGhost and yes(UnitIsDeadOrGhost(u)) then return "dead" end
  return "alive"
end
-- Threat events: one plain frame, registered only while there is a tank (solo: nothing arrives).
local watch = CreateFrame("Frame")
local WATCH = {"UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE", "UNIT_TARGET"}
watch:SetScript("OnEvent", function(_, ev, unit)
  -- UNIT_THREAT_LIST_UPDATE / UNIT_TARGET: payload is the enemy; a nameplate token marks that row
  -- only. UNIT_THREAT_SITUATION_UPDATE names a group member: every row may change.
  local plate = not secret(unit) and type(unit) == "string" and unit:match("^nameplate%d+$")
  if ev == "UNIT_TARGET" and not plate then return end -- members' targets: not aggro
  if plate and ev ~= "UNIT_THREAT_SITUATION_UPDATE" then bump(nil, unit) else bump(nil) end
end)
for i = 1, TA.slots do
  local w = CreateFrame("Frame")
  w:SetScript("OnEvent", function()
    local t = TA.tanks[i]
    if not t then return end
    local s = tankState(t.unit)
    if s == t.state then return end -- UNIT_HEALTH fires on every hit: only dying/reviving counts
    t.state = s
    bump("tank " .. t.unit .. " " .. s)
  end)
  TA.events[i] = w
end
local function rebuild(why)
  local list = findTanks()
  for i, w in ipairs(TA.events) do
    w:UnregisterAllEvents()
    if list[i] then
      list[i].state = tankState(list[i].unit)
      w:RegisterUnitEvent("UNIT_HEALTH", list[i].unit); w:RegisterUnitEvent("UNIT_CONNECTION", list[i].unit)
    end
  end
  watch:UnregisterAllEvents()
  if #list > 0 then for _, ev in ipairs(WATCH) do watch:RegisterEvent(ev) end end
  TA.tanks = list
  if debugLast then
    local parts = {}
    for _, t in ipairs(list) do parts[#parts + 1] = t.unit .. ":" .. t.state end
    trace(("aggro tanks %s n=%d %s"):format(tostring(why), #list, table.concat(parts, " ")))
  end
  bump(nil)
end
-- One tank against one enemy: "yes"|"no" (readable), or "secret" plus the secret isTanking.
-- desc: what was read, for /tl debug (values only when readable).
local function ask(t, u)
  if t.state ~= "alive" then return "no", nil, t.state end
  local st = UnitThreatSituation(t.unit, u)
  if not secret(st) then
    st = num(st)
    return (st == 2 or st == 3) and "yes" or "no", nil, "status=" .. tostring(st)
  end
  local tanking = UnitDetailedThreatSituation(t.unit, u)
  if secret(tanking) then return "secret", tanking, "status=secret detail=secret" end
  return tanking == true and "yes" or "no", nil, "status=secret detail=" .. tostring(tanking)
end
-- One row, only when its enemy, the stamps or the mode changed (draw runs every 150 ms).
-- Returns nothing; r.aggro = "tank"|"loose"|"secret"|"unknown"|false (no edge), r.aggroBy = tank unit
-- (readable) or false. Plain fields are never nil (false), so a missing value cannot hide behind a lookup.
local function paint(r, e, mode)
  local active = mode == "dd" and #TA.tanks > 0 and e and not e.idle
  local u = active and e.u or false
  local unitStamp = u and TA.unit[u] or 0
  if r.aggroUnit == u and r.aggroStamp == TA.stamp and r.aggroUnitStamp == unitStamp then return end
  r.aggroStamp, r.aggroUnitStamp = TA.stamp, unitStamp
  for _, t in ipairs(r.edgeTank) do t:Hide() end
  r.aggroUnit = u
  if not u then r.edge:Hide(); r.aggro, r.aggroBy = false, false; return end
  local result, by, parts, failed = "loose", nil, {}, false
  for k, t in ipairs(TA.tanks) do
    local answer, value, desc = ask(t, u)
    parts[#parts + 1] = t.unit .. ":" .. desc
    if answer == "yes" then result, by = "tank", t.unit; break end
    if answer == "secret" then
      local layer = r.edgeTank[k]
      if pcall(layer.SetAlphaFromBoolean, layer, value, 1, 0) then layer:Show(); result = "secret"
      else failed = true; parts[#parts + 1] = "failed" end
    end
  end
  if result == "tank" then for _, t in ipairs(r.edgeTank) do t:Hide() end end
  -- The client refused a secret answer and nothing else is known: no edge (no false orange).
  if result == "loose" and failed then result = "unknown" end
  local c = result == "tank" and GREEN or ORANGE
  r.edge:SetColorTexture(c[1], c[2], c[3], 1)
  if result == "unknown" then r.edge:Hide() else r.edge:Show() end
  r.aggro, r.aggroBy = result, by
  if debugLast then
    local line = ("%s %s -> %s"):format(u, table.concat(parts, " "), result)
    if r.aggroLogged ~= line then r.aggroLogged = line; trace(("aggro row%d %s"):format(r.index, line)) end
  end
end
-- Header phrase from the painted rows (no API calls). Readable facts only: "on you" and "on a
-- healer" come from the row's own colour key; totals only when no row is secret.
local function summary(mode)
  if mode ~= "dd" or #TA.tanks == 0 then return nil, "off" end
  local alive, offline = 0, 0
  for _, t in ipairs(TA.tanks) do
    if t.state == "alive" then alive = alive + 1 elseif t.state == "offline" then offline = offline + 1 end
  end
  local n, held, loose, hidden, me, healer = 0, 0, 0, 0, 0, 0
  for _, r in ipairs(allRows) do
    if r.enemy and r.aggro then
      n = n + 1
      if r.aggro == "tank" then held = held + 1 elseif r.aggro == "loose" then loose = loose + 1 else hidden = hidden + 1 end
      if r.ddKey == "danger" then me = me + 1 elseif r.aggro ~= "tank" and r.onHealer then healer = healer + 1 end
    end
  end
  local counts = ("rows=%d tank=%d loose=%d secret=%d me=%d healer=%d"):format(n, held, loose, hidden, me, healer)
  if alive == 0 then
    local word = offline == #TA.tanks and L.AGGRO_TANK_OFFLINE or L.AGGRO_TANK_DEAD
    return word, "notank " .. counts, TEXT.danger
  end
  if n == 0 then return nil, "empty" end
  if me > 0 then return L.AGGRO_ON_ME:format(me), "me " .. counts, TEXT.danger end
  if healer > 0 then return L.AGGRO_ON_HEALER:format(healer), "healer " .. counts, TEXT.healer end
  if hidden > 0 then return nil, "secret " .. counts end
  if loose > 0 then return L.AGGRO_LOOSE:format(loose), "loose " .. counts, TEXT.loose end
  return L.AGGRO_ALL, "all " .. counts, TEXT.all
end
local function logSummary(state)
  if not debugLast or TA.logged == state then return end
  TA.logged = state
  trace("aggro summary " .. state)
end
-- Edge width follows the font (layout); 3 at the default size.
local function place()
  local w = math.max(2, math.floor((layoutInfo.font or 10) * 0.3))
  for _, r in ipairs(allRows) do r.edge:SetWidth(w) end
end
-- /tl debug snapshot: the tanks and what the client says about threat secrecy.
local function secrecy()
  local first
  for _, r in ipairs(allRows) do if r.enemy and r.aggro and r.aggroUnit then first = r.aggroUnit; break end end
  for _, t in ipairs(TA.tanks) do
    local function q(fn) if not (first and C_Secrets and C_Secrets[fn]) then return "-" end
      local ok, v = pcall(C_Secrets[fn], t.unit, first); return ok and show(v) or "error" end
    trace(("aggro secrecy %s %s state=%s values=%s"):format(t.unit, tostring(first), q("ShouldUnitThreatStateBeSecret"),
      q("ShouldUnitThreatValuesBeSecret")))
  end
end
TA.bump, TA.rebuild, TA.paint, TA.summary, TA.log, TA.place, TA.secrecy = bump, rebuild, paint, summary, logSummary, place, secrecy
TA.TEXT = TEXT
TA.watch = watch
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
local BAND_TXT = {L.BAND_MELEE, L.BAND_CHARGE, L.BAND_30, L.BAND_FAR}
local BAND_ALPHA = {1.0, 0.9, 0.7, 0.4}

-- Threat status (0-3) of group unit g on enemy u, or nil if not on its threat table
-- or not readable (secret). Also: is g tanking it (readable true only)?
local function threat(g, u)
  local tanking, st, pct = UnitDetailedThreatSituation(g, u)
  local unavailable = secret(st) or secret(pct)
  st = num(st)
  if st == nil then
    local simple = UnitThreatSituation(g, u)
    unavailable = unavailable or secret(simple)
    st = num(simple)
  end
  if st ~= 0 and st ~= 1 and st ~= 2 and st ~= 3 then st = nil end
  return st, yes(tanking), num(pct), unavailable
end

-- One enemy: does it have a proven link to our group, who has it, what is my threat?
-- Links (readable values only): a group member is on its threat table; it targets a
-- group member; a group member in combat targets it. Distance and the enemy's own
-- combat state do not matter. Not linked: nil, or a grey idle row with /tl all.
-- Dungeon or raid instance ("party"/"raid"): no players outside your group fight there.
-- Not battlegrounds, arenas or scenarios.
local function groupInstance()
  if not IsInInstance then return false end
  local inside, kind = IsInInstance()
  kind = str(kind)
  return yes(inside) and (kind == "party" or kind == "raid")
end
-- 1.6.2: a hidden enemy also returns why (for /tl debug): "friendly", "dead", "nolink"
-- (readable values, no link) or "secret" (no link, but some proof was unreadable).
local function info(u, group)
  if not yes(UnitExists(u)) then return nil, "gone" end
  if not yes(UnitCanAttack("player", u)) then return nil, "friendly" end
  if yes(UnitIsDead(u)) then return nil, "dead" end
  local linked, holder, why = false, nil, nil
  local myst, mypct, closest
  local leadUnknown, unreadable = false, false
  for _, g in ipairs(group) do
    local st, tanking, pct, unavailable = threat(g, u)
    if unavailable then unreadable = true end
    if isPlayer(g) then
      myst, mypct = st, pct
    elseif pct then
      closest = math.max(closest or 0, pct)
    elseif unavailable or st ~= nil or tanking then
      leadUnknown = true
    end
    -- Some clients return status 0 even for units outside the threat table.
    if tanking or (st and st > 0) or (pct and pct > 0) then linked = true; why = why or "threat" end
    if not holder and (tanking or st == 2 or st == 3) then holder = g end
  end
  -- Its target is one of us: we have a link and know who it hits.
  local victim = memberOf(u .. "target", group)
  if victim then
    linked = true; why = why or "target"
    holder = holder or victim
  elseif yes(UnitExists(u .. "target")) and secret(UnitGUID(u .. "target")) then
    unreadable = true
  end
  -- A group member who is in combat targets it.
  if not linked then
    for _, g in ipairs(group) do
      if yes(UnitAffectingCombat(g)) and yes(UnitExists(g .. "target")) and same(g .. "target", u) then
        linked = true; why = "focus"; break
      end
    end
  end
  -- 1.6.3: in a dungeon or raid instance only your group fights its enemies, so an enemy in
  -- combat is linked to your group (FB-TSN0: party fighting, player not yet, threat, target
  -- GUIDs and names secret, nothing listed). UnitAffectingCombat and IsInInstance carry no
  -- secret flag in Forever 1.60.1 (UnitDocumentation.lua:614, InstanceDocumentation.lua:170).
  if not linked and groupInstance() and yes(UnitAffectingCombat(u)) then
    linked = true; why = "instance"
  end
  if not linked then
    if db and db.all == true then
      local r = UnitReaction and num(UnitReaction(u, "player"))
      if r and r <= 3 then return {u = u, idle = true, why = "idle"} end
    end
    return nil, unreadable and "secret" or "nolink"
  end
  -- My own state: from my threat status; if unreadable, from who it hits.
  local st = myst
  if st == nil and holder then st = isPlayer(holder) and 3 or 0 end
  return {u = u, st = st, pct = mypct, closest = not leadUnknown and closest or nil, holder = holder, why = why}
end

-- Am I a tank? Assigned group role, else specialization role (if the client has it), else
-- class and stance/form/aura. Unreadable (secret) values are skipped. Returns "tank" or "dd".
local TANK_FORMS = {WARRIOR = {[18] = true}, DRUID = {[5] = true, [8] = true}} -- Defensive Stance; Bear, Dire Bear
local TANK_AURAS = {PALADIN = 25780, DEATHKNIGHT = 48263}                      -- Righteous Fury; Frost/Blood Presence
local function roleMode(r)
  r = str(r)
  if r == "TANK" then return "tank" elseif r == "HEALER" or r == "DAMAGER" then return "dd" end
end
local function detectMode()
  local m = UnitGroupRolesAssigned and roleMode(UnitGroupRolesAssigned("player"))
  if m then return m end
  if GetSpecialization and GetSpecializationRole then
    local spec = num(GetSpecialization())
    m = spec and roleMode(GetSpecializationRole(spec))
    if m then return m end
  end
  local class = UnitClass and str(select(2, UnitClass("player")))
  local forms = class and TANK_FORMS[class]
  if forms then
    local form = GetShapeshiftFormID and num(GetShapeshiftFormID())
    return form and forms[form] and "tank" or "dd"
  end
  local aura = class and TANK_AURAS[class]
  if aura and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
    local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, aura)
    if ok and open(a) then return "tank" end
  end
  return "dd"
end
-- Mode in effect: the saved choice, or detected with "auto" (also when nothing is saved).
local function currentMode()
  local m = db and db.mode
  if m == "tank" or m == "dd" then return m end
  return detectMode()
end

-- Colour key of a row (see C).
-- Mode tank: red only if a group member (not me, not a tank) provably has it.
-- Mode dd: red only if I provably have it (my readable threat status, or it provably targets me);
-- yellow from my readable threat; green only for a group member with the role tank.
local function classify(e, mode)
  if e.idle then return "idle" end
  if mode == "dd" then
    if e.st == 2 or e.st == 3 or (e.holder and isPlayer(e.holder)) then return "danger" end
    if e.st == 1 or (e.pct and e.pct >= PULL_PCT) then return "pull" end
    local role = e.holder and memberRole(e.holder)
    if role then return role == "TANK" and "tankok" or "warn" end
    return "none"
  end
  if e.st == 2 then return "shaky" end
  if e.st == 3 or (e.holder and isPlayer(e.holder)) then return "mine" end
  if e.st == 1 then return "high" end
  local role = e.holder and memberRole(e.holder)
  if role then return role == "TANK" and "tank2" or "other" end
  return "none"
end
local function colorFor(e, mode) return C[classify(e, mode or currentMode())] end
-- Sort order. Tank: others' aggro (st 0) first, then high, shaky, mine, unknown, idle.
-- DD: me, about to pull, another member, a tank, unknown, idle.
local DD_RANK = {danger = 0, pull = 1, warn = 2, tankok = 3, none = 5, idle = 9}
local function rank(e, mode)
  if mode == "dd" then return DD_RANK[classify(e, mode)] end
  if e.idle then return 9 end
  if e.st then return e.st end
  return e.holder and 0 or 5
end
-- Legend for the header tooltip: colour key and text, per mode.
local LEGEND = {
  tank = {{"mine", "LEG_MINE"}, {"shaky", "LEG_SHAKY"}, {"high", "LEG_HIGH"}, {"tank2", "LEG_TANK2"},
    {"other", "LEG_OTHER"}, {"none", "LEG_NONE"}, {"idle", "LEG_IDLE"}},
  dd = {{"tankok", "LEG_TANKOK"}, {"pull", "LEG_PULL"}, {"warn", "LEG_WARN"}, {"danger", "LEG_DANGER"},
    {"none", "LEG_NONE"}, {"idle", "LEG_IDLE"}},
}

-- A full gauge means more room before the next aggro change. For tanks, use the
-- closest party challenger; for DD/healers, use the player's own scaled threat.
local function leadFor(e, mode, key)
  if key == "other" or key == "danger" then return "lost" end
  if e.idle then return "idle" end
  local pct
  if mode == "dd" then pct = e.pct
  elseif key == "mine" or key == "shaky" then pct = e.closest end
  if not pct or pct ~= pct then return "unknown" end
  local lead = 1 - math.max(0, math.min(100, pct)) / 100
  if lead >= 0.6 then return "strong", lead end
  if lead >= 0.25 then return "good", lead end
  return "weak", lead
end

-- Unknown lead: no word (1.6). The grey dash says it; the word "Unknown" stood where the
-- cast appears and was read as an unknown spell during plain melee.
local LEAD_LABEL = {
  strong = L.LEAD_STRONG, good = L.LEAD_GOOD, weak = L.LEAD_WEAK, lost = L.LEAD_LOST,
  unknown = "", idle = "",
}

local function paintLead(r, state, lead, c)
  local size = (lead and (4 + 8 * lead) or (state == "lost" and 12 or 6)) * r.markScale
  r.mark:SetSize(size, lead and size or 2 * r.markScale)
  r.mark:SetPoint("LEFT", r.bar, "LEFT", math.max(1, 10 - size / 2), r.textY)
  if lead then
    r.track:Show()
    -- Blend from dim amber to bright mint continuously. Keep the weakest mark visible.
    local red, green, blue = 1 - 0.60 * lead, 0.58 + 0.38 * lead, 0.22 + 0.51 * lead
    local alpha = 0.55 + 0.45 * lead
    r.mark:SetColorTexture(red, green, blue, alpha)
    r.lead:SetColorTexture(red, green, blue, alpha)
    r.lead:SetWidth(math.max(1, r.leadWidth * lead))
    r.lead:Show()
  else
    local mark = state == "lost" and c or C.none
    r.mark:SetColorTexture(mark[1], mark[2], mark[3], state == "lost" and 1 or 0.55)
    -- 1.6: no empty dark gauge without a value (players took it for the cast bar).
    r.lead:Hide(); r.track:Hide()
  end
end

-- Enemy casts. Forever 1.60.1 (UnitDocumentation.lua): UnitCastingInfo/UnitChannelInfo
-- and the UNIT_SPELLCAST_* events are SecretWhenUnitSpellCastRestricted, i.e. secret for
-- every unit except the player and the pet (single spells may be flagged never secret).
-- 1.6 rules (DESIGN.md, "Zauberleiste"):
-- * A cast is active only between a start event for that nameplate token
--   (UNIT_SPELLCAST_START, CHANNEL_START, EMPOWER_START) and its end event. A secret
--   return value alone never means "casting". Ends: a cast with STOP, SUCCEEDED, FAILED or
--   INTERRUPTED; a channel with CHANNEL_STOP, EMPOWER_STOP or INTERRUPTED (like Blizzard's
--   CastingBarFrame, which ignores STOP and FAILED for channels).
-- * Readable proof: isTradeskill (6th return of both APIs) is NeverSecret and never nil
--   while a cast runs. Only this readable value may start a cast without an event (a
--   nameplate appears mid-cast, /reload) or end one whose end event was missed.
-- * What: name, start and end go unmodified into setters documented as
--   SecretArguments = "AllowedWhenTainted" (FontString:SetText, StatusBar:SetMinMaxValues,
--   StatusBar:SetValue). Addon code never compares, computes or tests them.
-- * notInterruptible: readable true/false gives grey with a shield / yellow-orange, missing
--   gives neutral. A secret flag goes unmodified to Texture:SetVertexColorFromBoolean (fill)
--   and Frame:SetAlphaFromBoolean (shield): the client picks colour and shield.
-- * End: the bar keeps its last fill (red after an interrupt or failure), holds briefly
--   and fades out like Blizzard's FadeOutAnim (0.2 s delay, 0.3 s fade).
local CAST_START = {
  UNIT_SPELLCAST_START = "cast", UNIT_SPELLCAST_CHANNEL_START = "channel", UNIT_SPELLCAST_EMPOWER_START = "channel",
}
local CAST_END = { -- event -> {kind -> how it ended}
  UNIT_SPELLCAST_STOP = {cast = "done"}, UNIT_SPELLCAST_SUCCEEDED = {cast = "done"},
  UNIT_SPELLCAST_FAILED = {cast = "failed"},
  UNIT_SPELLCAST_INTERRUPTED = {cast = "interrupted", channel = "interrupted"},
  UNIT_SPELLCAST_CHANNEL_STOP = {channel = "done"}, UNIT_SPELLCAST_EMPOWER_STOP = {channel = "done"},
}
local FADE_HOLD, FADE_TIME = 0.2, 0.3
local casts = {} -- nameplate token -> {kind = "cast"|"channel", ended = time|nil, how = string|nil}

local function castInfo(unit, kind)
  if kind == "channel" then return pcall(UnitChannelInfo, unit) end
  return pcall(UnitCastingInfo, unit)
end
-- true: a cast/channel of this kind runs; false: provably none; nil: cannot tell.
local function castProof(unit, kind)
  local ok, _, _, _, _, _, tradeskill = castInfo(unit, kind)
  if not ok or secret(tradeskill) then return nil end
  return tradeskill ~= nil
end
local function startCast(unit, kind, why)
  casts[unit] = {kind = kind}
  if debugLast then trace(("cast start %s kind=%s by=%s"):format(unit, kind, why)) end
end
local function endCast(unit, how, why)
  local c = casts[unit]
  if not c or c.ended then return end
  c.ended, c.how = GetTime(), how
  if debugLast then trace(("cast end %s kind=%s how=%s by=%s"):format(unit, c.kind, how, why)) end
end
local function onCastEvent(unit, ev)
  local kind = CAST_START[ev]
  if kind then startCast(unit, kind, ev); return end
  local c = casts[unit]
  local how = c and CAST_END[ev] and CAST_END[ev][c.kind]
  if how then endCast(unit, how, ev) end
end
-- No event history for this token (nameplate added, reload): only the readable proof counts.
local function seedCast(unit, why)
  casts[unit] = nil
  if castProof(unit, "cast") then startCast(unit, "cast", why)
  elseif castProof(unit, "channel") then startCast(unit, "channel", why) end
end
local castWatch = {}
local function watchCasts(unit)
  local w = CreateFrame("Frame")
  for ev in pairs(CAST_START) do w:RegisterUnitEvent(ev, unit) end
  for ev in pairs(CAST_END) do w:RegisterUnitEvent(ev, unit) end
  w:SetScript("OnEvent", function(_, ev, ...)
    onCastEvent(unit, ev)
    if debugLast then
      local c = casts[unit]
      trace(("%s %s state=%s payload=%s"):format(ev, unit, c and (c.ended and "ended" or c.kind) or "none", dump(...)))
    end
  end)
  castWatch[unit] = w
end
for i = 1, 40 do watchCasts("nameplate" .. i) end

-- Progress bar: min/max are the cast's start and end, value is now. The bar fills as the
-- cast or channel runs. Readable or secret times both go straight to the StatusBar.
local function castTimes(startMs, endMs)
  if secret(startMs) or secret(endMs) then return true end
  local s, e = num(startMs), num(endMs)
  return s and e and e > s
end

-- /tl debug: what a row shows, logged when it changes (never the flag's value).
local function showState(r, state)
  if r.castShown == state then return end
  r.castShown = state
  if debugLast then trace(("cast show row=%d %s"):format(r.index, state)) end
end

local function hideCast(r, unit)
  r.cast:Hide(); r.castBar:Hide(); r.castShield:Hide()
  r.stage:Show()
  r.casting, r.castUnit, r.castTimed = false, nil, false
  showState(r, (unit or "-") .. " none")
end

-- Colour and shield. A secret flag is handed unmodified to the two boolean setters
-- (SecretArguments = "AllowedWhenTainted"); addon code never compares, stores or logs it.
-- Returns what the row shows, for /tl debug.
local function paintInterrupt(r, flag)
  if secret(flag) then
    local ok, err = pcall(r.castFill.SetVertexColorFromBoolean, r.castFill, flag, BLOCKED_RGBA, INTERRUPTIBLE_RGBA)
    if ok then ok, err = pcall(r.castShield.SetAlphaFromBoolean, r.castShield, flag, 1, 0) end
    if ok then r.castShield:Show(); return "colour=boolean shield=boolean" end
    if debugLast then trace("cast colour by boolean failed: " .. show(err)) end
    flag = nil -- fall back to neutral
  end
  local key = flag == true and "blocked" or flag == false and "interruptible" or "neutral"
  local c = CAST_COLOR[key]
  r.castProgress:SetStatusBarColor(c[1], c[2], c[3])
  if key == "blocked" then r.castShield:SetAlpha(1); r.castShield:Show() else r.castShield:Hide() end
  return "colour=" .. key .. " shield=" .. (key == "blocked" and "on" or "off")
end

-- Holds the last fill, then fades (Blizzard FadeOutAnim: 0.2 s delay, 0.3 s to alpha 0).
local function fadeCast(r, c)
  local t = GetTime() - c.ended
  local alpha = t <= FADE_HOLD and 1 or math.max(0, 1 - (t - FADE_HOLD) / FADE_TIME)
  r.cast:SetAlpha(alpha); r.castBar:SetAlpha(alpha)
end

local function paintCast(r, unit)
  local c = unit and casts[unit]
  if c and c.ended and GetTime() - c.ended >= FADE_HOLD + FADE_TIME then casts[unit] = nil; c = nil end
  -- Missed end event: the readable proof says nothing runs any more.
  if c and not c.ended and castProof(unit, c.kind) == false then endCast(unit, "gone", "api") end
  -- A fading cast only fades on the row that showed it (no stale bar after a row swap).
  if not c or (c.ended and r.castUnit ~= unit) then hideCast(r, unit); return end
  if c.ended then
    if (c.how == "interrupted" or c.how == "failed") and not r.castRed then
      local red = CAST_COLOR.interrupted
      r.castProgress:SetStatusBarColor(red[1], red[2], red[3])
      r.castShield:Hide()
      r.castRed = true
    end
    r.castTimed = false
    fadeCast(r, c)
    showState(r, ("%s fade how=%s"):format(unit, c.how))
    return
  end
  local ok, name, startMs, endMs, flag, _
  if c.kind == "cast" then
    ok, name, _, _, startMs, endMs, _, _, flag = castInfo(unit, "cast")
  else
    ok, name, _, _, startMs, endMs, _, flag = castInfo(unit, "channel")
  end
  if not ok then hideCast(r, unit); return end -- e.g. a token the client restricts
  r.casting, r.castUnit, r.castRed = true, unit, false
  r.stage:Hide(); r.cast:Show(); r.castBar:Show()
  r.cast:SetAlpha(1); r.castBar:SetAlpha(1)
  local label = secret(name) and "secret" or str(name) and "text" or "unknown"
  setName(r.castName, label == "unknown" and L.CAST_UNKNOWN or name, r.castNameWidth)
  local times = castTimes(startMs, endMs)
  if times then
    r.castProgress:SetMinMaxValues(startMs, endMs)
    r.castProgress:SetValue(GetTime() * 1000)
  else
    r.castProgress:SetMinMaxValues(0, 1); r.castProgress:SetValue(0)
  end
  r.castTimed = times and true or false
  local look = paintInterrupt(r, flag)
  showState(r, ("%s active kind=%s name=%s times=%s %s"):format(unit, c.kind, label,
    times and (secret(startMs) and "secret" or "readable") or "none", look))
end

-- Every frame: the fill grows smoothly and an ended cast fades (draw runs every 150 ms).
local function animateCasts(list)
  local now = GetTime() * 1000
  for _, r in ipairs(list) do
    local c = r.castUnit and casts[r.castUnit]
    if c then
      if c.ended then fadeCast(r, c)
      elseif r.castTimed then r.castProgress:SetValue(now) end
    end
  end
end

local function paint(r, e, mode)
  paintCast(r, e and e.u)
  TG.paint(r, e and e.u) -- 1.9: group targets, only on change
  TA.paint(r, e, mode) -- 1.10: tank aggro edge (DD/healer mode), only on change
  r.ddKey, r.onHealer = false, false
  if not e then r:SetAlpha(0); r.hl:Hide(); r.heal:Hide(); return end
  local key = classify(e, mode)
  r.ddKey = key
  local c = C[key]
  r.bar:SetMinMaxValues(0, UnitHealthMax(e.u)); r.bar:SetValue(UnitHealth(e.u))
  -- Mode dd, I have aggro: pulse the health bar.
  local k = key == "danger" and (0.6 + 0.3 * math.abs(math.sin(GetTime() * 5))) or 0.55
  r.bar:SetStatusBarColor(c[1] * k, c[2] * k, c[3] * k, 0.9)
  local state, lead = leadFor(e, mode, key)
  paintLead(r, state, lead, c)
  r.stage:SetText(r.showStage and (mode == "dd" and state == "lost" and L.LEAD_PULLED or LEAD_LABEL[state]) or "")
  -- Is it attacking a healer in the group? Then blink the border.
  local victim = e.holder
  r.onHealer = victim and memberRole(victim) == "HEALER" or false
  if r.onHealer then
    r.heal:Show(); r.heal:SetAlpha(0.45 + 0.55 * math.abs(math.sin(GetTime() * 4)))
  else r.heal:Hide() end
  -- Who is it attacking? Group member from threat data, else its current target (not you).
  local target
  if e.holder and not isPlayer(e.holder) then target = UnitName(e.holder)
  elseif not e.holder and yes(UnitExists(e.u .. "target")) then target = UnitName(e.u .. "target") end
  paintNames(r, UnitName(e.u), target)
  if yes(UnitExists("target")) and same(e.u, "target") then r.hl:Show() else r.hl:Hide() end
  local band = rangeBand(e.u)
  r.dist:SetText(r.showDist and band and BAND_TXT[band] or "")
  r:SetAlpha(state ~= "lost" and band and BAND_ALPHA[band] or 1)
end

local function modeLabel()
  local m = currentMode()
  local name = m == "tank" and L.MODE_TANK or L.MODE_DD
  if db and db.mode ~= "tank" and db.mode ~= "dd" then return L.MODE_AUTO_FMT:format(name) end
  return name
end

-- 1.6.2: one row's error must not stop the others (the list stayed empty when the first
-- row failed before it was made visible). The enemy stays visible with what was painted.
local function safePaint(r, e, mode)
  r.enemy = e ~= nil -- 1.7: row tooltip only over a shown enemy
  local ok, err = pcall(paint, r, e, mode)
  if ok then return end
  reportError("row", err)
  pcall(r.SetAlpha, r, e and 1 or 0)
end

-- /tl debug: how many nameplates exist, how many are listed and why the others are not.
local listState = "list none"
local HIDDEN_WHY = {"nolink", "secret", "friendly", "dead"}
-- Per nameplate, for /tl debug: listed with link and colour (e.g. "threat:mine", "idle"),
-- or why it is hidden. Logged with the unit's line whenever it changes.
local unitWhy = {}

local assigned = {}  -- row -> unit (nameplateN), reassigned only out of combat
-- 1.7: the row the "next entry" key picks now (same rule as STEP_SNIPPET, readable values).
local function nextRow()
  local n = num(keyNext:GetAttribute("tl-index")) or 0
  for _ = 1, CLICK_ROWS do
    n = n % CLICK_ROWS + 1
    local u = assigned[n]
    if u and yes(UnitExists(u)) and not yes(UnitIsDead(u)) then return n end
  end
end
-- Numbers: grey on every clickable row, yellow on the next one if a "next" key is bound.
-- Rows that cannot be clicked keep their dash, take mouse motion for the tooltip, and a
-- footer line says why.
local function paintKeys(extraCount)
  local nextIdx = keys.next and nextRow()
  for i = 1, CLICK_ROWS do
    local key = rows[i].key
    if i == nextIdx then key:SetTextColor(1, 0.82, 0) else key:SetTextColor(0.6, 0.6, 0.6) end
  end
  for i = 1, EXTRA_ROWS do
    local r = extras[i]
    if r.motion ~= r.enemy then r.motion = r.enemy; r:SetMouseMotionEnabled(r.enemy) end
  end
  if extraCount > 0 then
    lockHint:SetText(InCombatLockdown() and L.LOCK_COMBAT or L.LOCK_FULL); lockHint:Show()
  else
    lockHint:Hide()
  end
end
local function draw()
  local mode = currentMode()
  modeText:SetText(modeLabel())
  local group, found = groupUnits(), {}
  TG.refresh() -- 1.9: member states, only after an event
  local hidden, total = {nolink = 0, secret = 0, friendly = 0, dead = 0}, 0
  for i = 1, 40 do
    local e, why = info("nameplate" .. i, group)
    if e then e.idx = i; found[#found + 1] = e end
    unitWhy["nameplate" .. i] = e and (e.idle and "idle" or tostring(e.why) .. ":" .. classify(e, mode)) or why
    if e or why ~= "gone" then total = total + 1 end
    if not e and hidden[why] then hidden[why] = hidden[why] + 1 end
  end
  local parts = {("list total=%d shown=%d"):format(total, #found)}
  for _, k in ipairs(HIDDEN_WHY) do parts[#parts + 1] = k .. "=" .. hidden[k] end
  listState = table.concat(parts, " ")
  if debugLast and debugLast.list ~= listState then debugLast.list = listState; trace(listState) end
  if #found == 0 then
    hint:SetText(db and db.all == true and L.HINT_EMPTY_ALL or L.HINT_EMPTY); hint:Show()
  else
    hint:Hide()
  end
  for _, e in ipairs(found) do e.rank = rank(e, mode) end
  table.sort(found, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.idx < b.idx end)
  local byUnit = {}
  for _, e in ipairs(found) do byUnit[e.u] = e end
  if not InCombatLockdown() then
    for i = 1, CLICK_ROWS do
      local e = found[i]
      local u = e and e.u or nil
      if assigned[i] ~= u then assigned[i] = u; rows[i]:SetAttribute("unit", u) end
      -- An empty row is invisible (alpha 0) but would still take clicks, e.g. on the size
      -- grip or the world below the list. Only rows with an enemy take the mouse.
      if rows[i].mouseOn ~= (u ~= nil) then rows[i].mouseOn = u ~= nil; rows[i]:EnableMouse(u ~= nil) end
    end
    -- 1.7: out of combat "next entry" continues below the current target (Tab, clicks on
    -- nameplates). In combat only clicks and keys on rows move it (secure snippet).
    local targeted = yes(UnitExists("target"))
    for i = 1, CLICK_ROWS do
      if targeted and assigned[i] and same(assigned[i], "target") then
        if num(keyNext:GetAttribute("tl-index")) ~= i then keyNext:SetAttribute("tl-index", i) end
        break
      end
    end
  end
  local used, lastRow = {}, 0
  for i = 1, CLICK_ROWS do
    local e = assigned[i] and byUnit[assigned[i]]
    safePaint(rows[i], e, mode); if e then used[e.u] = true; lastRow = i end
  end
  local k = 0
  for _, e in ipairs(found) do
    if not used[e.u] and k < EXTRA_ROWS then
      k = k + 1
      extras[k]:SetPoint("TOPLEFT", 4, -HEADER_H - (lastRow + k - 1) * pitch)
      safePaint(extras[k], e, mode)
      used[e.u] = true
    end
  end
  for i = k + 1, EXTRA_ROWS do safePaint(extras[i], nil) end
  paintKeys(k)
  occupied = lastRow + k
  showHealers(mode) -- 1.8: healer mana strip in tank mode
  TG.log() -- 1.9: /tl debug, member -> row on change
  updatePanel()
  -- 1.10: DD/healer mode with a tank: the title says whether the tank holds the enemies.
  local phrase, why, colour = TA.summary(mode)
  TA.log(why)
  if phrase then
    title:SetText(phrase); title:SetTextColor(colour[1], colour[2], colour[3])
  else
    title:SetText(#found > 0 and L.TITLE_N:format(#found) or L.TITLE); title:SetTextColor(1, 0.82, 0) -- GameFontNormalSmall
  end
  return used
end

-- /tl debug: raw API answers per unit (every return value, secrets only as "secret"),
-- logged on change, next to TankList's own cast state for that unit.
local function debugCast(unit, listed)
  local c = casts[unit]
  local state = ("listed=%s why=%s state=%s cast[%s] channel[%s]"):format(show(listed), tostring(unitWhy[unit]),
    c and (c.ended and "ended " .. c.how or c.kind) or "none",
    dump(pcall(UnitCastingInfo, unit)), dump(pcall(UnitChannelInfo, unit)))
  if debugLast[unit] ~= state then
    debugLast[unit] = state
    trace(unit .. " " .. state)
  end
end
local function debugCasts(listed)
  for i = 1, 40 do
    local unit = "nameplate" .. i
    if yes(UnitExists(unit)) then
      debugCast(unit, listed and listed[unit] == true)
    elseif debugLast[unit] then
      debugLast[unit] = nil
      trace(unit .. " missing")
    end
  end
end

local acc = 0
f:SetScript("OnUpdate", function(_, dt)
  -- 1.6.2: the per-frame cast animation is protected too; an error there used to stop
  -- the whole OnUpdate (and with it every draw) without any message.
  local okCast, castErr = pcall(animateCasts, allRows)
  if not okCast then reportError("cast", castErr) end
  acc = acc + dt; if acc < 0.15 then return end; acc = 0
  local ok, result = pcall(draw)
  if not ok then reportError("draw", result) end
  if debugLast then
    local okDebug, debugErr = pcall(debugCasts, ok and result or nil)
    if not okDebug then reportError("debug", debugErr) end
  end
end)

-- Switching the mode only changes colours and order, so it also works in combat.
local MODES = {"auto", "tank", "dd"}
local function setMode(m)
  db.mode = m
  print(L.MODE_SET:format(modeLabel()))
  if GameTooltip and GameTooltip:IsOwned(modeBtn) then modeBtn:GetScript("OnEnter")(modeBtn)
  elseif GameTooltip and GameTooltip:IsOwned(header) then header:GetScript("OnEnter")(header) end
end
local function showLegend(owner)
  GameTooltip:SetOwner(owner, "ANCHOR_TOP")
  GameTooltip:AddLine(L.LEGEND_TITLE:format(modeLabel()))
  GameTooltip:AddLine(currentMode() == "tank" and L.LEAD_TANK or L.LEAD_DD, 1, 1, 1, true)
  GameTooltip:AddLine(L.CAST_LEGEND, 1, 1, 1, true)
  GameTooltip:AddLine(L.KEYS_LEGEND, 1, 1, 1, true)
  if currentMode() == "tank" then GameTooltip:AddLine(L.MANA_LEGEND, 1, 1, 1, true) end
  if #TG.members > 0 then GameTooltip:AddLine(L.TARGETS_LEGEND, 1, 1, 1, true) end
  if currentMode() == "dd" and #TA.tanks > 0 then GameTooltip:AddLine(L.AGGRO_LEGEND, 1, 1, 1, true) end
  for _, it in ipairs(LEGEND[currentMode()]) do
    local c = C[it[1]]; GameTooltip:AddLine(L[it[2]], c[1], c[2], c[3], true)
  end
  GameTooltip:AddLine(L.LEGEND_HINT, 0.7, 0.7, 0.7, true)
  GameTooltip:Show()
end
local function hideLegend() if GameTooltip then GameTooltip:Hide() end end
local function onClick(self, button)
  if not db then return end
  if button == "RightButton" and MenuUtil and MenuUtil.CreateContextMenu then
    MenuUtil.CreateContextMenu(self, function(_, root)
      root:CreateTitle(L.MENU_TITLE)
      for _, m in ipairs(MODES) do
        root:CreateRadio(L["MENU_" .. m:upper()], function() return (db.mode or "auto") == m end, function() setMode(m) end)
      end
    end)
    return
  end
  -- Left click (or right click without the menu API): next mode auto -> tank -> dd -> auto.
  local cur = db.mode or "auto"
  for i, m in ipairs(MODES) do if m == cur then setMode(MODES[i % #MODES + 1]); return end end
  setMode("auto")
end
for _, b in ipairs({header, modeBtn}) do
  b:SetScript("OnEnter", showLegend); b:SetScript("OnLeave", hideLegend); b:SetScript("OnClick", onClick)
end

if TankList_TEST then TankList_TEST.info, TankList_TEST.colorFor, TankList_TEST.C, TankList_TEST.rank = info, colorFor, C, rank
  TankList_TEST.classify, TankList_TEST.detectMode, TankList_TEST.currentMode, TankList_TEST.LEGEND = classify, detectMode, currentMode, LEGEND
  TankList_TEST.leadFor, TankList_TEST.groupUnits = leadFor, groupUnits
  TankList_TEST.window, TankList_TEST.grip, TankList_TEST.rows = f, grip, rows
  TankList_TEST.casts, TankList_TEST.castWatch = casts, castWatch
  TankList_TEST.panel, TankList_TEST.draw = panel, draw
  TankList_TEST.paintNames = paintNames
  TankList_TEST.allRows, TankList_TEST.CAST_COLOR, TankList_TEST.layoutInfo = allRows, CAST_COLOR, layoutInfo
  TankList_TEST.title, TankList_TEST.modeText, TankList_TEST.hint = title, modeText, hint
  TankList_TEST.slash = function(msg) SlashCmdList.TANKLIST(msg) end
  TankList_TEST.keyNext, TankList_TEST.keyPrev, TankList_TEST.extras = keyNext, keyPrev, extras
  TankList_TEST.lockHint, TankList_TEST.keys, TankList_TEST.readKeys = lockHint, keys, readKeys
  TankList_TEST.healStrip, TankList_TEST.healCells = healStrip, healCells
  TankList_TEST.healers = function() return healers, healShown, healLines end
  TankList_TEST.findHealers, TankList_TEST.LOW_MANA = findHealers, LOW_MANA
  TankList_TEST.targets = function() return TG.members, TG.stamp, TG.pre end
  TankList_TEST.targetEvents, TankList_TEST.rowTip = TG.events, rowTip
  TankList_TEST.showLegend = showLegend
  TankList_TEST.aggro = TA
  TankList_TEST.setdb = function(t) db = t end end
f:RegisterEvent("ADDON_LOADED"); f:RegisterEvent("SPELLS_CHANGED")
f:RegisterEvent("PLAYER_REGEN_DISABLED"); f:RegisterEvent("PLAYER_REGEN_ENABLED")
f:RegisterEvent("NAME_PLATE_UNIT_ADDED"); f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
f:RegisterEvent("PLAYER_ENTERING_WORLD"); f:RegisterEvent("UPDATE_BINDINGS")
f:RegisterEvent("GROUP_ROSTER_UPDATE"); f:RegisterEvent("PLAYER_ROLES_ASSIGNED") -- 1.8: healers
local function seedAll(why)
  for i = 1, 40 do seedCast("nameplate" .. i, why) end
end
f:SetScript("OnEvent", function(_, ev, name)
  if ev == "NAME_PLATE_UNIT_ADDED" or ev == "NAME_PLATE_UNIT_REMOVED" then
    -- The token is documented without secret restrictions; check anyway.
    local unit = not secret(name) and type(name) == "string" and castWatch[name] and name
    if not unit then seedAll(ev)
    elseif ev == "NAME_PLATE_UNIT_ADDED" then seedCast(unit, ev)
    else
      -- The token now belongs to no enemy (or soon another one): forget at once, no fade.
      casts[unit] = nil
    end
    TG.bump(ev, true) -- 1.9: a member's target may have got (or lost) its nameplate (logged below)
    if unit then TA.bump(nil, unit) else TA.bump(nil) end -- 1.10: the token may now name another enemy
    if debugLast then
      local c = unit and casts[unit]
      trace(("%s %s state=%s"):format(ev, show(name), c and c.kind or "none"))
    end
    return
  end
  if ev == "GROUP_ROSTER_UPDATE" or ev == "PLAYER_ROLES_ASSIGNED" then
    rebuildHealers(ev, currentMode()); TG.rebuild(ev); TA.rebuild(ev); return
  end
  if ev == "PLAYER_ENTERING_WORLD" then seedAll(ev); rebuildHealers(ev, currentMode()); TG.rebuild(ev); TA.rebuild(ev); return end
  if ev == "SPELLS_CHANGED" then known = nil; return end
  if ev == "UPDATE_BINDINGS" then readKeys(); return end
  if ev == "PLAYER_REGEN_DISABLED" or ev == "PLAYER_REGEN_ENABLED" then
    TG.bump(ev) -- 1.9: restrictions may change with combat
    TA.bump(ev) -- 1.10: likewise for threat
    if db then
      if ev == "PLAYER_REGEN_DISABLED" then
        -- Still before the lockdown: protected sizing/moving calls are allowed here.
        finishResize()
        if moving then f:GetScript("OnDragStop")(f) end
      end
      updateGrip(ev == "PLAYER_REGEN_DISABLED")
      if ev == "PLAYER_REGEN_ENABLED" and TG.pendingLayout then TG.pendingLayout = nil; TG.relayout() end
    end
    return
  end
  if name ~= "TankList" then return end
  TankListDB = TankListDB or {}; db = TankListDB
  if db.all ~= true then db.all = false end -- default: only enemies linked to your group
  if db.mode ~= "tank" and db.mode ~= "dd" then db.mode = "auto" end
  f:ClearAllPoints()
  if db.pos then f:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
  else f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 80) end
  f:SetScale(db.scale or 1)
  TG.relayout()
  updateGrip()
  readKeys()
  rebuildHealers(ev, currentMode())
  TG.rebuild(ev)
  TA.rebuild(ev)
end)

SLASH_TANKLIST1 = "/tl"
SlashCmdList.TANKLIST = function(msg)
  local cmd, arg = msg:match("^(%S*)%s*(.*)$")
  if InCombatLockdown() and (cmd == "reset" or cmd == "scale") then print(L.COMBAT_LOCKED); return end
  if cmd == "lock" then
    db.locked = true
    if moving then f:GetScript("OnDragStop")(f) end
    updateGrip(); print(L.LOCKED)
  elseif cmd == "unlock" then db.locked = false; updateGrip(); print(L.UNLOCKED)
  elseif cmd == "reset" then db.pos = nil; f:ClearAllPoints(); f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 80)
  elseif cmd == "scale" and tonumber(arg) then db.scale = math.max(0.5, math.min(2, tonumber(arg))); f:SetScale(db.scale)
  elseif cmd == "all" then db.all = not db.all; print(L.IDLE:format(db.all and L.ON or L.OFF))
  elseif cmd == "mode" then
    local a = arg:lower():gsub("%s+$", "")
    local m = ({tank = "tank", dd = "dd", dps = "dd", heal = "dd", healer = "dd", heiler = "dd", auto = "auto"})[a]
    if m then setMode(m) else print(L.MODE_SET:format(modeLabel())); print(L.MODE_HELP) end
  elseif cmd == "debug" and arg == "off" then
    trace("debug off")
    debugLast = nil
    print(L.DEBUG_OFF)
  elseif cmd == "debug" and arg ~= "threat" then
    if not debugLast then
      db.debugLog = {entries = {}, next = 1, size = LOG_SIZE}
      debugLast = {}
      local version, build, _, interface
      if GetBuildInfo then version, build, _, interface = GetBuildInfo() end
      local addonVersion = C_AddOns and C_AddOns.GetAddOnMetadata("TankList", "Version")
      trace(("addon=%s client=%s build=%s interface=%s"):format(show(addonVersion), show(version), show(build), show(interface)))
    end
    -- 1.6.2: the snapshot always names the list state and the last error.
    local state = resizeState() .. " " .. listState .. " instance=" .. show(groupInstance()) .. " lastError=" .. show(lastErr)
    -- 1.8: healer strip; the per-healer lines follow on their next change (logged afresh now).
    state = state .. (" healers=%d shown=%s"):format(#healers, tostring(healShown == true))
    healLog = {}
    for i = 1, #healers do safePaintHealer(i) end
    -- 1.9: group targets; the assignment line follows on the next draw (logged afresh now).
    state = state .. (" targets=%d"):format(#TG.members)
    TG.logged, TG.dirty = nil, true
    -- 1.10: tank aggro; row decisions and the header line follow on their next change (logged afresh).
    local tankList = {}
    for _, t in ipairs(TA.tanks) do tankList[#tankList + 1] = t.unit .. ":" .. t.state end
    state = state .. (" tanks=%d%s"):format(#TA.tanks, #tankList > 0 and "(" .. table.concat(tankList, ",") .. ")" or "")
    TA.logged = nil
    for _, r in ipairs(allRows) do r.aggroLogged, r.aggroStamp = false, -1 end
    trace("snapshot " .. state)
    TG.secrecy()
    TA.secrecy()
    print(L.DEBUG_ON)
    print(state)
  elseif cmd == "debug" then
    local n = 0
    for i = 1, 40 do
      local u = "nameplate" .. i
      if yes(UnitExists(u)) then
        n = n + 1
        local _, st = UnitDetailedThreatSituation("player", u)
        local e = info(u, groupUnits())
        local cname = e and classify(e, currentMode()) or "hidden"
        print(string.format("[%s] %s attackable=%s combat=%s st=%s target=%s guid=%s -> %s (%s, holder=%s)", currentMode(), u,
          show(UnitCanAttack("player", u)), show(UnitAffectingCombat(u)), show(st),
          yes(UnitExists(u .. "target")) and show(UnitName(u .. "target")) or "no", show(UnitGUID(u .. "target")),
          cname, e and tostring(e.why) or "-", e and tostring(e.holder) or "-"))
        for _, g in ipairs(groupUnits()) do
          if g ~= "player" then
            local _, gs = UnitDetailedThreatSituation(g, u)
            local gs2 = UnitThreatSituation(g, u)
            print("   " .. g .. " detail=" .. show(gs) .. " simple=" .. show(gs2) .. " guid=" .. show(UnitGUID(g))) -- locale: ignore (raw API values)
          end
        end
      end
    end
    print(L.DEBUG_SUMMARY:format(n, tostring(lastErr)))
  else print(L.HELP) end
end
