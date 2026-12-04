-- Simulation: loads the whole addon into three fake WoW clients and lets them talk over a
-- fake whisper bus. Run from the GruppenStand folder: lua tests/test_sim.lua  (Lua 5.2+)
local FILES = {"Locales.lua", "Core.lua", "Quests.lua", "Comm.lua", "Main.lua", "UI.lua"}

local clock = 0
local bus = {}            -- pending deliveries {to=, from=, prefix=, text=}
local clients = {}
local online = {}

local function noopObj()
  local o = {}
  return setmetatable(o, {__index = function(t, k)
    if k == "GetStringHeight" then return function() return 10 end end
    if k == "GetText" then return function() return "" end end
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
  local c = {name = name, full = name .. "-" .. realm, timers = {}, frames = {}, printed = {}, filters = {}}
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.GetLocale = function() return opts.locale or "enUS" end
  env.date = os.date
  env.GruppenStandData = opts.data          -- companion app data (GruppenStandData addon)
  env.GruppenStandDB = opts.db              -- SavedVariables from an earlier session
  env.issecretvalue = function() return false end
  env.GetTime = function() return clock end
  env.time = function() return 1700000000 + math.floor(clock) end
  env.GetServerTime = env.time
  env.UnitName = function(u) if u == "player" then return name end end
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
  env.C_Map = {GetBestMapForUnit = function() return c.map end, GetMapInfo = function(id) return {name = "Map" .. id} end,
    GetAreaInfo = function(id) return "Area" .. id end}
  env.C_QuestLog = {
    GetAllCompletedQuestIDs = function() local t = {} for id in pairs(c.quests) do t[#t + 1] = id end table.sort(t) return t end,
    GetNumQuestLogEntries = function() return 0 end, GetInfo = function() return nil end,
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
    chunk("GruppenStand", ns)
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
local function slash(c, text) c.env.SlashCmdList.GRUPPENSTAND(text) end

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
    local target = clients[m.to]
    local from = clients[m.from]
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
check("German texts", A.ns.L.TITLE == "Gruppenstand" and B.ns.L.TITLE == "Group Progress")

-- Companion app: Dora was never online with Anna. The app put Anna's state into
-- GruppenStandData; at login Dora merges it (only because Anna is on her list).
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

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
