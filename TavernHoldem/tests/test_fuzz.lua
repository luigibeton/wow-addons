-- Fuzz simulation (0.3.2): 2 to 8 complete clients (the whole addon, as in test_sim.lua) play
-- many hands with random actions over a bad network: lost messages (5-20 %), delay, reordering,
-- duplicates, the server's per-prefix throttle (10 messages, 1 per second), chat lockdown,
-- disconnects, reloads, players leaving and coming back, rebuys, pauses, dealer handoffs and a
-- dealer that vanishes. Invariants:
--   * after every engine call of a dealer: chips are conserved (stacks + pot), the player to act
--     is a real active player who can act, no negative stack, bet or pot;
--   * all the time: no Lua error, no hand stands still longer than the turn time allows, a new
--     hand starts when two players with chips are there, the buttons a player sees match the rules;
--   * at calm points (every few hands the network is quiet for a while): exactly one dealer, every
--     client shows the dealer's public state, nobody sits at the table who is not there, nobody
--     sits there twice, the chips of everybody (seats + saved chips) = start + rebuys, each
--     player's saved chips = his seat.
-- Usage (from the TavernHoldem folder): luajit tests/test_fuzz.lua [hands=1000] [seed=1] [-v]
local FILES = {"Locales.lua", "Engine.lua", "AI.lua", "Net.lua", "Lobby.lua", "Game.lua", "UI.lua", "Minimap.lua", "Main.lua"}
local HANDS = tonumber(arg and arg[1]) or 1000
local SEED = tonumber(arg and arg[2]) or 1
local VERBOSE = arg and (arg[3] == "-v" or arg[3] == "-t" or arg[3] == "-w")
local TRACE = arg and (arg[3] == "-t" or arg[3] == "-w")
local ONLY_WEALTH = arg and arg[3] == "-w"   -- trace only the chips of everybody (fast)
local TRACE_UNTIL = tonumber(arg and arg[4]) or math.huge
local clockRef = {}
local function trace(fmt, ...)
  if not TRACE or (clockRef.now or 0) > TRACE_UNTIL then return end
  if ONLY_WEALTH and not fmt:find("^WEALTH") and not fmt:find("OPENS") then return end
  print(("%8.1f "):format(clockRef.now or 0) .. string.format(fmt, ...))
end

-- Own random generator (Park-Miller), independent of the addon's math.random.
local rs = SEED % 2147483646 + 1
local function rnd() rs = rs * 16807 % 2147483647; return (rs - 1) / 2147483646 end
local function rint(a, b) return a + math.floor(rnd() * (b - a + 1)) end
local function chance(p) return rnd() < p end
math.randomseed(SEED)

local clock = 0
local bus = {}            -- {at, to, from, prefix, text, channel}
local clients = {}        -- name -> client
local order = {}          -- names in a fixed order (pairs() order must not matter)
local online = {}
local party = {}
local net = {}            -- loss, delay, dup, throttle (per segment)
local violations, errors = {}, 0
local stats = {hands = 0, actions = 0, timeouts = 0, leaves = 0, reloads = 0, offline = 0, hostGone = 0,
  takeovers = 0, handoffs = 0, rebuys = 0, lost = 0, dups = 0, throttled = 0, calm = 0, segments = 0, msgs = 0}

local function violation(kind, text)
  violations[#violations + 1] = {kind = kind, text = text, at = clock, seed = SEED, seg = stats.segments}
  if VERBOSE or #violations <= 30 then
    print(("VIOLATION [%s] seed %d seg %d t=%.1f: %s"):format(kind, SEED, stats.segments, clock, text))
  end
end

local function noopObj()
  local o = {}
  return setmetatable(o, {__index = function(t, k)
    if k == "GetText" then return function() return rawget(t, "_text") or "" end end
    if k == "SetText" then return function(_, v) rawset(t, "_text", v) end end
    if k == "IsShown" then return function() return rawget(t, "_shown") end end
    if k == "Show" then return function() t._shown = true end end
    if k == "Hide" then return function() t._shown = false end end
    if k == "GetPoint" then return function() return "CENTER", nil, "CENTER", 0, 0 end end
    if k == "SetScript" then return function(_, ev, fn) t["_" .. ev] = fn end end
    if k == "RegisterEvent" then return function(_, e) local ev = rawget(t, "_events") or {}; rawset(t, "_events", ev); ev[e] = true end end
    if k == "Click" then return function() local fn = rawget(t, "_OnClick"); if fn then fn(t) end end end
    if k == "SetEnabled" then return function(_, v) rawset(t, "_enabled", v) end end
    if k == "IsEnabled" then return function() return rawget(t, "_enabled") end end
    if k == "GetFrameLevel" then return function() return 1 end end
    if k == "SetChecked" then return function(_, v) rawset(t, "_checked", v) end end
    if k == "GetChecked" then return function() return rawget(t, "_checked") end end
    return function() return noopObj() end
  end})
end

-------------------------------------------------------------------------------------------
-- Engine guard: wraps the engine functions of a client (the dealer's authoritative table).
-------------------------------------------------------------------------------------------
local function value(t)
  local v = 0
  for _, s in ipairs(t.seats) do v = v + s.chips + (t.phase ~= "idle" and s.total or 0) end
  return v
end

local function checkTable(t, where)
  for i, s in ipairs(t.seats) do
    if s.chips < 0 or s.bet < 0 or s.total < 0 then violation("negative", where .. " seat " .. i .. " " .. s.chips .. "/" .. s.bet .. "/" .. s.total) end
    if s.chips ~= math.floor(s.chips) then violation("fraction", where) end
  end
  if t.phase ~= "idle" then
    local E = t.__engine
    local L = t.toAct and E.Legal(t, t.toAct)
    if not L then violation("toAct", where .. ": nobody can act (toAct=" .. tostring(t.toAct) .. ", seats " .. #t.seats .. ", phase " .. t.phase .. ")") end
    local live = 0
    for _, s in ipairs(t.seats) do if s.inHand and not s.folded then live = live + 1 end end
    if live < 2 then violation("live", where .. ": hand running with " .. live .. " live players") end
  end
end

local function guardEngine(E)
  if E.__guarded then return end
  E.__guarded = true
  local function wrap(name, allowLoss)
    local f = E[name]
    E[name] = function(t, ...)
      t.__engine = E
      local before, phaseBefore = value(t), t.phase
      local seatsBefore = {}
      for _, s in ipairs(t.seats) do seatsBefore[s.name] = s.chips end
      local r1, r2, r3 = f(t, ...)
      local after = value(t)
      if after ~= before then
        local gone = 0
        if allowLoss then   -- a seat that left takes its stack with it
          local still = {}
          for _, s in ipairs(t.seats) do still[s.name] = true end
          for n, c in pairs(seatsBefore) do if not still[n] then gone = gone + c end end
        end
        if before - gone ~= after then
          violation("chips", ("%s: %d -> %d (phase %s -> %s)"):format(name, before, after, phaseBefore, t.phase))
        end
      end
      checkTable(t, name)
      return r1, r2, r3
    end
  end
  wrap("Act"); wrap("StartHand", true); wrap("ForceFold"); wrap("RemovePlayer", true)
end

-------------------------------------------------------------------------------------------
-- Clients
-------------------------------------------------------------------------------------------
function sortedPairs(t)
  local keys = {}
  for k in next, t do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
  end)
  local i = 0
  return function()
    i = i + 1
    local k = keys[i]
    if k ~= nil then return k, t[k] end
  end, t, nil
end
local function newClient(first, surname, opts)
  opts = opts or {}
  local full = first .. " " .. surname
  local c = {full = full, timers = {}, frames = {}, printed = {}, filters = {}, bucket = 10, refill = clock}
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.pairs = sortedPairs   -- LuaJIT shuffles the hash order per process: keep runs reproducible
  env.GetLocale = function() return "deDE" end
  env.TavernHoldemDB = opts.db
  env.QuestbondDB = opts.questbond
  env.issecretvalue = function() return false end
  env.GetTime = function() return clock end
  env.debugprofilestop = function() return clock * 1000 end
  env.UnitName = function(u)
    if u == "player" then return first, surname end
    local n = c.units and c.units[u]
    if n then return n:match("^(%S+) (%S+)$") end
  end
  env.UnitFullName = function(u) if u == "player" then return first, surname end end
  env.GetUnitName = function(u) if u == "player" then return full end return c.units and c.units[u] end
  env.UnitExists = function(u) return c.units and c.units[u] ~= nil end
  env.UnitIsConnected = function(u) local n = c.units and c.units[u]; return n and online[n] or false end
  env.IsInGroup = function() return party[full] == true end
  env.IsInRaid = function() return false end
  env.GetNumGroupMembers = function() local n = 0 for _ in pairs(party) do n = n + 1 end return n end
  env.GetNormalizedRealmName = function() return "" end
  env.GetRealmName = function() return "" end
  env.ERR_CHAT_PLAYER_NOT_FOUND_S = "Kein Spieler namens '%s' ist momentan online."
  env.UISpecialFrames = {}
  env.UIParent = noopObj()
  env.tinsert = table.insert
  env.SlashCmdList = {}
  env.print = function(...)
    local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end
    local line = table.concat(t, " ")
    if line:find("^TavernHoldem: ") then errors = errors + 1; violation("lua", full .. ": " .. line) end
    trace("%s chat: %s", full, line)
    c.printed[#c.printed + 1] = line
    if #c.printed > 200 then table.remove(c.printed, 1) end
  end
  env.CreateFrame = function() local fr = noopObj(); c.frames[#c.frames + 1] = fr; return fr end
  env.ChatFrame_AddMessageEventFilter = function(ev, fn) c.filters[ev] = fn end
  env.SOUNDKIT = {IG_PLAYER_INVITE = 880, ALARM_CLOCK_WARNING_2 = 12867}
  env.PlaySound = function() end
  env.FlashClientIcon = function() end
  env.StaticPopup_Show = nil
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, text, channel, target)
      if #text > 255 then violation("length", full .. " sends " .. #text .. " bytes") end
      if text:find("\0", 1, true) then violation("nul", full) end
      if c.lockdown then return 11 end
      if net.throttle then
        c.bucket = math.min(10, c.bucket + (clock - c.refill)); c.refill = clock
        if c.bucket < 1 then stats.throttled = stats.throttled + 1; return 3 end
        c.bucket = c.bucket - 1
      end
      stats.msgs = stats.msgs + 1
      local copies = 1
      if net.dup > 0 and chance(net.dup) then copies = 2; stats.dups = stats.dups + 1 end
      for _ = 1, copies do
        if net.loss > 0 and chance(net.loss) then stats.lost = stats.lost + 1
        else
          bus[#bus + 1] = {at = clock + rnd() * net.delay, to = target, from = full, prefix = prefix, text = text, channel = channel}
        end
      end
      return 0
    end,
    InChatMessagingLockdown = function() return c.lockdown or false end,
  }
  env.Enum = {SendAddonMessageResult = {AddonMessageThrottle = 3, AddOnMessageLockdown = 11}}
  env.C_Timer = {
    After = function(d, fn) c.timers[#c.timers + 1] = {at = clock + d, fn = fn} end,
    NewTicker = function(d, fn) local t = {at = clock + d, every = d, fn = fn}; t.Cancel = function() t.dead = true end; c.timers[#c.timers + 1] = t; return t end,
  }
  c.env = env
  local ns = {}
  for _, file in ipairs(FILES) do
    local chunk
    if setfenv then chunk = assert(loadfile(file)); setfenv(chunk, env)
    else chunk = assert(loadfile(file, "t", env)) end
    chunk("TavernHoldem", ns)
  end
  c.ns = ns
  guardEngine(ns.Engine)
  -- Hole cards: only whispered, only to the player whose seat holds them (checked when queued).
  local whisper, group = ns.Net.Whisper, ns.Net.Group
  ns.Net.Whisper = function(target, msg, kind)
    if type(msg) == "string" and msg:find("^D\t") then
      local t = ns.G.t
      local cards = msg:match("^D\t[^\t]*\t[^\t]*\t(%w+)")
      local seat
      if t then seat = select(2, ns.Engine.SeatOf(t, target)) end
      if not seat or not seat.hole or ns.Engine.CardsText(seat.hole) ~= cards then
        violation("secret", full .. " whispers cards to " .. tostring(target) .. " that are not his")
      end
    end
    return whisper(target, msg, kind)
  end
  ns.Game.OnAfterChange = function(acted)
    if acted and ns.G.t and ns.G.t.phase ~= "idle" then
      c.lastTimerReset = {at = clock, toAct = ns.G.t.toAct, where = debug.traceback("", 2)}
    end
  end
  local takeover = ns.Game.TakeOver
  ns.Game.TakeOver = function(...) stats.takeoverCalls = (stats.takeoverCalls or 0) + 1; return takeover(...) end
  ns.Net.Group = function(msg, kind)
    if type(msg) == "string" and msg:find("^D\t") then violation("secret", full .. " sends hole cards to the group") end
    return group(msg, kind)
  end
  for _, fr in ipairs(c.frames) do
    local ev, h = rawget(fr, "_events"), rawget(fr, "_OnEvent")
    if ev and ev.PLAYER_LOGIN and h then h(fr, "PLAYER_LOGIN"); c.eventFrame = fr end
  end
  ns.debug = true   -- errors inside message handling are printed (and counted above)
  c.db = env.TavernHoldemDB
  clients[full] = c
  online[full] = true
  return c
end

local function fire(c, ev, ...) rawget(c.eventFrame, "_OnEvent")(c.eventFrame, ev, ...) end

local function safe(c, what, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then errors = errors + 1; violation("lua", c.full .. " " .. what .. ": " .. tostring(err)) end
end

local function deliver(m)
  trace("%s -> %s [%s] %s", m.from, tostring(m.to), m.channel, m.text:gsub("\t", " "))
  local from = clients[m.from]
  if m.channel == "WHISPER" then
    local target = clients[m.to]
    if target and online[m.to] then
      safe(target, "addon message", fire, target, "CHAT_MSG_ADDON", m.prefix, m.text, m.channel, m.from)
    elseif from and online[m.from] then
      local text = from.env.ERR_CHAT_PLAYER_NOT_FOUND_S:format(m.to)
      if from.filters.CHAT_MSG_SYSTEM then safe(from, "system filter", from.filters.CHAT_MSG_SYSTEM, nil, "CHAT_MSG_SYSTEM", text) end
    end
  else
    for _, name in ipairs(order) do
      local target = clients[name]
      if party[name] and target and online[name] then
        safe(target, "party message", fire, target, "CHAT_MSG_ADDON", m.prefix, m.text, m.channel, m.from)
      end
    end
  end
end

local DT = 0.2
local function step()
  clock = clock + DT
  clockRef.now = clock
  for _, name in ipairs(order) do
    local c = clients[name]
    if c and online[name] then
      local due = {}
      for _, t in ipairs(c.timers) do if not t.dead and t.at <= clock then due[#due + 1] = t end end
      for _, t in ipairs(due) do
        if t.every then t.at = t.at + t.every else t.dead = true end
        safe(c, "timer", t.fn)
      end
      if #c.timers > 50 then
        local keep = {}
        for _, t in ipairs(c.timers) do if not t.dead then keep[#keep + 1] = t end end
        c.timers = keep
      end
    end
  end
  local now, later = {}, {}
  for _, m in ipairs(bus) do if m.at <= clock then now[#now + 1] = m else later[#later + 1] = m end end
  bus = later
  table.sort(now, function(a, b) return a.at < b.at end)
  for _, m in ipairs(now) do deliver(m) end
end

-------------------------------------------------------------------------------------------
-- Helpers on the world
-------------------------------------------------------------------------------------------
local function G(c) return c.ns.G end
local tid                   -- the table of this segment
local function hostClients()
  local list = {}
  for _, name in ipairs(order) do
    local c = clients[name]
    if c and online[name] and G(c).tid == tid and c.ns.Game.IsHost() and G(c).t then list[#list + 1] = c end
  end
  return list
end
local function theHost() local h = hostClients(); return #h == 1 and h[1] or nil end

local function snapEq(a, b)
  if not a or not b then return false, "missing" end
  for _, k in ipairs({"hand", "phase", "button", "toAct", "curBet", "minTo", "sb", "bb"}) do
    if a[k] ~= b[k] then return false, k .. " " .. tostring(a[k]) .. " ~= " .. tostring(b[k]) end
  end
  if #a.board ~= #b.board then return false, "board" end
  for i = 1, #a.board do if a.board[i] ~= b.board[i] then return false, "board" end end
  if #a.seats ~= #b.seats then return false, "seats " .. #a.seats .. " ~= " .. #b.seats end
  for i, s in ipairs(a.seats) do
    local o = b.seats[i]
    if s.chips ~= o.chips or s.bet ~= o.bet or s.status ~= o.status or s.total ~= o.total then return false, "seat " .. i end
  end
  return true
end

-------------------------------------------------------------------------------------------
-- Player behaviour
-------------------------------------------------------------------------------------------
local NAMES = {{"Anna", "Beton"}, {"Bert", "Kiesel"}, {"Cora", "Lehm"}, {"Dora", "Ton"},
  {"Emil", "Sand"}, {"Fritz", "Stein"}, {"Gina", "Mergel"}, {"Hugo", "Schotter"}}
local brain = {}            -- name -> {actAt, leftAt, backAt, offlineUntil, reload, rebuyAt, ...}
local events = true         -- faults and random events on (off in calm periods)
local live = {}             -- liveness bookkeeping (see liveness())
local seg                   -- segment parameters

local function circleOf(name, all)
  local m = {}
  for _, n in ipairs(all) do if n ~= name then m[n] = true end end
  return {members = m}
end

local function mySeatIndex(c) return c.ns.Game.SeatIndex(c.full) end

local function checkButtons(c)
  -- The buttons (UI.MyLegal) against the dealer's rules, when the client sees the current state.
  local h = theHost()
  if not h or h == c then return end
  local t = G(h).t
  local i = mySeatIndex(c)
  local snap = G(c).snap
  if not i or not snap or t.phase == "idle" or t.toAct ~= i then return end
  local hs = h.ns.Engine.ParseSnapshot(h.ns.Engine.Snapshot(t))
  if not snapEq(snap, hs) then return end
  if h.ns.Game.SeatIndex(c.full) ~= i then return end
  local lg = c.ns.UI.MyLegal()
  local L = h.ns.Engine.Legal(t, i)
  if not lg or not L then
    if (lg == nil) ~= (L == nil) and not G(c).waiting then violation("buttons", c.full .. ": buttons " .. tostring(lg) .. " rules " .. tostring(L)) end
    return
  end
  if lg.check ~= L.check or lg.call ~= L.call or lg.canRaise ~= L.canRaise or lg.maxTo ~= L.maxTo or (L.canRaise and lg.minTo ~= L.minTo) then
    violation("buttons", ("%s: buttons check=%s call=%s raise=%s min=%s max=%s, rules check=%s call=%s raise=%s min=%s max=%s"):format(
      c.full, tostring(lg.check), lg.call, tostring(lg.canRaise), lg.minTo, lg.maxTo, tostring(L.check), L.call, tostring(L.canRaise), L.minTo, L.maxTo))
  end
end

local function decide(c)
  local Game = c.ns.Game
  local lg = c.ns.UI.MyLegal()
  if not lg then return end
  stats.actions = stats.actions + 1
  local r = rnd()
  trace("%s decides (check=%s call=%d min=%d max=%d raise=%s)", c.full, tostring(lg.check), lg.call, lg.minTo, lg.maxTo, tostring(lg.canRaise))
  if r < 0.03 then   -- junk: not allowed now
    local junk = {{"check"}, {"raise", lg.minTo - 1}, {"raise", 1}, {"dance"}, {"raise", -5}}
    local j = junk[rint(1, #junk)]
    Game.Do(j[1], j[2])
  elseif r < 0.18 then Game.Do(lg.check and "check" or "fold")
  elseif r < 0.65 then Game.Do(lg.check and "check" or "call")
  elseif r < 0.92 and lg.canRaise then
    local v = rint(lg.minTo, math.min(lg.maxTo, lg.minTo + rint(0, 4) * lg.minTo))
    if v >= lg.maxTo then Game.Do("allin") else Game.Do("raise", v) end
  elseif lg.canRaise then Game.Do("allin")
  else Game.Do(lg.check and "check" or "call") end
end

local function rejoin(c)
  if G(c).tid then return end
  local h = theHost()
  local host = h and h.full or (G(c).host)
  if not host or not tid then return end
  c.ns.Game.invite = {tid = tid, host = host, sb = 10, bb = 20}
  c.ns.Game.Join()
end

local function behave(c)
  if not online[c.full] then return end   -- frozen: no clicks, no timers
  local b = brain[c.full]
  local g = G(c)
  local Game = c.ns.Game
  -- my turn: act after a delay (sometimes never: timeout)
  local snap = g.snap
  local i = mySeatIndex(c)
  if g.tid and snap and i and snap.phase ~= "idle" and snap.toAct == i and not g.waiting then
    local key = snap.hand .. ":" .. snap.phase .. ":" .. snap.curBet .. ":" .. (g.seq or 0)
    if b.turnKey ~= key then
      b.turnKey = key
      checkButtons(c)
      if events and chance(0.015) then b.actAt = clock + 70; stats.timeouts = stats.timeouts + 1
      else b.actAt = clock + 0.4 + rnd() * (chance(0.1) and 12 or 3) end
    end
    if b.actAt and clock >= b.actAt then b.actAt = nil; decide(c) end
  end
  -- rebuy at 0 chips between hands
  if g.tid and snap and i and snap.seats[i] and snap.seats[i].chips == 0 and snap.phase == "idle" then
    b.rebuyAt = b.rebuyAt or clock + rint(2, 20)
    if clock >= b.rebuyAt then b.rebuyAt = nil; Game.Rebuy() end
  end
  -- not at the table: come back
  if not g.tid and b.wantsBack and clock >= b.wantsBack then
    b.wantsBack = clock + 15   -- try again later if this does not work
    rejoin(c)
  end
  -- an invitation: accept
  if not g.tid and Game.invite and not b.away then Game.Join() end
  -- still at an old table while the group plays at a new one: leave it and come over
  if g.tid and tid and g.tid ~= tid then
    b.staleSince = b.staleSince or clock
    if clock - b.staleSince > 30 then
      b.staleSince = nil
      trace("%s leaves the old table %s", c.full, g.tid)
      if Game.IsHost() then Game.Close() else Game.Leave() end
      b.wantsBack = clock + 2
    end
  else
    b.staleSince = nil
  end
  if not events then return end
  -- leave the table for a while
  if g.tid and not Game.IsHost() and chance(0.0006) then
    stats.leaves = stats.leaves + 1
    trace("%s LEAVES", c.full)
    Game.Leave()
    b.wantsBack = clock + rint(5, 60)
  end
end

-------------------------------------------------------------------------------------------
-- Faults
-------------------------------------------------------------------------------------------
local function reload(name)
  local old = clients[name]
  local db = old.db
  local first, surname = name:match("^(%S+) (%S+)$")
  newClient(first, surname, {db = db, questbond = old.env.QuestbondDB})
  stats.reloads = stats.reloads + 1
  brain[name].wantsBack = clock + rint(2, 10)
end

local function faults()
  for _, name in ipairs(order) do
    local c = clients[name]
    local b = brain[name]
    if online[name] then
      if events and chance(0.0004) then   -- disconnect (or loading screen): gone for a while
        online[name] = false
        trace("%s goes OFFLINE", name)
        stats.offline = stats.offline + 1
        local isHost = c.ns.Game.IsHost()
        if isHost then stats.hostGone = stats.hostGone + 1 end
        b.offlineUntil = clock + rint(5, isHost and 200 or 120)
        b.reload = chance(0.6)            -- back with a fresh UI (relog) or the same session
      elseif events and chance(0.0003) then
        c.lockdown = true; b.lockUntil = clock + rint(5, 40)
      end
      if c.lockdown and b.lockUntil and clock >= b.lockUntil then c.lockdown = nil end
    elseif b.offlineUntil and clock >= b.offlineUntil then
      online[name] = true
      trace("%s back ONLINE%s", name, b.reload and " (reload)" or "")
      b.offlineUntil = nil
      if b.reload then reload(name) end
    end
  end
  -- nobody at any table for a while (everybody left or the table was lost): open a new one
  local anyone = false
  for _, name in ipairs(order) do if online[name] and G(clients[name]).tid then anyone = true end end
  if anyone then live.emptySince = nil
  else
    live.emptySince = live.emptySince or clock
    if clock - live.emptySince > 20 then
      for _, name in ipairs(order) do
        if online[name] then
          trace("%s OPENS a new table", name)
          clients[name].ns.Game.Open(10, 20)
          tid = G(clients[name]).tid
          live.emptySince = nil
          stats.reopened = (stats.reopened or 0) + 1
          break
        end
      end
    end
  end
  if not events then return end
  local h = theHost()
  if h then
    local g = G(h)
    if chance(0.0002) then   -- hand the dealer over (after the hand)
      local list = {}
      for _, s in ipairs(g.t.seats) do if s.name ~= h.full and online[s.name] then list[#list + 1] = s.name end end
      if #list > 0 then stats.handoffs = stats.handoffs + 1; h.ns.Game.Handoff(list[rint(1, #list)]) end
    elseif chance(0.00015) then   -- the dealer stands up
      stats.handoffs = stats.handoffs + 1
      h.ns.Game.Leave()
      brain[h.full].wantsBack = clock + rint(10, 60)
    elseif chance(0.0002) and g.t.phase == "idle" then
      h.ns.Game.Pause()
      brain[h.full].unpauseAt = clock + rint(3, 20)
    end
    if g.paused and brain[h.full].unpauseAt and clock >= brain[h.full].unpauseAt then
      brain[h.full].unpauseAt = nil
      h.ns.Game.Pause()
    end
  end
end

-------------------------------------------------------------------------------------------
-- Liveness: no hand stands still, a hand starts when it can.
-------------------------------------------------------------------------------------------
local function liveness()
  local hosts = hostClients()
  if #hosts ~= 1 then
    live.noHostSince = live.noHostSince or clock
    -- with everybody online, somebody must be the dealer again within takeover time
    local everyone = true
    for _, n in ipairs(order) do if not online[n] then everyone = false end end
    if everyone and clock - live.noHostSince > 200 then
      violation("dealer", (#hosts) .. " dealers for " .. math.floor(clock - live.noHostSince) .. " s")
      live.noHostSince = clock
    end
    return
  end
  live.noHostSince = nil
  local h = hosts[1]
  local g, t = G(h), G(h).t
  local key = h.full .. ":" .. tostring(g.epoch) .. ":" .. t.hand .. ":" .. t.phase .. ":" .. tostring(t.toAct) .. ":" .. t.curBet .. ":" .. #t.board
    .. ":" .. tostring(h.ns.Engine.CanStart(t)) .. ":" .. tostring(g.paused)
  if key ~= live.key then live.key, live.since = key, clock end
  local still = clock - live.since
  if t.phase ~= "idle" and still > h.ns.Game.TURN_TIME + 15 then
    local s = t.toAct and t.seats[t.toAct]
    violation("hang", ("hand %d stands still for %d s (phase %s, toAct %s %s; deadline in %s s, turn %s, away %s, slow %s, host lockdown %s, legal %s, key since %.1f)"):format(
      t.hand, still, t.phase, tostring(t.toAct), s and s.name or "-", g.deadline and ("%.1f"):format(g.deadline - clock) or "nil",
      tostring(g.turnTime), tostring(s and s.away), tostring(s and s.slow), tostring(h.lockdown), tostring(h.ns.Engine.Legal(t, t.toAct) ~= nil), live.since))
    if h.lastTimerReset then print(("  last timer restart at %.1f (toAct %s):%s"):format(h.lastTimerReset.at, tostring(h.lastTimerReset.toAct), h.lastTimerReset.where)) end
    live.since = clock
  end
  if t.phase == "idle" and not g.paused and h.ns.Engine.CanStart(t) and still > h.ns.Game.DEAL_DELAY + 15 then
    violation("hang", ("no new hand for %d s although two players can play"):format(still))
    live.since = clock
  end
  if t.hand ~= live.hand then
    if live.hand and t.hand > live.hand then stats.hands = stats.hands + (t.hand - live.hand) end
    live.hand = t.hand
  end
end

-------------------------------------------------------------------------------------------
-- Calm point: quiet network, everybody back, then the table must agree.
-------------------------------------------------------------------------------------------
local function wealth()
  local h = theHost()
  local seated, sum = {}, 0
  if h then
    for _, s in ipairs(G(h).t.seats) do
      seated[s.name] = true
      sum = sum + s.chips + (G(h).t.phase ~= "idle" and s.total or 0)
    end
  end
  for _, name in ipairs(order) do
    if not seated[name] then sum = sum + (clients[name].db.chips[name] or 0) end
  end
  return sum
end

local function rebuysTotal()
  local n = 0
  for _, c in ipairs(seg.allClients) do n = n + (c.ns.Game.rebuys or 0) end
  return n
end

local function calm()
  stats.calm = stats.calm + 1
  events = false
  -- everybody comes back online, lockdown ends
  for _, name in ipairs(order) do
    local b = brain[name]
    if not online[name] then online[name] = true; b.offlineUntil = nil; if b.reload then reload(name) end end
    clients[name].lockdown = nil
    if not G(clients[name]).tid then b.wantsBack = clock end
  end
  local saved = {loss = net.loss, dup = net.dup, throttle = net.throttle}
  net.loss, net.dup = 0, 0
  -- let the current hand finish and pause the table between hands
  local guard = 0
  repeat
    for _, name in ipairs(order) do behave(clients[name]) end
    faults(); step(); liveness()
    guard = guard + DT
    local h = theHost()
    if h and G(h).t.phase == "idle" and guard > 20 then   -- (the bus is never empty with 8 throttled players)
      if not G(h).paused then h.ns.Game.Pause() end
      break
    end
  until guard > 400
  for _ = 1, 75 do for _, name in ipairs(order) do behave(clients[name]) end; step(); liveness() end    -- 15 s: rejoins, rebuys
  for _ = 1, 300 do step(); liveness() end      -- 60 s nothing new (8 players by whisper under the throttle need it)
  local hosts = hostClients()
  if #hosts ~= 1 then
    local names = {}
    for _, c in ipairs(hosts) do names[#names + 1] = c.full end
    violation("dealer", #hosts .. " dealers after a quiet period: " .. table.concat(names, ", "))
  else
    local h = hosts[1]
    local t = G(h).t
    if t.phase ~= "idle" then violation("calm", "hand still running after the quiet period") end
    local hs = h.ns.Engine.ParseSnapshot(h.ns.Engine.Snapshot(t))
    local seen = {}
    for i, s in ipairs(t.seats) do
      if seen[s.name] then violation("seats", s.name .. " sits twice") end
      seen[s.name] = true
      local c = clients[s.name]
      local g = c and G(c)
      if not c or g.tid ~= tid then
        violation("ghost", s.name .. " has a seat but is not at the table (" .. s.chips .. " chips, " .. (s.away and "away" or "not away") .. ")")
      elseif s.name ~= h.full then
        if g.host ~= h.full then violation("sync", s.name .. " thinks the dealer is " .. tostring(g.host) .. ", it is " .. h.full) end
        local ok, why = snapEq(g.snap, hs)
        if not ok then violation("sync", s.name .. " shows another state than the dealer: " .. why) end
        local roster = g.roster or {}
        if roster[i] ~= s.name then violation("sync", s.name .. ": seat list differs") end
      end
      if c and g.tid == tid and t.phase == "idle" and c.db.chips[s.name] ~= s.chips then
        violation("saved", ("%s: saved chips %s, seat %d"):format(s.name, tostring(c.db.chips[s.name]), s.chips))
      end
    end
    for _, name in ipairs(order) do
      local g = G(clients[name])
      if g.tid == tid and not seen[name] and not g.joining then violation("sync", name .. " believes to sit at the table but has no seat") end
    end
  end
  local want = seg.start + 1000 * rebuysTotal() + (seg.drift or 0)
  local have = wealth()
  if have ~= want then
    local gone = (stats.takeoverCalls or 0) - (seg.ev and seg.ev.t or 0)
    local ev = ("takeovers %d, handoffs %d, new tables %d"):format(gone,
      stats.handoffs - (seg.ev and seg.ev.h or 0), (stats.reopened or 0) - (seg.ev and seg.ev.r or 0))
    local text = ("chips of everybody %d, expected %d (%+d since the last check; %s)"):format(have, want, have - want, ev)
    if gone > 0 or (stats.reopened or 0) > (seg.ev and seg.ev.r or 0) then
      -- Known limit (README): a dealer who vanishes (disconnect, lockdown) takes the authority with him. The running
      -- hand is void at the new dealer, but whoever saw its end (or a rebuy) before has saved it.
      stats.lossChecks = (stats.lossChecks or 0) + 1
      stats.lossDev = (stats.lossDev or 0) + math.abs(have - want)
      if VERBOSE then print("after dealer loss: " .. text) end
    else
      violation("wealth", text)
    end
    seg.drift = (seg.drift or 0) + have - want   -- report each loss or gain once
  end
  seg.ev = {t = stats.takeoverCalls or 0, h = stats.handoffs, r = stats.reopened or 0}
  local h = theHost()
  if h and G(h).paused then h.ns.Game.Pause() end
  net.loss, net.dup, net.throttle = saved.loss, saved.dup, saved.throttle
  events = true
end

-------------------------------------------------------------------------------------------
-- Segments: a fresh group of n friends plays a number of hands.
-------------------------------------------------------------------------------------------
local function segment(n, hands)
  stats.segments = stats.segments + 1
  clients, order, online, party, brain, bus, live = {}, {}, {}, {}, {}, {}, {}
  net = {loss = 0.05 + rnd() * 0.15, delay = 0.2 + rnd() * 2.5, dup = rnd() * 0.04, throttle = chance(0.5)}
  local inParty = chance(0.3)
  local all = {}
  for k = 1, n do all[k] = NAMES[k][1] .. " " .. NAMES[k][2] end
  seg = {allClients = {}, start = 1000 * n, ev = {t = stats.takeoverCalls or 0, h = stats.handoffs, r = stats.reopened or 0}}
  for k = 1, n do
    local c = newClient(NAMES[k][1], NAMES[k][2], {questbond = circleOf(all[k], all)})
    order[k] = c.full
    brain[c.full] = {}
    if inParty then party[c.full] = true end
  end
  if inParty then
    for _, name in ipairs(order) do
      local c = clients[name]
      c.units = {}
      local k = 0
      for _, other in ipairs(order) do if other ~= name then k = k + 1; c.units["party" .. k] = other end end
    end
  end
  local function track() for _, name in ipairs(order) do
    local c = clients[name]
    local known = false
    for _, x in ipairs(seg.allClients) do if x == c then known = true end end
    if not known then seg.allClients[#seg.allClients + 1] = c end
  end end
  track()
  for _ = 1, 60 do step() end   -- logins, lobby probe
  local host = clients[order[1]]
  host.ns.Game.Open(10, 20)
  tid = G(host).tid
  if VERBOSE then print(("segment %d: %d players, loss %.2f, delay %.1f, dup %.2f, throttle %s, party %s"):format(
    stats.segments, n, net.loss, net.delay, net.dup, tostring(net.throttle), tostring(inParty))) end
  local startHands = stats.hands
  local nextCalm = stats.hands + rint(8, 25)
  local guard = 0
  while stats.hands - startHands < hands do
    for _, name in ipairs(order) do behave(clients[name]) end
    faults()
    track()
    step()
    liveness()
    if TRACE then
      local w = wealth()
      local h = theHost()
      local exp = seg.start + 1000 * rebuysTotal() + (seg.drift or 0)
      if w ~= live.lastW or exp ~= live.lastExp then
        local parts = {}
        local seated = {}
        if h then for _, st in ipairs(G(h).t.seats) do seated[st.name] = st.chips + (G(h).t.phase ~= "idle" and st.total or 0) end end
        for _, name in ipairs(order) do
          parts[#parts + 1] = name:sub(1, 4) .. (seated[name] and ("@" .. seated[name]) or ("=" .. tostring(clients[name].db.chips[name])))
        end
        trace("WEALTH %d (expected %d) host %s  [%s]", w, exp, h and h.full or "-", table.concat(parts, " "))
        live.lastW, live.lastExp = w, exp
      end
    end
    guard = guard + 1
    if stats.hands >= nextCalm then calm(); track(); nextCalm = stats.hands + rint(8, 25) end
    if guard > hands * 2000 then violation("stall", "segment does not get through its hands"); break end
  end
  calm()
  stats.rebuys = stats.rebuys + rebuysTotal()
  -- count takeovers (messages printed)
  for _, c in ipairs(seg.allClients) do
    for _, l in ipairs(c.printed) do if l:find("neuer Dealer") then stats.takeovers = stats.takeovers + 1 end end
  end
end

local t0 = os.clock()
local perSeg = math.max(20, math.min(250, math.floor(HANDS / 8)))
while stats.hands < HANDS do
  local n = rint(2, 8)
  segment(n, math.min(perSeg, HANDS - stats.hands))
end

local counts = {}
for _, v in ipairs(violations) do counts[v.kind] = (counts[v.kind] or 0) + 1 end
local kinds = {}
for k, v in pairs(counts) do kinds[#kinds + 1] = k .. "=" .. v end
table.sort(kinds)
print(("fuzz: seed %d, %d hands in %d segments, %d actions, %d timeouts, %d leaves, %d disconnects (%d dealer), %d reloads, %d handoffs, %d rebuys, %d calm checks"):format(
  SEED, stats.hands, stats.segments, stats.actions, stats.timeouts, stats.leaves, stats.offline, stats.hostGone, stats.reloads,
  stats.handoffs, stats.rebuys, stats.calm))
print(("      %d messages, %d lost, %d duplicated, %d throttled; %.1f s simulated, %.1f s CPU"):format(
  stats.msgs, stats.lost, stats.dups, stats.throttled, clock, os.clock() - t0))
print(("      %d tables opened again (everybody had left or lost the table)"):format(stats.reopened or 0))
print(("      chips after a vanished dealer: %d of %d checks differ, %d chips in total (known limit, not counted)"):format(
  stats.lossChecks or 0, stats.calm, stats.lossDev or 0))
print(("fuzz: %d violations %s"):format(#violations, table.concat(kinds, " ")))
if #violations > 0 then os.exit(1) end
