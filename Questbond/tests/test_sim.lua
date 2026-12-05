-- Simulation: loads the whole addon into three fake WoW clients and lets them talk over a
-- fake whisper bus. Run from the Questbond folder: lua tests/test_sim.lua  (Lua 5.2+)
local FILES = {"Locales.lua", "Core.lua", "Quests.lua", "Comm.lua", "Main.lua", "UI.lua", "Tracker.lua", "Minimap.lua"}

local clock = 0
local bus = {}            -- pending deliveries {to=, from=, prefix=, text=}
local clients = {}
local online = {}

local function noopObj()
  local o = {}
  return setmetatable(o, {__index = function(t, k)
    if k == "GetStringHeight" then return function() return 10 end end
    if k == "GetText" then return function() return "" end end
    if k == "SetText" then return function(_, v) t._text = v end end
    if k == "IsShown" then return function() return rawget(t, "_shown") end end
    if k == "Show" then return function() t._shown = true end end
    if k == "Hide" then return function() t._shown = false end end
    if k == "GetPoint" then return function() return "CENTER", nil, "CENTER", 0, 0 end end
    if k == "GetParent" then return function() return noopObj() end end
    if k == "SetScript" then return function(_, ev, fn) t["_" .. ev] = fn end end
    if k == "RegisterEvent" then return function(_, e) local ev = rawget(t, "_events") or {}; rawset(t, "_events", ev); ev[e] = true end end
    return function() return noopObj() end
  end})
end

local function newClient(name, realm, quests, opts)
  -- opts.surname: WoW Forever client ("Luigi Beton"): the sender and whisper form is the full
-- name without realm, UnitName/UnitFullName return the surname as second value.
  local c = {name = name, realm = realm, full = opts.surname and (name .. " " .. opts.surname) or (name .. "-" .. realm), timers = {}, frames = {}, printed = {}, filters = {}}
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.GetLocale = function() return opts.locale or "enUS" end
  env.date = os.date
  env.QuestbondData = opts.data          -- companion app data (QuestbondData addon)
  env.QuestbondDB = opts.db              -- SavedVariables from an earlier session
  env.HearthboundDB = opts.olddb         -- old addon name, only set if Hearthbound is still loaded
  env.issecretvalue = function() return false end
  env.GetTime = function() return clock end
  env.time = function() return 1700000000 + math.floor(clock) end
  env.GetServerTime = env.time
  env.UnitName = function(u) if u == "player" then return name, opts.surname end end
  env.UnitFullName = function(u) if u == "player" then return name, opts.surname or realm end end
  env.GetUnitName = function(u) if u == "player" then return opts.surname and c.full or name end end
  env.UnitLevel = function() return c.level end
  env.UnitRace = function() return "Human", "Human", 1 end
  env.UnitClass = function() return "Warrior", "WARRIOR", 1 end
  env.UnitFactionGroup = function() return "Alliance" end
  env.UnitExists = function() return false end
  env.UnitIsConnected = function() return false end
  env.GetNormalizedRealmName = function() return realm end
  env.GetRealmName = function() return realm end
  env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
  env.UISpecialFrames = {}
  env.tinsert = table.insert
  env.RAID_CLASS_COLORS = {}
  env.SlashCmdList = {}
  env.print = function(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end c.printed[#c.printed + 1] = table.concat(t, " ") end
  env.CreateFrame = function() local fr = noopObj(); c.frames[#c.frames + 1] = fr; return fr end
  env.ChatFrame_AddMessageEventFilter = function(ev, fn) c.filters[ev] = fn end
  env.C_Map = {GetBestMapForUnit = function() return c.map end, GetMapInfo = function(id) return {name = (opts.mapNames or {})[id] or ("Map" .. id)} end,
    GetAreaInfo = function(id) return (opts.areaNames or {})[id] or ("Area" .. id) end}
  env.InCombatLockdown = function() return c.combat or false end
  env.Minimap = opts.minimap and noopObj() or nil
  env.GetCursorPosition = function() return 0, 0 end
  if opts.questie then
    -- Fake QuestieDB: facts[id] = {zone=, lvl=, req=, races=, classes=, pre=, excl=}
    local facts = opts.questie
    local ids = {}
    for id in pairs(facts) do ids[#ids + 1] = id end
    table.sort(ids)
    local function field(k) return function(id) return facts[id] and facts[id][k] end end
    env.LibQuestieDB = {RequireContract = function() return true end}
    env.QuestDB = {name = function(id) return "Quest " .. id end, Exists = function(id) return facts[id] ~= nil end,
      zoneOrSort = field("zone"), requiredLevel = field("req"), questLevel = field("lvl"),
      requiredRaces = field("races"), requiredClasses = field("classes"), preQuestGroup = field("pre"),
      preQuestSingle = field("preAny"), exclusiveTo = field("excl"), breadcrumbForQuestId = field("bc"),
      startedBy = function(id) return facts[id] and not facts[id].noStart and (facts[id].start or {{1}}) or nil end,
      finishedBy = function(id) return facts[id] and (facts[id].fin or {}) end,
      objectives = function(id) return facts[id] and (facts[id].obj or {}) end,
      GetAllIds = function() return ids end}
    -- Fake NpcDB: npcs[id] = {name=, zone=}
    local npcs = opts.npcs or {}
    env.NpcDB = {name = function(id) return npcs[id] and npcs[id].name end,
      zoneID = function(id) return npcs[id] and npcs[id].zone end,
      spawns = function(id) return npcs[id] and {[npcs[id].zone] = {{50, 50}}} end}
  end
  env.C_QuestLog = {
    GetAllCompletedQuestIDs = function() local t = {} for id in pairs(c.quests) do t[#t + 1] = id end table.sort(t) return t end,
    -- c.log: quest log rows {title=, isHeader=} / {questID=, done=}; c.pins: uiMapID -> {questID,...}
    GetNumQuestLogEntries = function() return #(c.log or {}) end,
    GetInfo = function(i) local e = (c.log or {})[i]; return e and {title = e.title, isHeader = e.isHeader, questID = e.questID} end,
    IsComplete = function(id) for _, e in ipairs(c.log or {}) do if e.questID == id then return e.done or false end end return false end,
    GetQuestsOnMap = function(map) local t = {} for _, id in ipairs((c.pins or {})[map] or {}) do t[#t + 1] = {questID = id, x = 0.5, y = 0.5} end return t end,
    GetTitleForQuestID = function(id) return "Quest " .. id end,
  }
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, text, channel, target)
      assert(#text <= 255, "message too long: " .. #text)
      assert(#prefix <= 16)
      c.sent = (c.sent or 0) + 1
      bus[#bus + 1] = {to = target, from = c.full, prefix = prefix, text = text, channel = channel}
      return 0
    end,
    InChatMessagingLockdown = function() return false end,
  }
  env.C_Timer = {
    After = function(d, fn) c.timers[#c.timers + 1] = {at = clock + d, fn = fn} end,
    NewTimer = function(d, fn) local t = {at = clock + d, fn = fn}; t.Cancel = function() t.dead = true end; c.timers[#c.timers + 1] = t; return t end,
    NewTicker = function(d, fn) local t = {at = clock + d, every = d, fn = fn}; t.Cancel = function() t.dead = true end; c.timers[#c.timers + 1] = t; return t end,
  }
  c.env, c.quests, c.level, c.map = env, quests, opts.level or 10, opts.map or 1429
  local ns = {}
  for _, file in ipairs(FILES) do
    local chunk = assert(loadfile(file, "t", env))
    chunk("Questbond", ns)
  end
  c.ns = ns
  -- deliver PLAYER_LOGIN
  for _, fr in ipairs(c.frames) do
    local ev, h = rawget(fr, "_events"), rawget(fr, "_OnEvent")
    if ev and ev.PLAYER_LOGIN and h then h(fr, "PLAYER_LOGIN"); c.eventFrame = fr end
  end
  clients[c.full] = c
  online[c.full] = true
  return c
end

local function fire(c, ev, ...) rawget(c.eventFrame, "_OnEvent")(c.eventFrame, ev, ...) end
local function slash(c, text) c.env.SlashCmdList.QUESTBOND(text) end

local function step(dt)
  clock = clock + dt
  for _, c in pairs(clients) do
    local due = {}
    for _, t in ipairs(c.timers) do if not t.dead and t.at <= clock then due[#due + 1] = t end end
    for _, t in ipairs(due) do
      if t.every then t.at = t.at + t.every else t.dead = true end
      t.fn()
    end
  end
  local deliver = bus; bus = {}
  for _, m in ipairs(deliver) do
    local from = clients[m.from]
    -- Like the client: a whisper to "Bert" means "Bert" on the sender's own realm.
    if not clients[m.to] and from and from.realm ~= "" and clients[m.to .. "-" .. from.realm] then
      m.to = m.to .. "-" .. from.realm
    end
    local target = clients[m.to]
    if target and online[m.to] then
      fire(target, "CHAT_MSG_ADDON", m.prefix, m.text, m.channel, m.from)
    elseif from then
      local text = from.env.ERR_CHAT_PLAYER_NOT_FOUND_S:format(m.to)
      local hidden = from.filters.CHAT_MSG_SYSTEM and from.filters.CHAT_MSG_SYSTEM(nil, "CHAT_MSG_SYSTEM", text)
      from.notFoundShown = (from.notFoundShown or 0) + (hidden and 0 or 1)
      from.notFoundHidden = (from.notFoundHidden or 0) + (hidden and 1 or 0)
    end
  end
end
local function run(seconds) for _ = 1, seconds * 4 do step(0.25) end end

local passed, failed = 0, 0
local function check(name, cond)
  if cond then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name) end
end

local function set(a, b) local s = {} for i = a, b do s[i] = true end return s end
local qa, qb, qc = set(1, 300), set(1, 150), set(100, 900)
for i = 2000, 2600, 3 do qc[i] = true end

local A = newClient("Anna", "Realm", qa, {level = 20, map = 1433, locale = "deDE"})
local B = newClient("Bert", "Realm", qb, {level = 12})
local C = newClient("Cora", "Realm", qc, {level = 30, map = 1436})
local X = newClient("Xeno", "Realm", set(1, 5), {level = 5})   -- stranger

-- Lists: A knows B and C, B knows A and C, C knows B (and A), X knows A.
slash(A, "add bert"); slash(A, "add Cora-Realm")
slash(B, "add Anna"); slash(B, "add Cora")
slash(C, "add Bert"); slash(C, "add Anna")
slash(X, "add Anna")
online["Cora-Realm"] = false   -- C offline at first

run(30)
check("A has B", A.ns.db.chars["Bert-Realm"] and A.ns.db.chars["Bert-Realm"].v == B.ns.db.chars["Bert-Realm"].v)
check("B has A", B.ns.db.chars["Anna-Realm"] and B.ns.db.chars["Anna-Realm"].h == A.ns.db.chars["Anna-Realm"].h)
check("stranger X not stored by A", A.ns.db.chars["Xeno-Realm"] == nil)
check("X did not get A's data (A ignores strangers)", X.ns.db.chars["Anna-Realm"] == nil or X.ns.db.chars["Anna-Realm"].v == nil)
check("offline whisper error hidden", (A.notFoundHidden or 0) > 0 and (A.notFoundShown or 0) == 0)

-- C comes online, meets only B (A goes offline). B learns C.
online["Anna-Realm"] = false
online["Cora-Realm"] = true
fire(C, "GROUP_ROSTER_UPDATE")
for k in pairs(B.ns.Comm.offlineUntil) do B.ns.Comm.offlineUntil[k] = nil end
fire(B, "GROUP_ROSTER_UPDATE")
run(200)
check("B has C", B.ns.db.chars["Cora-Realm"] and B.ns.db.chars["Cora-Realm"].h == C.ns.db.chars["Cora-Realm"].h)

-- C goes offline, A comes back: A gets C's state from B (relay / gossip).
online["Cora-Realm"] = false
online["Anna-Realm"] = true
for k in pairs(A.ns.Comm.offlineUntil) do A.ns.Comm.offlineUntil[k] = nil end
for k in pairs(B.ns.Comm.offlineUntil) do B.ns.Comm.offlineUntil[k] = nil end
fire(A, "GROUP_ROSTER_UPDATE")
run(200)
check("A got C via B", A.ns.db.chars["Cora-Realm"] and A.ns.db.chars["Cora-Realm"].h == C.ns.db.chars["Cora-Realm"].h)

-- B completes quests: version rises, A receives a delta (not a full snapshot).
local before = A.ns.db.chars["Bert-Realm"].v
for i = 151, 160 do qb[i] = true end
B.level = 13
fire(B, "QUEST_TURNED_IN", 160)
A.sent, B.sent = 0, 0
run(60)
check("A has B's new version", A.ns.db.chars["Bert-Realm"].v > before and A.ns.db.chars["Bert-Realm"].h == B.ns.db.chars["Bert-Realm"].h)
check("A sees B level 13", A.ns.db.chars["Bert-Realm"].lvl == 13)
check("delta was small", (B.sent or 0) < 10)

-- Catch-up lists in the pure core with A's view.
local Core = A.ns.Core
local me = {quests = Core.Decode(A.ns.db.chars["Anna-Realm"].q), race = 1, class = 1}
local other = {quests = Core.Decode(A.ns.db.chars["Cora-Realm"].q), race = 1, class = 1}
local missing = Core.MissingFor(me, other, function() return nil end)
check("A misses 600 + 201 quests of C", #missing == 600 + 201)

-- Remove C from A's list: data dropped.
slash(A, "remove cora")
check("A dropped C", A.ns.db.chars["Cora-Realm"] == nil)

-- Window opens without errors in the fake client.
local ok, err = pcall(slash, A, "")
check("window toggles: " .. tostring(err), ok)
ok, err = pcall(A.ns.UI.Refresh)
check("window refresh: " .. tostring(err), ok)
check("slash /qb with aliases /hb, /gs", A.env.SLASH_QUESTBOND1 == "/qb" and A.env.SLASH_QUESTBOND2 == "/hb" and A.env.SLASH_QUESTBOND3 == "/gs")
check("German texts", A.ns.L.YOU == "du" and B.ns.L.YOU == "you" and A.ns.L.TITLE == "Questbond")

-- Companion app: Dora was never online with Anna. The app put Anna's state into
-- QuestbondData; at login Dora merges it (only because Anna is on her list).
online["Anna-Realm"] = false
local annaWire = A.ns.Core.EncodeFull("Anna-Realm", A.ns.db.chars["Anna-Realm"])
local xenoWire = X.ns.Core.EncodeFull("Xeno-Realm", X.ns.db.chars["Xeno-Realm"])
local D = newClient("Dora", "Realm", set(1, 10), {level = 8,
  db = {members = {["Anna-Realm"] = true}},
  data = {t = 1700000000, chars = {["Anna-Realm"] = annaWire, ["Xeno-Realm"] = xenoWire}}})
check("D got A from the app at login", D.ns.db.chars["Anna-Realm"] and D.ns.db.chars["Anna-Realm"].h == A.ns.db.chars["Anna-Realm"].h)
check("D ignores app data for strangers", D.ns.db.chars["Xeno-Realm"] == nil)
check("D remembers own character", D.ns.db.own["Dora-Realm"] == true)
run(30)
check("D still has A after a gossip round with A offline", D.ns.db.chars["Anna-Realm"].v == A.ns.db.chars["Anna-Realm"].v)
check("app data message printed", table.concat(D.printed, "\n"):find("Companion app %(2023%-11%-1%d %d%d:%d%d%): states updated: 1%.") ~= nil)
check("B without app has no companion info", B.ns.companion == nil)

-- Renamed from Hearthbound: its SavedVariables are copied once if that addon is still loaded.
local oldDB = {members = {["Anna-Realm"] = true}, tracker = {pos = {"TOP", 1, 2}}}
local E = newClient("Emil", "Realm", set(1, 3), {olddb = oldDB})
check("E took over HearthboundDB", E.ns.db.members["Anna-Realm"] == true and E.ns.db.tracker.pos[2] == 1)
check("E copied it (no shared table)", E.env.QuestbondDB ~= oldDB and oldDB.chars == nil)
local F = newClient("Finn", "Realm", set(1, 3), {db = {members = {}}, olddb = oldDB})
check("F keeps its own QuestbondDB", F.ns.db.members["Anna-Realm"] == nil)

-- "Sync now": reloads the interface outside combat; in combat locked with a hint.
local reloads = 0
D.env.C_UI = {Reload = function() reloads = reloads + 1 end}
D.combat = true
check("sync now locked in combat", D.ns.SyncNow() == false and reloads == 0
  and table.concat(D.printed, "\n"):find(D.ns.L.SYNC_COMBAT, 1, true) ~= nil)
check("sync button state in combat", D.ns.CheckSync().combat == true)
check("entering combat (event before lockdown)", (function() D.combat = false; return D.ns.CheckSync(true).combat end)() == true)
D.quests[11] = true; fire(D, "QUEST_TURNED_IN", 11); run(3)
check("sync now reloads outside combat", D.ns.SyncNow() == true and reloads == 1
  and D.ns.db.chars["Dora-Realm"].q == D.ns.Core.Encode(D.quests))
D.env.ReloadUI = function() reloads = reloads + 10 end; D.env.C_UI = nil
slash(D, "reload")
check("/qb reload falls back to ReloadUI", reloads == 11)
-- Reminder: app in use, >= 15 min since load, own new quests -> one chat line, button marked.
local function reminders(c)
  local n = 0
  for _, line in ipairs(c.printed) do if line:find(c.ns.L.SYNC_REMIND, 1, true) then n = n + 1 end end
  return n
end
check("no reminder before 15 min", reminders(D) == 0 and not D.ns.SyncState().stale)
run(15 * 60)
check("reminder after 15 min with new own quests", reminders(D) == 1 and D.ns.SyncState().stale)
run(10 * 60)
check("reminder not repeated within 30 min", reminders(D) == 1)
check("no reminder without the app", reminders(B) == 0 and not B.ns.SyncState().stale)
check("German sync texts", D.ns.L.SYNC_NOW == "Sync now" and A.ns.L.SYNC_NOW == "Jetzt synchronisieren")

-------------------------------------------------------------------------------------------
-- WoW Forever names: "First Surname", realm APIs return "", senders carry no realm.
-------------------------------------------------------------------------------------------
local L1 = newClient("Luigi", "", set(1, 50), {level = 15, surname = "Beton"})
local S1 = newClient("Schoten", "", set(40, 80), {level = 16, surname = "Oliver"})
local M1 = newClient("Martini", "", set(1, 5), {level = 3, surname = "Bierpong"})
local LB = newClient("Luigi", "", set(1, 2), {level = 2, surname = "Bierpong"})  -- same first name, stranger
check("Forever identity", L1.ns.me == "Luigi Beton" and L1.ns.surnames == true and L1.ns.realm == "")
slash(L1, "add Schoten-Oliver")      -- folder spelling
slash(L1, "add martini bierpong")    -- lower case, space
slash(S1, "add Luigi Beton")
slash(M1, "add luigi-beton")
slash(LB, "add Luigi Beton")
slash(L1, "add Luigi")               -- first name alone is ambiguous: rejected
check("Forever list keys", L1.ns.db.members["Schoten Oliver"] and L1.ns.db.members["Martini Bierpong"]
  and not L1.ns.db.members["Luigi"] and not L1.ns.db.members["Schoten-Oliver"])
run(40)
check("Forever: L has S", L1.ns.db.chars["Schoten Oliver"] and L1.ns.db.chars["Schoten Oliver"].h == S1.ns.db.chars["Schoten Oliver"].h)
check("Forever: S has L", S1.ns.db.chars["Luigi Beton"] and S1.ns.db.chars["Luigi Beton"].h == L1.ns.db.chars["Luigi Beton"].h)
check("Forever: M has L", M1.ns.db.chars["Luigi Beton"] ~= nil)
check("Forever: same first name is a stranger", L1.ns.db.chars["Luigi Bierpong"] == nil and LB.ns.db.chars["Luigi Beton"] == nil)
check("Forever: whisper targets without realm", (L1.sent or 0) > 0)

-- Data from 0.1/0.2 (old rule: "Luigi-Beton" = name "Luigi" + realm "Beton") is repaired
-- once at login, ambiguous entries are removed, each list change is printed.
local old = {members = {["Luigi-Beton"] = true, ["Luigi"] = true, ["Martini-Bierpong"] = true},
  seen = {["Luigi-Beton"] = 5},
  chars = {["Luigi-Beton"] = {v = 3, h = "x", q = "0"}, ["Martini-Bierpong"] = {v = 1, h = "y", q = "0"}},
  own = {["Schoten-Oliver"] = true}}
local S2 = newClient("Schoten", "", set(1, 3), {surname = "Olivia", db = old})
local said = table.concat(S2.printed, "\n")
check("migration members", old.members["Luigi Beton"] and old.members["Martini Bierpong"]
  and not old.members["Luigi-Beton"] and not old.members["Luigi"])
check("migration chars", old.chars["Luigi Beton"] and old.chars["Luigi Beton"].v == 3 and old.chars["Luigi-Beton"] == nil)
check("migration own/seen", old.own["Schoten Oliver"] and old.seen["Luigi Beton"] == 5 and old.schema == 2)
check("migration chat lines", said:find("Luigi%-Beton %-> Luigi Beton") and said:find("removed: Luigi %(") ~= nil)
-- second login: nothing to repair, no chat lines
local function copy(t) if type(t) ~= "table" then return t end local r = {} for k, v in pairs(t) do r[k] = copy(v) end return r end
local S3 = newClient("Schoten", "", set(1, 3), {surname = "Oliver3", db = copy(old)})
check("migration runs once", not table.concat(S3.printed, "\n"):find("repaired"))
-- /qb clear keeps own characters, empties list and friends
slash(S2, "clear")
check("clear", next(old.members) == nil and old.chars["Luigi Beton"] == nil and old.chars["Schoten Olivia"] ~= nil)
-- /qb remove with any spelling
slash(L1, "remove schoten-oliver")
check("remove with folder spelling", L1.ns.db.members["Schoten Oliver"] == nil and L1.ns.db.chars["Schoten Oliver"] == nil)

-- A Forever client that does report a realm with a hyphen (beta style): senders still come
-- without realm; keys get the realm, whispers drop it again.
local P = newClient("Pia", "Beta-Realm", set(1, 9), {surname = "Pfeffer"})
local Q2 = newClient("Quirin", "Beta-Realm", set(5, 20), {surname = "Quast"})
slash(P, "add Quirin Quast-Beta-Realm"); slash(Q2, "add pia-pfeffer")
run(40)
check("realm with hyphen: keys", P.ns.me == "Pia Pfeffer-Beta-Realm" and Q2.ns.db.members["Pia Pfeffer-Beta-Realm"])
check("realm with hyphen: sync", P.ns.db.chars["Quirin Quast-Beta-Realm"] and Q2.ns.db.chars["Pia Pfeffer-Beta-Realm"]
  and P.ns.db.chars["Quirin Quast-Beta-Realm"].h == Q2.ns.db.chars["Quirin Quast-Beta-Realm"].h)

-------------------------------------------------------------------------------------------
-- Tracker: quests of the current zone that everyone else has and I do not.
-------------------------------------------------------------------------------------------
local Z = 12                                   -- Questie area of the zone, uiMapID 1433 has its name
local facts = {
  [100] = {zone = Z, lvl = 3, req = 1},       -- everyone has it, me too
  [101] = {zone = Z, lvl = 6, req = 4},       -- both friends have it, I can do it -> listed
  [102] = {zone = Z, lvl = 32, req = 30},     -- both have it, level too high for me
  [103] = {zone = Z, lvl = 6, req = 4, races = 2},     -- both have it, other race/faction
  [104] = {zone = Z, lvl = 7, req = 5},       -- only Rita has it ("any" mode)
  [105] = {zone = Z, lvl = 5, req = 3, pre = {999}},   -- both have it, prerequisite missing
  [106] = {zone = Z, lvl = 5, req = 3, excl = {100}},  -- both have it, either-or with 100 (done)
  [107] = {zone = Z, lvl = 5, req = 3, noStart = true},-- both have it, not obtainable
  [108] = {zone = Z, lvl = 4, req = 2},       -- both have it -> listed
  [200] = {zone = 40, lvl = 5, req = 1},      -- both have it, other zone
}
local function qs(list) local t = {} for _, id in ipairs(list) do t[id] = true end return t end
local TQ = newClient("Tara", "", qs({100}), {level = 10, surname = "Quell", map = 1433,
  questie = facts, areaNames = {[Z] = "Map1433", [40] = "Map1429"}, minimap = true})
local TR = newClient("Rita", "", qs({100, 101, 102, 103, 104, 105, 106, 107, 108, 200}), {level = 40, surname = "Rot"})
local TS = newClient("Sven", "", qs({100, 101, 102, 103, 105, 106, 107, 108, 200}), {level = 40, surname = "Stein"})
slash(TQ, "add Rita Rot"); slash(TQ, "add Sven Stein")
slash(TR, "add Tara Quell"); slash(TS, "add Tara Quell")
run(60)
local function trackerIds(c)
  local t = {}
  for _, e in ipairs(c.ns.Tracker.Last().list or {}) do t[#t + 1] = e.id end
  return table.concat(t, ",")
end
local last = TQ.ns.Tracker.Last()
check("tracker: zone found", last.area == Z and last.status == nil and last.others == 2)
-- 0.8.0: default "at least one has it"; 0.9.1: no words behind a quest, one dot per friend
check("tracker: default at least one", TQ.ns.db.tracker.mode == "any" and not TQ.ns.db.tracker.modeChosen
  and trackerIds(TQ) == "108,101,104")
local TT = TQ.ns.Tracker
local DONE, INLOG, NONE = TT.Dot("done"), TT.Dot("log"), TT.Dot("none")
check("dots: three looks, round tinted texture", DONE:find("TempPortraitAlphaMask", 1, true) and DONE:find(":255:209:0|t", 1, true)
  and DONE ~= INLOG and INLOG ~= NONE and TT.CountMark == nil)
local function entryIn(list, id) for _, e in ipairs(list or {}) do if e.id == id then return e end end end
check("dots: one per friend in fixed order (Rita, Sven)", TT.Dots(entryIn(last.list, 101), last) == DONE .. DONE
  and TT.Dots(entryIn(last.list, 104), last) == DONE .. NONE)
-- tracker rows: section heads "All others" / "Some", then the quests with their dots
local heads = {}
for _, f in ipairs(TQ.frames) do
  local tx = rawget(f, "text")
  if tx and rawget(f, "_shown") and not rawget(f, "entry") and rawget(tx, "_text") then heads[#heads + 1] = rawget(tx, "_text") end
end
check("tracker: section heads, no words behind quests", table.concat(heads, "\n"):find("All others (2)", 1, true)
  and table.concat(heads, "\n"):find("Some (1)", 1, true))
local ov = TQ.ns.Tracker.Overview()
local function idsOf(l) local t = {} for _, e in ipairs(l) do t[#t + 1] = e.id end return table.concat(t, ",") end
check("overview: all / at least one", ov.others == 2 and idsOf(ov.all) == "108,101" and idsOf(ov.some) == "104"
  and ov.some[1].holders[1] == "Rita Rot")
local ovText = TQ.ns.UI.OverviewText()
-- item 124: one line per quest (state icon, level, name, badge), no sentences, who on hover
check("overview text: sections, one line per quest with dots", ovText:find("All others (2)", 1, true)
  and ovText:find("Some (1)", 1, true) and ovText:find("Quest 104|h  " .. DONE .. NONE, 1, true)
  and ovText:find("All others", 1, true) < ovText:find("Some (1)", 1, true)
  and not ovText:find("Only you", 1, true) and not ovText:find("ahead", 1, true)
  and not ovText:find("Rita Rot", 1, true) and not ovText:find(TQ.ns.L.OV_INTRO, 1, true))
local ovTip = {}
TQ.env.GameTooltip = {SetOwner = function() end, Show = function() end, Hide = function() end,
  AddLine = function(_, t) ovTip[#ovTip + 1] = t end, AddDoubleLine = function(_, a, b) ovTip[#ovTip + 1] = a .. "|" .. b end}
TQ.ns.UI.LinkEnter(nil, "qbquest:108")
check("overview hover: who has it", table.concat(ovTip, "\n"):find("Rita Rot|", 1, true) and table.concat(ovTip, "\n"):find("Sven Stein|", 1, true))
ovTip = {}
TQ.ns.UI.LegendTooltip(nil)
check("overview legend in a tooltip", table.concat(ovTip, "\n"):find("not accepted", 1, true)
  and table.concat(ovTip, "\n"):find("friend has done it", 1, true) and table.concat(ovTip, "\n"):find("No dot: no state", 1, true))
TQ.env.GameTooltip = nil
check("minimap: summary", TQ.ns.Minimap.Summary() == "Straggler: 3 quests here" and TQ.ns.Minimap.Shown())
slash(TQ, "minimap off")
check("minimap: off saved", TQ.ns.db.minimap.hide == true and not TQ.ns.Minimap.Shown())
slash(TQ, "minimap on")
check("minimap: on again", TQ.ns.db.minimap.hide == false)
slash(TQ, "tracker all"); run(2)
check("tracker: everyone has it, doable", trackerIds(TQ) == "108,101" and TQ.ns.db.tracker.modeChosen == true)
check("tracker: holders", #TQ.ns.Tracker.Last().list[1].holders == 2)
check("tracker: excluded counted", TQ.ns.Tracker.Last().dropped == 5)
slash(TQ, "tracker any"); run(2)
check("tracker: at least one has it", trackerIds(TQ) == "108,101,104")
slash(TQ, "tracker all"); run(2)
-- zone change: the list follows the zone
TQ.map = 1429; fire(TQ, "ZONE_CHANGED_NEW_AREA"); run(2)
check("tracker: other zone", TQ.ns.Tracker.Last().area == 40 and trackerIds(TQ) == "200"
  and TQ.ns.Tracker.Last().zone == "Map1429")
-- in combat nothing is rebuilt; after combat it is
TQ.map = 1433; TQ.combat = true; fire(TQ, "ZONE_CHANGED_NEW_AREA"); run(2)
check("tracker: no rebuild in combat", TQ.ns.Tracker.Last().area == 40)
TQ.combat = false; fire(TQ, "PLAYER_REGEN_ENABLED"); run(2)
check("tracker: rebuilt after combat", TQ.ns.Tracker.Last().area == Z and trackerIds(TQ) == "108,101")
-- I complete 101: it disappears
TQ.quests[101] = true; fire(TQ, "QUEST_TURNED_IN", 101); run(2)
check("tracker: own completion removes it", trackerIds(TQ) == "108")
-- hide / show, settings saved
slash(TQ, "tracker off"); run(1)
check("tracker: off", TQ.ns.db.tracker.shown == false and TQ.ns.Tracker.Last().status == "OFF")
slash(TQ, "tracker on"); slash(TQ, "tracker lock"); run(2)
check("tracker: on and locked", TQ.ns.db.tracker.shown and TQ.ns.db.tracker.locked and trackerIds(TQ) == "108")
-- tooltip on a row and the right-click menu (fake GameTooltip / MenuUtil)
local tipLines = {}
TQ.env.GameTooltip = {SetOwner = function() end, Show = function() end, Hide = function() end,
  AddLine = function(_, t) tipLines[#tipLines + 1] = t end,
  AddDoubleLine = function(_, a, b) tipLines[#tipLines + 1] = a .. "|" .. b end}
local entered = false
for _, fr in ipairs(TQ.frames) do
  local h = rawget(fr, "_OnEnter")
  if h and rawget(fr, "entry") then h(fr); entered = true; break end
end
local tip = table.concat(tipLines, "\n")
check("tracker tooltip: name and holders with time", entered and tip:find("Quest 108", 1, true)
  and tip:find("Rita Rot|", 1, true) and tip:find("Sven Stein|", 1, true))
local items = {}
local root = {CreateTitle = function() end,
  CreateCheckbox = function(_, text, isSel, set) items[text] = {isSel, set} end,
  CreateRadio = function(_, text, isSel, set) items[text] = {isSel, set} end,
  CreateButton = function(_, text, fn) items[text] = {nil, fn} end}
TQ.env.MenuUtil = {CreateContextMenu = function(owner, gen) gen(owner, root) end}
TQ.ns.Tracker.Menu(nil)
local Lq = TQ.ns.L
check("tracker menu: lock state shown", items[Lq.TR_LOCK] and items[Lq.TR_LOCK][1]() == true)
items[Lq.TR_LOCK][2](); items[Lq.TR_MODE_ANY][2](); run(2)
check("tracker menu: unlock and mode", TQ.ns.db.tracker.locked == false and TQ.ns.db.tracker.mode == "any")
check("tracker menu: open window and minimap entries", items[Lq.OPEN_WINDOW] and items[Lq.MM_OPT])
-- tooltip of a quest only some have: who has it, who not yet
tipLines = {}
for _, fr in ipairs(TQ.frames) do
  local h, e = rawget(fr, "_OnEnter"), rawget(fr, "entry")
  if h and e and e.id == 104 then h(fr); break end
end
tip = table.concat(tipLines, "\n")
check("tracker tooltip: 1 of 2, not yet", tip:find("1 of 2 friends are further along:", 1, true) and tip:find("Sven Stein|not yet", 1, true) ~= nil)
items[Lq.TR_HIDE][2]()
check("tracker menu: hide", TQ.ns.db.tracker.shown == false)

-- Migration 0.8.0: the old stored default "all" becomes "any"; a mode picked by hand stays.
local M1 = newClient("Mona", "Realm", set(1, 1), {db = {members = {}, tracker = {mode = "all"}}})
check("migration: old default all -> any", M1.ns.db.tracker.mode == "any")
local M2 = newClient("Mats", "Realm", set(1, 1), {db = {members = {}, tracker = {mode = "all", modeChosen = true}}})
check("migration: chosen all kept", M2.ns.db.tracker.mode == "all")
local M3 = newClient("Mila", "Realm", set(1, 1), {db = {members = {}}, locale = "deDE"})
check("deDE: texts in German", M3.ns.L.OV_ALL == "Alle anderen (%d)" and M3.ns.L.OV_SOME == "Einige (%d)"
  and M3.ns.Locales.deDE.MARK_ONLY_YOU == nil and M3.ns.Locales.enUS.MARK_FRIENDS == nil and M3.ns.L.HOLDER_UNKNOWN == "kein Stand"
  and M3.ns.L.TR_TITLE:format("Westfall") == "Westfall – Nachzügler" and M3.ns.L.TR_MODE_ANY:find("Mindestens", 1, true))

-------------------------------------------------------------------------------------------
-- Turn-in places (0.7.1: discreet): "Detonation at a Distance" is listed under Westfall and
-- turned in in Stormwind. The tracker keeps the catch-up layout; turn-in only in the tooltip,
-- as a mark behind finished quests turned in here, and as an optional chat line.
-------------------------------------------------------------------------------------------
local WF, SW, MAP_WF, MAP_SW = 40, 1519, 1436, 1453
local tfacts = {
  [92750] = {zone = WF, lvl = 16, req = 9, fin = {{1325}}},              -- done, Jasper Fel (SW)
  [92751] = {zone = WF, lvl = 16, req = 9, fin = {{11026}}},             -- open, Sprite (SW)
  [300] = {zone = WF, lvl = 12, req = 9, fin = {{600}}, obj = {{{500}}}}, -- done, Gryan (WF)
}
local tnpcs = {[1325] = {name = "Jasper Fel", zone = SW}, [11026] = {name = "Sprite Jumpsprocket", zone = SW},
  [600] = {name = "Gryan Stoutmantle", zone = WF}, [500] = {name = "Defias Thug", zone = WF}}
local TL = newClient("Lena", "", qs({}), {level = 16, surname = "Licht", map = MAP_WF, questie = tfacts,
  areaNames = {[WF] = "Westfall", [SW] = "Stormwind City"}, mapNames = {[MAP_WF] = "Westfall", [MAP_SW] = "Stormwind City"},
  npcs = tnpcs})
local TM = newClient("Mia", "", qs({92750, 92751, 300}), {level = 20, surname = "Mond"})
slash(TL, "add Mia Mond"); slash(TM, "add Lena Licht")
TL.log = {{title = "Westfall", isHeader = true}, {questID = 92750, done = true}, {questID = 92751}, {questID = 300, done = true}}
run(60)
local function chatCount(pat) local n = 0 for _, l in ipairs(TL.printed) do if l:find(pat, 1, true) then n = n + 1 end end return n end
local function rowText(id)
  for _, fr in ipairs(TL.frames) do
    local e = rawget(fr, "entry")
    if e and e.id == id and rawget(fr, "_shown") then return fr end
  end
end
local tl = TL.ns.Tracker.Last()
check("turn-in: tracker keeps the catch-up layout", tl.zone == "Westfall" and trackerIds(TL) == "300,92750,92751"
  and tl.away == nil)
check("turn-in: finished and turned in here is marked", tl.doneHere[300] and not tl.doneHere[92750])
-- tooltip of a catch-up quest: turn-in NPC and zone
local tl2 = {}
TL.env.GameTooltip = {SetOwner = function() end, Show = function() end, Hide = function() end,
  AddLine = function(_, t) tl2[#tl2 + 1] = t end, AddDoubleLine = function(_, a, b) tl2[#tl2 + 1] = a .. "|" .. b end}
local fr = rowText(92750)
if fr then rawget(fr, "_OnEnter")(fr) end
check("turn-in tooltip: NPC and zone", table.concat(tl2, "\n"):find("Turn in: Jasper Fel in Stormwind City", 1, true) ~= nil)
-- the chat hint is off by default
check("turn-in hint off by default", TL.ns.db.tracker.turninHint == false)
TL.map = MAP_SW; fire(TL, "ZONE_CHANGED_NEW_AREA"); run(2)
tl = TL.ns.Tracker.Last()
-- item 124: in Stormwind only the finished Westfall quest that is turned in here (yellow "?"),
-- not the open one (its NPC is here too, but its objectives are not)
check("turn-in: Stormwind shows only the finished quest turned in here", tl.zone == "Stormwind City"
  and trackerIds(TL) == "92750" and tl.list[1].state == "ready")
check("turn-in: no chat line while off", chatCount("Jasper Fel") == 0 and tl.doneHere[92750])
-- switched on: one line on entering the turn-in zone, only once
slash(TL, "turnin on")
TL.map = MAP_WF; fire(TL, "ZONE_CHANGED_NEW_AREA"); run(2)
check("turn-in hint: on", TL.ns.db.tracker.turninHint == true)
TL.map = MAP_SW; fire(TL, "ZONE_CHANGED_NEW_AREA"); run(2)
check("turn-in hint: one chat line on entering", chatCount("Quest 92750 to Jasper Fel") == 1)
TL.map = MAP_WF; fire(TL, "ZONE_CHANGED_NEW_AREA"); run(2)
TL.map = MAP_SW; fire(TL, "ZONE_CHANGED_NEW_AREA"); run(2)
check("turn-in hint: only once", chatCount("Quest 92750 to Jasper Fel") == 1)
slash(TL, "abgabe aus")
check("turn-in hint: off again", TL.ns.db.tracker.turninHint == false)
-- the client names the NPC in the completion text: source becomes the client
TL.env.GetQuestLogCompletionText = function(i) if i == 2 then return "Return to Jasper Fel in Stormwind." end end
fire(TL, "QUEST_LOG_UPDATE"); run(2)
local function tiOf(id) for _, e in ipairs(TL.ns.Tracker.Last().logTurnIns) do if e.id == id then return e.ti end end end
check("turn-in: completion text confirms the NPC", tiOf(92750).src == "client" and not tiOf(92750).conflict)
-- client map pin says Westfall, QuestieDB says Stormwind: the client wins, with a warning
TL.env.GetQuestLogCompletionText = nil
TL.map = MAP_WF; TL.pins = {[MAP_WF] = {92750}}; fire(TL, "ZONE_CHANGED_NEW_AREA"); run(2)
local ti = tiOf(92750)
check("turn-in: client wins over QuestieDB", ti.zone == "Westfall" and ti.conflict and ti.dbZone == "Stormwind City"
  and ti.npc == nil and TL.ns.Tracker.Last().doneHere[92750])
tl2 = {}
fr = rowText(92750)
if fr then rawget(fr, "_OnEnter")(fr) end
check("turn-in tooltip: warning with QuestieDB's answer", table.concat(tl2, "\n"):find("Questie says: Jasper Fel in Stormwind City", 1, true) ~= nil)

-------------------------------------------------------------------------------------------
-- Item 124 (05.12.): every quest a friend has (in the log or turned in) that I have not turned
-- in shows in the tracker AND on the start page, with my own state: not accepted / in my log /
-- done - turn in. Friend Ole is offline (only his saved snapshot), Pit is online.
-------------------------------------------------------------------------------------------
local EL, SWA, MAP_EL, MAP_SWC = 77, 88, 1429, 1453
local ffacts = {
  [700] = {zone = EL, lvl = 8, req = 5},                     -- Pit turned it in, I never took it
  [701] = {zone = EL, lvl = 8, req = 5},                     -- only in Ole's log, I never took it
  [702] = {zone = EL, lvl = 9, req = 5},                     -- Pit done, in my log, not finished
  [703] = {zone = EL, lvl = 9, req = 5},                     -- Pit done, in my log, finished
  [704] = {zone = SWA, lvl = 9, req = 5, start = {{901}}},   -- category Stormwind, starter in Elwynn
  [706] = {zone = EL, lvl = 7, req = 5},                     -- I turned it in: nothing to catch up
  [709] = {zone = EL, lvl = 9, req = 5, pre = {9999}},       -- prerequisite unknown, but in my log
}
local fnpcs = {[901] = {name = "Starter Stan", zone = EL}}
local Ole = {quests = qs({700, 702, 703}), log = qs({701, 709})}
local oleState = {v = 3, t = 1700000000, lvl = 12, q = TQ.ns.Core.Encode(Ole.quests), log = TQ.ns.Core.Encode(Ole.log)}
oleState.h = TQ.ns.Core.StateHash(oleState)
local FA = newClient("Fynn", "", qs({706}), {level = 10, surname = "Fall", map = MAP_EL, questie = ffacts, npcs = fnpcs,
  areaNames = {[EL] = "Elwynn Forest", [SWA] = "Stormwind City"}, mapNames = {[MAP_EL] = "Elwynn Forest", [MAP_SWC] = "Stormwind City"},
  db = {members = {["Ole Ost"] = true}, chars = {["Ole Ost"] = oleState}}})
local FP = newClient("Pit", "", qs({700, 702, 703, 704, 705, 706, 708}), {level = 30, surname = "Pfad"})
online["Ole Ost"] = false
slash(FA, "add Pit Pfad"); slash(FP, "add Fynn Fall")
FA.log = {{title = "Elwynn Forest", isHeader = true}, {questID = 702}, {questID = 703, done = true},
  {questID = 705}, {questID = 709}}
run(60)
local function entryOf(list, id) for _, e in ipairs(list or {}) do if e.id == id then return e end end end
local fl = FA.ns.Tracker.Last()
check("cases: friend offline, snapshot used", fl.others == 2 and fl.status == nil)
local e700, e701, e702, e703 = entryOf(fl.list, 700), entryOf(fl.list, 701), entryOf(fl.list, 702), entryOf(fl.list, 703)
check("cases tracker (a): not accepted, friend turned it in", e700 and e700.state == "new")
check("cases tracker (a): not accepted, friend has it only in his log (offline)", e701 and e701.state == "new"
  and e701.inLog and e701.inLog["Ole Ost"])
check("cases tracker (b): in my log, not finished", e702 and e702.state == "log")
check("cases tracker (c): finished, not turned in", e703 and e703.state == "ready")
check("cases tracker: starter in this zone, category elsewhere", entryOf(fl.list, 704) and entryOf(fl.list, 704).state == "new")
check("cases tracker: in my log without Questie data, log header is this zone", entryOf(fl.list, 705)
  and entryOf(fl.list, 705).state == "log")
check("cases tracker: in my log, friend only in his log: not further, not listed", not entryOf(fl.list, 709))
check("cases tracker: turned in by me not listed, unknown zone not listed", not entryOf(fl.list, 706) and not entryOf(fl.list, 708))
-- rows: a state icon in front of every quest, words in the tooltip
local function rowOf(c, id)
  for _, f in ipairs(c.frames) do
    local e = rawget(f, "entry")
    if e and e.id == id and rawget(f, "_shown") then return f end
  end
end
local SL = FA.ns.Tracker.StateLabel
check("cases tracker rows: state icon and label per quest", SL and SL("new"):find("AvailableQuestIcon", 1, true)
  and SL("log"):find("IncompleteQuestIcon", 1, true) and SL("ready"):find("ActiveQuestIcon", 1, true)
  and rowOf(FA, 700) and rowOf(FA, 702) and rowOf(FA, 703))
local ftip = {}
FA.env.GameTooltip = {SetOwner = function() end, Show = function() end, Hide = function() end,
  AddLine = function(_, t) ftip[#ftip + 1] = t end, AddDoubleLine = function(_, a, b) ftip[#ftip + 1] = a .. "|" .. b end}
local function tipOf(id) ftip = {}; local f = rowOf(FA, id); if f then rawget(f, "_OnEnter")(f) end; return table.concat(ftip, "\n") end
check("cases tooltip (a)", tipOf(700):find("AvailableQuestIcon:0|t not accepted", 1, true) ~= nil)
check("cases tooltip (a): friend in his log", tipOf(701):find("Ole Ost|in quest log", 1, true) ~= nil
  and tipOf(701):find("1 of 2 friends are further along", 1, true) ~= nil)
check("cases tooltip (b)", tipOf(702):find("IncompleteQuestIcon:0|t in your log", 1, true) ~= nil)
check("cases tooltip (c)", tipOf(703):find("ActiveQuestIcon:0|t done – turn in", 1, true) ~= nil)
-- start page of the window: the same quests with the state in words
local fov = FA.ns.UI.OverviewText()
local function ovLine(id) return fov:match("[^\n]*qbquest:" .. id .. "|h[^\n]*") or "" end
check("cases window (a)", ovLine(700):find("AvailableQuestIcon", 1, true) and ovLine(700):find(DONE .. DONE, 1, true)
  and ovLine(701):find("AvailableQuestIcon", 1, true))
check("cases window (b)", ovLine(702):find("IncompleteQuestIcon", 1, true) ~= nil)
check("cases window (c)", ovLine(703):find("ActiveQuestIcon", 1, true) ~= nil)
check("cases window: one short line, no words", not fov:find("not accepted", 1, true) and not fov:find("Ole Ost", 1, true))
check("cases window: starter zone and no Questie data", fov:find("Quest 704", 1, true) and fov:find("Quest 705", 1, true))
-- Sections and order (owner 05.12.): all others on top, inside turn in > in my log > not accepted
local fo = FA.ns.Tracker.Overview()
local function ids(l) local t = {} for _, e in ipairs(l) do t[#t + 1] = e.id end return table.concat(t, ",") end
check("sections: all others = 703 (turn in), 702 (in log), 700/704... (not accepted)",
  ids(fo.all):find("^703,702,700") ~= nil and entryOf(fo.some, 701) and not entryOf(fo.all, 701))
check("sections: dots of a quest only in Ole's log", FA.ns.Tracker.Dots(entryOf(fo.some, 701), fo) == INLOG .. NONE)
check("sections: window order matches", fov:find("qbquest:703", 1, true) < fov:find("qbquest:702", 1, true)
  and fov:find("qbquest:702", 1, true) < fov:find("qbquest:700", 1, true)
  and fov:find("qbquest:700", 1, true) < fov:find("Some (", 1, true) and fov:find("Some (", 1, true) < fov:find("qbquest:701", 1, true))
-- A friend without a state (no addon, never synced) is never an empty dot and never blocks "all"
slash(FA, "add Uwe Unbekannt"); run(2)
local fu = FA.ns.Tracker.Overview()
check("unknown friend: not counted, no dot", fu.others == 2 and #fu.unknown == 1 and ids(fu.all) == ids(fo.all)
  and FA.ns.Tracker.Dots(entryOf(fu.all, 700), fu) == DONE .. DONE)
check("unknown friend: tooltip says no state", tipOf(700):find("Uwe Unbekannt|no state", 1, true) ~= nil
  and not tipOf(700):find("Uwe Unbekannt|not yet", 1, true))
-- many friends (raid): a short number instead of more than 5 dots
local many = {names = {"a", "b", "c", "d", "e", "f", "g"}}
check("many friends: number n/m", FA.ns.Tracker.Dots({holders = {"a", "b", "c"}, inLog = {}}, many) == "|cff8a8f983/7|r"
  and FA.ns.Tracker.Dots({holders = many.names, inLog = {}}, many) == "|cffffd1007/7|r")
-- "everyone has it" counts a quest in a friend's log too
slash(FA, "tracker all"); run(2)
check("cases: mode all counts log and done", entryOf(FA.ns.Tracker.Last().list, 702) and not entryOf(FA.ns.Tracker.Last().list, 701))
slash(FA, "tracker any"); run(2)
-- it updates while playing: I accept 700, finish it, turn it in
table.insert(FA.log, {questID = 700}); fire(FA, "QUEST_ACCEPTED", 700); run(2)
check("cases live: accepted -> in log", entryOf(FA.ns.Tracker.Last().list, 700).state == "log")
FA.log[#FA.log].done = true; fire(FA, "QUEST_LOG_UPDATE"); run(2)
check("cases live: finished -> turn in", entryOf(FA.ns.Tracker.Last().list, 700).state == "ready")
table.remove(FA.log); FA.quests[700] = true; fire(FA, "QUEST_TURNED_IN", 700); run(2)
check("cases live: turned in -> gone", not entryOf(FA.ns.Tracker.Last().list, 700))
-- German client: short state words
local M4 = newClient("Moni", "Realm", set(1, 1), {db = {members = {}}, locale = "deDE"})
check("deDE: state words", M4.ns.L.ST_NEW == "nicht angenommen" and M4.ns.L.ST_LOG == "im Log"
  and M4.ns.L.ST_READY == "fertig – abgeben")
-- without Questie my own log still counts (log header = this zone)
local NQ = newClient("Nora", "", qs({}), {level = 10, surname = "Nix", map = MAP_EL, mapNames = {[MAP_EL] = "Elwynn Forest"},
  db = {members = {["Ole Ost"] = true}, chars = {["Ole Ost"] = oleState}}})
NQ.log = {{title = "Elwynn Forest", isHeader = true}, {questID = 702}, {questID = 703, done = true}}
fire(NQ, "QUEST_LOG_UPDATE"); run(2)
check("cases without Questie: own log quests of this zone", entryOf(NQ.ns.Tracker.Last().list, 702)
  and entryOf(NQ.ns.Tracker.Last().list, 703) and entryOf(NQ.ns.Tracker.Last().list, 703).state == "ready")

-------------------------------------------------------------------------------------------
-- "Open in Questie" (0.9.2). Questie 12.18.0 (release for Forever) has no
-- QuestieJourney.OpenSource, only its master does; QuestieLoader:ImportModule returns an empty
-- table for any name. The release way is Questie's own menu entry "Quests by Zone":
-- tabGroup:SelectTab("zone") + ToggleJourneyWindow(). Every click lands in QuestbondDB.debugLog.
-------------------------------------------------------------------------------------------
local function fakeQuestie(c, kind)
  local calls, mods = {}, {}
  local loader = {_modules = mods}
  function loader:ImportModule(n) mods[n] = mods[n] or {private = {}}; return mods[n] end
  local qj = loader:ImportModule("QuestieJourney")
  if kind == "release" then
    qj.private.lastZoneSelection = {9, 1581, "x"}   -- an old choice of the player in the Journey
    qj.zones = {[1] = {[EL] = "Elwynn Forest"}}
    local shown = false
    qj.tabGroup = {SelectTab = function(_, t) calls[#calls + 1] = "SelectTab:" .. t end}
    function qj:IsShown() return shown end
    function qj:ToggleJourneyWindow() shown = not shown; calls[#calls + 1] = "Toggle" end
  elseif kind == "master" then
    function qj.OpenSource(src) calls[#calls + 1] = "OpenSource:" .. tostring(src) end
  elseif kind == "broken" then
    function qj.OpenSource() error("boom") end
  end
  c.env.QuestieLoader = kind ~= "none" and loader or nil
  c.env.Questie = kind ~= "none" and {started = kind ~= "loading"} or nil
  c.env.C_AddOns = {GetAddOnMetadata = function(a, f)
    if f == "Version" then return a == "Questie" and kind ~= "none" and "12.18.0" or (a == "Questbond" and "0.9.2" or nil) end end}
  return calls, qj
end
-- click a quest row (id, or the first shown row); returns the clicked entry
local function clickRow(c, id)
  for _, f in ipairs(c.frames) do
    local e = rawget(f, "entry")
    if e and rawget(f, "_shown") and (not id or e.id == id) then rawget(f, "_OnClick")(f, "LeftButton"); return e end
  end
  error("no quest row shown")
end
local function lastPrint(c) return c.printed[#c.printed] or "" end
local function logText(c)
  local t = {}
  for _, e in pairs((c.ns.db.debugLog or {}).entries or {}) do t[#t + 1] = e end
  return table.concat(t, "\n")
end
FA.ns.db.debugLog = nil

local calls, qj = fakeQuestie(FA, "release")
local before = #FA.printed
local clicked = clickRow(FA)
check("open in Questie 12.18.0: zone tab of the Journey opened", table.concat(calls, ",") == "SelectTab:zone,Toggle"
  and #FA.printed == before)
check("open in Questie 12.18.0: this zone preselected", qj.private.lastZoneSelection[1] == 1
  and qj.private.lastZoneSelection[2] == EL and qj.private.lastZoneSelection[3] == "a\001" .. clicked.id)
check("open in Questie: click recorded without /qb debug", logText(FA):find("questie open area=" .. EL .. " quest=" .. clicked.id .. " -> zonetab cat1 quest", 1, true)
  and logText(FA):find("version=12.18.0", 1, true) and logText(FA):find("openSource=false tabGroup=true", 1, true))
clickRow(FA)
check("open in Questie: already shown, not closed again", table.concat(calls, ",") == "SelectTab:zone,Toggle,SelectTab:zone")
qj.zones = {}
clickRow(FA)
check("open in Questie: unknown zone falls back to the player's zone", qj.private.lastZoneSelection[1] == nil
  and qj.private.lastZoneSelection[2] == nil)

calls = fakeQuestie(FA, "master")
clickRow(FA)
check("open in Questie (master): OpenSource with the zone", calls[1] == "OpenSource:zone:" .. EL)

fakeQuestie(FA, "none")
clickRow(FA)
check("open in Questie: not loaded -> message", lastPrint(FA):find("Questie is not loaded", 1, true) ~= nil
  and logText(FA):find("-> noquestie", 1, true))
fakeQuestie(FA, "loading")
clickRow(FA)
check("open in Questie: still loading -> message", lastPrint(FA):find("still loading", 1, true) ~= nil)
fakeQuestie(FA, "old")
clickRow(FA)
check("open in Questie: no known way -> message with version", lastPrint(FA):find("(12.18.0)", 1, true) ~= nil
  and logText(FA):find("-> nojourney", 1, true))
fakeQuestie(FA, "broken")
clickRow(FA)
check("open in Questie: Questie error -> message", lastPrint(FA):find("error while opening", 1, true) ~= nil
  and lastPrint(FA):find("boom", 1, true) ~= nil)
calls = fakeQuestie(FA, "release")
FA.combat = true
clickRow(FA)
check("open in Questie: combat -> message, Questie untouched", #calls == 0 and lastPrint(FA):find("combat", 1, true) ~= nil)
FA.combat = false

-- the window: a click on a quest of the start page opens the same (before 0.9.2: nothing)
calls, qj = fakeQuestie(FA, "release")
FA.ns.UI.OverviewText()
local ovId = FA.ns.Tracker.Overview().list[1].id
FA.ns.UI.OverviewText()
FA.ns.UI.LinkClick("qbquest:" .. ovId)
check("open in Questie from the window", table.concat(calls, ",") == "SelectTab:zone,Toggle"
  and qj.private.lastZoneSelection[3] == "a\001" .. ovId)

-- Start of a quest not accepted yet (owner 05.12.): tooltip "Start: <NPC> in <Zone> (x, y)";
-- without a way into Questie the world map opens on the starter's zone with a map pin.
check("start tooltip with coordinates", entryOf(FA.ns.Tracker.Last().list, 704)
  and tipOf(704):find("Start: Starter Stan in Elwynn Forest (50.0, 50.0)", 1, true) ~= nil)
check("start tooltip: quest in my log keeps the turn-in line only", entryOf(FA.ns.Tracker.Last().list, 702)
  and not tipOf(702):find("Start:", 1, true))
local mapCalls = {}
FA.env.UiMapPoint = {CreateFromCoordinates = function(ui, x, y) return {ui = ui, x = x, y = y} end}
FA.env.C_Map.OpenWorldMap = function(ui) mapCalls[#mapCalls + 1] = "open:" .. tostring(ui) end
FA.env.C_Map.CanSetUserWaypointOnMap = function(ui) return ui == MAP_EL end
FA.env.C_Map.SetUserWaypoint = function(p) mapCalls[#mapCalls + 1] = ("pin:%d:%.2f:%.2f"):format(p.ui, p.x, p.y); return true end
local _, oq = fakeQuestie(FA, "old")
oq.private = {}
FA.env.QuestieLoader._modules.ZoneDB = {GetUiMapIdByAreaId = function(_, a) return a == EL and MAP_EL or nil end}
clickRow(FA, 704)
check("start: no way into Questie -> world map with pin at the starter", table.concat(mapCalls, ",") == "open:" .. MAP_EL .. ",pin:" .. MAP_EL .. ":0.50:0.50"
  and lastPrint(FA):find("world map opened at the start: Starter Stan in Elwynn Forest (50.0, 50.0)", 1, true) ~= nil)
check("start: map click recorded", logText(FA):find("start map quest=704 area=" .. EL .. " x=50 y=50 -> map+pin ui=" .. MAP_EL, 1, true) ~= nil)
mapCalls = {}
FA.env.C_Map.CanSetUserWaypointOnMap = function() return false end
clickRow(FA, 704)
check("start: pin not allowed there -> map only", table.concat(mapCalls, ",") == "open:" .. MAP_EL)
mapCalls = {}
FA.env.C_Map.CanSetUserWaypointOnMap = function(ui) return ui == MAP_EL end
local openMap = FA.env.C_Map.OpenWorldMap
FA.env.C_Map.OpenWorldMap = function() error("no map") end
clickRow(FA, 704)
check("start: map fails -> no pin left behind", #mapCalls == 0 and logText(FA):find("-> noapi ui=" .. MAP_EL, 1, true) ~= nil)
FA.env.C_Map.OpenWorldMap = openMap
mapCalls = {}
clickRow(FA, 702)
check("start: quest in my log -> no map, message", #mapCalls == 0 and lastPrint(FA):find("(12.18.0)", 1, true) ~= nil)
FA.combat = true
clickRow(FA, 704)
check("start: combat -> nothing opened", #mapCalls == 0 and lastPrint(FA):find("combat", 1, true) ~= nil)
FA.combat = false

-- /qb debug on|off: header with versions and found Questie parts, kept entries, hint to save
fakeQuestie(FA, "release")
slash(FA, "debug on")
check("/qb debug on: header", FA.ns.debug == true and logText(FA):find("debug on addon=0.9.2", 1, true)
  and logText(FA):find("questie=12.18.0 loader=true addon=true started=true openSource=false tabGroup=true questieDB=true", 1, true))
check("/qb debug on: earlier clicks kept", logText(FA):find("-> nojourney", 1, true) ~= nil)
slash(FA, "debug aus")
check("/qb debug aus: off, saving hint", FA.ns.debug == false and logText(FA):find("debug off", 1, true)
  and lastPrint(FA):find("debugLog", 1, true) ~= nil)
for _ = 1, 250 do FA.ns.Trace("x", true) end
local nlog = 0
for _ in pairs(FA.ns.db.debugLog.entries) do nlog = nlog + 1 end
check("debug log is a ring buffer of 200", nlog == 200)
-- a broken write position (edited or damaged SavedVariables) starts a fresh log
for _, bad in ipairs({0, 201, 1.5, -3, 0 / 0, "7"}) do
  FA.ns.db.debugLog.next = bad
  FA.ns.Trace("after " .. tostring(bad), true)
  local lg = FA.ns.db.debugLog
  check("debug log: bad next " .. tostring(bad) .. " -> reset", lg.next == 2 and lg.entries[1]:find("after " .. tostring(bad), 1, true)
    and lg.entries[2] == nil)
end

-- without Questie: a hint, no error
check("tracker without Questie", A.ns.Tracker.Last().status == "NEED_QUESTIE")

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
