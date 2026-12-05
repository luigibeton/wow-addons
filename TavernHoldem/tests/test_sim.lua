-- Protocol simulation: loads the whole addon into three (plus) fake WoW Forever clients
-- ("First Surname" names, no realm) that talk over a fake addon-message bus (whisper, party).
-- Run from the TavernHoldem folder: luajit tests/test_sim.lua (or lua 5.2+)
local FILES = {"Locales.lua", "Engine.lua", "AI.lua", "Net.lua", "Lobby.lua", "Game.lua", "UI.lua", "Minimap.lua", "Main.lua"}

local clock = 0
local bus = {}
local clients = {}
local online = {}
local party = {}          -- name -> true: in one group
local log = {}            -- every delivered message {from, to, channel, text}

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

math.randomseed(1234)
-- The circle is each player's Questbond group list. Anna has Bert, Cora, Dora and Otto (offline).
-- Xeno is a stranger: he has Anna on his list, but Anna does not have him. Emil has no Questbond.
local function qb(...) local m = {} for _, n in ipairs({...}) do m[n] = true end return {members = m} end
local A = newClient("Anna", "Beton", {questbond = qb("Bert Kiesel", "Cora Lehm", "Dora Ton", "Otto Fern")})
local B = newClient("Bert", "Kiesel", {locale = "deDE", questbond = qb("Anna Beton", "Cora Lehm")})
local C = newClient("Cora", "Lehm", {questbond = qb("Anna Beton", "Bert Kiesel")})
local D = newClient("Dora", "Ton", {questbond = qb("Anna Beton")})
local X = newClient("Xeno", "Fremd", {questbond = qb("Anna Beton", "Bert Kiesel")})
local Em = newClient("Emil", "Ohne", {})
online["Otto Fern"] = false   -- Questbond friend, offline

check("identity Forever", A.ns.me == "Anna Beton" and B.ns.me == "Bert Kiesel")
check("new player 1000 chips", A.ns.db.chips["Anna Beton"] == 1000)

-------------------------------------------------------------------------------------------
-- Lobby: who of my Questbond group is online; strangers are dropped.
-------------------------------------------------------------------------------------------
run(11)   -- everyone probes the group 10 s after login
local function onlineNames(c)
  local t = {}
  for _, m in ipairs(c.ns.Lobby.List()) do if m.online == true then t[#t + 1] = m.name end end
  return table.concat(t, ",")
end
check("Anna sees her online group", onlineNames(A) == "Bert Kiesel,Cora Lehm,Dora Ton", onlineNames(A))
check("Otto offline (bounce hidden)", A.ns.Lobby.Online("Otto Fern") == false and (A.notFoundShown or 0) == 0)
check("stranger not in Anna's list", A.ns.Lobby.seen["Xeno Fremd"] == nil and not A.ns.Lobby.IsMember("Xeno Fremd"))
check("stranger gets no answer from Anna", X.ns.Lobby.seen["Anna Beton"] == nil)
check("without Questbond: hint, empty circle", Em.ns.Lobby.Hint() ~= nil and next((Em.ns.Lobby.Circle())) == nil)
slash(Em, "open")
check("without Questbond: hint in chat", printedMatching(Em, "install Questbond") == 1)
slash(Em, "close")

-------------------------------------------------------------------------------------------
-- Anna unticks Dora and opens a table: Bert and Cora get an invitation, Dora does not.
-------------------------------------------------------------------------------------------
slash(A, "")                                   -- window (lobby)
A.ns.Lobby.SetSkip("Dora Ton", true)
slash(A, "invite Xeno Fremd")
check("invite by name only for group members", printedMatching(A, "not in your Questbond group") == 1)
slash(A, "open 10 20")
check("A hosts", A.ns.Game.IsHost() and engine(A).bb == 20)
run(2)
check("B got an invitation", B.ns.Game.invite and B.ns.Game.invite.host == "Anna Beton")
check("C got an invitation", C.ns.Game.invite and C.ns.Game.invite.host == "Anna Beton")
check("unticked Dora not invited", D.ns.Game.invite == nil)
check("stranger not invited", X.ns.Game.invite == nil)
check("unticked stays saved", A.ns.db.skip["Dora Ton"] == true)
check("Dora sees Anna's table in the lobby", #D.ns.Lobby.OpenTables() == 1 and D.ns.Lobby.OpenTables()[1].host == "Anna Beton")
check("stranger sees no table", #X.ns.Lobby.OpenTables() == 0)
-- A forged invitation from the stranger is dropped.
X.ns.Net.Whisper("Bert Kiesel", "I\tzzzzzz\t1\t2")
run(1)
check("invitation from a stranger dropped", B.ns.Game.invite.host == "Anna Beton")
slash(B, "join")
slash(C, "join")
run(3)
check("three seated", #engine(A).seats == 3)
check("B sees the roster", G(B).roster and #G(B).roster == 3 and G(B).roster[1] == "Anna Beton")
check("C sees the roster", G(C).roster and #G(C).roster == 3)
-- Dora joins from the lobby without an invitation, then leaves again.
D.ns.Lobby.JoinTable("Anna Beton")
run(2)
check("Dora joined from the lobby", #engine(A).seats == 4 and D.ns.Game.SeatIndex("Dora Ton") ~= nil)
slash(D, "leave")
run(2)
check("Dora left", #engine(A).seats == 3)
-- The stranger tries to join with a forged invitation: dropped.
X.ns.Game.invite = {tid = G(A).tid, host = "Anna Beton", sb = 10, bb = 20}
slash(X, "join")
run(2)
check("stranger not seated", #engine(A).seats == 3)
slash(X, "leave")
online["Xeno Fremd"] = false
online["Dora Ton"] = false
online["Emil Ohne"] = false

-------------------------------------------------------------------------------------------
-- First hand: auto deal, hole cards private, consistent views.
-------------------------------------------------------------------------------------------
run(8)
check("hand dealt", engine(A).hand == 1 and engine(A).phase == "preflop", engine(A).phase)
check("everyone sees hand 1", snap(B) and snap(B).hand == 1 and snap(C).hand == 1)
check("B has his own two cards", G(B).hole and G(B).hole.hand == 1 and #G(B).hole.cards == 2)
local bi = engine(A).seats[A.ns.Engine.SeatOf(engine(A), "Bert Kiesel")]
check("B's cards are the dealt ones", A.ns.Engine.CardsText(G(B).hole.cards) == A.ns.Engine.CardsText(bi.hole))
-- Privacy: every D message went by whisper to its owner only.
local leaks = 0
for _, m in ipairs(log) do
  if m.text:sub(1, 2) == "D\t" and (m.channel ~= "WHISPER") then leaks = leaks + 1 end
end
local cardsToC = 0
for _, m in ipairs(log) do if m.to == "Cora Lehm" and m.text:sub(1, 2) == "D\t" then cardsToC = cardsToC + 1 end end
check("hole cards only whispered", leaks == 0 and cardsToC == 1)
check("no hole cards in the public state", not (snap(C).seats[1].hole))

-- Play the hand: everyone calls / checks down to the showdown.
local total0 = sumChips(A)
local guard = 0
while engine(A).phase ~= "idle" and guard < 60 do
  guard = guard + 1
  local c = toActClient()
  if c then
    local i = c.ns.Game.SeatIndex(c.full)
    local s = snap(c)
    c.ns.Game.Do(s.curBet > s.seats[i].bet and "call" or "check")
  end
  run(1)
end
check("hand 1 finished", engine(A).phase == "idle")
check("chips conserved over the wire", sumChips(A) == total0)
run(1)
check("views agree on chips", chipsOf(B, "Cora Lehm") == chipsOf(C, "Cora Lehm") and chipsOf(A, "Bert Kiesel") == chipsOf(C, "Bert Kiesel"))
check("chips saved per player", B.ns.db.chips["Bert Kiesel"] == chipsOf(A, "Bert Kiesel") and C.ns.db.chips["Cora Lehm"] == chipsOf(A, "Cora Lehm"))
check("showdown line in chat", printedMatching(B, "gewinnt") + printedMatching(B, "teilen") >= 1 and printedMatching(C, "wins") + printedMatching(C, "split") >= 1)
check("reveals known after showdown", G(C).reveal and G(C).reveal["Bert Kiesel"] ~= nil)

-------------------------------------------------------------------------------------------
-- Timeout: a player who does not act for 60 s folds and is marked away.
-------------------------------------------------------------------------------------------
local hand2Start = clock
run(8)
check("hand 2 dealt", engine(A).hand == 2)
local slow = toActClient()
local slowName = slow.full
local function soundsOf(c, id, since) local n = 0 for _, x in ipairs(c.sounds) do if x.id == id and x.at >= since then n = n + 1 end end return n end
local turnStart = hand2Start
check("turn sound once", soundsOf(slow, 880, turnStart) == 1 and slow.flashes >= 1)
check("turn sound on the master channel", slow.sounds[#slow.sounds].channel == "Master")
local other = (slow == A) and B or A
check("no turn sound for the others in this turn", soundsOf(other, 880, turnStart) == 0)
run(45)
check("no repeat during heartbeats, no warning yet", soundsOf(slow, 880, turnStart) == 1 and soundsOf(slow, 12867, turnStart) == 0)
run(16)
check("10 s warning once", soundsOf(slow, 12867, turnStart) == 1)
local si = A.ns.Engine.SeatOf(engine(A), slowName)
check("timeout folds", engine(A).hand > 2 or engine(A).seats[si].folded)
check("timeout marks the player slow (dealt in, short turn time)", engine(A).seats[si].slow and not engine(A).seats[si].away)
slow.ns.Game.Back()
run(1)
check("back from slow", not engine(A).seats[si].slow)
-- finish the hand
guard = 0
while engine(A).phase ~= "idle" and guard < 60 do
  guard = guard + 1
  local c = toActClient()
  if c then c.ns.Game.Do("call") end
  run(1)
end
check("hand 2 finished", engine(A).phase == "idle")
-- sound off: nothing plays
slash(B, "sound aus")
local before = #B.sounds
B.ns.UI.OnState({hand = 99, phase = "flop", toAct = B.ns.Game.SeatIndex("Bert Kiesel"), seats = {}})
check("sound off: silent", #B.sounds == before and B.ns.db.sound == false)
B.ns.G.turnAlerted = nil
slash(B, "sound an")
check("sound on again", B.ns.db.sound == true)
check("chips conserved after timeout", sumChips(A) == total0)

-------------------------------------------------------------------------------------------
-- Raise / re-raise over the wire, rejected action, disconnect folds.
-------------------------------------------------------------------------------------------
run(8)
check("hand 3 dealt", engine(A).hand == 3 and engine(A).phase == "preflop", engine(A).hand .. engine(A).phase)
local c1 = toActClient()
c1.ns.Game.Do("raise", 25)   -- below the minimum
run(1)
check("too small raise rejected with message", G(c1).status ~= nil and engine(A).seats[A.ns.Engine.SeatOf(engine(A), c1.full)].bet < 25)
c1.ns.Game.Do("raise", 60)
run(1)
check("raise applied", engine(A).curBet == 60)
local c2 = toActClient()
guard = 0
while c2 == A and guard < 10 do guard = guard + 1; A.ns.Game.Do("call"); run(1); c2 = toActClient() end
check("a guest is to act", c2 and c2 ~= A)
-- c2 disconnects while it is his turn: the dealer's next whisper to him bounces.
online[c2.full] = false
local hand3 = engine(A).hand
run(22)   -- next heartbeat whisper bounces
local i2 = A.ns.Engine.SeatOf(engine(A), c2.full)
check("disconnected player folded at once", engine(A).hand == hand3 and engine(A).seats[i2].folded and engine(A).seats[i2].away)
online[c2.full] = true
c2.ns.G.lastHeard = clock
c2.ns.Game.Back()
guard = 0
while engine(A).phase ~= "idle" and guard < 60 do
  guard = guard + 1
  local c = toActClient()
  if c then c.ns.Game.Do("call") end
  run(1)
end
run(2)
check("chips conserved after disconnect", sumChips(A) == total0)

-------------------------------------------------------------------------------------------
-- Side pots through the protocol: known deck, three all-ins of different sizes.
-------------------------------------------------------------------------------------------
slash(A, "pause")
run(1)
local E = A.ns.Engine
local t = engine(A)
-- Seats: Anna 100, Bert 300, Cora 600; button so that Anna is the button (next deal moves it).
t.seats[1].chips, t.seats[2].chips, t.seats[3].chips = 100, 300, 600   -- button, small blind, big blind
for _, s in ipairs(t.seats) do s.away = nil end
t.button = 3                     -- next hand: button Anna (1), SB Bert, BB Cora
local function stackDeck(cards)
  local want, used = {}, {}
  for i, c in ipairs(cards) do want[i] = c; used[c] = true end
  for c = 0, 51 do if not used[c] then want[#want + 1] = c end end
  local d, js = {}, {}
  for i = 1, 52 do d[i] = i - 1 end
  for i = 52, 2, -1 do
    local j
    for k = 1, i do if d[k] == want[i] then j = k end end
    js[#js + 1] = j
    d[i], d[j] = d[j], d[i]
  end
  local n = 0
  return function() n = n + 1; return js[n] end
end
A.ns.Game.Rng = stackDeck(E.ParseCards("Ks Qs As Kh Qh Ah  5c 2c 7d 9c  5d 3h  5h 4s"))
A.ns.Game.Deal()
run(2)
local n1, n2, n3 = t.seats[1].name, t.seats[2].name, t.seats[3].name
local byName = {[A.full] = A, [B.full] = B, [C.full] = C}
check("known hand dealt", E.CardsText(G(byName[n1]).hole.cards) == "AsAh" and E.CardsText(G(byName[n2]).hole.cards) == "KsKh"
  and E.CardsText(G(byName[n3]).hole.cards) == "QsQh")
for _ = 1, 3 do
  local c = toActClient()
  if c then c.ns.Game.Do("allin") end
  run(1)
end
run(2)
check("all-in hand over", engine(A).phase == "idle")
check("side pots paid over the wire", chipsOf(C, n1) == 300 and chipsOf(C, n2) == 400 and chipsOf(C, n3) == 300,
  tostring(chipsOf(C, n1)) .. "," .. tostring(chipsOf(C, n2)) .. "," .. tostring(chipsOf(C, n3)))
check("main and side pot announced", printedMatching(B, "Nebenpot") == 1)
check("everyone saved the new stacks", byName[n1].ns.db.chips[n1] == 300 and byName[n2].ns.db.chips[n2] == 400 and byName[n3].ns.db.chips[n3] == 300)
A.ns.Game.Rng = function(n) return math.random(n) end

-------------------------------------------------------------------------------------------
-- Rebuy at 0, refused above 0.
-------------------------------------------------------------------------------------------
local _, bs = E.SeatOf(t, "Bert Kiesel")
bs.chips = 0
A.ns.Game.SendState()
run(1)
slash(C, "rebuy")
check("rebuy refused above 0", printedMatching(C, "Rebuy only") == 1)
slash(B, "rebuy")
run(1)
check("rebuy at 0", bs.chips == 1000 and B.ns.db.chips["Bert Kiesel"] == 1000)

-------------------------------------------------------------------------------------------
-- Group: everyone in one party -> state goes as one PARTY message, cards still whispered.
-------------------------------------------------------------------------------------------
party = {["Anna Beton"] = true, ["Bert Kiesel"] = true, ["Cora Lehm"] = true}
for _, c in ipairs({A, B, C}) do
  c.units = {}
  local k = 0
  for name in pairs(party) do if name ~= c.full then k = k + 1; c.units["party" .. k] = name end end
end
A.sentBy = {}
slash(A, "pause")   -- continue
run(6)
check("hand dealt in the group", engine(A).phase ~= "idle")
check("state by PARTY", (A.sentBy.PARTY or 0) >= 1)
local partyCards = 0
for _, m in ipairs(log) do if m.channel == "PARTY" and m.text:sub(1, 2) == "D\t" then partyCards = partyCards + 1 end end
check("cards never in the party channel", partyCards == 0)
local g2 = toActClient()
guard = 0
while g2 == A and guard < 10 do guard = guard + 1; A.ns.Game.Do("call"); run(1); g2 = toActClient() end
online[g2.full] = false
run(2)
local gi = E.SeatOf(engine(A), g2.full)
check("group: disconnected player folds at once", engine(A).seats[gi].folded and engine(A).seats[gi].away)
online[g2.full] = true
g2.ns.G.lastHeard = clock
g2.ns.Game.Back()
guard = 0
while engine(A).phase ~= "idle" and guard < 60 do
  guard = guard + 1
  local c = toActClient()
  if c then c.ns.Game.Do("call") end
  run(1)
end
check("group hand finished", engine(A).phase == "idle")

-------------------------------------------------------------------------------------------
-- Lockdown (boss fight): nothing is sent, the queue waits.
-------------------------------------------------------------------------------------------
B.lockdown = true
B.ns.Game.Back()
local q = B.ns.Net.QueueSize()
run(2)
check("lockdown keeps the queue", B.ns.Net.QueueSize() == q and q > 0)
B.lockdown = false
run(1)
check("queue sent after lockdown", B.ns.Net.QueueSize() == 0)

-------------------------------------------------------------------------------------------
-- Dealer hand-off: after the running hand Bert deals; the game goes on.
-------------------------------------------------------------------------------------------
run(7)
local handBefore = engine(A).hand
slash(A, "host Bert Kiesel")
guard = 0
while A.ns.Game.IsHost() and guard < 80 do
  guard = guard + 1
  local c = toActClient()
  if c then c.ns.Game.Do("call") end
  run(1)
end
run(3)
check("Bert is the dealer", B.ns.Game.IsHost() and not A.ns.Game.IsHost())
check("Cora follows the new dealer", G(C).host == "Bert Kiesel")
check("Anna follows the new dealer", G(A).host == "Bert Kiesel" and A.ns.Game.SeatIndex("Anna Beton") ~= nil)
check("hand number continues", engine(B).hand >= handBefore)
local total1 = sumChips(B)
run(8)
check("new dealer deals", engine(B).phase ~= "idle" and engine(B).hand > handBefore)
check("Anna gets cards from Bert", G(A).hole and G(A).hole.hand == engine(B).hand)
guard = 0
while engine(B).phase ~= "idle" and guard < 60 do
  guard = guard + 1
  local c = toActClient()
  if c then c.ns.Game.Do("call") end
  run(1)
end
check("chips conserved after hand-off", sumChips(B) == total1)

-------------------------------------------------------------------------------------------
-- Leave, dealer silence, close.
-------------------------------------------------------------------------------------------
slash(B, "pause")
run(1)
slash(C, "leave")
run(2)
check("Cora left", #engine(B).seats == 2 and not C.ns.Game.AtTable() and #G(A).roster == 2)
online["Bert Kiesel"] = false   -- the dealer is gone
run(80)
check("dealer silence: Anna takes over the table", A.ns.Game.IsHost() and printedMatching(A, "new dealer") >= 1)
check("Anna keeps her chips", A.ns.db.chips["Anna Beton"] > 0)
slash(A, "close")
online["Bert Kiesel"] = true
slash(B, "close")
run(1)
check("closed", not B.ns.Game.AtTable() and not A.ns.Game.AtTable())

-- Dealer leaves mid-game: the table goes to the next player.
slash(C, "open 5 10")   -- invites Anna and Bert automatically
run(2)
check("automatic invitation", A.ns.Game.invite and A.ns.Game.invite.host == "Cora Lehm")
slash(A, "join")
run(10)
check("new table plays", engine(C).phase ~= "idle")
slash(C, "leave")
guard = 0
while C.ns.Game.AtTable() and guard < 30 do
  guard = guard + 1
  local c = toActClient()
  if c then c.ns.Game.Do("call") end
  run(1)
end
run(3)
check("leaving dealer hands the table over", A.ns.Game.IsHost() and not C.ns.Game.AtTable() and #engine(A).seats == 1)

local tooLong = 0
for _, m in ipairs(log) do if #m.text > 255 then tooLong = tooLong + 1 end end
check("all messages <= 255 bytes", tooLong == 0)

print(("sim: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
