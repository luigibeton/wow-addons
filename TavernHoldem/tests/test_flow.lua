-- Flow after a hand (0.3.1): next hand with a visible countdown, status line, spectators at 0 chips,
-- timeouts, dealer leaving, lost messages (resync) and a vanished dealer (takeover).
-- Run from the TavernHoldem folder: luajit tests/test_sim.lua (or lua 5.2+)
local FILES = {"Locales.lua", "Engine.lua", "AI.lua", "Net.lua", "Lobby.lua", "Game.lua", "UI.lua", "Minimap.lua", "Main.lua"}

local clock = 0
local bus = {}
local clients = {}
local online = {}
local party = {}          -- name -> true: in one group
local log = {}
dropFrom, dropTo = {}, {}   -- lost messages (no bounce): from / to these names            -- every delivered message {from, to, channel, text}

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

local function newClient(first, surname, opts)
  opts = opts or {}
  local full = first .. " " .. surname
  local c = {full = full, timers = {}, frames = {}, printed = {}, filters = {}, sent = 0}
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.GetLocale = function() return opts.locale or "enUS" end
  env.TavernHoldemDB = opts.db
  env.QuestbondDB = opts.questbond
  env.issecretvalue = function() return false end
  env.GetTime = function() return clock end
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
  env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
  env.UISpecialFrames = {}
  env.UIParent = noopObj()
  env.tinsert = table.insert
  env.SlashCmdList = {}
  env.print = function(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end c.printed[#c.printed + 1] = table.concat(t, " ") end
  env.CreateFrame = function() local fr = noopObj(); c.frames[#c.frames + 1] = fr; return fr end
  env.ChatFrame_AddMessageEventFilter = function(ev, fn) c.filters[ev] = fn end
  c.sounds, c.flashes = {}, 0
  env.SOUNDKIT = {IG_PLAYER_INVITE = 880, ALARM_CLOCK_WARNING_2 = 12867}
  env.PlaySound = function(id, channel) c.sounds[#c.sounds + 1] = {id = id, channel = channel, at = clock} end
  env.FlashClientIcon = function() c.flashes = c.flashes + 1 end
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, text, channel, target)
      assert(#text <= 255, "message too long: " .. #text)
      assert(#prefix <= 16)
      if c.lockdown then return 11 end
      c.sent = c.sent + 1
      c.sentBy = c.sentBy or {}
      c.sentBy[channel] = (c.sentBy[channel] or 0) + 1
      bus[#bus + 1] = {to = target, from = full, prefix = prefix, text = text, channel = channel}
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
    if setfenv then chunk = assert(loadfile(file)); setfenv(chunk, env)   -- Lua 5.1 / LuaJIT
    else chunk = assert(loadfile(file, "t", env)) end                      -- Lua 5.2+
    chunk("TavernHoldem", ns)
  end
  c.ns = ns
  for _, fr in ipairs(c.frames) do
    local ev, h = rawget(fr, "_events"), rawget(fr, "_OnEvent")
    if ev and ev.PLAYER_LOGIN and h then h(fr, "PLAYER_LOGIN"); c.eventFrame = fr end
  end
  clients[full] = c
  online[full] = true
  return c
end

local function fire(c, ev, ...) rawget(c.eventFrame, "_OnEvent")(c.eventFrame, ev, ...) end
local function slash(c, text) c.env.SlashCmdList.TAVERNHOLDEM(text) end

local function step(dt)
  clock = clock + dt
  for _, c in pairs(clients) do
    if online[c.full] then
      local due = {}
      for _, t in ipairs(c.timers) do if not t.dead and t.at <= clock then due[#due + 1] = t end end
      for _, t in ipairs(due) do
        if t.every then t.at = t.at + t.every else t.dead = true end
        t.fn()
      end
    end
  end
  local deliver = bus; bus = {}
  for _, m in ipairs(deliver) do
   if not (dropFrom[m.from] or dropTo[m.to]) then
    local from = clients[m.from]
    if m.channel == "WHISPER" then
      local target = clients[m.to]
      if target and online[m.to] then
        log[#log + 1] = {from = m.from, to = m.to, channel = m.channel, text = m.text}
        fire(target, "CHAT_MSG_ADDON", m.prefix, m.text, m.channel, m.from)
      elseif from then
        local text = from.env.ERR_CHAT_PLAYER_NOT_FOUND_S:format(m.to)
        local hidden = from.filters.CHAT_MSG_SYSTEM and from.filters.CHAT_MSG_SYSTEM(nil, "CHAT_MSG_SYSTEM", text)
        from.notFoundShown = (from.notFoundShown or 0) + (hidden and 0 or 1)
      end
    elseif m.channel == "PARTY" then
      for name in pairs(party) do
        local target = clients[name]
        if target and online[name] then   -- the sender gets its own party messages too
          log[#log + 1] = {from = m.from, to = name, channel = m.channel, text = m.text}
          fire(target, "CHAT_MSG_ADDON", m.prefix, m.text, m.channel, m.from)
        end
      end
    end
   end
  end
end
local function run(seconds) for _ = 1, math.floor(seconds * 5 + 0.5) do step(0.2) end end

local passed, failed = 0, 0
local function check(name, cond, extra)
  if cond then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. (extra ~= nil and (": " .. tostring(extra)) or "")) end
end

local function G(c) return c.ns.G end
local function snap(c) return c.ns.G.snap end
local function engine(host) return host.ns.G.t end
local function chipsOf(c, name)
  local i = c.ns.Game.SeatIndex(name)
  return i and snap(c) and snap(c).seats[i].chips
end
local function sumChips(host)
  local n = 0
  local idle = engine(host).phase == "idle"
  for _, s in ipairs(engine(host).seats) do n = n + s.chips + (idle and 0 or s.total) end
  return n
end
local function toActClient()
  for _, c in pairs(clients) do
    local s = snap(c)
    if s and s.toAct and s.phase ~= "idle" and c.ns.G.roster[s.toAct] == c.full and not c.ns.G.waiting and online[c.full] then return c end
  end
end
local function printedMatching(c, pat)
  local n = 0
  for _, l in ipairs(c.printed) do if l:find(pat) then n = n + 1 end end
  return n
end


local function qb(...) local m = {} for _, n in ipairs({...}) do m[n] = true end return {members = m} end
local function status(c) return (c.ns.Game.StatusLine()) end
local function play(host, mode, limit)
  local guard = 0
  while engine(host).phase ~= "idle" and guard < (limit or 40) do
    guard = guard + 1
    local c = toActClient()
    if c then
      local i = c.ns.Game.SeatIndex(c.full)
      local s = snap(c)
      if mode == "fold" and s.curBet > s.seats[i].bet then c.ns.Game.Do("fold")
      elseif mode == "allin" then c.ns.Game.Do("allin")
      else c.ns.Game.Do(s.curBet > s.seats[i].bet and "call" or "check") end
    end
    run(1)
  end
end
math.randomseed(99)

-------------------------------------------------------------------------------------------
-- Two players: hands follow each other with a countdown, the button moves.
-------------------------------------------------------------------------------------------
local A = newClient("Anna", "Beton", {questbond = qb("Bert Kiesel", "Cora Lehm")})
local B = newClient("Bert", "Kiesel", {locale = "deDE", questbond = qb("Anna Beton", "Cora Lehm")})
local C = newClient("Cora", "Lehm", {questbond = qb("Anna Beton", "Bert Kiesel")})
online["Cora Lehm"] = false
run(11)
slash(A, "open 10 20")
run(1)
check("alone: waiting for players (1/2)", status(A) == "Waiting for players (1/2)", status(A))
slash(B, "join")
run(2)
check("countdown visible for the guest", status(B):find("^Nächste Hand in %d s$") ~= nil, status(B))
check("countdown visible for the dealer", status(A):find("^Next hand in") ~= nil, status(A))
run(7)
check("hand 1 dealt", engine(A).hand == 1 and engine(A).phase ~= "idle")
local who = toActClient()
check("status: your turn / their turn", status(who):find("Your turn") or status(who):find("Du bist dran"))
local other = who == A and B or A
check("status: X to act (s)", status(other):find("ist dran %(%d+ s%)") or status(other):find("to act %(%d+ s%)"), status(other))
local b1 = engine(A).button
play(A, "fold")                    -- won without showdown
check("hand 1 over without showdown", engine(A).phase == "idle")
run(1)
check("guest sees the countdown after a fold win", status(B):find("Nächste Hand") ~= nil or status(B):find("Showdown") ~= nil, status(B))
run(7)
check("hand 2 starts by itself", engine(A).hand == 2 and engine(A).phase ~= "idle")
check("button moved", engine(A).button ~= b1)
play(A, "call")                    -- to the showdown
check("hand 2 showdown", engine(A).phase == "idle" and G(B).resultHand == 2)
run(1)
check("status: Showdown", status(B):find("^Showdown") ~= nil, status(B))
run(4)
check("then: next hand countdown", status(B):find("^Nächste Hand") ~= nil, status(B))
run(4)
check("hand 3 starts", engine(A).hand == 3)

-------------------------------------------------------------------------------------------
-- Timeout: the slow player stays in the game (short turn time), the table does not stop.
-------------------------------------------------------------------------------------------
play(A, "call")
run(8)
local h = engine(A).hand
local slowC = toActClient()
run(62)                            -- nobody acts: fold by timeout
check("timeout folded the hand", engine(A).hand > h or engine(A).phase == "idle" or engine(A).seats[A.ns.Engine.SeatOf(engine(A), slowC.full)].folded)
local function waitHand(n) local g = 0 while engine(A).hand < n and g < 40 do g = g + 1; local c = toActClient(); if c and c ~= slowC then c.ns.Game.Do("call") end; run(1) end end
local g0 = 0
while engine(A).phase ~= "idle" and g0 < 40 do g0 = g0 + 1; local c = toActClient(); if c and c ~= slowC then c.ns.Game.Do("call") end; run(1) end
waitHand(h + 1)
check("next hand after a timeout (2 players)", engine(A).hand == h + 1)
local si = A.ns.Engine.SeatOf(engine(A), slowC.full)
check("slow player dealt in", engine(A).seats[si].inHand)
check("short turn time for the slow player", (engine(A).toAct ~= si) or (G(A).deadline - clock <= A.ns.Game.SLOW_TIME + 1))
slowC.ns.Game.Back()
run(1)
check("acting/back clears slow", not engine(A).seats[si].slow)
play(A, "call")

-------------------------------------------------------------------------------------------
-- 0 chips: spectator with the rebuy hint, the table waits; rebuy -> it goes on.
-------------------------------------------------------------------------------------------
run(1)
A.ns.Game.Pause(); run(4)
local _, bs = A.ns.Engine.SeatOf(engine(A), "Bert Kiesel")
check("status: paused", status(B) == "Pausiert", status(B))
bs.chips = 0
A.ns.Game.Pause()   -- continue
run(2)
check("one player with chips: waiting (1/2) + rebuy hint", status(B) == "Warte auf Spieler (1/2)  -  du hast 0 Chips: /poker rebuy", status(B))
check("no hand without 2 players with chips", engine(A).phase == "idle")
slash(B, "status")
check("/poker status line", printedMatching(B, "Status: Warte auf Spieler") == 1)
check("/poker status table", printedMatching(B, "^.*Hand %d+, Dealer Anna Beton, Blinds 10/20") == 1)
check("/poker status players", printedMatching(B, "Bert Kiesel 0 %(schaut zu%)") == 1)
slash(B, "rebuy")
run(9)
check("after rebuy the next hand starts", engine(A).phase ~= "idle")
play(A, "call")

-------------------------------------------------------------------------------------------
-- Three players, one busts all-in: spectator, the other two play on.
-------------------------------------------------------------------------------------------
online["Cora Lehm"] = true
C.ns.Lobby.Probe(true); run(2)
C.ns.Lobby.JoinTable("Anna Beton")
run(3)
check("three seated", #engine(A).seats == 3)
A.ns.Game.Pause(); run(1)
local t = engine(A)
local _, cs = A.ns.Engine.SeatOf(t, "Cora Lehm")
local deck = A.ns.Engine.ParseCards
-- Cora short and with the worst hand: all in, she loses.
cs.chips = 30
A.ns.Game.Rng = (function()
  local E = A.ns.Engine
  -- deal order starts at the small blind; give Cora 2c 3d (worst), the others aces/kings
  local seats = {}
  local n = #t.seats
  local btn = (t.button % n) + 1
  local sb = (btn % n) + 1
  local order = {}
  for k = 0, n - 1 do order[#order + 1] = t.seats[(sb - 1 + k) % n + 1].name end
  local hole = {["Cora Lehm"] = {"2c", "7d"}, ["Anna Beton"] = {"As", "Ah"}, ["Bert Kiesel"] = {"Ks", "Kh"}}
  local list = {}
  for r = 1, 2 do for _, nm in ipairs(order) do list[#list + 1] = hole[nm][r] end end
  for _, c in ipairs({"5c", "Qs", "Jd", "9h", "5d", "4s", "5h", "8c"}) do list[#list + 1] = c end
  local want, used = {}, {}
  for i, c in ipairs(E.ParseCards(table.concat(list))) do want[i] = c; used[c] = true end
  for c = 0, 51 do if not used[c] then want[#want + 1] = c end end
  local d, js = {}, {}
  for i = 1, 52 do d[i] = i - 1 end
  for i = 52, 2, -1 do
    local j
    for k = 1, i do if d[k] == want[i] then j = k end end
    js[#js + 1] = j
    d[i], d[j] = d[j], d[i]
  end
  local k = 0
  return function() k = k + 1; return js[k] end
end)()
A.ns.Game.Pause()
run(8)
A.ns.Game.Rng = function(n) return math.random(n) end
local g1 = 0
while engine(A).phase ~= "idle" and g1 < 40 do
  g1 = g1 + 1
  local c = toActClient()
  if c == C then c.ns.Game.Do("allin") elseif c then
    local i = c.ns.Game.SeatIndex(c.full); local sn = snap(c)
    c.ns.Game.Do(sn.curBet > sn.seats[i].bet and "call" or "check")
  end
  run(1)
end
run(1)
check("Cora busted", cs.chips == 0, cs.chips)
check("Cora: spectator line", status(C):find("you have 0 chips: /poker rebuy", 1, true) ~= nil, status(C))
run(8)
check("the other two play on", engine(A).phase ~= "idle" and not cs.inHand)
play(A, "call")

-------------------------------------------------------------------------------------------
-- Lost messages: the guest hears nothing for 15 s -> resync per whisper.
-------------------------------------------------------------------------------------------
run(8)
check("hand running", engine(A).phase ~= "idle")
dropTo["Bert Kiesel"] = true
run(8)
dropTo["Bert Kiesel"] = nil
local seqBefore = G(B).seq
A.ns.Game.Pause()   -- the dealer stops dealing; nothing would be sent for a while
B.ns.G.lastHeard = clock - 16
run(2)
check("resync after 15 s silence", G(B).seq > seqBefore and G(B).snap.hand == engine(A).hand)
A.ns.Game.Pause()

-------------------------------------------------------------------------------------------
-- Dealer vanishes mid-hand: the next player takes over, the hand is void, play goes on.
-------------------------------------------------------------------------------------------
slash(C, "rebuy")
run(9)
while engine(A).phase == "idle" do run(1) end
local chipsBefore = {}
for i, n in ipairs(G(B).roster) do chipsBefore[n] = G(B).snap.seats[i].chips + G(B).snap.seats[i].total end
local succ = B.ns.Game.Successor(1)
dropFrom["Anna Beton"] = true      -- the dealer's messages are lost (crash / disconnect)
online["Anna Beton"] = false
local N = (succ == "Bert Kiesel") and B or C
local O = (N == B) and C or B
local g3 = 0
while not (N.ns.Game.IsHost() and G(O).host == N.full) and g3 < 60 do g3 = g3 + 1; run(1) end
check("takeover within ~35 s", g3 <= 36, g3)
check("successor took over", N.ns.Game.IsHost(), succ)
check("the other follows the new dealer", G(O).host == N.full)
check("status names the new dealer", status(O):find(N.ns.Net.Short(N.full), 1, true) ~= nil and status(O):find("dealer", 1, true) ~= nil or status(O):find("Dealer", 1, true) ~= nil, status(O))
local okRefund = true
for _, s in ipairs(engine(N).seats) do if s.chips ~= chipsBefore[s.name] then okRefund = false end end
check("running hand void, chips back", okRefund)
check("old dealer no longer seated", engine(N).seats[3] == nil and not N.ns.Engine.SeatOf(engine(N), "Anna Beton"))
run(12)   -- 0.3.2: the new dealer waits 10 s for newer states of the players (U)
check("new dealer deals", engine(N).phase ~= "idle")
play(N, "call")
check("hand under the new dealer finished", engine(N).phase == "idle")

-------------------------------------------------------------------------------------------
-- Dealer leaves the table (voluntarily): hand-off, play goes on.
-------------------------------------------------------------------------------------------
dropFrom["Anna Beton"] = nil
run(8)
slash(N, "leave")
local g2 = 0
while N.ns.Game.AtTable() and g2 < 40 do g2 = g2 + 1; local c = toActClient(); if c then c.ns.Game.Do("call") end; run(1) end
run(2)
run(3)
check("leaving dealer handed over", O.ns.Game.IsHost() and not N.ns.Game.AtTable())
check("one player left: waiting (1/2)", status(O):find("(1/2)", 1, true) ~= nil, status(O))

print(("flow: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
