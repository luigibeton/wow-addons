-- GruppenStand: who of your friends has done which quest, where they are, what to catch up.
-- Only characters on your own group list (/gs add) are synced, stored, relayed and shown.
local addonName, ns = ...
local Core, Q, Comm, L = ns.Core, ns.Quests, ns.Comm, ns.L

local GOSSIP_EVERY = 120   -- seconds between digest rounds to online friends
local f = CreateFrame("Frame")
local db

local function msg(text) print("|cff7fb8d8GruppenStand:|r " .. text) end
ns.Print = msg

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
  local key = Core.NormalizeName(name, ns.realm)
  if not key then msg(L.HELP); return end
  key = ns.MemberKey(key) or key
  db.members[key] = true
  membersCache = nil
  msg(L.ADDED:format(key))
  Comm.offlineUntil[key] = nil
  Comm.SendDigest(key, true)
  if ns.UI then ns.UI.Refresh() end
end
ns.AddMember = addMember

local function removeMember(name)
  local key = ns.MemberKey(Core.NormalizeName(name, ns.realm) or name)
  if not key or key == ns.me or not db.members[key] then msg(L.NOT_FOUND:format(name or "?")); return end
  db.members[key] = nil
  db.chars[key] = nil      -- we keep data only for characters on the list
  db.seen[key] = nil
  membersCache = nil
  msg(L.REMOVED:format(key))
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
end

-- Optional companion app: states of friends who were never online at the same time.
-- The app writes them into the small addon GruppenStandData, loaded at login/reload.
-- Without the app GruppenStandData is nil and nothing happens.
function ns.MergeCompanion()
  local data = rawget(_G, "GruppenStandData")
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
-- Events
-------------------------------------------------------------------------------------------
local function init()
  GruppenStandDB = GruppenStandDB or {}
  db = GruppenStandDB
  db.members = db.members or {}
  db.chars = db.chars or {}
  db.seen = db.seen or {}
  db.names = db.names or {}
  db.names[ns.locale] = db.names[ns.locale] or {}
  ns.db = db
  ns.nameCache = db.names[ns.locale]
  ns.realm = GetNormalizedRealmName and GetNormalizedRealmName() or (GetRealmName() or ""):gsub("%s", "")
  ns.me = Core.NormalizeName(UnitName("player"), ns.realm)
  db.chars[ns.me] = db.chars[ns.me] or {}
  -- Characters played on this account: the companion app uploads only these.
  db.own = db.own or {}
  db.own[ns.me] = true
  -- Drop anything that is not on the list (e.g. after a manual edit).
  local members = ns.Members()
  for char in pairs(db.chars) do if not members[char] then db.chars[char] = nil end end
  ns.MergeCompanion()
  Comm.Init()
  C_Timer.After(8, function() refreshOwn(); ns.GossipRound(true) end)
  C_Timer.NewTicker(GOSSIP_EVERY, function() ns.GossipRound(false) end)
end

f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(_, ev, ...)
  if ev == "PLAYER_LOGIN" then
    init()
    for _, e in ipairs({"QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_LOG_UPDATE",
      "PLAYER_LEVEL_UP", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON",
      "QUEST_DATA_LOAD_RESULT", "GROUP_ROSTER_UPDATE"}) do
      pcall(f.RegisterEvent, f, e)
    end
  elseif ev == "CHAT_MSG_ADDON" then
    Comm.OnAddonMessage(...)
  elseif ev == "QUEST_DATA_LOAD_RESULT" then
    local id, ok = ...
    if Q.OnQuestLoaded(id, ok) and ns.UI then ns.UI.RefreshSoon() end
  elseif ev == "GROUP_ROSTER_UPDATE" then
    ns.ScheduleGossip(5)
  elseif ev == "QUEST_TURNED_IN" or ev == "PLAYER_LEVEL_UP" then
    scheduleRefresh(1.5)
  else
    scheduleRefresh(3)
  end
end)

-------------------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------------------
SLASH_GRUPPENSTAND1 = "/gs"
SLASH_GRUPPENSTAND2 = "/gruppenstand"
SlashCmdList.GRUPPENSTAND = function(input)
  local cmd, arg = (input or ""):match("^(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" then
    if ns.UI then ns.UI.Toggle() end
  elseif cmd == "add" and arg ~= "" then addMember(arg)
  elseif (cmd == "remove" or cmd == "del") and arg ~= "" then removeMember(arg)
  elseif cmd == "list" then
    local t = {}
    for char in pairs(db.members) do t[#t + 1] = char end
    table.sort(t)
    msg(#t > 0 and L.LIST:format(table.concat(t, ", ")) or L.EMPTY_LIST)
  elseif cmd == "sync" then
    for char in pairs(db.members) do Comm.offlineUntil[char] = nil end
    refreshOwn(); ns.GossipRound(true); msg(L.SYNCING)
    if Comm.Lockdown() then msg(L.LOCKDOWN) end
  elseif cmd == "status" then
    local st = db.chars[ns.me]
    msg(L.STATUS:format(st.v or 0, Core.Count(Core.Decode(st.q or "") or {}), Comm.QueueSize(),
      tostring(Comm.Lockdown())))
    if ns.companion then
      msg(L.COMPANION:format(ns.companion.t and date("%Y-%m-%d %H:%M", ns.companion.t) or "?", ns.companion.n))
    end
  elseif cmd == "debug" then
    ns.debug = not ns.debug; msg("debug " .. tostring(ns.debug))
  else msg(L.HELP) end
end
