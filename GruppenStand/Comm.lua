-- Messaging: addon whispers to the characters on your group list, nothing else.
-- No guild, no public channel. Own send queue that respects the per-prefix server throttle
-- (burst 10, then 1 per second; we stay below with burst 8). Whispers to offline characters
-- produce a system message "No player named ... is currently playing"; we hide exactly those
-- for names we just whispered and mark the character offline for a while.
local _, ns = ...
local Core, Q = ns.Core, ns.Quests
local Comm = {}
ns.Comm = Comm

Comm.PREFIX = "GrpStand1"
local BURST, REFILL = 8, 1.0           -- messages, seconds per message
local OFFLINE_RETRY = 300              -- seconds before probing an offline friend again
local open = Q.open

local queue = {}                       -- {target=, text=}
local budget, lastRefill = BURST, 0
local nextId = math.random(1, 1000)
local buffers = {}
local recentWhisper = {}               -- target -> time of last send
Comm.offlineUntil = {}                 -- target -> time
Comm.lastHeard = {}                    -- char -> time (session, also saved in db.seen)

local function now() return GetTime() end

function Comm.Lockdown()
  if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
    local ok, v = pcall(C_ChatInfo.InChatMessagingLockdown)
    if ok and open(v) then return v and true or false end
  end
  return false
end

function Comm.QueueSize() return #queue end

-- Queue a protocol message for one target, split into chunks.
function Comm.Send(target, msg)
  if not target or target == ns.me then return end
  if (Comm.offlineUntil[target] or 0) > now() then return end
  nextId = (nextId % 46655) + 1
  for _, chunk in ipairs(Core.Split(msg, nextId)) do queue[#queue + 1] = {target = target, text = chunk} end
end

local E = Enum and Enum.SendAddonMessageResult or {}
local RES_THROTTLE = E.AddonMessageThrottle or 3
local RES_LOCKDOWN = E.AddOnMessageLockdown or E.AddonMessageLockdown

local function sendOne(item)
  local ok, res = pcall(C_ChatInfo.SendAddonMessage, Comm.PREFIX, item.text, "WHISPER", item.target)
  if not ok then return "drop" end
  if res == nil or res == true or res == 0 then return "sent" end
  if res == RES_THROTTLE or (RES_LOCKDOWN and res == RES_LOCKDOWN) then return "retry" end
  return "drop"
end

-- Called by a ticker: send as many queued messages as the budget allows.
function Comm.Pump()
  local t = now()
  if lastRefill == 0 then lastRefill = t end
  local add = math.floor((t - lastRefill) / REFILL)
  if add > 0 then budget = math.min(BURST, budget + add); lastRefill = lastRefill + add * REFILL end
  if budget >= BURST then lastRefill = t end
  if #queue == 0 or Comm.Lockdown() then return end
  while budget >= 1 and #queue > 0 do
    local item = queue[1]
    if (Comm.offlineUntil[item.target] or 0) > t then
      table.remove(queue, 1)
    else
      local r = sendOne(item)
      if r == "retry" then budget = 0; lastRefill = t; return end
      table.remove(queue, 1)
      if r == "sent" then budget = budget - 1; recentWhisper[item.target] = t end
    end
  end
end

-------------------------------------------------------------------------------------------
-- Offline detection and hiding of the "player not found" system message
-------------------------------------------------------------------------------------------
local notFoundPattern
local function buildPattern()
  local fmt = ERR_CHAT_PLAYER_NOT_FOUND_S
  if not fmt then return nil end
  local p = fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)")
  return "^" .. p .. "$"
end

local function systemFilter(_, _, msg, ...)
  if not open(msg) then return false end
  notFoundPattern = notFoundPattern or buildPattern()
  if not notFoundPattern then return false end
  local name = msg:match(notFoundPattern)
  if not name then return false end
  local key = Core.NormalizeName(name, ns.realm)
  local sentAt = key and recentWhisper[key]
  if sentAt and now() - sentAt < 15 then
    Comm.offlineUntil[key] = now() + OFFLINE_RETRY
    for i = #queue, 1, -1 do if queue[i].target == key then table.remove(queue, i) end end
    return true -- hide this message
  end
  return false
end

function Comm.Init()
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(Comm.PREFIX) end
  local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
  if add then add("CHAT_MSG_SYSTEM", systemFilter) end
  C_Timer.NewTicker(0.25, Comm.Pump)
end

-- Is a friend probably online? (group, friend list). Unknown -> nil (we probe by whisper).
function Comm.KnownOnline(char)
  local short = Ambiguate and Ambiguate(char, "none") or char
  if UnitExists(short) then
    local c = UnitIsConnected(short)
    if open(c) then return c and true or false end
  end
  if C_FriendList and C_FriendList.GetFriendInfo then
    local info = C_FriendList.GetFriendInfo(short)
    if info then return info.connected and true or false end
  end
  return nil
end

function Comm.MaybeOnline(char)
  if (Comm.offlineUntil[char] or 0) > now() then return false end
  return Comm.KnownOnline(char) ~= false
end

-------------------------------------------------------------------------------------------
-- Protocol
--   H <wantReply> <digest>   hello / digest of all known group states
--   R <char> <myVersion>     please send <char> from my version (0 = full)
--   S ...                    full snapshot (Core.EncodeFull)
--   D ...                    delta (Core.EncodeDeltaMsg)
-------------------------------------------------------------------------------------------
function Comm.SendDigest(target, wantReply)
  Comm.Send(target, "H\t" .. (wantReply and "1" or "0") .. "\t" .. Core.EncodeDigest(ns.db.chars, ns.Members()))
end

local function sendState(target, char, peerVersion)
  local st = ns.db.chars[char]
  if not st or not st.v then return end
  local d = peerVersion and peerVersion > 0 and Core.BuildDelta(st, peerVersion)
  if d then Comm.Send(target, Core.EncodeDeltaMsg(char, st, d))
  else Comm.Send(target, Core.EncodeFull(char, st)) end
end

local function handle(sender, msg)
  local f = Core.SplitFields(msg)
  local kind = f[1]
  local members = ns.Members()
  if kind == "H" then
    local digest = Core.DecodeDigest(f[3])
    local want, give, bump = Core.CompareDigest(ns.db.chars, members, digest, ns.me)
    for char, mv in pairs(want) do Comm.Send(sender, "R\t" .. char .. "\t" .. Core.b36(mv)) end
    for char, pv in pairs(give) do sendState(sender, char, pv) end
    if bump then
      Core.BumpPast(ns.db.chars[ns.me], bump)
      ns.ScheduleGossip()
    end
    if f[2] == "1" then Comm.SendDigest(sender, false) end
  elseif kind == "R" then
    local char, v = f[2], Core.unb36(f[3] or "0")
    if char and members[char] then sendState(sender, char, v) end
  elseif kind == "S" then
    local char, snap = Core.DecodeFull(f)
    if char and char ~= ns.me and members[char] then
      ns.db.chars[char] = ns.db.chars[char] or {}
      if Core.ApplyFull(ns.db.chars[char], snap) then ns.OnStateChanged(char) end
    end
  elseif kind == "D" then
    local char, d = Core.DecodeDeltaMsg(f)
    if char and char ~= ns.me and members[char] then
      ns.db.chars[char] = ns.db.chars[char] or {}
      local r = Core.ApplyDelta(ns.db.chars[char], d)
      if r == "ok" then ns.OnStateChanged(char)
      elseif r == "need_full" then Comm.Send(sender, "R\t" .. char .. "\t0") end
    end
  end
end

function Comm.OnAddonMessage(prefix, text, channel, sender)
  if prefix ~= Comm.PREFIX or channel ~= "WHISPER" then return end
  if not open(text) or not open(sender) then return end
  local who = ns.MemberKey(Core.NormalizeName(sender, ns.realm))
  if not who or who == ns.me then return end -- strangers are ignored
  Comm.offlineUntil[who] = nil
  Comm.lastHeard[who] = time()
  ns.db.seen[who] = time()
  local msg = Core.Join(buffers, who, text)
  if msg then
    local ok, err = pcall(handle, who, msg)
    if not ok and ns.debug then print("GruppenStand: " .. tostring(err)) end
  end
end
