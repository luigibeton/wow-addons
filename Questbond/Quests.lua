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

-- What Questbond finds of Questie (for /qb debug and the messages of OpenInQuestie).
-- QuestieLoader:ImportModule never returns nil: an unknown name gets an empty table
-- (Questie Modules/Libs/QuestieLoader.lua), so a module is judged by its functions.
function Q.QuestieState()
  local s = {loader = rawget(_G, "QuestieLoader") ~= nil}
  local addon = rawget(_G, "Questie")
  s.addon = type(addon) == "table"
  s.started = s.addon and addon.started == true
  local meta = C_AddOns and C_AddOns.GetAddOnMetadata
  if meta then
    local ok, v = pcall(meta, "Questie", "Version")
    if ok and type(v) == "string" then s.version = v end
  end
  local qj = s.loader and questieModule("QuestieJourney")
  if type(qj) == "table" then
    s.openSource = type(qj.OpenSource) == "function"
    s.tabGroup = type(qj.tabGroup) == "table" and type(qj.tabGroup.SelectTab) == "function"
    s.toggle = type(qj.ToggleJourneyWindow) == "function"
    s.zones = type(qj.zones) == "table"
  end
  return s, qj
end

-- The zone tab of Questie's release Journey (12.18.0) shows the zone in its private
-- lastZoneSelection {category, area} or else the player's zone (QuestsByZoneTab.lua
-- _CreateContinentDropdown/_CreateZoneDropdown). Preselect `area` when the Journey lists it,
-- otherwise clear the old choice so the tab falls back to where the player stands.
-- questID: the third slot "<category>\001<questID>" makes the zone tab select that quest and
-- show Questie's quest details (QuestsByZone.lua RestoreSavedQuestSelection: it looks the quest
-- up in every category of the zone, so the category letter only has to be one Questie uses).
local function presetZone(qj, area, questID)
  local sel = type(qj.private) == "table" and qj.private.lastZoneSelection
  if type(sel) ~= "table" then return "nosel" end
  local pick = questID and ("a\001" .. questID) or nil
  for cat, zones in pairs(qj.zones or {}) do
    if type(zones) == "table" and area and zones[area] then
      sel[1], sel[2], sel[3] = cat, area, pick
      return "cat" .. tostring(cat) .. (pick and " quest" or "")
    end
  end
  sel[1], sel[2], sel[3] = nil, nil, nil
  return "player"
end

-- Open Questie's Journey on the quests of a zone, with questID selected where Questie allows it.
-- Returns ok, code, detail. Codes: "opensource" / "zonetab" (opened), "noquestie"
-- (Questie not loaded), "loading" (Questie not started yet), "nojourney" (no known way in
-- this Questie version), "error" (Questie raised one; detail = message).
-- Two Journey generations (checked 05.12.2026 against github.com/Questie/Questie):
--  * release 12.18.0: tabbed window; Questie's own menu entry "Quests by Zone" does
--    QuestieJourney.tabGroup:SelectTab("zone") and ToggleJourneyWindow() if not shown
--    (Modules/QuestieMenu/QuestieMenu.lua). There is no OpenSource.
--  * master after 12.18.0 (not released yet): QuestieJourney.OpenSource("zone:<areaID>"),
--    only zones and factions, no single quest (Modules/Journey/Data/JourneyPlaces.lua).
function Q.OpenInQuestie(area, questID)
  local s, qj = Q.QuestieState()
  local function done(ok, code, detail)
    if ns.Trace then
      ns.Trace(("questie open area=%s quest=%s -> %s %s | version=%s loader=%s addon=%s started=%s openSource=%s tabGroup=%s toggle=%s zones=%s")
        :format(tostring(area), tostring(questID), code, tostring(detail or ""), tostring(s.version), tostring(s.loader), tostring(s.addon),
          tostring(s.started), tostring(s.openSource), tostring(s.tabGroup), tostring(s.toggle), tostring(s.zones)), true)
    end
    return ok, code, detail
  end
  if not s.loader or not s.addon then return done(false, "noquestie") end
  if not s.started then return done(false, "loading") end
  if s.openSource then
    local ok, err = pcall(qj.OpenSource, area and ("zone:" .. area) or nil)
    if ok then return done(true, "opensource") end
    return done(false, "error", err)
  end
  if s.tabGroup and s.toggle then
    local ok, res = pcall(function()
      local preset = presetZone(qj, area, questID)
      qj.tabGroup:SelectTab("zone")
      if not (type(qj.IsShown) == "function" and qj:IsShown()) then qj:ToggleJourneyWindow() end
      return preset
    end)
    if ok then return done(true, "zonetab", res) end
    return done(false, "error", res)
  end
  return done(false, "nojourney")
end

-------------------------------------------------------------------------------------------
-- Turn-in places and objective zones of the quests in my log ("Hier abgeben").
-- Client first: map pins of the finished quest (C_QuestLog.GetQuestsOnMap) and the NPC named
-- in GetQuestLogCompletionText; then QuestieDB (finishedBy -> NpcDB/ObjectDB zoneID).
-- C_QuestLog.GetNextWaypoint is not used for the turn-in: it is a route and may point to a
-- neighbouring zone on the way (Questie notes the same in QuestieCompat.GetQuestUiMapID).
-------------------------------------------------------------------------------------------
local function questieDBs()
  if not Q.HasQuestie() then return nil end
  return rawget(_G, "NpcDB"), rawget(_G, "ObjectDB"), rawget(_G, "ItemDB")
end

-- Name, main zone (Questie area ID) and first spawn there (x, y in 0-100 of that zone's map,
-- QuestieDB spawns = {[areaID] = {{x, y}, ...}}) of an NPC or object.
local function place(db, id)
  if not db or not id then return nil end
  local name = db.name and safe(db.name, id)
  local area = db.zoneID and safe(db.zoneID, id)
  local spawns = db.spawns and safe(db.spawns, id)
  if type(area) ~= "number" or area <= 0 then
    area = nil
    if type(spawns) == "table" then
      for a in pairs(spawns) do if type(a) == "number" and a > 0 and (not area or a < area) then area = a end end
    end
  end
  local x, y
  local at = area and type(spawns) == "table" and spawns[area]
  local first = type(at) == "table" and at[1]
  if type(first) == "table" and type(first[1]) == "number" and type(first[2]) == "number"
    and first[1] >= 0 and first[1] <= 100 and first[2] >= 0 and first[2] <= 100 then
    x, y = first[1], first[2]
  end
  return (open(name) and name ~= "") and name or nil, area, x, y
end

-- QuestieDB's starter/finisher: {npc=, zone=, area=, x=, y=, names={...}} or nil.
local function personDB(field, id)
  local npcDB, objDB = questieDBs()
  if not npcDB then return nil end
  local t = safe(QDB[field], id)
  if type(t) ~= "table" then return nil end
  local first, names = nil, {}
  for g, db in ipairs({npcDB, objDB}) do
    for _, eid in ipairs(type(t[g]) == "table" and t[g] or {}) do
      local name, area, x, y = place(db, eid)
      if name then
        names[#names + 1] = name
        if not first or (not first.area and area) then first = {npc = name, area = area, x = x, y = y} end
      end
    end
  end
  if not first then return nil end
  first.zone, first.names = Q.AreaName(first.area), names
  return first
end
local personCache = {finishedBy = {}, startedBy = {}}
local function cachedPerson(field, id)
  local c = personCache[field]
  if c[id] == nil then c[id] = personDB(field, id) or false end
  return c[id] or nil
end
function Q.FinisherDB(id) return cachedPerson("finishedBy", id) end
function Q.StarterDB(id) return cachedPerson("startedBy", id) end

-- uiMapID of a Questie area ID: Questie's ZoneDB, else the player's map if that is the area.
local function uiMapOfArea(area)
  local zdb = questieModule("ZoneDB")
  if zdb and type(zdb.GetUiMapIdByAreaId) == "function" then
    local ok, id = pcall(zdb.GetUiMapIdByAreaId, zdb, area)
    if ok and type(id) == "number" and id > 0 then return id end
  end
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if open(map) and map and area and Q.CurrentArea() == area then return map end
  return nil
end

-- World map on a zone, with a map pin (user waypoint) at x, y (0-100) if the client allows it
-- there. Through the client only, like Questie on Forever (QuestieCompat.OpenWorldMap: calling
-- WorldMapFrame:SetMapID from addon code would taint the map for the session); not in combat.
-- Forever API (wowaddons.gg/forever-api/C_Map): OpenWorldMap([uiMapID]),
-- CanSetUserWaypointOnMap(uiMapID), SetUserWaypoint(point) -> wasSet.
-- Returns ok, code ("map" / "map+pin" / "combat" / "nomap" / "noapi"), uiMapID.
function Q.ShowOnMap(area, x, y)
  if InCombatLockdown and InCombatLockdown() then return false, "combat" end
  if not (C_Map and C_Map.OpenWorldMap) then return false, "noapi" end
  local ui = uiMapOfArea(area)
  if not ui then return false, "nomap" end
  -- Map first: the pin is set only once the map opened, so a failure leaves no stray pin.
  if not pcall(C_Map.OpenWorldMap, ui) then return false, "noapi", ui end
  local pin = false
  if x and y and C_Map.SetUserWaypoint and C_Map.CanSetUserWaypointOnMap
    and UiMapPoint and UiMapPoint.CreateFromCoordinates then
    local ok, res = pcall(function()
      if not C_Map.CanSetUserWaypointOnMap(ui) then return false end
      return C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(ui, x / 100, y / 100))
    end)
    pin = ok and open(res) and res == true
  end
  return true, pin and "map+pin" or "map", ui
end

-- Questie area IDs of a quest's objectives (creatures, objects, item sources, trigger).
local areaCache = {}
function Q.ObjectiveAreasDB(id)
  if areaCache[id] then return areaCache[id] end
  local npcDB, objDB, itemDB = questieDBs()
  local areas = {}
  if not npcDB then return areas end
  areaCache[id] = areas
  local function addSpawns(db, eid)
    local spawns = db and db.spawns and safe(db.spawns, eid)
    if type(spawns) == "table" then for a in pairs(spawns) do if type(a) == "number" and a > 0 then areas[a] = true end end end
  end
  local obj = safe(QDB.objectives, id)
  if type(obj) == "table" then
    for _, o in ipairs(type(obj[1]) == "table" and obj[1] or {}) do addSpawns(npcDB, type(o) == "table" and o[1]) end
    for _, o in ipairs(type(obj[2]) == "table" and obj[2] or {}) do addSpawns(objDB, type(o) == "table" and o[1]) end
    for _, o in ipairs(type(obj[3]) == "table" and obj[3] or {}) do
      local item = type(o) == "table" and o[1]
      if item and itemDB then
        for _, n in ipairs(itemDB.npcDrops and safe(itemDB.npcDrops, item) or {}) do addSpawns(npcDB, n) end
        for _, n in ipairs(itemDB.objectDrops and safe(itemDB.objectDrops, item) or {}) do addSpawns(objDB, n) end
      end
    end
  end
  local trig = QDB.triggerEnd and safe(QDB.triggerEnd, id)
  if type(trig) == "table" and type(trig[2]) == "table" then
    for a in pairs(trig[2]) do if type(a) == "number" and a > 0 then areas[a] = true end end
  end
  return areas
end

-- Quest log: list of {id=, index=, header=, complete=} in log order.
function Q.LogDetails()
  local out, header = {}, nil
  local CQ = C_QuestLog
  local function done(id, flag)
    if CQ and CQ.ReadyForTurnIn then local v = CQ.ReadyForTurnIn(id); if open(v) and v then return true end end
    if CQ and CQ.IsComplete then local v = CQ.IsComplete(id); if open(v) and v then return true end end
    return flag == true or flag == 1
  end
  if CQ and CQ.GetNumQuestLogEntries and CQ.GetInfo then
    for i = 1, CQ.GetNumQuestLogEntries() do
      local info = CQ.GetInfo(i)
      if info and info.isHeader then header = open(info.title) and info.title or nil
      elseif info and open(info.questID) and info.questID > 0 then
        out[#out + 1] = {id = info.questID, index = i, header = header, complete = done(info.questID, info.isComplete)}
      end
    end
  elseif GetNumQuestLogEntries and GetQuestLogTitle then
    for i = 1, GetNumQuestLogEntries() do
      local title, _, _, isHeader, _, isComplete, _, id = GetQuestLogTitle(i)
      if isHeader then header = open(title) and title or nil
      elseif open(id) and id and id > 0 then
        out[#out + 1] = {id = id, index = i, header = header, complete = done(id, isComplete)}
      end
    end
  end
  return out
end

local function uiMapForArea(area)
  if not area then return nil end
  local zdb = questieModule("ZoneDB")
  if zdb and zdb.GetUiMapIdByAreaId then
    local ok, m = pcall(zdb.GetUiMapIdByAreaId, zdb, area)
    if ok and type(m) == "number" and m > 0 then return m end
  end
end

local function onMap(id, map)
  if not map or not (C_QuestLog and C_QuestLog.GetQuestsOnMap) then return false end
  local ok, pins = pcall(C_QuestLog.GetQuestsOnMap, map)
  if not ok or not open(pins) or type(pins) ~= "table" then return false end
  for _, p in ipairs(pins) do if type(p) == "table" and open(p.questID) and p.questID == id then return true end end
  return false
end

-- Client's statement about the turn-in of a finished quest: {npc=, zone=} or nil.
local function turnInClient(e, db, curMap)
  if not e.complete then return nil end
  local t = {}
  local dbMap = db and uiMapForArea(db.area)
  if dbMap and onMap(e.id, dbMap) then t.zone = Q.MapName(dbMap)
  elseif curMap and curMap ~= dbMap and onMap(e.id, curMap) then t.zone = Q.MapName(curMap) end
  if GetQuestLogCompletionText and db and db.names then
    local ok, text = pcall(GetQuestLogCompletionText, e.index)
    if ok and open(text) then t.npc = ns.Core.NameInText(text, db.names) end
  end
  if t.zone or t.npc then return t end
end

-- Turn-in info for every quest in my log plus the sections for the zone I am in.
-- here = {area=, name=, map=} (Questie area ID, zone name, uiMapID). Returns entries
-- {id=, complete=, listed=, ti=, objHere=, start=} (see Core.TurnIn / Core.TurnInSections).
function Q.LogTurnIns(here)
  local list = {}
  here = here or {}
  for _, e in ipairs(Q.LogDetails()) do
    local db = Q.FinisherDB(e.id)
    local qi = Q.Info(e.id)
    local listed = e.header or (qi and qi.zone ~= 0 and Q.ZoneLabel(qi.zone)) or nil
    local client = turnInClient(e, db, here.map)
    local ti = ns.Core.TurnIn(client, db, listed)
    if ti then
      -- The area ID belongs to QuestieDB's zone; drop it when the client named another zone.
      ti.area = (not ti.conflict and db) and db.area or nil
    end
    local objHere = false
    if not e.complete then
      objHere = onMap(e.id, here.map)
      if not objHere and here.area then objHere = Q.ObjectiveAreasDB(e.id)[here.area] or false end
    end
    list[#list + 1] = {id = e.id, complete = e.complete, listed = listed, ti = ti, objHere = objHere}
  end
  return list
end

-- Turn-in of one quest in my log (tooltips, quest window), nil if unknown or not in the log.
function Q.TurnInFor(id, entries)
  for _, e in ipairs(entries or Q.LogTurnIns(nil)) do if e.id == id then return e.ti end end
end
