-- End-to-end helper: one play session of one character in a fake WoW folder.
-- Loads Hearthbound with the SavedVariables (and HearthboundData if the companion app
-- wrote it), logs in, plays for 20 simulated seconds, prints what it knows, and writes the
-- SavedVariables back like the client does at logout. Nobody else is online: whispers go
-- nowhere. Run from the Hearthbound folder:
--   lua tests/e2e_play.lua <wowdir> <account> <Name> <Realm> <firstQuest> <lastQuest> [member,...]
-- WoW Forever: Name "Luigi Beton" and Realm "-" (the client reports no realm).
local wow, account, name, realm, q1, q2, members = ...
assert(wow and account and name and realm and q1 and q2, "usage")
if realm == "-" then realm = "" end
local first, surname = name:match("^(%S+) (%S+)$")
first = first or name
local FILES = {"Locales.lua", "Core.lua", "Quests.lua", "Comm.lua", "Main.lua", "UI.lua", "Tracker.lua"}
local sep = package.config:sub(1, 1)
local svDir = table.concat({wow, "WTF", "Account", account, "SavedVariables"}, sep)
local svPath = svDir .. sep .. "Hearthbound.lua"
local dataPath = table.concat({wow, "Interface", "AddOns", "HearthboundData", "Data.lua"}, sep)

local clock, timers, frames = 0, {}, {}
local function noopObj()
  local o = {}
  return setmetatable(o, {__index = function(t, k)
    if k == "GetStringHeight" then return function() return 10 end end
    if k == "GetText" then return function() return "" end end
    if k == "SetScript" then return function(_, ev, fn) t["_" .. ev] = fn end end
    if k == "RegisterEvent" then return function(_, e) local ev = rawget(t, "_events") or {}; rawset(t, "_events", ev); ev[e] = true end end
    return function() return noopObj() end
  end})
end

local quests = {}
for i = tonumber(q1), tonumber(q2) do quests[i] = true end
local env = setmetatable({}, {__index = _G})
env._G = env
env.date = os.date
env.GetLocale = function() return "deDE" end
env.issecretvalue = function() return false end
env.GetTime = function() return clock end
env.time = function() return 1765000000 + math.floor(clock) end
env.GetServerTime = env.time
env.UnitName = function(u) if u == "player" then return first, surname end end
env.UnitFullName = function(u) if u == "player" then return first, surname or realm end end
env.GetUnitName = function(u) if u == "player" then return name end end
env.GetRealmName = function() return realm end
env.UnitLevel = function() return 20 end
env.UnitRace = function() return "Human", "Human", 1 end
env.UnitClass = function() return "Warrior", "WARRIOR", 1 end
env.UnitFactionGroup = function() return "Alliance" end
env.UnitExists = function() return false end
env.GetNormalizedRealmName = function() return realm end
env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
env.UISpecialFrames, env.RAID_CLASS_COLORS, env.SlashCmdList, env.tinsert = {}, {}, {}, table.insert
env.print = function(...) print("  [ingame]", ...) end
env.CreateFrame = function() local fr = noopObj(); frames[#frames + 1] = fr; return fr end
env.ChatFrame_AddMessageEventFilter = function() end
env.C_Map = {GetBestMapForUnit = function() return 1429 end, GetMapInfo = function(id) return {name = "Map" .. id} end}
env.C_QuestLog = {
  GetAllCompletedQuestIDs = function() local t = {} for id in pairs(quests) do t[#t + 1] = id end table.sort(t) return t end,
  GetNumQuestLogEntries = function() return 0 end, GetInfo = function() return nil end,
  GetTitleForQuestID = function(id) return "Quest " .. id end,
}
env.C_ChatInfo = {RegisterAddonMessagePrefix = function() return true end,
  SendAddonMessage = function() return 0 end, InChatMessagingLockdown = function() return false end}
env.C_Timer = {
  After = function(d, fn) timers[#timers + 1] = {at = clock + d, fn = fn} end,
  NewTimer = function(d, fn) local t = {at = clock + d, fn = fn}; t.Cancel = function() t.dead = true end; timers[#timers + 1] = t; return t end,
  NewTicker = function(d, fn) local t = {at = clock + d, every = d, fn = fn}; t.Cancel = function() t.dead = true end; timers[#timers + 1] = t; return t end,
}

-- The client loads SavedVariables and all addons (HearthboundData first: OptionalDeps).
local function loadInto(path)
  local f = io.open(path, "r")
  if not f then return false end
  f:close()
  assert(loadfile(path, "t", env))()
  return true
end
loadInto(svPath)
print(name .. ": HearthboundData " .. (loadInto(dataPath) and "geladen" or "fehlt"))
local ns = {}
for _, file in ipairs(FILES) do assert(loadfile(file, "t", env))("Hearthbound", ns) end
for _, fr in ipairs(frames) do
  local ev, h = rawget(fr, "_events"), rawget(fr, "_OnEvent")
  if ev and ev.PLAYER_LOGIN and h then h(fr, "PLAYER_LOGIN") end
end
for m in (members or ""):gmatch("[^,]+") do env.SlashCmdList.HEARTHBOUND("add " .. m) end
for _ = 1, 80 do
  clock = clock + 0.25
  for _, t in ipairs(timers) do
    if not t.dead and t.at <= clock then
      if t.every then t.at = t.at + t.every else t.dead = true end
      t.fn()
    end
  end
end

local names = {}
for char in pairs(ns.db.chars) do names[#names + 1] = char end
table.sort(names)
for _, char in ipairs(names) do
  local st = ns.db.chars[char]
  print(string.format("HAVE %s v=%s h=%s n=%d", char, tostring(st.v), tostring(st.h),
    ns.Core.Count(ns.Core.Decode(st.q or "") or {})))
end

-- Logout: write SavedVariables in the client's format.
local function ser(v, indent, out)
  local t = type(v)
  if t == "table" then
    out[#out + 1] = "{\n"
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      out[#out + 1] = type(k) == "number" and ("[" .. k .. "] = ") or ("[" .. string.format("%q", k) .. "] = ")
      ser(v[k], indent, out)
      out[#out + 1] = ",\n"
    end
    out[#out + 1] = "}"
  elseif t == "string" then out[#out + 1] = string.format("%q", v)
  else out[#out + 1] = tostring(v) end
end
local out = {"\nHearthboundDB = "}
ser(ns.db, "", out)
out[#out + 1] = "\n"
os.execute('mkdir -p "' .. svDir .. '"')
local f = assert(io.open(svPath, "w"))
f:write(table.concat(out))
f:close()
