-- Tracker: a small, always visible list in the style of the quest tracker. It shows the
-- quests of the CURRENT zone that at least one other group member (with a known state)
-- has (in the log or turned in, 0.9.0) and I have not turned in; with Questie only those I can do now
-- unless they are in my log. In front of each row my state as in Questie: yellow "!" not accepted,
-- grey "?" in my log, yellow "?" finished (0.9.0).
-- The list is called "Straggler" ("Nachzügler"); header "<zone> – Straggler". Each row ends in
-- a mark: gold "Only you" when every friend has it, grey "2 ahead" when only some do (0.8.1); the tooltip names who has it and who not (including you). Optional: "everyone else has it".
-- Movable (position saved), lockable, collapsible, right-click menu, /qb tracker.
-- Turn-in info stays discreet (0.7.1): tooltip line "Abgabe: <NPC> in <Zone>" on each quest, a
-- "Fertig, hier abgeben" in the tooltip of a finished quest turned in here, and optionally
-- (/qb abgabe an, default off) one chat line when I enter the turn-in zone of a finished quest.
-- Never rebuilt in combat: changes wait for PLAYER_REGEN_ENABLED.
local _, ns = ...
local Core, Q, L = ns.Core, ns.Quests, ns.L
local T = {}
ns.Tracker = T

local WIDTH, HEADER_H, ROW_H, MAX_ROWS = 250, 18, 15, 12
local TURNIN_MARK = "|TInterface\\GossipFrame\\ActiveQuestIcon:0|t"
local WARN = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:0|t"
local frame, header, title, toggle, rows, more, syncBtn
local timer, dirty
local last = {list = {}, status = "OFF"}
local setCache = {}                -- char -> {h=, set=} decoded quest sets
local hinted = {}                  -- quest id -> true: turn-in chat line shown this session

local function cfg() return ns.db.tracker end
local function inCombat() return InCombatLockdown and InCombatLockdown() or false end

function T.Defaults(db)
  db.tracker = db.tracker or {}
  local c = db.tracker
  if c.shown == nil then c.shown = true end
  -- 0.8.0: default "any" (at least one has it). A mode picked by hand (menu or slash, stored
  -- as modeChosen) is kept; everyone else moves to the new default, including the old stored
  -- "all" that was only the former default.
  if c.modeChosen ~= true or c.mode ~= "all" then c.mode = "any" end
  c.turninHint = c.turninHint == true   -- chat line in the turn-in zone: off unless switched on
  return c
end

-------------------------------------------------------------------------------------------
-- Selection
-------------------------------------------------------------------------------------------
-- A friend's turned-in quests and quest log, decoded once per state hash (works for offline
-- friends too: their state is the saved snapshot).
local function friendSets(char)
  local st = ns.db.chars[char]
  if not st or not st.v or not st.q then return nil end
  local c = setCache[char]
  if not c or c.h ~= st.h then
    c = {h = st.h, set = Core.Decode(st.q) or {}, log = Core.Decode(st.log or "") or {}}
    setCache[char] = c
  end
  return c.set, c.log
end

-- Computes what the tracker shows. status: nil (list valid), "NEED_QUESTIE", "LOADING",
-- "NO_ZONE", "NO_FRIENDS".
-- My quest log against the zone I am in (works without Questie, then client data only).
local function turnIns(r, quiet)
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local here = {area = r.area, name = r.zone, map = Q.open(map) and map or nil}
  r.logTurnIns = Q.LogTurnIns(here)
  r.here = Core.TurnInSections(r.logTurnIns, here)
  r.doneHere = {}
  for _, e in ipairs(r.here) do
    if e.complete and e.reason == "turnin" then r.doneHere[e.id] = true end
  end
  if quiet or not cfg().turninHint then return end
  for _, id in ipairs(Core.TurnInHints(r.here, hinted)) do
    local e
    for _, x in ipairs(r.here) do if x.id == id then e = x end end
    local name = Q.Name(id) or ("#" .. id)
    if e.ti.npc then ns.Print(L.TI_CHAT_NPC:format(name, e.ti.npc)) else ns.Print(L.TI_CHAT:format(name, r.zone)) end
  end
end

-- Quests not in my log whose Questie starter stands in this zone while their category is
-- another zone (e.g. picked up here, done elsewhere). Only quests a friend has are checked;
-- cached until the zone, a friend's state or my turned-in count changes.
local startCache = {}
local function startersHere(area, others, me)
  local key = {area, Core.Count(me.quests)}
  for _, o in ipairs(others) do key[#key + 1] = o.char .. "=" .. tostring(o.h) end
  key = table.concat(key, ";")
  if startCache.key == key then return startCache.list end
  local list, seen = {}, {}
  for _, o in ipairs(others) do
    for _, set in ipairs({o.quests, o.log}) do
      for id in pairs(set) do
        if not seen[id] and not me.quests[id] then
          seen[id] = true
          local qi = Q.Info(id)
          if qi and qi.zone ~= area then
            local st = Q.StarterDB(id)
            if st and st.area == area then list[#list + 1] = id end
          end
        end
      end
    end
  end
  startCache.key, startCache.list = key, list
  return list
end

-- Fills r (area, zone set, turn-in data of my log) with the catch-up list of the zone for mode
-- "any" or "all". Candidates (item 124): Questie's quests of the zone, quests not yet accepted
-- whose starter stands here, and quests of my log that belong here (log header = this zone,
-- finished and turned in here, or an open objective here). Without Questie only my log.
local function zoneList(r, mode)
  local area = r.area
  local hasQuestie = Q.HasQuestie()
  local idx = hasQuestie and Q.ZoneIndex()
  if hasQuestie and not idx then
    Q.BuildZoneIndex(function() T.Refresh() end)
    r.status = "LOADING"
    return r
  end
  local others = {}
  for char in pairs(ns.Members()) do
    if char ~= ns.me then
      local set, log = friendSets(char)
      if set then others[#others + 1] = {char = char, quests = set, log = log, h = ns.db.chars[char].h} end
    end
  end
  table.sort(others, function(a, b) return a.char < b.char end)
  r.others = #others
  if #others == 0 then r.status = "NO_FRIENDS"; return r end
  local facts = Q.PlayerFacts()
  local me = {quests = Q.CompletedSet(), log = {}, ready = {}, lvl = facts.lvl, race = facts.race, class = facts.class}
  for _, e in ipairs(r.logTurnIns or {}) do if e.complete then me.ready[e.id] = true else me.log[e.id] = true end end
  r.log = Q.LogSet()
  for id in pairs(r.log) do if not me.ready[id] then me.log[id] = true end end
  local cand = {}
  for _, id in ipairs(idx and idx[area] or {}) do cand[#cand + 1] = id end
  for _, e in ipairs(r.logTurnIns or {}) do
    if e.listed and e.listed == r.zone then cand[#cand + 1] = e.id end
  end
  for _, e in ipairs(r.here or {}) do
    if (e.complete and e.reason == "turnin") or e.reason == "objective" then cand[#cand + 1] = e.id end
  end
  if hasQuestie and area then
    for _, id in ipairs(startersHere(area, others, me)) do cand[#cand + 1] = id end
  end
  r.list, r.dropped = Core.ZoneCatchUp(me, others, cand, Q.Info, {mode = mode, keep = Q.Obtainable})
  if #r.list == 0 and not hasQuestie then r.status = "NEED_QUESTIE"
  elseif #r.list == 0 and not area then r.status = "NO_ZONE" end
  r.names = {}
  for _, o in ipairs(others) do r.names[#r.names + 1] = o.char end
  return r
end

function T.Compute()
  local r = {list = {}, dropped = 0, others = 0}
  r.area = Q.CurrentArea()
  r.zone = Q.CurrentZoneName(r.area)
  turnIns(r)
  return zoneList(r, cfg().mode)
end

-- Zone overview of the window (start page): every quest of the current zone that at least one
-- other has and I have not, independent of the tracker mode; no chat side effects.
-- r.all / r.some: entries everyone else has / only some have.
function T.Overview()
  local r = {list = {}, dropped = 0, others = 0}
  r.area = Q.CurrentArea()
  r.zone = Q.CurrentZoneName(r.area)
  turnIns(r, true)
  zoneList(r, "any")
  r.all, r.some = {}, {}
  for _, e in ipairs(r.list) do
    local t = (#e.holders >= r.others) and r.all or r.some
    t[#t + 1] = e
  end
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

local function placeText(npc, zone)
  if npc and zone then return L.TI_NPC_IN:format(npc, zone) end
  return npc or zone
end

-- "Abgabe: <NPC> in <Zone>" (plus warning when client and QuestieDB disagree); for quests not
-- in my log QuestieDB's starter and finisher.
local function addPlaceLines(id)
  local ti
  for _, x in ipairs(last.logTurnIns or {}) do if x.id == id then ti = x.ti end end
  if ti then
    GameTooltip:AddLine(L.TI_LINE:format(placeText(ti.npc, ti.zone)) .. (ti.conflict and (" " .. WARN) or ""), 1, 0.82, 0.5)
    if ti.conflict then
      GameTooltip:AddLine(L.TI_CONFLICT:format(placeText(ti.dbNpc, ti.dbZone) or "?"), 1, 0.5, 0.3, true)
    end
    return
  end
  local st, fin = Q.StarterDB(id), Q.FinisherDB(id)
  if not (last.log and last.log[id]) and st then GameTooltip:AddLine(L.TI_START:format(placeText(st.npc, st.zone)), 0.8, 0.8, 0.8) end
  if fin then GameTooltip:AddLine(L.TI_LINE:format(placeText(fin.npc, fin.zone)), 0.8, 0.8, 0.8) end
end

-- My own state of a listed quest, as in Questie and at quest givers (item 124): yellow "!" not
-- accepted yet, grey "?" in my log, yellow "?" finished - turn in.
local STATE_ICON = {new = "|TInterface\\GossipFrame\\AvailableQuestIcon:0|t",
  log = "|TInterface\\GossipFrame\\IncompleteQuestIcon:0|t", ready = TURNIN_MARK}
local STATE_WORD = {new = "ST_NEW", log = "ST_LOG", ready = "ST_READY"}
local STATE_RGB = {new = {1, 0.82, 0}, log = {0.75, 0.75, 0.75}, ready = {1, 0.82, 0}}
function T.StateLabel(state) return STATE_ICON[state] or "" end
function T.StateWord(state) return L[STATE_WORD[state] or "ST_NEW"] end

-- Legend of the icons and badges (tooltips of the tracker header and the window).
function T.AddLegend()
  for _, st in ipairs({"new", "log", "ready"}) do
    GameTooltip:AddLine(STATE_ICON[st] .. " " .. T.StateWord(st), 0.8, 0.8, 0.8)
  end
  GameTooltip:AddLine(T.CountMark(1, 1) .. "  " .. L.LEG_ALL, 0.8, 0.8, 0.8)
  GameTooltip:AddLine(T.CountMark(1, 2) .. "  " .. L.LEG_SOME, 0.8, 0.8, 0.8)
end

-- Tooltip of one listed quest. ctx = computed list (T.Last() or T.Overview()).
function T.QuestTooltip(owner, e, ctx)
  if not GameTooltip or not e then return end
  ctx = ctx or last
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  GameTooltip:AddLine(Q.Name(e.id) or ("#" .. e.id), 1, 0.82, 0)
  if e.lvl and e.lvl > 0 then GameTooltip:AddLine(L.TR_LEVEL:format(e.lvl), 0.8, 0.8, 0.8) end
  local rgb = STATE_RGB[e.state] or STATE_RGB.new
  local here = e.state == "ready" and ctx.doneHere and ctx.doneHere[e.id]
  GameTooltip:AddLine(T.StateLabel(e.state) .. " " .. (here and L.TI_DONE_HERE or T.StateWord(e.state)), rgb[1], rgb[2], rgb[3])
  GameTooltip:AddLine(L.TR_HAVE_N:format(#e.holders, ctx.others or #e.holders), 0.6, 0.8, 1)
  local has = {}
  for _, char in ipairs(e.holders) do
    has[char] = true
    local when = (e.inLog and e.inLog[char]) and L.HOLDER_LOG or whenText(char, e.id)
    GameTooltip:AddDoubleLine(Core.ShortName(char, ns.realm), when, 1, 1, 1, 0.7, 0.7, 0.7)
  end
  local missing = {L.YOU}   -- I never turned it in (else it would not be listed)
  for _, char in ipairs(ctx.names or {}) do if not has[char] then missing[#missing + 1] = Core.ShortName(char, ns.realm) end end
  GameTooltip:AddLine(L.TR_NOT_YET:format(table.concat(missing, ", ")), 0.6, 0.6, 0.6, true)
  addPlaceLines(e.id)
  if Q.HasQuestie() then GameTooltip:AddLine(L.TR_CLICK, 0.5, 0.5, 0.5) end
  GameTooltip:Show()
end

local function rowEnter(row)
  if row.entry then T.QuestTooltip(row, row.entry, last) end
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
    root:CreateCheckbox(L.TI_OPT, function() return cfg().turninHint end, function() T.SetTurnInHint(not cfg().turninHint) end)
    root:CreateCheckbox(L.MM_OPT, function() return ns.Minimap and ns.Minimap.Shown() end,
      function() if ns.Minimap then ns.Minimap.SetShown(not ns.Minimap.Shown()) end end)
    root:CreateButton(L.OPEN_WINDOW, function() if ns.UI then ns.UI.Open() end end)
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
  -- 0.8.0: a click on the header opens the window; "+"/"–" on the left collapses.
  header:SetScript("OnClick", function(self, button)
    if button == "RightButton" then T.Menu(self) elseif ns.UI and ns.UI.Open then ns.UI.Open() end
  end)
  header:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(L.TITLE, 1, 0.82, 0)
    GameTooltip:AddLine(L.TR_HEAD_TIP, 0.8, 0.8, 0.8, true)
    T.AddLegend()
    GameTooltip:Show()
  end)
  header:SetScript("OnLeave", rowLeave)
  local fold = CreateFrame("Button", nil, header)
  fold:SetSize(14, HEADER_H); fold:SetPoint("LEFT", 0, 0)
  fold:SetScript("OnClick", function() T.SetCollapsed(not cfg().collapsed) end)
  toggle = fold:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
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
    r.count = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.count:SetPoint("RIGHT"); r.count:SetJustifyH("RIGHT")
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT"); r.text:SetPoint("RIGHT", r.count, "LEFT", -4, 0)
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

-- Mark behind a quest, n of my m friends (known state, without me) have it (0.8.1: a bare
-- "3/3" read like "all including me"). Gold "Only you" when every friend has it, grey
-- "2 ahead" (n friends have it) when only some do.
function T.CountMark(n, m)
  if not m or m < 1 or n < 1 then return "" end
  if n >= m then return "|cffffd100" .. L.MARK_ONLY_YOU .. "|r" end
  return "|cff8a8f98" .. L.MARK_FRIENDS:format(n) .. "|r"
end

local STATUS_TEXT = {NEED_QUESTIE = "TR_NEED_QUESTIE", LOADING = "TR_LOADING", NO_ZONE = "TR_NO_ZONE",
  NO_FRIENDS = "TR_NO_FRIENDS"}

function T.Render()
  if not frame then return end
  local c = cfg()
  local list = last.list or {}
  local empty = #list == 0
  if not c.shown or (empty and c.hideEmpty) then frame:Hide(); return end
  title:SetText(L.TR_TITLE:format(last.zone or L.UNKNOWN_ZONE) .. (empty and "" or ("  |cff8a8f98(" .. #list .. ")|r")))
  toggle:SetText(c.collapsed and "+" or "–")
  local n = 0
  if not c.collapsed then
    if empty then
      n = 1
      local r = rows[1]
      r.entry = nil
      r.text:SetText("|cff8a8f98" .. L[STATUS_TEXT[last.status] or "TR_NOTHING"] .. "|r")
      r.count:SetText("")
      r:Show()
    else
      for i = 1, math.min(#list, MAX_ROWS) do
        local e, r = list[i], rows[i]
        r.entry = e
        local lvl = e.lvl and e.lvl > 0 and ("|c" .. difficultyHex(e.lvl) .. "[" .. e.lvl .. "]|r ") or ""
        r.text:SetText(T.StateLabel(e.state) .. " " .. lvl .. (Q.Name(e.id) or ("#" .. e.id)))
        r.count:SetText(T.CountMark(#e.holders, last.others or 0))
        r:Show()
        n = i
      end
      if #list > MAX_ROWS then
        n = MAX_ROWS + 1
        local r = rows[n]
        r.entry = nil
        r.text:SetText("|cff8a8f98" .. L.TR_MORE:format(#list - MAX_ROWS) .. "|r")
        r.count:SetText("")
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
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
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
    or ev == "QUEST_LOG_UPDATE"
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
-- Chat line when entering the turn-in zone of a finished quest (/qb abgabe an|aus).
function T.SetTurnInHint(on)
  cfg().turninHint = on and true or false
  ns.Print(L.TI_OPT_STATE:format(on and L.TR_ON or L.TR_OFF))
  T.Refresh()
end
function T.SlashTurnIn(arg)
  arg = (arg or ""):lower()
  if arg == "an" or arg == "on" then T.SetTurnInHint(true)
  elseif arg == "aus" or arg == "off" then T.SetTurnInHint(false)
  elseif arg == "" then T.SetTurnInHint(not cfg().turninHint)
  else ns.Print(L.TI_OPT_HELP) end
end
function T.SetMode(mode)
  cfg().mode = (mode == "all") and "all" or "any"
  cfg().modeChosen = true   -- picked by hand: kept by later default changes
  T.Refresh()
end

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
