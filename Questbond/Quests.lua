-- Game knowledge: own quest data from the client, localized names, optional QuestieDB facts.
-- Names always come in the game's language: client API first (C_QuestLog.GetTitleForQuestID),
-- then QuestieDB (it carries localized quest names), else ask the server and refresh later.
local _, ns = ...
local Q = {}
ns.Quests = Q

local secret = issecretvalue or function() return false end
local function open(v) return v ~= nil and not secret(v) end
Q.open = open

-------------------------------------------------------------------------------------------
-- Own state from the client
-------------------------------------------------------------------------------------------
function Q.CompletedSet()
  local set = {}
  if C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then
    local ids = C_QuestLog.GetAllCompletedQuestIDs()
    if open(ids) then
      for _, id in ipairs(ids) do if open(id) then set[id] = true end end
    end
  elseif GetQuestsCompleted then
    local t = GetQuestsCompleted()
    if open(t) then for id in pairs(t) do set[id] = true end end
  end
  return set
end

function Q.LogSet()
  local set = {}
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
      local info = C_QuestLog.GetInfo(i)
      if info and not info.isHeader and open(info.questID) and info.questID > 0 then set[info.questID] = true end
    end
  elseif GetNumQuestLogEntries and GetQuestLogTitle then
    for i = 1, GetNumQuestLogEntries() do
      local _, _, _, isHeader, _, _, _, id = GetQuestLogTitle(i)
      if not isHeader and open(id) and id > 0 then set[id] = true end
    end
  end
  return set
end

function Q.PlayerFacts()
  local lvl = UnitLevel("player")
  local _, _, raceID = UnitRace("player")
  local _, _, classID = UnitClass("player")
  local fac = UnitFactionGroup("player")
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  return {
    lvl = open(lvl) and lvl or nil,
    race = open(raceID) and raceID or nil,
    class = open(classID) and classID or nil,
    fac = open(fac) and (fac == "Alliance" and "A" or fac == "Horde" and "H" or "N") or "N",
    map = open(map) and map or nil,
  }
end

-------------------------------------------------------------------------------------------
-- Localized names for IDs (zones, classes, races)
-------------------------------------------------------------------------------------------
function Q.MapName(uiMapID)
  if not uiMapID then return nil end
  local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(uiMapID)
  return info and info.name
end

function Q.AreaName(areaID)
  if not areaID or areaID <= 0 then return nil end
  local n = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(areaID)
  return open(n) and n ~= "" and n or nil
end

function Q.ClassName(classID)
  if not classID or classID == 0 then return nil end
  local info = C_CreatureInfo and C_CreatureInfo.GetClassInfo and C_CreatureInfo.GetClassInfo(classID)
  if info then return info.className, info.classFile end
  if GetClassInfo then local n, file = GetClassInfo(classID); return n, file end
end

function Q.ClassColor(classID)
  local _, file = Q.ClassName(classID)
  local c = file and (RAID_CLASS_COLORS or {})[file]
  return c and c.colorStr or "ffd0d0d0"
end

-------------------------------------------------------------------------------------------
-- QuestieDB (optional). Global QuestDB is published by the QuestieDB addon.
-------------------------------------------------------------------------------------------
local QDB
function Q.HasQuestie()
  if QDB ~= nil then return QDB ~= false end
  local lib = rawget(_G, "LibQuestieDB")
  local qdb = rawget(_G, "QuestDB")
  if lib and qdb and qdb.name and (not lib.RequireContract or lib.RequireContract(5)) then
    QDB = qdb
  else
    QDB = false
  end
  return QDB ~= false
end

local infoCache = {}
local function safe(fn, id)
  local ok, v = pcall(fn, id)
  if ok then return v end
end
-- Facts for Core's catch-up logic, or nil without Questie / unknown quest.
function Q.Info(id)
  local c = infoCache[id]
  if c ~= nil then return c or nil end
  if not Q.HasQuestie() or not safe(QDB.Exists, id) then infoCache[id] = false; return nil end
  local qi = {
    id = id,
    zone = safe(QDB.zoneOrSort, id) or 0,
    req = safe(QDB.requiredLevel, id),
    lvl = safe(QDB.questLevel, id),
    races = safe(QDB.requiredRaces, id) or 0,
    classes = safe(QDB.requiredClasses, id) or 0,
    pre = safe(QDB.preQuestGroup, id),
    preAny = safe(QDB.preQuestSingle, id),
    excl = safe(QDB.exclusiveTo, id),
    breadcrumbFor = safe(QDB.breadcrumbForQuestId, id),
  }
  infoCache[id] = qi
  return qi
end

-- Zone label for a Questie zoneOrSort key (positive: area ID, negative: quest category).
function Q.ZoneLabel(key)
  if key and key > 0 then return Q.AreaName(key) or ns.L.UNKNOWN_ZONE end
  if key and key < 0 then return ns.L.OTHER_CATEGORY end
  return ns.L.UNKNOWN_ZONE
end

-- Zone index (zoneOrSort -> quest ids) for the "Together" list, built in slices so opening
-- the window never freezes the game. Calls done() once ready.
local zoneIndex, building
function Q.ZoneIndex() return zoneIndex end
function Q.BuildZoneIndex(done)
  if zoneIndex or building or not Q.HasQuestie() then return end
  local ok, ids = pcall(QDB.GetAllIds)
  if not ok or type(ids) ~= "table" then return end
  building = true
  local idx, i = {}, 1
  local ticker
  ticker = C_Timer.NewTicker(0.02, function()
    local stop = math.min(i + 400, #ids)
    for k = i, stop do
      local qi = Q.Info(ids[k])
      if qi and qi.zone and qi.zone ~= 0 then
        local t = idx[qi.zone]; if not t then t = {}; idx[qi.zone] = t end
        t[#t + 1] = ids[k]
      end
    end
    i = stop + 1
    if i > #ids then
      ticker:Cancel(); zoneIndex = idx; building = false
      if done then done() end
    end
  end)
end

-------------------------------------------------------------------------------------------
-- Quest names (localized), cached per locale in SavedVariables, loaded on demand.
-------------------------------------------------------------------------------------------
local pending = {}
function Q.Name(id)
  local cache = ns.nameCache
  local n = cache and cache[id]
  if n then return n end
  if C_QuestLog and C_QuestLog.GetTitleForQuestID then n = C_QuestLog.GetTitleForQuestID(id) end
  if (not open(n) or n == "") and Q.HasQuestie() then n = safe(QDB.name, id) end
  if open(n) and n ~= "" then
    if cache then cache[id] = n end
    return n
  end
  if not pending[id] and C_QuestLog and C_QuestLog.RequestLoadQuestByID then
    pending[id] = true
    C_QuestLog.RequestLoadQuestByID(id)
  end
  return nil
end

-- QUEST_DATA_LOAD_RESULT handler; returns true if a name became available.
function Q.OnQuestLoaded(id, success)
  if pending[id] ~= true then return false end
  pending[id] = "done" -- ask the server only once per session
  return success and Q.Name(id) ~= nil
end

-- Can the quest be picked up at all (has a starter, not hidden by Questie's corrections)?
-- Used to keep the "Together" list free of removed or internal quests.
function Q.Obtainable(id)
  if not Q.HasQuestie() then return true end
  local mods = rawget(_G, "QuestieLoader") and QuestieLoader._modules
  local corr = mods and mods.QuestieCorrections
  local hidden = corr and corr.hiddenQuests
  if hidden and hidden[id] then
    local bl = mods.QuestieQuestBlacklist
    if not (bl and bl.HIDE_ON_MAP and hidden[id] == bl.HIDE_ON_MAP) then return false end
  end
  local sb = safe(QDB.startedBy, id)
  if type(sb) ~= "table" then return false end
  for i = 1, 3 do if type(sb[i]) == "table" and next(sb[i]) then return true end end
  return false
end

-------------------------------------------------------------------------------------------
-- Current zone as Questie area ID (Questie's quests carry area IDs in zoneOrSort, the
-- player's position is a uiMapID). Order: Questie's own answer (handles caves and dungeon
-- entrances), Questie's ZoneDB, then by name against the zone index.
-------------------------------------------------------------------------------------------
local function questieModule(name)
  local loader = rawget(_G, "QuestieLoader")
  if not loader or not loader.ImportModule then return nil end
  local ok, m = pcall(loader.ImportModule, loader, name)
  if ok then return m end
end

function Q.CurrentArea()
  local qp = questieModule("QuestiePlayer")
  if qp and qp.GetCurrentZoneId then
    local ok, id = pcall(qp.GetCurrentZoneId, qp)
    if ok and type(id) == "number" and id > 0 then return id end
  end
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if not open(map) or not map then return nil end
  local zdb = questieModule("ZoneDB")
  if zdb and zdb.GetAreaIdByUiMapId then
    local ok, id = pcall(zdb.GetAreaIdByUiMapId, zdb, map)
    if ok and type(id) == "number" and id > 0 then return id end
  end
  local name, idx = Q.MapName(map), zoneIndex
  if name and idx then
    for area in pairs(idx) do
      if area > 0 and Q.AreaName(area) == name then return area end
    end
  end
  return nil
end

-- Name of the current zone for the tracker header.
function Q.CurrentZoneName(area)
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  return (area and Q.AreaName(area)) or (open(map) and Q.MapName(map)) or ns.L.UNKNOWN_ZONE
end

-- Open Questie's Journey on the quests of a zone (Questie has no public call for a single
-- quest and none for map points without coordinates). Returns true if Questie took it.
function Q.OpenInQuestie(area)
  local qj = questieModule("QuestieJourney")
  if qj and qj.OpenSource and area then
    local ok = pcall(qj.OpenSource, "zone:" .. area)
    return ok
  end
  return false
end
