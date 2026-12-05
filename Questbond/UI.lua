-- Window (/qb, minimap button, click on the tracker header): group on the left. Start page
-- (0.8.0, tab "This zone"): quests of the current zone a friend has (log or turned in) and I
-- have not turned in, in two sections "all others" and "some"; one line per quest with my state
-- icon, level, name and dots (as in the tracker), who in the hover tooltip.
-- The other tabs compare me with the selected friend.
local _, ns = ...
local Core, Q, L = ns.Core, ns.Quests, ns.L
local UI = {}
ns.UI = UI

local W, H, LEFT_W, ROW_H, MAX_ROWS, MAX_LINES = 760, 440, 220, 38, 9, 700
local MUTED, SOFT, ACCENT = "ff8a8f98", "ffc8ccd2", "ff7fb8d8"
local frame, rows, tabs, content, scroll, header, selected, syncBtn
local tab = "ZONE"

local function color(c, t) return "|c" .. c .. t .. "|r" end

local function backdrop(fr, a)
  if fr.SetBackdrop then
    fr:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1})
    fr:SetBackdropColor(0.06, 0.07, 0.08, a or 0.92); fr:SetBackdropBorderColor(0.25, 0.27, 0.30, 1)
  end
end

local function shortName(char)
  return ns.Core.ShortName(char, ns.realm)
end

local function seenText(char)
  local st = ns.db.chars[char]
  if char == ns.me then return L.SEEN_NOW end
  local t = math.max(ns.db.seen[char] or 0, st and st.t or 0)
  if t == 0 then return L.NEVER end
  local d = time() - t
  if ns.Comm.lastHeard[char] and time() - ns.Comm.lastHeard[char] < 300 then return L.SEEN_NOW end
  if d < 3600 then return L.SEEN_MIN:format(math.max(1, math.floor(d / 60))) end
  if d < 86400 * 2 then return L.SEEN_HOURS:format(math.floor(d / 3600)) end
  return L.SEEN_DAYS:format(math.floor(d / 86400))
end

local function whoOf(char)
  local st = ns.db.chars[char] or {}
  return {quests = Core.Decode(st.q or "") or {}, log = Core.Decode(st.log or "") or {},
    lvl = st.lvl, race = st.race, class = st.class, map = st.map, v = st.v}
end

-------------------------------------------------------------------------------------------
-- Building the comparison text
-------------------------------------------------------------------------------------------
local function questLine(id, me, other, otherName)
  local name = Q.Name(id)
  if not name then return nil end
  local sortKey = name
  local qi = Q.Info(id)
  local lvl = qi and (qi.lvl and qi.lvl > 0 and qi.lvl or qi.req)
  local lvlText = ""
  if lvl and lvl > 0 then
    local c = GetQuestDifficultyColor and GetQuestDifficultyColor(lvl)
    local hex = c and string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) or SOFT
    lvlText = color(hex, "[" .. lvl .. "] ")
  end
  local note = ""
  if me.log[id] and other.log[id] then note = color(ACCENT, "  · " .. L.BOTH_LOG)
  elseif other.log[id] then note = color(MUTED, "  · " .. L.IN_LOG:format(otherName))
  elseif me.log[id] then note = color(MUTED, "  · " .. L.IN_LOG:format(L.YOU)) end
  return "   " .. lvlText .. name .. note, sortKey
end

local function zoneSection(lines, ids, me, other, otherName, hereLabels)
  local groups, order = Core.GroupByZone(ids, Q.Info)
  local labels = {}
  for _, z in ipairs(order) do labels[z] = Q.ZoneLabel(z) end
  table.sort(order, function(a, b)
    local ha, hb = hereLabels[labels[a]] and 1 or 0, hereLabels[labels[b]] and 1 or 0
    if ha ~= hb then return ha > hb end
    if (a == 0) ~= (b == 0) then return b == 0 end
    return labels[a] < labels[b]
  end)
  local unnamed = 0
  for _, z in ipairs(order) do
    local qlines, keys = {}, {}
    for _, id in ipairs(groups[z]) do
      local line, key = questLine(id, me, other, otherName)
      if line then qlines[#qlines + 1] = line; keys[line] = key else unnamed = unnamed + 1 end
    end
    if #qlines > 0 then
      local title = labels[z] .. color(MUTED, "  (" .. #qlines .. ")")
      if hereLabels[labels[z]] then title = title .. color(ACCENT, "  · " .. hereLabels[labels[z]]) end
      lines[#lines + 1] = color(SOFT, title)
      table.sort(qlines, function(x, y) return keys[x] < keys[y] end)
      for _, l in ipairs(qlines) do
        if #lines >= MAX_LINES then break end
        lines[#lines + 1] = l
      end
      lines[#lines + 1] = " "
    end
  end
  return unnamed
end

local function togetherCandidates(me, other)
  local idx = Q.ZoneIndex()
  if not idx then return nil end
  local lo = math.min(me.lvl or 1, other.lvl or 1)
  local list = {}
  for _, ids in pairs(idx) do
    for _, id in ipairs(ids) do
      local qi = Q.Info(id)
      local ql = qi and (qi.lvl and qi.lvl > 0 and qi.lvl or qi.req) or 0
      if ql >= lo - 6 then list[#list + 1] = id end
    end
  end
  return list
end

-- Start page: the current zone for the whole group.
local function levelText(lvl)
  if not lvl or lvl <= 0 then return "" end
  local c = GetQuestDifficultyColor and GetQuestDifficultyColor(lvl)
  local hex = type(c) == "table" and c.r and string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) or SOFT
  return color(hex, "[" .. lvl .. "] ")
end

-- One line per quest (item 124, owner: simple, no sentences in the list), as in the tracker:
-- sections "all others" / "some", my state as icon (yellow "!" not accepted, grey "?" in my log,
-- yellow "?" finished), level, name, one dot per friend with a known state. Who has it: tooltip
-- on hover (link "qbquest:<id>"); legend: tooltip of the "i" next to the header.
local overview   -- last computed overview, for the hover tooltips
local function overviewText(o)
  overview = o
  local lines = {}
  if o.status then
    local key = ({NEED_QUESTIE = "NEED_QUESTIE", LOADING = "TR_LOADING", NO_ZONE = "TR_NO_ZONE",
      NO_FRIENDS = "TR_NO_FRIENDS"})[o.status]
    lines[#lines + 1] = color(MUTED, L[key or "NONE"])
    if o.status == "LOADING" then Q.BuildZoneIndex(function() UI.Refresh() end) end
  else
    local function section(title, list)
      if #list == 0 then return end
      lines[#lines + 1] = color(MUTED, title:format(#list))
      for _, e in ipairs(list) do
        local dots = ns.Tracker.Dots(e, o)
        lines[#lines + 1] = "   " .. ns.Tracker.StateLabel(e.state) .. " " .. levelText(e.lvl)
          .. "|Hqbquest:" .. e.id .. "|h" .. (Q.Name(e.id) or ("#" .. e.id)) .. "|h"
          .. (dots ~= "" and ("  " .. dots) or "")
      end
      lines[#lines + 1] = " "
    end
    section(L.OV_ALL, o.all)
    section(L.OV_SOME, o.some)
    if #o.list == 0 then lines[#lines + 1] = color(MUTED, L.TR_NOTHING) end
    if o.dropped and o.dropped > 0 then lines[#lines + 1] = color(MUTED, L.HIDDEN:format(o.dropped)) end
  end
  return table.concat(lines, "\n")
end

-- Hover over a quest of the start page: the tracker's quest tooltip.
function UI.LinkEnter(owner, link)
  local id = tonumber(tostring(link or ""):match("^qbquest:(%d+)"))
  if not id or not overview then return end
  for _, e in ipairs(overview.list or {}) do
    if e.id == id then ns.Tracker.QuestTooltip(owner, e, overview); return end
  end
end

-- Click on a quest of the start page: the same as in the tracker (Tracker.OpenQuest).
function UI.LinkClick(link)
  local id = tonumber(tostring(link or ""):match("^qbquest:(%d+)"))
  if not id or not overview then return false end
  for _, e in ipairs(overview.list or {}) do
    if e.id == id then return ns.Tracker.OpenQuest(e, overview.area) end
  end
  return false
end

-- Legend of the start page ("?" next to the header).
function UI.LegendTooltip(owner)
  if not GameTooltip then return end
  GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
  GameTooltip:AddLine(L.TITLE, 1, 0.82, 0)
  GameTooltip:AddLine(L.OV_INTRO, 0.8, 0.8, 0.8, true)
  ns.Tracker.AddLegend()
  GameTooltip:AddLine(L.OV_FRIENDS, 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

local function buildText()
  if tab == "ZONE" then return overviewText(ns.Tracker.Overview()) end
  if not selected or not ns.db.chars[selected] or not ns.db.chars[selected].v then
    return color(MUTED, selected and L.NO_DATA or L.HINT_SELECT)
  end
  local me, other = whoOf(ns.me), whoOf(selected)
  local otherName = shortName(selected)
  local hereLabels = {}
  local myZone, theirZone = Q.MapName(ns.db.chars[ns.me].map), Q.MapName(other.map)
  if theirZone then hereLabels[theirZone] = otherName end
  if myZone then hereLabels[myZone] = (hereLabels[myZone] and (hereLabels[myZone] .. ", ") or "") .. L.YOU end
  local lines, ids, dropped = {}, {}, 0
  if tab == "THEY" then
    ids, dropped = Core.MissingFor(me, other, Q.Info)
  elseif tab == "ME" then
    ids, dropped = Core.MissingFor(other, me, Q.Info)
  elseif tab == "TOGETHER" then
    if not Q.HasQuestie() then return color(MUTED, L.NEED_QUESTIE) end
    local cand = togetherCandidates(me, other)
    if not cand then
      Q.BuildZoneIndex(function() UI.Refresh() end)
      return color(MUTED, "…")
    end
    local all = Core.Together(me, other, cand, Q.Info, 1)
    for _, id in ipairs(all) do if Q.Obtainable(id) then ids[#ids + 1] = id end end
  elseif tab == "LOG" then
    for id in pairs(other.log) do ids[#ids + 1] = id end
    for id in pairs(me.log) do if not other.log[id] then ids[#ids + 1] = id end end
    table.sort(ids)
  end
  local unnamed = zoneSection(lines, ids, me, other, otherName, hereLabels)
  if #lines == 0 then lines[1] = color(MUTED, L.NONE) end
  if dropped > 0 then lines[#lines + 1] = color(MUTED, L.HIDDEN:format(dropped)) end
  if unnamed > 0 then lines[#lines + 1] = color(MUTED, L.UNNAMED:format(unnamed)) end
  if not Q.HasQuestie() and tab ~= "LOG" then lines[#lines + 1] = color(MUTED, L.NEED_QUESTIE) end
  return table.concat(lines, "\n")
end

-------------------------------------------------------------------------------------------
-- Frame
-------------------------------------------------------------------------------------------
local function sortedMembers()
  local t = {}
  for char in pairs(ns.Members()) do if char ~= ns.me then t[#t + 1] = char end end
  table.sort(t)
  table.insert(t, 1, ns.me)
  return t
end

local function memberRow(i)
  local r = CreateFrame("Button", nil, frame, "BackdropTemplate")
  r:SetSize(LEFT_W - 16, ROW_H - 4)
  r:SetPoint("TOPLEFT", 10, -34 - (i - 1) * ROW_H)
  backdrop(r, 0.5)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  r.name:SetPoint("TOPLEFT", 8, -4); r.name:SetJustifyH("LEFT")
  r.info = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.info:SetPoint("BOTTOMLEFT", 8, 4); r.info:SetPoint("RIGHT", -8, 0); r.info:SetJustifyH("LEFT"); r.info:SetWordWrap(false)
  r.seen = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.seen:SetPoint("TOPRIGHT", -22, -5); r.seen:SetJustifyH("RIGHT")
  r.x = CreateFrame("Button", nil, r)
  r.x:SetSize(14, 14); r.x:SetPoint("TOPRIGHT", -4, -3)
  r.x.t = r.x:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); r.x.t:SetAllPoints(); r.x.t:SetText("×")
  r.x:SetScript("OnClick", function() if r.char then ns.RemoveMember(r.char) end end)
  r.x:SetScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_RIGHT"); GameTooltip:SetText(L.REMOVE); GameTooltip:Show() end)
  r.x:SetScript("OnLeave", function() GameTooltip:Hide() end)
  r:SetScript("OnClick", function()
    if not r.char then return end
    if r.char == ns.me then tab = "ZONE"
    else selected = r.char; if tab == "ZONE" then tab = "THEY" end end
    UI.Refresh()
  end)
  return r
end

local function makeTab(key, x)
  local b = CreateFrame("Button", nil, frame, "BackdropTemplate")
  b:SetSize(100, 20); b:SetPoint("TOPLEFT", LEFT_W + 6 + x, -34)
  backdrop(b, 0.6)
  b.t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.t:SetPoint("LEFT", 4, 0); b.t:SetPoint("RIGHT", -4, 0)
  b.t:SetWordWrap(false)
  b:SetScript("OnClick", function() tab = key; UI.Refresh() end)
  b.key = key
  return b
end

local function create()
  frame = CreateFrame("Frame", "QuestbondFrame", UIParent, "BackdropTemplate")
  frame:SetSize(W, H); frame:SetFrameStrata("HIGH"); frame:SetToplevel(true)
  frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton"); frame:SetClampedToScreen(true)
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(s)
    s:StopMovingOrSizing(); local p, _, rp, x, y = s:GetPoint(); ns.db.pos = {p, rp, x, y}
  end)
  backdrop(frame)
  local pos = ns.db.pos
  if pos then frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else frame:SetPoint("CENTER") end
  tinsert(UISpecialFrames, "QuestbondFrame") -- Escape closes it

  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 12, -10); title:SetText(L.TITLE)
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  -- "Sync now" (reloads the interface, locked in combat; see ns.SyncNow).
  syncBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  syncBtn:SetSize(150, 20); syncBtn:SetPoint("TOPRIGHT", -30, -6); syncBtn:SetText(L.SYNC_NOW)
  syncBtn:SetScript("OnClick", function() ns.SyncNow() end)
  syncBtn:SetScript("OnEnter", function(b) UI.SyncTooltip(b, "ANCHOR_BOTTOM") end)
  syncBtn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

  rows = {}
  for i = 1, MAX_ROWS do rows[i] = memberRow(i) end

  local eb = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
  eb:SetSize(LEFT_W - 96, 20); eb:SetPoint("BOTTOMLEFT", 18, 12); eb:SetAutoFocus(false)
  eb.hint = eb:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); eb.hint:SetPoint("LEFT", 2, 0); eb.hint:SetText(L.ADD_HINT)
  eb:SetScript("OnTextChanged", function(s) s.hint:SetShown(s:GetText() == "") end)
  local function submit() local t = eb:GetText(); if t ~= "" then ns.AddMember(t); eb:SetText(""); eb:ClearFocus() end end
  eb:SetScript("OnEnterPressed", submit)
  eb:SetScript("OnEscapePressed", eb.ClearFocus)
  local add = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  add:SetSize(76, 22); add:SetPoint("LEFT", eb, "RIGHT", 6, 0); add:SetText(L.ADD); add:SetScript("OnClick", submit)

  header = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  header:SetPoint("TOPLEFT", LEFT_W + 8, -12); header:SetPoint("RIGHT", -206, 0); header:SetWordWrap(false); header:SetJustifyH("LEFT")
  local legend = CreateFrame("Button", nil, frame)
  legend:SetSize(16, 16); legend:SetPoint("TOPRIGHT", -186, -10)
  legend:SetNormalTexture("Interface\\FriendsFrame\\InformationIcon")
  legend:SetScript("OnEnter", function(b) UI.LegendTooltip(b) end)
  legend:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

  tabs = {makeTab("ZONE", 0), makeTab("THEY", 104), makeTab("ME", 208), makeTab("TOGETHER", 312), makeTab("LOG", 416)}

  scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", LEFT_W + 8, -62); scroll:SetPoint("BOTTOMRIGHT", -30, 12)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(W - LEFT_W - 44, 10)
  if child.SetHyperlinksEnabled then child:SetHyperlinksEnabled(true) end
  child:SetScript("OnHyperlinkEnter", function(self, link) UI.LinkEnter(self, link) end)
  child:SetScript("OnHyperlinkLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  child:SetScript("OnHyperlinkClick", function(_, link) UI.LinkClick(link) end)
  UI.contentFrame = child
  scroll:SetScrollChild(child)
  content = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  content:SetPoint("TOPLEFT"); content:SetWidth(W - LEFT_W - 44)
  content:SetJustifyH("LEFT"); content:SetJustifyV("TOP"); content:SetSpacing(2)

  local sep = frame:CreateTexture(nil, "ARTWORK")
  sep:SetColorTexture(0.25, 0.27, 0.30, 1); sep:SetPoint("TOPLEFT", LEFT_W, -30); sep:SetPoint("BOTTOMLEFT", LEFT_W, 8); sep:SetWidth(1)
  frame:Hide()
end

function UI.Refresh()
  if not frame or not frame:IsShown() then return end
  local list = sortedMembers()
  if selected and not ns.Members()[selected] then selected = nil end
  if not selected then selected = list[2] end
  for i, r in ipairs(rows) do
    local char = list[i]
    r.char = char
    if char then
      local st = ns.db.chars[char] or {}
      local cls = Q.ClassColor(st.class)
      r.name:SetText(color(cls, shortName(char)) .. (char == ns.me and color(MUTED, "  (" .. L.YOU .. ")") or ""))
      local parts = {}
      if st.lvl then parts[#parts + 1] = L.LVL_SHORT:format(st.lvl) end
      local zone = Q.MapName(st.map)
      if zone then parts[#parts + 1] = zone end
      if st.q then parts[#parts + 1] = L.QUESTS_DONE:format(Core.Count(Core.Decode(st.q) or {})) end
      r.info:SetText(#parts > 0 and table.concat(parts, " · ") or L.NO_DATA)
      r.seen:SetText(seenText(char))
      r.x:SetShown(char ~= ns.me)
      if r.SetBackdropBorderColor then
        if char == selected then r:SetBackdropBorderColor(0.50, 0.72, 0.85, 1) else r:SetBackdropBorderColor(0.25, 0.27, 0.30, 1) end
      end
      r:Show()
    else r:Hide() end
  end
  local who = selected and shortName(selected)
  for _, b in ipairs(tabs) do
    local label = b.key == "ZONE" and L.TAB_ZONE or b.key == "THEY" and L.TAB_THEY:format(who or "?") or b.key == "ME" and L.TAB_ME:format(who or "?")
      or b.key == "TOGETHER" and L.TAB_TOGETHER or L.TAB_LOG
    b.t:SetText(label)
    if b.SetBackdropBorderColor then
      if b.key == tab then b:SetBackdropBorderColor(0.50, 0.72, 0.85, 1) else b:SetBackdropBorderColor(0.25, 0.27, 0.30, 1) end
    end
    b:SetShown(b.key == "ZONE" or selected ~= nil)
  end
  if tab == "ZONE" then
    header:SetText(color(SOFT, L.TR_TITLE:format(Q.CurrentZoneName(Q.CurrentArea()) or L.UNKNOWN_ZONE)))
  elseif selected then
    local st = ns.db.chars[selected] or {}
    local cn = Q.ClassName(st.class)
    header:SetText(color(Q.ClassColor(st.class), shortName(selected)) ..
      color(MUTED, "  " .. (st.lvl and L.LEVEL:format(st.lvl) or "") .. (cn and (" " .. cn) or "") ..
      (Q.MapName(st.map) and ("  · " .. Q.MapName(st.map)) or "")))
  else
    header:SetText(color(MUTED, L.HINT_ADD))
  end
  content:SetText((tab == "ZONE" or selected) and buildText() or color(MUTED, L.HINT_ADD))
  content:GetParent():SetHeight(math.max(10, content:GetStringHeight() + 10))
end

-- Tooltip of the sync buttons (window and tracker).
function UI.SyncTooltip(owner, anchor)
  if not GameTooltip then return end
  local st = ns.SyncState and ns.SyncState() or {}
  GameTooltip:SetOwner(owner, anchor or "ANCHOR_LEFT")
  GameTooltip:AddLine(L.SYNC_NOW, 1, 0.82, 0)
  if st.combat then GameTooltip:AddLine(L.SYNC_COMBAT, 1, 0.3, 0.3, true)
  else GameTooltip:AddLine(L.SYNC_TIP, 0.9, 0.9, 0.9, true) end
  if st.stale then GameTooltip:AddLine(L.SYNC_STALE:format(st.minutes or 15), 0.5, 0.75, 1, true) end
  GameTooltip:AddLine(L.SYNC_LIVE, 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

-- Button state: disabled in combat, label marked when the app probably has newer states.
function UI.SyncButton(st)
  if not syncBtn then return end
  syncBtn:SetEnabled(not st.combat)
  syncBtn:SetText(st.stale and ("|cff7fb8d8• |r" .. L.SYNC_NOW) or L.SYNC_NOW)
end

local soon
function UI.RefreshSoon()
  if soon then return end
  soon = C_Timer.NewTimer(0.5, function() soon = nil; UI.Refresh() end)
end

function UI.OverviewText() return overviewText(ns.Tracker.Overview()) end   -- tests

-- Open on the start page (tracker header, minimap button).
function UI.Open()
  if not frame then create() end
  tab = "ZONE"
  frame:Show(); UI.Refresh()
  if ns.CheckSync then ns.CheckSync() end
end

function UI.Toggle()
  if not frame then create() end
  if frame:IsShown() then frame:Hide() else frame:Show(); UI.Refresh(); if ns.CheckSync then ns.CheckSync() end end
end
