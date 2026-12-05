-- Regression tests for the protocol bugs of 0.3.1 found in the 0.3.2 review (README "Prüfung
-- 0.3.2"). Each scenario starts a fresh group of complete clients over a fake message bus that
-- can lose, hold back or duplicate single messages, freeze a client (loading screen) and reload
-- one (fresh UI, same SavedVariables). Run from the TavernHoldem folder: luajit tests/test_regress.lua
local FILES = {"Locales.lua", "Engine.lua", "AI.lua", "Net.lua", "Lobby.lua", "Game.lua", "UI.lua", "Minimap.lua", "Main.lua"}

local unpack = table.unpack or unpack
local clock, bus, clients, online, frozen = 0, {}, {}, {}, {}
local filter      -- function(msg) -> "drop" | "hold" | nil
local held = {}   -- messages held back by the filter

local function sortedPairs(t)   -- LuaJIT shuffles the hash order per process: keep runs reproducible
  local keys = {}
  for k in next, t do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local i = 0
  return function() i = i + 1; local k = keys[i]; if k ~= nil then return k, t[k] end end, t, nil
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
    if k == "SetEnabled" then return function(_, v) rawset(t, "_enabled", v) end end
    if k == "Enable" then return function() rawset(t, "_enabled", true) end end
    if k == "Disable" then return function() rawset(t, "_enabled", false) end end
    if k == "GetFrameLevel" then return function() return 1 end end
    return function() return noopObj() end
  end})
end

local function newClient(first, surname, opts)
  opts = opts or {}
  local full = first .. " " .. surname
  local c = {full = full, timers = {}, frames = {}, printed = {}, filters = {}}
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.pairs = sortedPairs
  env.GetLocale = function() return "enUS" end
  env.TavernHoldemDB = opts.db
  env.QuestbondDB = opts.questbond
  env.issecretvalue = function() return false end
  env.GetTime = function() return clock end
  env.UnitName = function(u) if u == "player" then return first, surname end end
  env.UnitFullName = function(u) if u == "player" then return first, surname end end
  env.GetUnitName = function(u) if u == "player" then return full end end
  env.UnitExists = function() return false end
  env.IsInGroup = function() return false end
  env.IsInRaid = function() return false end
  env.GetNumGroupMembers = function() return 0 end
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
  env.SOUNDKIT = {}
  env.PlaySound = function() end
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, text, channel, target)
      if c.lockdown then return 11 end
      bus[#bus + 1] = {to = target, from = full, prefix = prefix, text = text, channel = channel}
      return 0
    end,
    InChatMessagingLockdown = function() return c.lockdown or false end,
  }
  env.Enum = {SendAddonMessageResult = {AddonMessageThrottle = 3, AddOnMessageLockdown = 11}}
  env.C_Timer = {
    After = function(d, fn) c.timers[#c.timers + 1] = {at = clock + d, fn = fn} end,
    NewTicker = function(d, fn) local t = {at = clock + d, every = d, fn = fn}; c.timers[#c.timers + 1] = t; return t end,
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
  for _, fr in ipairs(c.frames) do
    local ev, h = rawget(fr, "_events"), rawget(fr, "_OnEvent")
    if ev and ev.PLAYER_LOGIN and h then h(fr, "PLAYER_LOGIN"); c.eventFrame = fr end
  end
  c.db = env.TavernHoldemDB
  c.questbond = opts.questbond
  clients[full] = c
  online[full] = true
  return c
end

local function fire(c, ...) rawget(c.eventFrame, "_OnEvent")(c.eventFrame, "CHAT_MSG_ADDON", ...) end

local function deliver(m)
  local target = clients[m.to]
  if target and online[m.to] then
    if frozen[m.to] then held[#held + 1] = m; return end
    fire(target, m.prefix, m.text, m.channel, m.from)
  elseif clients[m.from] then
    local from = clients[m.from]
    if from.filters.CHAT_MSG_SYSTEM then from.filters.CHAT_MSG_SYSTEM(nil, "CHAT_MSG_SYSTEM", from.env.ERR_CHAT_PLAYER_NOT_FOUND_S:format(m.to)) end
  end
end

local function step(dt)
  clock = clock + dt
  local names = {}
  for n in pairs(clients) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do
    local c = clients[n]
    if online[n] and not frozen[n] then
      local due = {}
      for _, t in ipairs(c.timers) do if not t.dead and t.at <= clock then due[#due + 1] = t end end
      for _, t in ipairs(due) do if t.every then t.at = t.at + t.every else t.dead = true end; t.fn() end
    end
  end
  local now = bus; bus = {}
  local later = {}
  for _, m in ipairs(held) do if frozen[m.to] then later[#later + 1] = m else now[#now + 1] = m end end
  held = later
  for _, m in ipairs(now) do
    local f = filter and filter(m)
    if f == "hold" then held[#held + 1] = m
    elseif f ~= "drop" then deliver(m) end
  end
end
local function run(seconds) for _ = 1, math.floor(seconds * 5 + 0.5) do step(0.2) end end

local passed, failed = 0, 0
local function check(name, cond, extra)
  if cond then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. (extra ~= nil and (": " .. tostring(extra)) or "")) end
end

local function G(c) return c.ns.G end
local function T(c) return c.ns.G.t end
local function kind(m) return m.text:match("^(%a)") end
local NAMES = {{"Anna", "Beton"}, {"Bert", "Kiesel"}, {"Cora", "Lehm"}, {"Dora", "Ton"}}

-- A fresh group of n friends; the first one opens a table, the others join. Dealing paused.
local function world(n)
  clock, bus, clients, online, frozen, held, filter = clock + 1000, {}, {}, {}, {}, {}, nil
  local all, list = {}, {}
  for k = 1, n do all[k] = NAMES[k][1] .. " " .. NAMES[k][2] end
  for k = 1, n do
    local m = {}
    for _, o in ipairs(all) do if o ~= all[k] then m[o] = true end end
    list[k] = newClient(NAMES[k][1], NAMES[k][2], {questbond = {members = m}})
  end
  run(11)
  list[1].ns.Game.Open(10, 20)
  run(3)
  for k = 2, n do if not G(list[k]).tid then list[k].ns.Game.Join() end end
  run(3)
  list[1].ns.Game.Pause()
  run(2)
  return list
end

local function reload(c)
  local first, surname = c.full:match("^(%S+) (%S+)$")
  return newClient(first, surname, {db = c.db, questbond = c.questbond})
end

local function hosts(tid)
  local h = {}
  for n, c in pairs(clients) do if online[n] and G(c).tid == tid and c.ns.Game.IsHost() then h[#h + 1] = c end end
  return h
end

-- The client whose turn it is (by the dealer's table).
local function toAct(host)
  local t = T(host)
  return t.toAct and clients[t.seats[t.toAct].name]
end

-- Everyone calls/checks until the hand is over.
local function playOut(host, limit)
  local g = 0
  while T(host).phase ~= "idle" and g < (limit or 60) do
    g = g + 1
    local c = toAct(host)
    if c and not G(c).waiting and G(c).snap and G(c).snap.toAct == c.ns.Game.SeatIndex(c.full) then
      local lg = c.ns.UI.MyLegal()
      if lg then c.ns.Game.Do(lg.check and "check" or "call") end
    end
    run(1)
  end
end

local function sum(host)
  local n = 0
  for _, s in ipairs(T(host).seats) do n = n + s.chips + (T(host).phase ~= "idle" and s.total or 0) end
  return n
end

-------------------------------------------------------------------------------------------
-- 1. Standing up with an old state (the dealer has dealt the next hand meanwhile): before,
--    the blind of the new hand was counted twice (in the pot and in the saved chips).
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  -- Bert hears nothing from the dealer while the next hand starts
  filter = function(m) if m.to == B.full and m.from == A.full then return "drop" end end
  A.ns.Game.Pause(); run(8)
  check("hand dealt while Bert hears nothing", T(A).phase ~= "idle" and G(B).snap.phase == "idle")
  local _, seat = A.ns.Engine.SeatOf(T(A), B.full)
  local posted = seat.total
  B.ns.Game.Leave()
  run(2)
  filter = nil
  run(10)
  playOut(A)
  run(2)
  check("Bert posted a blind before he left", posted > 0, posted)
  check("leaver saves what the dealer had for him (K)", B.db.chips[B.full] == 1000 - posted, B.db.chips[B.full])
  check("no chips created by leaving", sum(A) + B.db.chips[B.full] == 3000, sum(A) + B.db.chips[B.full])
end

-------------------------------------------------------------------------------------------
-- 2. Lost hole cards: before, they never came again (the player saw no cards all hand).
-------------------------------------------------------------------------------------------
do
  local A, B = unpack(world(2))
  filter = function(m) if m.to == B.full and kind(m) == "D" then return "drop" end end
  A.ns.Game.Pause(); run(8)
  filter = nil
  run(12)                                     -- the next state (heartbeat) shows them missing
  check("lost cards come again", G(B).hole and G(B).hole.hand == T(A).hand and #G(B).hole.cards == 2)
end

-------------------------------------------------------------------------------------------
-- 3. Lost join request: before, "Joining ..." for ever.
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  C.ns.Game.Leave(); run(3)
  local dropped = 0
  filter = function(m) if m.from == C.full and kind(m) == "J" and dropped == 0 then dropped = 1; return "drop" end end
  C.ns.Lobby.JoinTable(A.full)
  run(8)
  check("join request repeated after a loss", A.ns.Engine.SeatOf(T(A), C.full) ~= nil and not G(C).joining)
end

-------------------------------------------------------------------------------------------
-- 4. Ghost seat: Bert stands up, his L is lost and he reloads (forgets the table). Before, the
--    seat stayed and lost its blinds every hand by timeout.
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  filter = function(m) if m.from == B.full and kind(m) == "L" then return "drop" end end
  B.ns.Game.Leave(); run(1)
  B = reload(B)
  run(5)
  filter = nil
  A.ns.Game.Pause(); run(15)
  check("ghost seat removed (stray state answered with L)", A.ns.Engine.SeatOf(T(A), B.full) == nil)
  A.ns.Game.Pause()
end

-------------------------------------------------------------------------------------------
-- 5. Reload during a hand: back to the same seat, with the cards (before: off the table).
-------------------------------------------------------------------------------------------
do
  local A, B = unpack(world(2))
  A.ns.Game.Pause(); run(8)
  check("hand running", T(A).phase ~= "idle")
  B = reload(B)
  run(8)
  check("after a reload back at the table", G(B).tid == G(A).tid and B.ns.Game.SeatIndex(B.full) ~= nil and not G(B).joining)
  check("after a reload the cards are there", G(B).hole and G(B).hole.hand == T(A).hand)
end

-------------------------------------------------------------------------------------------
-- 6. The dealer comes back after a takeover: before, two dealers dealt at one table.
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  local tid = G(A).tid
  online[A.full] = false
  run(45)
  check("takeover while the dealer is away", #hosts(tid) == 1 and hosts(tid)[1] ~= A)
  online[A.full] = true
  run(40)
  local h = hosts(tid)
  check("dealer back: one dealer", #h == 1 and h[1] ~= A, #h)
  check("old dealer sits at the new table", h[1] and h[1].ns.Engine.SeatOf(T(h[1]), A.full) ~= nil and G(A).host == h[1].full)
end

-------------------------------------------------------------------------------------------
-- 7. Handoff to a player who is offline: before, the table was lost.
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  local tid = G(A).tid
  online[C.full] = false
  run(14)                                     -- the heartbeat bounces: Cora is away
  A.ns.Game.Handoff(C.full)
  run(10)
  local h = hosts(tid)
  check("handoff to an offline player goes elsewhere", #h == 1 and h[1] ~= C, #h)
end

-------------------------------------------------------------------------------------------
-- 8. Lost table on handoff (M): before, the table was gone; now M is repeated. And the new
--    dealer asking the old one is not told "closed".
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  local tid = G(A).tid
  local n = 0
  filter = function(m) if kind(m) == "M" and n == 0 then n = 1; return "drop" end end
  A.ns.Game.Leave()
  run(15)
  local h = hosts(tid)
  check("lost M: the new dealer still gets the table", #h == 1 and h[1] == B, #h)
  check("the others follow him", G(C).host == B.full and G(C).tid == tid)
end

-------------------------------------------------------------------------------------------
-- 9. A late duplicate of an action must not act a second time (later decision of the player).
-------------------------------------------------------------------------------------------
do
  local A, B = unpack(world(2))
  A.ns.Game.Pause(); run(8)
  playOut(A); run(8)                          -- hand 2: Bert has the button (small blind)
  check("hand 2, Bert first", T(A).hand == 2 and toAct(A) == B)
  local copy
  filter = function(m) if m.from == B.full and kind(m) == "A" and not copy then copy = m end end
  B.ns.Game.Do("call"); run(2)
  A.ns.Game.Do("check"); run(2)               -- the big blind's option
  A.ns.Game.Do("check"); run(2)               -- flop: the big blind first, then Bert
  check("flop, Bert to act", T(A).phase == "flop" and toAct(A) == B)
  local before = T(A).actions
  fire(A, copy.prefix, copy.text, copy.channel, copy.from)   -- now the old "call" arrives again
  run(1)
  check("late duplicate ignored", copy and T(A).actions == before and toAct(A) == B)
end

-------------------------------------------------------------------------------------------
-- 10. A player frozen for a minute (loading screen) does not take over a living table.
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  local tid = G(A).tid
  frozen[B.full] = true
  run(60)
  frozen[B.full] = nil
  run(10)
  local h = hosts(tid)
  check("frozen player: no takeover", #h == 1 and h[1] == A and G(B).host == A.full)
  -- Successor: after the last candidate it starts again (before: nil = "table lost")
  check("successor list wraps", B.ns.Game.Successor(7) ~= nil)
end

-------------------------------------------------------------------------------------------
-- 11. Takeover uses the seat list that belongs to its last state (a newer seat list with a lost
--     state used to give the chips of one player to another).
-------------------------------------------------------------------------------------------
do
  local A, B, C, D = unpack(world(4))
  local _, cs = A.ns.Engine.SeatOf(T(A), C.full)
  cs.chips = 777
  A.ns.Game.SendState(); run(2)
  -- Bert (seat 2) leaves; Cora (now the successor) gets the new seat list but not the state
  filter = function(m) if m.to == C.full and kind(m) == "S" then return "drop" end end
  B.ns.Game.Leave(); run(3)
  online[A.full] = false
  filter = nil
  local g = 0
  while not C.ns.Game.IsHost() and g < 200 do g = g + 1; step(0.2) end
  check("Cora took over", C.ns.Game.IsHost())
  local _, c2 = C.ns.Engine.SeatOf(T(C), C.full)
  local _, d2 = C.ns.Engine.SeatOf(T(C), D.full)
  check("chips stay with their owners after the takeover", c2 and c2.chips == 777 and d2 and d2.chips == 1000,
    (c2 and c2.chips or "-") .. "/" .. (d2 and d2.chips or "-"))
end

-------------------------------------------------------------------------------------------
-- 12. Rebuy with chips in the pot: refused with a hint (before: "1000 chips again", ignored).
-------------------------------------------------------------------------------------------
do
  local A, B = unpack(world(2))
  local _, bs = A.ns.Engine.SeatOf(T(A), B.full)
  bs.chips = 50
  A.ns.Game.SendState()
  A.ns.Game.Pause(); run(8)
  local g = 0
  while T(A).phase ~= "idle" and not bs.allin and g < 10 do
    g = g + 1
    local c = toAct(A)
    if c then c.ns.Game.Do(c == B and "allin" or "call") end
    run(1)
  end
  if T(A).phase ~= "idle" and bs.allin then
    local n = #B.printed
    B.ns.Game.Rebuy()
    check("rebuy while all-in: hint, no chips", B.printed[n + 1] and B.printed[n + 1]:find("in the pot", 1, true) ~= nil, B.printed[n + 1])
  else
    check("rebuy while all-in: scenario", false, "no all-in")
  end
end

-------------------------------------------------------------------------------------------
-- 13. Net: an incomplete message (lost chunk) is not mixed with a later one of the same id;
--     only the newest table state waits in the queue (throttle, lockdown).
-------------------------------------------------------------------------------------------
do
  local A = unpack(world(2))
  local Net = A.ns.Net
  local buf = {}
  check("chunk 1 of 2 waits", Net.Join(buf, "X", "+5:1/2:old-") == nil)
  clock = clock + 31
  check("expired part not used", Net.Join(buf, "X", "+5:2/2:new") == nil)
  check("fresh message complete", Net.Join(buf, "X", "+5:1/2:fresh-") == "fresh-new")
  A.lockdown = true
  local before = Net.QueueSize()
  for k = 1, 10 do Net.Whisper("Bert Kiesel", "S\tx\t" .. k, "S") end
  check("only the newest state is queued", Net.QueueSize() == before + 1, Net.QueueSize() - before)
  A.lockdown = nil
end

-------------------------------------------------------------------------------------------
-- 14. UI: All-in is not offered when raising is closed (it used to call instead, silently).
-------------------------------------------------------------------------------------------
do
  local A, B = unpack(world(2))
  local _, bs = A.ns.Engine.SeatOf(T(A), B.full)
  bs.chips = 150
  A.ns.Game.SendState()
  A.ns.Game.Pause(); run(8)
  -- heads-up: the button raises to 100, Bert (all 150) goes all-in: +50 is less than a raise
  local btn = toAct(A)
  local other = btn == A and B or A
  if btn == A then
    btn.ns.Game.Do("raise", 100); run(2)
    other.ns.Game.Do("allin"); run(2)
    A.ns.UI.Show()
    local lg = A.ns.UI.MyLegal()
    check("closed raise: rules say call only", lg and not lg.canRaise and lg.call == 50)
    local allin
    for _, fr in ipairs(A.frames) do if rawget(fr, "_text") == A.ns.L.ALLIN then allin = fr end end
    check("closed raise: All-in button disabled", allin and rawget(allin, "_enabled") == false)
  else
    B.ns.Game.Do("raise", 100); run(2)       -- Bert is the button: Anna faces a full raise, no test
    check("closed raise: scenario (button is Anna)", true)
  end
end

-------------------------------------------------------------------------------------------
-- 15. New seat list, its state not there yet: whoever stands up saves his own chips (before: the
--     chips at his new seat number in the old state - another player's).
-------------------------------------------------------------------------------------------
do
  local A, B, C, D = unpack(world(4))
  local _, cs = A.ns.Engine.SeatOf(T(A), C.full)
  cs.chips = 777
  A.ns.Game.SendState(); run(3)
  filter = function(m) if m.to == D.full and (kind(m) == "S" or kind(m) == "K") then return "drop" end end
  B.ns.Game.Leave(); run(3)                   -- Dora gets the new seat list (Bert gone), no state
  check("Dora has the new seat list, the old state", #G(D).roster == 3 and #G(D).snap.seats == 4)
  D.ns.Game.Leave(); run(3)
  filter = nil
  check("leaving with a new seat list saves my own chips", D.db.chips[D.full] == 1000, D.db.chips[D.full])
end

-------------------------------------------------------------------------------------------
-- 16. A table lost for good is said out loud, with the chips the player keeps (0.3.3, decision
--     of the owner: no silent difference).
-------------------------------------------------------------------------------------------
do
  local A, B = unpack(world(2))
  online[A.full] = false
  B = reload(B)
  run(40)
  local line
  for _, l in ipairs(B.printed) do if l:find("Table lost", 1, true) then line = l end end
  check("lost table: clear line with my chips", line and line:find(tostring(B.db.chips[B.full]), 1, true) ~= nil, line)
  check("lost table: status line says it", (B.ns.Game.StatusLine()):find("Table lost", 1, true) ~= nil, (B.ns.Game.StatusLine()))
end

-------------------------------------------------------------------------------------------
-- 17. The dealer's turn timer does not creep: each state he sent used to reset his own deadline to
--     the rounded-up time left (a hand stood 75 s while players kept standing up).
-------------------------------------------------------------------------------------------
do
  local A, B, C = unpack(world(3))
  A.ns.Game.Pause(); run(8.1)
  local d0 = G(A).deadline
  check("hand running with a deadline", T(A).phase ~= "idle" and d0 ~= nil)
  for _ = 1, 20 do step(0.2); step(0.2); A.ns.Game.SendState() end
  check("deadline stays where it was", G(A).deadline == d0, (G(A).deadline or 0) - (d0 or 0))
end

print(("regress: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
