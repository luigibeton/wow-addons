-- Questbond: who of your friends has done which quest, where they are, what to catch up.
-- Only characters on your own group list (/qb add) are synced, stored, relayed and shown.
local addonName, ns = ...
local Core, Q, Comm, L = ns.Core, ns.Quests, ns.Comm, ns.L

local GOSSIP_EVERY = 120   -- seconds between digest rounds to online friends
local f = CreateFrame("Frame")
local db

local function msg(text) print("|cff7fb8d8Questbond:|r " .. text) end
ns.Print = msg

-------------------------------------------------------------------------------------------
-- /qb debug: ring buffer in QuestbondDB.debugLog (written to disk on /reload or logout; the
-- launcher's "Feedback senden" takes QuestbondDB along). Entries "<GetTime> <text>".
-- always = true records even with debug off (clicks on "open in Questie", at most LOG_SIZE).
-------------------------------------------------------------------------------------------
local LOG_SIZE = 200
local function newLog() return {entries = {}, next = 1, size = LOG_SIZE} end
function ns.Trace(text, always)
  if not db or not (ns.debug or always) then return end
  local log = db.debugLog
  local n = type(log) == "table" and log.next
  if type(log) ~= "table" or type(log.entries) ~= "table" or type(n) ~= "number"
    or n ~= math.floor(n) or n < 1 or n > LOG_SIZE then   -- also NaN and fractions (edited file)
    log = newLog(); db.debugLog = log
  end
  log.entries[log.next] = ("%.3f %s"):format(GetTime and GetTime() or 0, text)
  log.next = log.next % LOG_SIZE + 1
end
local function traceHeader()
  local version, build, _, interface
  if GetBuildInfo then version, build, _, interface = GetBuildInfo() end
  local meta = C_AddOns and C_AddOns.GetAddOnMetadata
  local own = meta and meta(addonName, "Version")
  local s = Q.QuestieState()
  ns.Trace(("debug on addon=%s client=%s build=%s interface=%s questie=%s loader=%s addon=%s started=%s openSource=%s tabGroup=%s questieDB=%s")
    :format(tostring(own), tostring(version), tostring(build), tostring(interface), tostring(s.version), tostring(s.loader),
      tostring(s.addon), tostring(s.started), tostring(s.openSource), tostring(s.tabGroup), tostring(Q.HasQuestie())))
end

-------------------------------------------------------------------------------------------
-- Group list
-------------------------------------------------------------------------------------------
local membersCache, lowerMap
function ns.Members()
  if not membersCache then
    membersCache, lowerMap = {}, {}
    for char in pairs(db.members) do membersCache[char] = true end
    membersCache[ns.me] = true
    for char in pairs(membersCache) do lowerMap[char:lower()] = char end
  end
  return membersCache
end
-- Map any spelling of a name to the stored list key, or nil for strangers.
function ns.MemberKey(name)
  if not name then return nil end
  ns.Members()
  return lowerMap[name:lower()]
end

local function addMember(name)
  local key = ns.Norm(name)
  if not key then msg(L.HELP); return end
  key = ns.MemberKey(key) or key
  db.members[key] = true
  membersCache = nil
  msg(L.ADDED:format(key))
  if ns.Tracker then ns.Tracker.Refresh() end
  Comm.offlineUntil[key] = nil
  Comm.SendDigest(key, true)
  if ns.UI then ns.UI.Refresh() end
end
ns.AddMember = addMember

local function removeMember(name)
  local key = ns.MemberKey(name) or ns.MemberKey(ns.Norm(name) or name)
  if not key or key == ns.me or not db.members[key] then msg(L.NOT_FOUND:format(name or "?")); return end
  db.members[key] = nil
  db.chars[key] = nil      -- we keep data only for characters on the list
  db.seen[key] = nil
  membersCache = nil
  msg(L.REMOVED:format(key))
  if ns.Tracker then ns.Tracker.Refresh() end
  if ns.UI then ns.UI.Refresh() end
end
ns.RemoveMember = removeMember

-------------------------------------------------------------------------------------------
-- Own state and gossip timing
-------------------------------------------------------------------------------------------
local function refreshOwn()
  local facts = Q.PlayerFacts()
  local st = db.chars[ns.me]
  local fresh = {quests = Q.CompletedSet(), log = Q.LogSet(), lvl = facts.lvl, race = facts.race,
    class = facts.class, fac = facts.fac, map = facts.map or st.map, t = GetServerTime()}
  if Core.UpdateOwn(st, fresh) then
    ns.ScheduleGossip(10)
    if ns.UI then ns.UI.Refresh() end
  end
end

local refreshTimer
local function scheduleRefresh(delay)
  if refreshTimer then return end
  refreshTimer = C_Timer.NewTimer(delay or 2, function() refreshTimer = nil; refreshOwn() end)
end

function ns.GossipRound(wantReply)
  for char in pairs(ns.Members()) do
    if char ~= ns.me and Comm.MaybeOnline(char) then Comm.SendDigest(char, wantReply) end
  end
end

local gossipTimer
function ns.ScheduleGossip(delay)
  if gossipTimer then return end
  gossipTimer = C_Timer.NewTimer(delay or 15, function() gossipTimer = nil; ns.GossipRound(false) end)
end

function ns.OnStateChanged(char)
  -- Something new arrived: pass it on to the others later (gossip relay) and redraw.
  ns.ScheduleGossip(20)
  if ns.UI then ns.UI.Refresh() end
  if ns.Tracker then ns.Tracker.Refresh() end
end

-- Optional companion app: states of friends who were never online at the same time.
-- The app writes them into the small addon QuestbondData, loaded at login/reload.
-- Without the app QuestbondData is nil and nothing happens.
function ns.MergeCompanion()
  local data = rawget(_G, "QuestbondData")
  if type(data) ~= "table" then return 0 end
  local changed, bump = Core.MergeExternal(db.chars, ns.MemberKey, ns.me, data)
  if bump then Core.BumpPast(db.chars[ns.me], bump) end
  ns.companion = {t = tonumber(data.t), n = #changed}
  if #changed > 0 or bump then ns.ScheduleGossip(20) end
  if #changed > 0 then
    msg(L.COMPANION:format(ns.companion.t and date("%Y-%m-%d %H:%M", ns.companion.t) or "?", #changed))
  end
  return #changed
end

-------------------------------------------------------------------------------------------
-- "Sync now": reload the interface (outside combat). WoW has no clean way to exchange data
-- with the companion app during play (DESIGN.md section 12): the SavedVariables are written
-- and the QuestbondData addon is read only at logout//reload. Online friends keep syncing
-- live by whisper; the reload is for the app path (friends who are offline).
-------------------------------------------------------------------------------------------
local sync = {}
local function inCombat() return InCombatLockdown and InCombatLockdown() or false end
ns.InCombat = inCombat

-- Baseline of "my state as the app knows it": taken after the first refresh at login.
local function syncBaseline()
  local st = db.chars[ns.me]
  sync.q, sync.lvl = st.q, st.lvl
end

-- Current hint state for the buttons: stale (>= 15 min since load with the app in use).
-- entering: PLAYER_REGEN_DISABLED fires before InCombatLockdown() turns true.
function ns.SyncState(entering)
  local combat = entering or inCombat()
  if not db or not sync.loaded then return {stale = false, combat = combat} end
  local st = db.chars[ns.me]
  local now = GetTime()
  local stale, remind = Core.SyncHint({app = type(rawget(_G, "QuestbondData")) == "table", now = now,
    loaded = sync.loaded, ownChanged = sync.q ~= nil and (st.q ~= sync.q or st.lvl ~= sync.lvl), hinted = sync.hinted,
    combat = combat})
  return {stale = stale, remind = remind, combat = combat, minutes = math.floor((now - sync.loaded) / 60)}
end

function ns.CheckSync(entering)
  local s = ns.SyncState(entering == true)
  if s.remind then sync.hinted = GetTime(); msg(L.SYNC_REMIND) end
  if ns.UI and ns.UI.SyncButton then ns.UI.SyncButton(s) end
  if ns.Tracker and ns.Tracker.SyncButton then ns.Tracker.SyncButton(s) end
  return s
end

-- Called from a button click or /qb reload (both hardware events, as ReloadUI requires).
function ns.SyncNow()
  if inCombat() then msg(L.SYNC_COMBAT); return false end
  refreshOwn()          -- the reload writes the SavedVariables: take the newest quests along
  msg(L.SYNC_RELOAD)
  local reload = (C_UI and C_UI.Reload) or ReloadUI
  if reload then reload() end
  return true
end

-------------------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------------------
-- Normalized realm ("" on WoW Forever, whose realms have no name).
function ns.ReadRealm()
  local r = GetNormalizedRealmName and GetNormalizedRealmName()
  if not Q.open(r) or r == "" then r = GetRealmName and GetRealmName() end
  if not Q.open(r) then r = "" end
  return (r:gsub("[%s]", ""))
end

-- Any spelling of a character ("Luigi Beton", "luigi-beton", "Bert", "Bert-Realm") -> key.
function ns.Norm(name) return Core.ParseName(name, ns.realm, ns.surnames) end

-- SavedVariables schema. 2 = names per Core.ParseName (WoW Forever "First Surname").
local SCHEMA = 2

-- One-time repair of entries stored by 0.1/0.2 with the old name rule, which split
-- "Luigi-Beton" into name "Luigi" + realm "Beton". Repaired where unambiguous, otherwise
-- removed; every change of the group list is reported in chat.
function ns.MigrateNames()
  if (db.schema or 1) >= SCHEMA then return end
  local newer = function(a, b)
    return ((type(b) == "table" and b.v or 0) > (type(a) == "table" and a.v or 0)) and b or a
  end
  for _, c in ipairs(Core.RepairKeys(db.members, ns.Norm)) do
    if c.new then msg(L.REPAIRED:format(c.old, c.new)) else msg(L.DROPPED:format(c.old)) end
  end
  local n = #Core.RepairKeys(db.chars, ns.Norm, newer)
  Core.RepairKeys(db.seen, ns.Norm)
  Core.RepairKeys(db.own, ns.Norm)
  if n > 0 and ns.debug then msg(L.DEBUG_REPAIRED:format(n)) end
  db.schema = SCHEMA
end

-- /qb clear: empty the list and the friends' states, keep my own characters.
local function clearAll()
  local own = db.own or {}
  for char in pairs(db.chars) do
    if char ~= ns.me and not own[char] then db.chars[char] = nil end
  end
  for _, t in ipairs({db.members, db.seen}) do for k in pairs(t) do t[k] = nil end end
  membersCache = nil
  msg(L.CLEARED)
  if ns.Tracker then ns.Tracker.Refresh() end
  if ns.UI then ns.UI.Refresh() end
end

-- Deep copy (used once to take over the SavedVariables of the old name).
local function copy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = copy(v) end
  return c
end

local function init()
  -- Renamed from Hearthbound (0.6.0). SavedVariables belong to an addon, so HearthboundDB only
  -- exists here if the old Hearthbound addon was still loaded in this session; then it is copied
  -- once. Without the old folder the client never reads Hearthbound.lua (the companion app
  -- copies that file to Questbond.lua instead, see wow.go MigrateSavedVariables).
  local old = rawget(_G, "HearthboundDB")
  if QuestbondDB == nil and type(old) == "table" then QuestbondDB = copy(old) end
  QuestbondDB = QuestbondDB or {}
  db = QuestbondDB
  db.members = db.members or {}
  db.chars = db.chars or {}
  db.seen = db.seen or {}
  db.names = db.names or {}
  db.own = db.own or {}
  db.names[ns.locale] = db.names[ns.locale] or {}
  ns.db = db
  ns.nameCache = db.names[ns.locale]
  ns.realm = ns.ReadRealm()
  local full = GetUnitName and GetUnitName("player", true)
  local first, second = (UnitFullName or UnitName)("player")
  ns.me, ns.surnames = Core.Identity(Q.open(full) and full or nil, first, second, ns.realm)
  if not ns.me then msg(L.NO_NAME); return false end
  ns.MigrateNames()
  db.chars[ns.me] = db.chars[ns.me] or {}
  -- Characters played on this account: the companion app uploads only these.
  db.own = db.own or {}
  db.own[ns.me] = true
  -- Drop anything that is not on the list (e.g. after a manual edit).
  local members = ns.Members()
  for char in pairs(db.chars) do if not members[char] then db.chars[char] = nil end end
  ns.MergeCompanion()
  Comm.Init()
  if ns.Tracker then ns.Tracker.Init(db) end
  if ns.Minimap then ns.Minimap.Init(db) end
  sync.loaded = GetTime()
  C_Timer.After(8, function() refreshOwn(); syncBaseline(); ns.GossipRound(true); ns.CheckSync() end)
  C_Timer.NewTicker(GOSSIP_EVERY, function() ns.GossipRound(false) end)
  C_Timer.NewTicker(60, ns.CheckSync)
end

f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(_, ev, ...)
  if ev == "PLAYER_LOGIN" then
    if init() == false then return end
    for _, e in ipairs({"QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_LOG_UPDATE",
      "PLAYER_LEVEL_UP", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON",
      "QUEST_DATA_LOAD_RESULT", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED"}) do
      pcall(f.RegisterEvent, f, e)
    end
  elseif ev == "PLAYER_REGEN_ENABLED" or ev == "PLAYER_REGEN_DISABLED" then
    if ns.Tracker then ns.Tracker.OnEvent(ev) end
    ns.CheckSync(ev == "PLAYER_REGEN_DISABLED")
  elseif ev == "CHAT_MSG_ADDON" then
    Comm.OnAddonMessage(...)
  elseif ev == "QUEST_DATA_LOAD_RESULT" then
    local id, ok = ...
    if Q.OnQuestLoaded(id, ok) then
      if ns.UI then ns.UI.RefreshSoon() end
      if ns.Tracker then ns.Tracker.Refresh() end
    end
  elseif ev == "GROUP_ROSTER_UPDATE" then
    ns.ScheduleGossip(5)
  elseif ev == "QUEST_TURNED_IN" or ev == "PLAYER_LEVEL_UP" then
    scheduleRefresh(1.5)
    if ns.Tracker then ns.Tracker.OnEvent(ev) end
  else
    scheduleRefresh(3)
    if ns.Tracker then ns.Tracker.OnEvent(ev) end
  end
end)

-------------------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------------------
SLASH_QUESTBOND1 = "/qb"
SLASH_QUESTBOND2 = "/hb"           -- old name Hearthbound (0.4-0.5), kept as alias
SLASH_QUESTBOND3 = "/gs"           -- old name GruppenStand (up to 0.3), kept as alias
SLASH_QUESTBOND4 = "/questbond"
SlashCmdList.QUESTBOND = function(input)
  local cmd, arg = (input or ""):match("^(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" then
    if ns.UI then ns.UI.Toggle() end
  elseif cmd == "add" and arg ~= "" then addMember(arg)
  elseif (cmd == "remove" or cmd == "del") and arg ~= "" then removeMember(arg)
  elseif cmd == "clear" then clearAll()
  elseif cmd == "tracker" then if ns.Tracker then ns.Tracker.Slash(arg) end
  elseif cmd == "minimap" or cmd == "knopf" or cmd == "button" then if ns.Minimap then ns.Minimap.Slash(arg) end
  elseif cmd == "abgabe" or cmd == "turnin" then if ns.Tracker then ns.Tracker.SlashTurnIn(arg) end
  elseif cmd == "list" then
    local t = {}
    for char in pairs(db.members) do t[#t + 1] = char end
    table.sort(t)
    msg(#t > 0 and L.LIST:format(table.concat(t, ", ")) or L.EMPTY_LIST)
  elseif cmd == "sync" then
    for char in pairs(db.members) do Comm.offlineUntil[char] = nil end
    refreshOwn(); ns.GossipRound(true); msg(L.SYNCING)
    if Comm.Lockdown() then msg(L.LOCKDOWN) end
  elseif cmd == "reload" or cmd == "now" then ns.SyncNow()
  elseif cmd == "status" then
    local st = db.chars[ns.me]
    msg(L.STATUS:format(st.v or 0, Core.Count(Core.Decode(st.q or "") or {}), Comm.QueueSize(),
      Comm.Lockdown() and L.TR_ON or L.TR_OFF))
    if ns.companion then
      msg(L.COMPANION:format(ns.companion.t and date("%Y-%m-%d %H:%M", ns.companion.t) or "?", ns.companion.n))
    end
  elseif cmd == "debug" then
    local a = arg:lower()
    local on
    if a == "off" or a == "aus" then on = false elseif a == "on" or a == "an" then on = true else on = not ns.debug end
    if on and not ns.debug then
      ns.debug = true; traceHeader()
    elseif not on and ns.debug then
      ns.Trace("debug off"); ns.debug = false
    end
    msg(L.DEBUG:format(ns.debug and L.TR_ON or L.TR_OFF))
    if not ns.debug then msg(L.DEBUG_SAVE) end
  else msg(L.HELP) end
end
