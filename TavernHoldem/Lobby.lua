-- The circle of players and the lobby. Nobody has to type names: the circle is my Questbond
-- group list (the members everybody has entered there with /qb add), nothing else - only they
-- have the addons. Only circle members may join my table, invite me or show up in my lobby;
-- messages from strangers are dropped. Without Questbond the circle is empty (hint in the window).
--   lobby = open tables of the circle, over the same addon whispers as the table:
--     Q                     "who is there?" (to the circle, at most every 30 s while the window is open)
--     O tid sb bb n         answer / announcement: online, and my open table (tid "-" = none)
-- Opening a table invites every circle member who is not known offline and not unticked.
local _, ns = ...
local Net, L = ns.Net, ns.L
local Lobby = {}
ns.Lobby = Lobby

Lobby.SEEN_FOR = 150     -- seconds a Q/O answer counts as "online"
Lobby.TABLE_FOR = 150    -- seconds a table stays in the lobby without news
Lobby.PROBE_EVERY = 60   -- seconds between Q rounds while the window shows the lobby

Lobby.seen = {}          -- name -> time of the last lobby/table message
Lobby.tables = {}        -- host -> {tid, sb, bb, n, at}
local lastProbe

local function now() return GetTime() end

-- name -> {} for every member of my Questbond group list (without me); nil without Questbond.
function Lobby.Circle()
  local qb = rawget(_G, "QuestbondDB")   -- exists only when Questbond is installed and loaded
  if type(qb) ~= "table" or type(qb.members) ~= "table" then return {}, false end
  local c = {}
  for char in pairs(qb.members) do
    local key = type(char) == "string" and Net.Norm(char)
    if key and key ~= ns.me then c[key] = {} end
  end
  return c, true
end

-- Hint for the window/chat when the circle is empty, else nil.
function Lobby.Hint()
  local c, installed = Lobby.Circle()
  if not installed then return L.NEED_QUESTBOND end
  if next(c) == nil then return L.NEED_MEMBERS end
end

function Lobby.IsMember(name, circle)
  return name ~= nil and (circle or Lobby.Circle())[name] ~= nil
end

-- true = online, false = offline, nil = unknown (a Questbond friend we have not heard from).
function Lobby.Online(name)
  if (Net.offlineUntil[name] or 0) > now() then return false end
  if Lobby.seen[name] and now() - Lobby.seen[name] < Lobby.SEEN_FOR then return true end
  return nil
end

-- Sorted list {name, online, skip} of the circle for the window (online first).
function Lobby.List()
  local list = {}
  for name in pairs(Lobby.Circle()) do
    list[#list + 1] = {name = name, online = Lobby.Online(name), skip = ns.db.skip[name] and true or false}
  end
  table.sort(list, function(a, b)
    if (a.online == true) ~= (b.online == true) then return a.online == true end
    return a.name < b.name
  end)
  return list
end

function Lobby.SetSkip(name, skip)
  ns.db.skip[name] = skip and true or nil
  if ns.UI then ns.UI.Refresh() end
end

-- Names to invite when I open a table: the circle without unticked, known-offline or seated ones.
function Lobby.InviteTargets(seated)
  local out = {}
  for name in pairs(Lobby.Circle()) do
    if not ns.db.skip[name] and Lobby.Online(name) ~= false and not (seated and seated(name)) then
      out[#out + 1] = name
    end
  end
  table.sort(out)
  return out
end

local function myTable()
  local G = ns.G
  if ns.Game.IsHost() and G.t and not G.practice then return G.tid, G.t.sb, G.t.bb, #G.t.seats end
  return "-", 0, 0, 0
end

local function offerMsg()
  local tid, sb, bb, n = myTable()
  return table.concat({"O", tid, sb, bb, n}, "\t")
end

-- Ask the circle who is there (and which tables are open).
function Lobby.Probe(force)
  if not force and lastProbe and now() - lastProbe < 30 then return end
  lastProbe = now()
  for name in pairs(Lobby.Circle()) do
    if Lobby.Online(name) ~= false then Net.Whisper(name, "Q") end
  end
end

-- Tell the circle about my table (opened, closed).
function Lobby.Announce()
  local msg = offerMsg()
  for name in pairs(Lobby.Circle()) do
    if Lobby.Online(name) ~= false then Net.Whisper(name, msg) end
  end
end

-- Q and O from someone. Returns true if it was a lobby message.
function Lobby.Handle(sender, f)
  local kind = f[1]
  if kind ~= "Q" and kind ~= "O" then return false end
  if not Lobby.IsMember(sender) then return true end   -- strangers: dropped
  Lobby.seen[sender] = now()
  if kind == "Q" then
    Net.Whisper(sender, offerMsg())
  else
    local tid = f[2]
    if tid and tid ~= "-" and tid ~= "" then
      Lobby.tables[sender] = {tid = tid, sb = tonumber(f[3]) or 0, bb = tonumber(f[4]) or 0, n = tonumber(f[5]) or 0, at = now()}
    else
      Lobby.tables[sender] = nil
    end
  end
  if ns.UI then ns.UI.Refresh() end
  return true
end

-- Any message from a circle member shows he is online.
function Lobby.Heard(sender) Lobby.seen[sender] = now() end

-- Open tables, sorted by host name (not my own, not the one I sit at).
function Lobby.OpenTables()
  local list = {}
  for host, t in pairs(Lobby.tables) do
    if host ~= ns.me and t.tid ~= ns.G.tid then list[#list + 1] = {host = host, tid = t.tid, sb = t.sb, bb = t.bb, n = t.n} end
  end
  table.sort(list, function(a, b) return a.host < b.host end)
  return list
end

function Lobby.JoinTable(host)
  local t = Lobby.tables[host]
  if not t then return end
  ns.Game.invite = {tid = t.tid, host = host, sb = t.sb, bb = t.bb}
  ns.Game.Join()
end

function Lobby.Tick(windowShown)
  local t0 = now()
  for host, t in pairs(Lobby.tables) do
    if t0 - t.at > Lobby.TABLE_FOR then Lobby.tables[host] = nil end
  end
  if windowShown and not ns.G.tid and (not lastProbe or t0 - lastProbe >= Lobby.PROBE_EVERY) then Lobby.Probe(true) end
end

return Lobby
