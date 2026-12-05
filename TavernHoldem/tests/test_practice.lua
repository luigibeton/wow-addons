-- Practice against the AI (0.4.0) in a complete client (same harness as test_regress.lua): works
-- without Questbond and without any network message, the AI acts after 1-2 s with legal actions,
-- chips are conserved, practice chips are separate from the group chips, the AI sees only its own
-- cards, the start area starts the chosen level. Run: luajit tests/test_practice.lua [hands=200]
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
local VERBOSE_CHECKS = true
local function check(name, cond, extra)
  if cond then passed = passed + 1; if VERBOSE_CHECKS then print("ok   " .. name) end else failed = failed + 1; print("FAIL " .. name .. (extra ~= nil and (": " .. tostring(extra)) or "")) end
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


local HANDS = tonumber(arg and arg[1]) or 200
local sent = 0
local function client(first, surname, questbond)
  local c = newClient(first, surname, {questbond = questbond})
  local send = c.env.C_ChatInfo.SendAddonMessage
  c.env.C_ChatInfo.SendAddonMessage = function(...) sent = sent + 1; return send(...) end
  return c
end

-------------------------------------------------------------------------------------------
-- Alone, no Questbond: the start area offers practice; the hard button starts it.
-------------------------------------------------------------------------------------------
local A = client("Anna", "Beton", nil)
run(11)
A.ns.UI.Show()
local L = A.ns.L
local hardBtn
for _, fr in ipairs(A.frames) do if rawget(fr, "_text") == L.AI_HARD then hardBtn = fr end end
check("start area: a button per level", hardBtn ~= nil)
check("start area: practice chips start at 1000", A.ns.Game.PracticeChips() == 1000)
rawget(hardBtn, "_OnClick")(hardBtn)
local g = G(A)
check("practice started (hard)", g.practice == "hard" and g.tid and A.ns.Game.IsHost())
check("the AI sits at the table", #T(A).seats == 2 and T(A).seats[2].name == L.AI_NAME:format(L.AI_HARD))
local bot = g.bot

-- the AI may only see public things and its own cards
local AI = A.ns.AI
local seen, leak = 0, 0
local decide = AI.Decide
AI.Decide = function(view, level, e, r)
  seen = seen + 1
  local _, b = A.ns.Engine.SeatOf(T(A), bot)
  local _, me = A.ns.Engine.SeatOf(T(A), A.full)
  local allowed = {hole = 1, board = 1, pot = 1, toCall = 1, check = 1, canRaise = 1, minTo = 1, maxTo = 1, bb = 1, curBet = 1,
    myBet = 1, myStack = 1, oppStack = 1, street = 1}
  for k in pairs(view) do if not allowed[k] then leak = leak + 1 end end
  if view.hole[1] ~= b.hole[1] or view.hole[2] ~= b.hole[2] then leak = leak + 1 end
  for _, c in ipairs(view.board) do if c == me.hole[1] or c == me.hole[2] then leak = leak + 1 end end
  return decide(view, level, e, r)
end
local t0, think, slowest, quickest = nil, 0, 0, 99
local illegal = 0
local act = A.ns.Engine.Act
A.ns.Engine.Act = function(t, i, ...)
  local ok, err = act(t, i, ...)
  if not ok and t.seats[i] and t.seats[i].name == bot then illegal = illegal + 1 end
  return ok, err
end

-------------------------------------------------------------------------------------------
-- Play: I act at random (legal, from the buttons' rules), the AI thinks and acts.
-------------------------------------------------------------------------------------------
local rs = 7
local function rnd() rs = rs * 16807 % 2147483647; return (rs - 1) / 2147483646 end
local bad, startHands, guard = 0, nil, 0
local start = A.db.aiChips[A.full] + 1000
local waitingSince
while (T(A).hand or 0) < HANDS and guard < HANDS * 400 do
  guard = guard + 1
  local t = T(A)
  local key = t.hand .. ":" .. (t.actions or 0) .. ":" .. t.phase
  if waitingSince and key ~= waitingSince.key then   -- the AI acted (or the hand moved on)
    local d = clock - waitingSince.at
    slowest, quickest = math.max(slowest, d), math.min(quickest, d)
    waitingSince = nil
  end
  if t.phase ~= "idle" and t.toAct then
    local who = t.seats[t.toAct].name
    if who == bot then
      waitingSince = waitingSince or {at = clock, key = key}
    else
      local lg = A.ns.UI.MyLegal()
      if lg and not G(A).waiting then
        local r = rnd()
        if r < 0.15 and not lg.check then A.ns.Game.Do("fold")
        elseif r < 0.7 then A.ns.Game.Do(lg.check and "check" or "call")
        elseif lg.canRaise then A.ns.Game.Do("raise", lg.minTo)
        else A.ns.Game.Do(lg.check and "check" or "call") end
      end
    end
  else
    local _, me = A.ns.Engine.SeatOf(t, A.full)
    if me and me.chips == 0 then A.ns.Game.Rebuy() end
  end
  step(0.1)
  local sum = 0
  for _, s in ipairs(T(A).seats) do sum = sum + s.chips + (T(A).phase ~= "idle" and s.total or 0) end
  local want = start + 1000 * ((A.ns.Game.rebuys or 0) + (A.ns.Game.botRebuys or 0))
  if sum ~= want then bad = bad + 1 end
end
check(("%d hands played"):format(HANDS), T(A).hand >= HANDS, T(A).hand)
check("the AI took only legal actions", illegal == 0, illegal)
check("chips conserved (with rebuys of both)", bad == 0, bad)
check("the AI decided with its own view only", seen > 0 and leak == 0, leak)
check(("the AI thinks 1 to 2 s (%.1f .. %.1f s)"):format(quickest, slowest), quickest >= 1 and slowest <= 2.4, quickest .. "/" .. slowest)
check("no addon message sent in practice", sent == 0, sent)
check("group chips untouched", A.db.chips[A.full] == 1000, A.db.chips[A.full])

-------------------------------------------------------------------------------------------
-- Stand up: practice chips saved, back in the start area; no group table running.
-------------------------------------------------------------------------------------------
while T(A).phase ~= "idle" do
  local lg = A.ns.UI.MyLegal()
  if lg and not G(A).waiting then A.ns.Game.Do(lg.check and "check" or "call") end
  step(0.1)
end
local _, me = A.ns.Engine.SeatOf(T(A), A.full)
local mine = me.chips
A.ns.Game.Leave()
check("stand up: practice over", not G(A).tid and not G(A).practice)
check("practice chips saved", A.db.aiChips[A.full] == mine, A.db.aiChips[A.full])
check("group chips still untouched", A.db.chips[A.full] == 1000)
run(10)
check("after standing up: no AI turns any more", sent == 0)

-------------------------------------------------------------------------------------------
-- With the group around: practice sends nothing either, invitations are refused politely.
-------------------------------------------------------------------------------------------
local B = client("Bert", "Kiesel", {members = {["Cora Lehm"] = true}})
local Cc = client("Cora", "Lehm", {members = {["Bert Kiesel"] = true}})
run(12)
sent = 0
B.ns.Game.Practice("leicht")
check("slash word 'leicht' = easy", G(B).practice == "easy")
run(30)
check("practice next to the group: no messages", sent == 0, sent)
B.ns.Game.Invite()
check("no invitations from a practice table", sent == 0)
B.ns.Game.Leave()

print(("practice: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
