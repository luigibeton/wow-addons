-- Messaging: addon messages only (like Questbond). Whispers to the players at the table;
-- one PARTY/RAID message instead when everybody at the table is in my group. Hole cards are
-- always whispered to their owner. Own send queue: a byte budget like ChatThrottleLib
-- (800 B/s, burst 4000) and the server's per-prefix throttle (the send result says so, then
-- we wait a second). Nothing is sent during InChatMessagingLockdown (boss fight, M+, PvP).
-- Whispers to offline characters produce "No player named ... is currently playing"; we hide
-- exactly those for names we just whispered and report the name as offline.
local _, ns = ...
ns = ns or {}
local Net = {}
ns.Net = Net

Net.PREFIX = "THoldem1"
local MAX_LEN = 250
local CPS, BURST_BYTES = 800, 4000

local function open(v) return not (issecretvalue and issecretvalue(v)) end
Net.open = open

-------------------------------------------------------------------------------------------
-- Names (same rules as Questbond/Core.lua, see Questbond/DESIGN.md 1.6): WoW Forever
-- characters are "First Surname" without realm; retail "Name-Realm".
-------------------------------------------------------------------------------------------
local function squash(x) return ((x or ""):gsub("[%s%-]", ""):lower()) end
local function cap(w) return w:sub(1, 1):upper() .. w:sub(2):lower() end
local function trim(x) return (x:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end

function Net.ParseName(input, myRealm, surnames)
  if type(input) ~= "string" then return nil end
  local s = trim(input)
  if s == "" then return nil end
  myRealm = myRealm or ""
  local realm
  if myRealm ~= "" then
    local want = squash(myRealm)
    for j = #s, 1, -1 do
      if s:sub(j, j) == "-" and squash(s:sub(j + 1)) == want then
        realm, s = myRealm, trim(s:sub(1, j - 1))
        break
      end
    end
  end
  local name
  if surnames then
    local full, other = s:match("^([^%-]+ [^%-]+)%-(.+)$")
    if full then name, realm = full, realm or other:gsub("[%s]", "")
    elseif s:find(" ", 1, true) then name = s
    else
      local f, l, rest = s:match("^([^%-]+)%-([^%-]+)%-?(.*)$")
      if not f then return nil end
      name = f .. " " .. l
      if rest ~= "" then realm = realm or rest:gsub("[%s]", "") end
    end
    name = trim(name):gsub("[^ ]+", cap)
  else
    local n, r = s:match("^([^%-]+)%-(.+)$")
    if n then name, realm = n, realm or r else name = s end
    name = cap((name:gsub("%s", "")))
    if realm then realm = realm:gsub("%s", "") end
  end
  if name == "" then return nil end
  realm = realm or myRealm
  if realm ~= "" then return name .. "-" .. realm end
  if not surnames then return nil end
  return name
end

function Net.Identity(full, first, second, realm)
  realm = realm or ""
  local name, surnames
  if type(full) == "string" and full:find(" ", 1, true) then
    name, surnames = full, true
  elseif type(first) == "string" and type(second) == "string" and second ~= "" and squash(second) ~= squash(realm) then
    name, surnames = first .. " " .. second, true
  else
    name, surnames = first or full, false
  end
  if type(name) ~= "string" then return nil, surnames end
  return Net.ParseName(name, realm, surnames), surnames
end

function Net.WhisperTarget(key, myRealm)
  if myRealm and myRealm ~= "" and key:sub(-#myRealm - 1) == "-" .. myRealm then
    return key:sub(1, -#myRealm - 2)
  end
  return key
end

function Net.Norm(name) return Net.ParseName(name, ns.realm, ns.surnames) end
function Net.Short(key) local w = Net.WhisperTarget(key or "?", ns.realm); return w end

-------------------------------------------------------------------------------------------
-- Chunks: a message longer than MAX_LEN goes as "+<id>:<i>/<n>:<part>".
-------------------------------------------------------------------------------------------
local nextId = 0
function Net.Split(msg)
  if #msg <= MAX_LEN then return {msg} end
  nextId = nextId % 999 + 1
  local size = MAX_LEN - 16
  local n = math.ceil(#msg / size)
  local out = {}
  for i = 1, n do out[i] = ("+%d:%d/%d:"):format(nextId, i, n) .. msg:sub((i - 1) * size + 1, i * size) end
  return out
end

-- Returns the full message once all chunks are there (or the message itself). Parts of a
-- message that never got complete (a lost chunk) are dropped after 30 s, so that a later
-- message with the same id (ids repeat after 999) is not mixed with them.
function Net.Join(buf, sender, text)
  local id, i, n, part = text:match("^%+(%d+):(%d+)/(%d+):(.*)$")
  if not id then return text end
  i, n = tonumber(i), tonumber(n)
  if not i or not n or i < 1 or i > n then return nil end
  local t = GetTime and GetTime() or 0
  for k, old in pairs(buf) do if t - (old.at or t) > 30 then buf[k] = nil end end
  local key = sender .. "#" .. id
  local b = buf[key]
  if not b or b.n ~= n then b = {n = n, got = 0, parts = {}, at = t}; buf[key] = b end
  if not b.parts[i] then b.parts[i] = part; b.got = b.got + 1 end
  if b.got < n then return nil end
  buf[key] = nil
  return table.concat(b.parts)
end

function Net.Fields(msg)
  local f = {}
  for field in (msg .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = field end
  return f
end

-------------------------------------------------------------------------------------------
-- Queue
-------------------------------------------------------------------------------------------
local queue = {}                 -- {channel=, target=, text=}
local bytes, lastRefill, waitUntil = BURST_BYTES, nil, 0
local recentWhisper = {}
Net.offlineUntil = {}

local function now() return GetTime() end

function Net.Lockdown()
  if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
    local ok, v = pcall(C_ChatInfo.InChatMessagingLockdown)
    if ok and open(v) then return v and true or false end
  end
  return false
end

function Net.QueueSize() return #queue end

-- kind: a message that only matters in its newest version (the table state "S", the seat list
-- "T"). A newer one replaces an unsent older one for the same target, so the queue stays short
-- when the server throttles us (only the newest state is worth sending anyway).
local function enqueue(channel, target, msg, kind)
  local chunks = Net.Split(msg)
  if kind and #chunks == 1 then
    for i = #queue, 1, -1 do
      local q = queue[i]
      if q.kind == kind and q.channel == channel and q.target == target then table.remove(queue, i) end
    end
  end
  for _, chunk in ipairs(chunks) do
    queue[#queue + 1] = {channel = channel, target = target, text = chunk, kind = (#chunks == 1) and kind or nil}
  end
end

-- Remove all unsent messages of a kind (a dealer who gives way drops his table states).
function Net.Drop(kind)
  for i = #queue, 1, -1 do if queue[i].kind == kind then table.remove(queue, i) end end
end

function Net.Whisper(target, msg, kind)
  if not target or target == ns.me then return end
  enqueue("WHISPER", target, msg, kind)
end

function Net.Group(msg, kind)
  local ch = (IsInRaid and IsInRaid()) and "RAID" or "PARTY"
  enqueue(ch, nil, msg, kind)
end

local E = Enum and Enum.SendAddonMessageResult or {}
local RES_THROTTLE = E.AddonMessageThrottle or 3
local RES_LOCKDOWN = E.AddOnMessageLockdown or E.AddonMessageLockdown

local function sendOne(item)
  local target = item.target and Net.WhisperTarget(item.target, ns.realm) or nil
  local ok, res = pcall(C_ChatInfo.SendAddonMessage, Net.PREFIX, item.text, item.channel, target)
  if not ok then return "drop" end
  if res == nil or res == true or res == 0 then return "sent" end
  if res == RES_THROTTLE or (RES_LOCKDOWN and res == RES_LOCKDOWN) then return "retry" end
  return "drop"
end

function Net.Pump()
  local t = now()
  lastRefill = lastRefill or t
  bytes = math.min(BURST_BYTES, bytes + (t - lastRefill) * CPS)
  lastRefill = t
  if #queue == 0 or t < waitUntil or Net.Lockdown() then return end
  while #queue > 0 do
    local item = queue[1]
    local cost = #item.text + #Net.PREFIX + 20
    if bytes < cost then return end
    if item.target and (Net.offlineUntil[item.target] or 0) > t then
      table.remove(queue, 1)
    else
      local r = sendOne(item)
      if r == "retry" then waitUntil = t + 1; return end
      table.remove(queue, 1)
      if r == "sent" then
        bytes = bytes - cost
        if item.target then recentWhisper[item.target] = t end
      end
    end
  end
end

-------------------------------------------------------------------------------------------
-- Offline detection
-------------------------------------------------------------------------------------------
local notFoundPattern
local function buildPattern()
  local fmt = ERR_CHAT_PLAYER_NOT_FOUND_S
  if not fmt then return nil end
  local p = fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)")
  return "^" .. p .. "$"
end

local function systemFilter(_, _, msg)
  if not open(msg) then return false end
  notFoundPattern = notFoundPattern or buildPattern()
  if not notFoundPattern then return false end
  local name = msg:match(notFoundPattern)
  if not name then return false end
  local key = Net.Norm(name)
  local sentAt = key and recentWhisper[key]
  if sentAt and now() - sentAt < 15 then
    Net.offlineUntil[key] = now() + 30
    for i = #queue, 1, -1 do if queue[i].target == key then table.remove(queue, i) end end
    if Net.OnOffline then Net.OnOffline(key) end
    return true
  end
  return false
end

function Net.Init()
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(Net.PREFIX) end
  local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
  if add then add("CHAT_MSG_SYSTEM", systemFilter) end
  C_Timer.NewTicker(0.2, Net.Pump)
end

-------------------------------------------------------------------------------------------
-- Group: normalized names of my party/raid (without me) -> unit token.
-------------------------------------------------------------------------------------------
function Net.GroupMembers()
  local set = {}
  if not (IsInGroup and IsInGroup()) then return set end
  local raid = IsInRaid and IsInRaid()
  local n = GetNumGroupMembers and GetNumGroupMembers() or 0
  for i = 1, n do
    local unit = raid and ("raid" .. i) or ("party" .. i)
    if UnitExists(unit) then
      local full = GetUnitName and GetUnitName(unit, true)
      local first, second = UnitName(unit)
      local key
      if open(full) and open(first) and open(second) then
        if ns.surnames then key = Net.Identity(full, first, second, ns.realm)   -- Forever
        else key = Net.Norm(full) end                                          -- retail
      end
      if key and key ~= ns.me then set[key] = unit end
    end
  end
  return set
end

-- Whisper to every target, or one group message if all targets are in my group.
function Net.Broadcast(targets, msg, kind)
  local list = {}
  for _, n in ipairs(targets) do if n ~= ns.me then list[#list + 1] = n end end
  if #list == 0 then return end
  if #list > 1 then
    local g = Net.GroupMembers()
    local all = true
    for _, n in ipairs(list) do if not g[n] then all = false end end
    if all then Net.Group(msg, kind); return end
  end
  for _, n in ipairs(list) do Net.Whisper(n, msg, kind) end
end

return Net
