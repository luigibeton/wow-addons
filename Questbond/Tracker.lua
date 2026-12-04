-- Tracker: a small, always visible list in the style of the quest tracker. It shows the
-- quests of the CURRENT zone that all other group members (with a known state) have
-- completed and I have not; with Questie only those I can do now. Optional: "at least one
-- has it". Movable (position saved), lockable, collapsible, right-click menu, /qb tracker.
-- Never rebuilt in combat: changes wait for PLAYER_REGEN_ENABLED.
local _, ns = ...
local Core, Q, L = ns.Core, ns.Quests, ns.L
local T = {}
ns.Tracker = T

local WIDTH, HEADER_H, ROW_H, MAX_ROWS = 250, 18, 15, 12
local frame, header, title, toggle, rows, more, syncBtn
local timer, dirty
local last = {list = {}, status = "OFF"}
local setCache = {}                -- char -> {h=, set=} decoded quest sets

local function cfg() return ns.db.tracker end
local function inCombat() return InCombatLockdown and InCombatLockdown() or false end

function T.Defaults(db)
  db.tracker = db.tracker or {}
  local c = db.tracker
  if c.shown == nil then c.shown = true end
  if c.mode ~= "any" then c.mode = "all" end
  return c
end

-------------------------------------------------------------------------------------------
-- Selection
-------------------------------------------------------------------------------------------
local function questSet(char)
  local st = ns.db.chars[char]
  if not st or not st.v or not st.q then return nil end
  local c = setCache[char]
  if not c or c.h ~= st.h then
    c = {h = st.h, set = Core.Decode(st.q) or {}}
    setCache[char] = c
  end
  return c.set
end

-- Computes what the tracker shows. status: nil (list valid), "NEED_QUESTIE", "LOADING",
-- "NO_ZONE", "NO_FRIENDS".
function T.Compute()
  local r = {list = {}, dropped = 0, others = 0}
  if not Q.HasQuestie() then r.status = "NEED_QUESTIE"; r.zone = Q.CurrentZoneName(nil); return r end
  local idx = Q.ZoneIndex()
  if not idx then
    Q.BuildZoneIndex(function() T.Refresh() end)
    r.status = "LOADING"; r.zone = Q.CurrentZoneName(nil)
    return r
  end
  local area = Q.CurrentArea()
  r.area, r.zone = area, Q.CurrentZoneName(area)
  if not area then r.status = "NO_ZONE"; return r end
  local others = {}
  for char in pairs(ns.Members()) do
    if char ~= ns.me then
      local set = questSet(char)
      if set then others[#others + 1] = {char = char, quests = set} end
    end
  end
  table.sort(others, function(a, b) return a.char < b.char end)
  r.others = #others
  if #others == 0 then r.status = "NO_FRIENDS"; return r end
  local facts = Q.PlayerFacts()
  local me = {quests = Q.CompletedSet(), lvl = facts.lvl, race = facts.race, class = facts.class}
  r.log = Q.LogSet()
  r.list, r.dropped = Core.ZoneCatchUp(me, others, idx[area] or {}, Q.Info,
    {mode = cfg().mode, keep = Q.Obtainable})
  return r
end

function T.Last() return last end

-------------------------------------------------------------------------------------------
-- Frame
-------------------------------------------------------------------------------------------
local function savePosition()
  local p, _, rp, x, y = frame:GetPoint()
  if type(x) == "number" and type(y) == "number" then
    cfg().pos = {p = p, rp = rp, x = math.floor(x + 0.5), y = math.floor(y + 0.5)}
  end
end

local function place()
  local pos = cfg().pos
  frame:ClearAllPoints()
  if pos then frame:SetPoint(pos.p or "TOPRIGHT", UIParent, pos.rp or "TOPRIGHT", pos.x or 0, pos.y or 0)
  else frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -260, -240) end
end

local function difficultyHex(lvl)
  local c = lvl and lvl > 0 and GetQuestDifficultyColor and GetQuestDifficultyColor(lvl)
  if type(c) == "table" and c.r then return string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) end
  return "ffd0d0d0"
end

local function whenText(char, id)
  local w, exact = Core.WhenAdded(ns.db.chars[char], id)
  if not w or w == 0 then return "" end
  return (exact and L.TR_DONE_BY or L.TR_DONE_BEFORE):format(date("%d.%m. %H:%M", w))
end

local function rowEnter(row)
  if not row.entry or not GameTooltip then return end
  local e = row.entry
  GameTooltip:SetOwner(row, "ANCHOR_LEFT")
  GameTooltip:AddLine(Q.Name(e.id) or ("#" .. e.id), 1, 0.82, 0)
  if e.lvl and e.lvl > 0 then GameTooltip:AddLine(L.TR_LEVEL:format(e.lvl), 0.8, 0.8, 0.8) end
  GameTooltip:AddLine(L.TR_HAVE, 0.6, 0.8, 1)
  for _, char in ipairs(e.holders) do
    GameTooltip:AddDoubleLine(Core.ShortName(char, ns.realm), whenText(char, e.id), 1, 1, 1, 0.7, 0.7, 0.7)
  end
  if last.log and last.log[e.id] then GameTooltip:AddLine(L.TR_IN_LOG, 0.5, 1, 0.5) end
  if Q.HasQuestie() then GameTooltip:AddLine(L.TR_CLICK, 0.5, 0.5, 0.5) end
  GameTooltip:Show()
end

local function rowLeave() if GameTooltip then GameTooltip:Hide() end end

function T.Menu(owner)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then ns.Print(L.TR_HELP); return end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    root:CreateTitle("Questbond")
    root:CreateCheckbox(L.TR_LOCK, function() return cfg().locked end, function() cfg().locked = not cfg().locked end)
    root:CreateCheckbox(L.TR_COLLAPSE, function() return cfg().collapsed end, function() T.SetCollapsed(not cfg().collapsed) end)
    root:CreateRadio(L.TR_MODE_ALL, function() return cfg().mode == "all" end, function() T.SetMode("all") end)
    root:CreateRadio(L.TR_MODE_ANY, function() return cfg().mode == "any" end, function() T.SetMode("any") end)
    root:CreateCheckbox(L.TR_HIDE_EMPTY, function() return cfg().hideEmpty end, function() cfg().hideEmpty = not cfg().hideEmpty; T.Refresh() end)
    root:CreateButton(L.TR_HIDE, function() T.SetShown(false) end)
  end)
end

local function startMove() if not cfg().locked then frame:StartMoving() end end
local function stopMove() frame:StopMovingOrSizing(); savePosition() end

local function build()
  frame = CreateFrame("Frame", "QuestbondTracker", UIParent)
  frame:SetSize(WIDTH, HEADER_H)
  frame:SetFrameStrata("LOW")
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  place()

  header = CreateFrame("Button", nil, frame)
  header:SetPoint("TOPLEFT"); header:SetPoint("TOPRIGHT")
  header:SetHeight(HEADER_H)
  header:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  header:RegisterForDrag("LeftButton")
  header:SetScript("OnDragStart", startMove)
  header:SetScript("OnDragStop", stopMove)
  header:SetScript("OnClick", function(self, button)
    if button == "RightButton" then T.Menu(self) else T.SetCollapsed(not cfg().collapsed) end
  end)
  toggle = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  toggle:SetPoint("LEFT", 0, 0)
  title = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("LEFT", 14, 0); title:SetPoint("RIGHT", -18, 0)
  title:SetJustifyH("LEFT"); title:SetWordWrap(false)

  -- "Sync now" (reload outside combat, see ns.SyncNow); also works while the frame is locked.
  syncBtn = CreateFrame("Button", nil, header)
  syncBtn:SetSize(14, 14); syncBtn:SetPoint("RIGHT", 0, 0)
  syncBtn:SetNormalTexture("Interface\\Buttons\\UI-RefreshButton")
  syncBtn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  syncBtn:SetScript("OnClick", function() ns.SyncNow() end)
  syncBtn:SetScript("OnEnter", function(b) if ns.UI and ns.UI.SyncTooltip then ns.UI.SyncTooltip(b, "ANCHOR_LEFT") end end)
  syncBtn:SetScript("OnLeave", rowLeave)

  rows = {}
  for i = 1, MAX_ROWS + 1 do
    local r = CreateFrame("Button", nil, frame)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", 14, -HEADER_H - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:RegisterForDrag("LeftButton")
    r:SetScript("OnDragStart", startMove)
    r:SetScript("OnDragStop", stopMove)
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT"); r.text:SetPoint("RIGHT")
    r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
    r:SetScript("OnEnter", rowEnter)
    r:SetScript("OnLeave", rowLeave)
    r:SetScript("OnClick", function(self, button)
      if button == "RightButton" then T.Menu(self); return end
      if self.entry and not inCombat() then Q.OpenInQuestie(last.area) end
    end)
    r:Hide()
    rows[i] = r
  end
end

local STATUS_TEXT = {NEED_QUESTIE = "TR_NEED_QUESTIE", LOADING = "TR_LOADING", NO_ZONE = "TR_NO_ZONE",
  NO_FRIENDS = "TR_NO_FRIENDS"}

function T.Render()
  if not frame then return end
  local c = cfg()
  local list = last.list or {}
  local empty = #list == 0
  if not c.shown or (empty and c.hideEmpty) then frame:Hide(); return end
  title:SetText((last.zone or "") .. (empty and "" or ("  |cff8a8f98(" .. #list .. ")|r")))
  toggle:SetText(c.collapsed and "+" or "–")
  local n = 0
  if not c.collapsed then
    if empty then
      n = 1
      local r = rows[1]
      r.entry = nil
      r.text:SetText("|cff8a8f98" .. L[STATUS_TEXT[last.status] or "TR_NOTHING"] .. "|r")
      r:Show()
    else
      for i = 1, math.min(#list, MAX_ROWS) do
        local e, r = list[i], rows[i]
        r.entry = e
        local lvl = e.lvl and e.lvl > 0 and ("|c" .. difficultyHex(e.lvl) .. "[" .. e.lvl .. "]|r ") or ""
        local mark = (last.log and last.log[e.id]) and " |cff80ff80•|r" or ""
        r.text:SetText(lvl .. (Q.Name(e.id) or ("#" .. e.id)) .. mark)
        r:Show()
        n = i
      end
      if #list > MAX_ROWS then
        n = MAX_ROWS + 1
        local r = rows[n]
        r.entry = nil
        r.text:SetText("|cff8a8f98" .. L.TR_MORE:format(#list - MAX_ROWS) .. "|r")
        r:Show()
      end
    end
  end
  for i = n + 1, #rows do rows[i]:Hide() end
  frame:SetHeight(HEADER_H + n * ROW_H)
  frame:Show()
end

-- Recompute and redraw soon (coalesced); never in combat.
function T.Refresh()
  if not ns.db or not cfg() then return end
  if inCombat() then dirty = true; return end
  if timer then return end
  timer = C_Timer.NewTimer(0.3, function()
    timer = nil
    if inCombat() then dirty = true; return end
    dirty = false
    if cfg().shown then last = T.Compute() else last = {list = {}, status = "OFF"} end
    T.Render()
  end)
end

-- Sync button state: dimmed and disabled in combat, tinted when the app probably holds newer
-- states. Only a texture/enable change, allowed in combat (the button is not secure).
function T.SyncButton(st)
  if not syncBtn then return end
  syncBtn:SetEnabled(not st.combat)
  local tex = syncBtn.GetNormalTexture and syncBtn:GetNormalTexture()
  if tex and tex.SetVertexColor then
    if st.combat then tex:SetVertexColor(0.4, 0.4, 0.4)
    elseif st.stale then tex:SetVertexColor(1, 0.82, 0)
    else tex:SetVertexColor(0.75, 0.75, 0.75) end
  end
end

function T.OnEvent(ev)
  if ev == "PLAYER_REGEN_ENABLED" then
    if dirty then T.Refresh() end
  elseif ev == "ZONE_CHANGED_NEW_AREA" or ev == "PLAYER_ENTERING_WORLD" or ev == "QUEST_TURNED_IN"
    or ev == "QUEST_ACCEPTED" or ev == "QUEST_REMOVED" or ev == "PLAYER_LEVEL_UP" then
    T.Refresh()
  end
end

function T.SetShown(on)
  cfg().shown = on and true or false
  if on then T.Refresh() else
    last = {list = {}, status = "OFF"}
    if frame then frame:Hide() end
  end
end
function T.SetCollapsed(on) cfg().collapsed = on and true or false; T.Render() end
function T.SetMode(mode) cfg().mode = (mode == "any") and "any" or "all"; T.Refresh() end

function T.Init(db)
  T.Defaults(db)
  build()
  T.Refresh()
end

-- /qb tracker [on|off|lock|unlock|all|any|empty|reset]
function T.Slash(arg)
  arg = (arg or ""):lower()
  local c = cfg()
  if arg == "" then T.SetShown(not c.shown)
  elseif arg == "on" or arg == "an" then T.SetShown(true)
  elseif arg == "off" or arg == "aus" then T.SetShown(false)
  elseif arg == "lock" then c.locked = true
  elseif arg == "unlock" then c.locked = false
  elseif arg == "all" or arg == "alle" then T.SetMode("all")
  elseif arg == "any" or arg == "einer" then T.SetMode("any")
  elseif arg == "empty" then c.hideEmpty = not c.hideEmpty; T.Refresh()
  elseif arg == "reset" then c.pos = nil; if frame then place() end; T.SetShown(true)
  else ns.Print(L.TR_HELP); return end
  ns.Print(L.TR_STATE:format(c.shown and L.TR_ON or L.TR_OFF, c.mode == "any" and L.TR_MODE_ANY or L.TR_MODE_ALL,
    c.locked and L.TR_LOCKED or L.TR_UNLOCKED))
end
