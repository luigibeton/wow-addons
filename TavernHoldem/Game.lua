-- Table protocol. The player who opens the table is the dealer and the authority: he runs
-- the engine, shuffles, whispers each player his two cards and sends the public state to
-- everyone at the table. The others only send requests (join, action, leave) to the dealer.
--
-- Dealer -> players                              Player -> dealer
--   I tid sb bb            invitation (whisper)    J tid chips              join (repeated until seated)
--   T tid seq rv names ep ledger  seat list (+ chips of who stood up)  A tid hand action amt n  action (n = decision number)
--   S tid seq rv snapshot timeLeft last dealIn ep n turnTime   L tid       leave
--   D tid hand cards       hole cards (whisper)    R tid                    resend seat list + state (+ cards, result)
--   W tid hand reveals results board               B tid                    rebuy (at 0 chips)
--   E tid code             error (whisper)         Y tid                    back from "away"
--   C tid                  table closed            U tid ep seq names snap ledger  my last state (to a new dealer)
--   K tid chips            your chips after leaving (answer to L; L is repeated until K comes)
--   N tid dealer ep        who the dealer is; M (whisper to the new dealer) carries the table
-- seq orders the dealer's messages, rv is the version of the seat list the snapshot uses.
-- ep (epoch) counts the dealers of a table: every handoff and takeover adds one. A dealer with a
-- higher epoch (equal: the smaller name) wins, so two dealers never stay at one table.
-- Fields at the end are new in 0.3.2; older clients ignore them and send none (then: no check).
local _, ns = ...
local Engine, Net, L, Lobby = ns.Engine, ns.Net, ns.L, ns.Lobby
local Game = {}
ns.Game = Game

Game.START_CHIPS = 1000
Game.TURN_TIME = 60          -- seconds to act, then the player checks or folds and is "slow"
Game.SLOW_TIME = 15          -- turn time of a player who timed out before ("slow", until he acts)
Game.RESYNC_AFTER = 15       -- seconds without a word from the dealer: ask him for the state again
Game.TAKEOVER_AFTER = 30     -- ... then the next player in seat order takes over (30 s per candidate)
Game.HEARTBEAT = 10          -- the dealer resends the state when nothing happened for this long
Game.DEAL_DELAY = 6          -- seconds between hands (visible countdown)
Game.JOIN_RETRY = 5          -- a join request is repeated every 5 s ...
Game.JOIN_GIVEUP = 30        -- ... for 30 s

local G = {}                 -- the table I am at (empty: none)
ns.G = G
-- The table's ledger (G.ledger, name -> chips): the chips of everyone who sat at this table and
-- stood up (or was the dealer who vanished). It travels with the table - in the seat list (T) to
-- every player, in M to a new dealer, in U and the takeover state - so whoever deals knows it. A
-- player who comes back to the table sits down with the ledger's chips, never with his own saved
-- number (which may hold a hand that is void here): no chips out of nothing.
-- Game.left (tid -> name -> chips) is my own copy as a dealer, to answer a late L after I gave
-- the table away.
Game.left = {}
local function setLeft(name, chips)
  G.ledger = G.ledger or {}
  G.ledger[name] = chips
  local l = Game.left[G.tid]
  if not l then l = {}; Game.left[G.tid] = l end
  l[name] = chips
end
local function getLeft(tid, name)
  local l = Game.left[tid]
  return l and l[name]
end
local function encodeLedger(l)
  local t = {}
  for name, chips in pairs(l or {}) do t[#t + 1] = name .. "=" .. chips end
  table.sort(t)
  return table.concat(t, ";")
end
local function decodeLedger(str)
  local l = {}
  for name, chips in (str or ""):gmatch("([^;=]+)=(%d+)") do l[name] = tonumber(chips) end
  return l
end
local function copy(t) local c = {} for k, v in pairs(t or {}) do c[k] = v end return c end
local function now() return GetTime() end
local function say(text) if ns.Print then ns.Print(text) end end
local function short(name) return Net.Short(name) end
local function refresh() if ns.UI then ns.UI.Refresh() end end
local function join(t) return table.concat(t, "\t") end

-------------------------------------------------------------------------------------------
-- Randomness: math.random (seeded by the client) plus timer jitter from debugprofilestop()
-- and frame times (Game.Stir). Adding an independent value modulo n keeps a uniform draw
-- uniform, so the jitter can only add unpredictability.
-------------------------------------------------------------------------------------------
local pool = 0
function Game.Stir(x)
  pool = (pool * 31 + math.floor((x or 0) * 1000003)) % 2147483647
end
function Game.Rng(n)
  local r = math.random(n) - 1
  local j = pool
  if debugprofilestop then j = j + math.floor((debugprofilestop() * 1000) % 1000003) end
  Game.Stir(j + r)
  return (r + j) % n + 1
end

-------------------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------------------
-- Practice chips (0.4.0) are separate from the group chips.
function Game.PracticeChips()
  ns.db.aiChips = ns.db.aiChips or {}
  local v = ns.db.aiChips[ns.me]
  if v == nil then v = Game.START_CHIPS; ns.db.aiChips[ns.me] = v end
  return v
end

-- Save my chips: the practice table writes the practice chips, a group table the group chips.
local function saveChips(v)
  if G.practice then ns.db.aiChips = ns.db.aiChips or {}; ns.db.aiChips[ns.me] = v
  else ns.db.chips[ns.me] = v end
end

function Game.MyChips()
  local v = ns.db.chips[ns.me]
  if v == nil then v = Game.START_CHIPS; ns.db.chips[ns.me] = v end
  return v
end

-- An unanswered stand-up (L sent, K not yet here) survives a reload: it is in the saved variables.
function Game.SetLeaving(v)
  Game.leaving = v
  if ns.db then ns.db.leaving = v end
end

-- Leave the table state. The table is remembered (Game.former) to answer late messages of it.
local function reset(closed)
  if G.tid then
    Game.former = {tid = G.tid, host = (not closed and G.host ~= ns.me) and G.host or nil, epoch = G.epoch or 0, closed = closed}
  end
  for k in pairs(G) do G[k] = nil end
  if ns.db then ns.db.seat = nil end
end
function Game.AtTable() return G.tid ~= nil end
function Game.IsHost() return G.tid ~= nil and G.host == ns.me end

function Game.SeatIndex(name)
  for i, n in ipairs(G.roster or {}) do if n == name then return i end end
end

-- The seat list that belongs to the state shown (G.snap). Between a new seat list (T) and its
-- state (S) the newest list does not fit the shown state: whoever reads a seat of the state
-- (my chips, whose turn, names at the table) must use this one.
function Game.ViewRoster() return G.snapRoster or G.roster or {} end
function Game.ViewIndex(name)
  for i, n in ipairs(Game.ViewRoster()) do if n == name then return i end end
end

local function others()
  local list = {}
  for _, s in ipairs(G.t.seats) do if s.name ~= ns.me then list[#list + 1] = s.name end end
  return list
end

-- Does dealer (epA, a) outrank dealer (epB, b)? Higher epoch, then the smaller name.
local function outranks(epA, a, epB, b)
  epA, epB = epA or 0, epB or 0
  if epA ~= epB then return epA > epB end
  return (a or "") < (b or "")
end

-- Remember where I sit, so that a reload or a disconnect brings me back to the table.
local function remember()
  if not (ns.db and G.tid) then return end
  local roster = {}
  for i, n in ipairs(G.roster or {}) do roster[i] = n end
  ns.db.seat = {tid = G.tid, host = G.host, roster = roster}
end

local handle   -- forward: apply a message (the dealer applies his own messages locally)

-------------------------------------------------------------------------------------------
-- Dealer side
-------------------------------------------------------------------------------------------
local function rosterNames()
  local n = {}
  for i, s in ipairs(G.t.seats) do n[i] = s.name end
  return n
end

local function sameList(a, b)
  if not a or #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

-- Send the seat list (if changed) and the state to everyone, or both to one player.
local function sendState(target)
  local t = G.t
  local names = rosterNames()
  local ledger = encodeLedger(G.ledger)
  local changed = not sameList(G.sentRoster, names) or ledger ~= G.sentLedger
  if changed then G.rv = G.rv + 1; G.sentRoster, G.sentLedger = names, ledger end
  G.out = G.out + 1
  local T = join({"T", G.tid, G.out, G.rv, table.concat(names, ","), G.epoch, ledger})
  local left = 0
  if t.phase ~= "idle" and G.deadline then left = math.max(0, math.ceil(G.deadline - now())) end
  local last = t.last and (t.last.seat .. ":" .. t.last.action .. ":" .. (t.last.amount or 0)) or ""
  G.out = G.out + 1
  local dealIn = ""
  if t.phase == "idle" then
    if G.paused then dealIn = -1
    elseif G.nextDealAt then dealIn = math.max(0, math.ceil(G.nextDealAt - now())) end
  end
  local S = join({"S", G.tid, G.out, G.rv, Engine.Snapshot(t), left, last, dealIn, G.epoch, t.actions or 0,
    G.turnTime or Game.TURN_TIME, G.gather and "g" or ""})
  if G.practice then   -- the practice table is local: nothing goes on the network
    if not target then handle(ns.me, T); handle(ns.me, S); G.lastSent = now() end
    return
  end
  if target then
    Net.Whisper(target, T, "T"); Net.Whisper(target, S, "S")
    return
  end
  if changed then Net.Broadcast(others(), T, "T") end
  Net.Broadcast(others(), S, "S")
  handle(ns.me, T); handle(ns.me, S)
  G.lastSent = now()
end

Game.SendState = sendState

local function holeMsg(t, s) return join({"D", G.tid, t.hand, Engine.CardsText(s.hole)}) end

local function resultsMsg(t)
  local reveals, res = {}, {}
  for _, s in ipairs(t.seats) do
    if s.shown and s.hole then reveals[#reveals + 1] = s.name .. "=" .. Engine.CardsText(s.hole) end
  end
  for _, r in ipairs(t.results or {}) do
    local names = {}
    for _, w in ipairs(r.winners) do names[#names + 1] = t.seats[w.seat].name end
    res[#res + 1] = r.amount .. ":" .. table.concat(names, "+") .. ":" .. (r.noShow and -1 or r.category or -1)
  end
  return join({"W", G.tid, t.hand, table.concat(reveals, ";"), table.concat(res, ";"), Engine.CardsText(t.board)})
end

-- After every change of the table. acted: the player to act changed (new turn timer).
local function afterChange(acted)
  local t = G.t
  if Game.OnAfterChange then Game.OnAfterChange(acted) end   -- tests: who restarts the turn timer
  if t.phase == "idle" and t.results and G.resultsSent ~= t.hand then
    G.resultsSent = t.hand
    local W = resultsMsg(t)
    G.lastW = W                            -- resent to a player who asks for the state
    if not G.practice then Net.Broadcast(others(), W) end
    handle(ns.me, W)
    local _, me = Engine.SeatOf(t, ns.me)
    if me then saveChips(me.chips) end
    for _, s in ipairs(t.seats) do         -- who stood up during the hand: his final chips
      if s.leaving then
        setLeft(s.name, s.chips)
        if s.name ~= ns.me then Net.Whisper(s.name, join({"K", G.tid, s.chips})) else saveChips(s.chips) end
      end
    end
    Engine.Cleanup(t)                      -- leavers go only now (results name their seats)
    G.nextDealAt = now() + Game.DEAL_DELAY
    G.deadline = nil
  elseif acted and t.phase ~= "idle" then
    local s = t.toAct and t.seats[t.toAct]
    G.turnTime = (s and s.slow) and Game.SLOW_TIME or Game.TURN_TIME
    G.deadline = now() + G.turnTime
  end
  if G.handoffTo and t.phase == "idle" then
    local to = G.handoffTo
    G.handoffTo = nil
    sendState()
    Game.DoHandoff(to)
    return
  end
  sendState()
end

local function act(i, action, amount)
  local ok, err = Engine.Act(G.t, i, action, amount)
  if ok then afterChange(true) end
  return ok, err
end

-- The player to act timed out or is gone: check if that is free, else fold.
local function forceAct(i)
  if Engine.ForceFold(G.t, i) then afterChange(true) end
end

-- The takeover state is final (first hand, or 10 s without a newer state from a player): only now
-- the leavers of the void hand get their refund, so that a later, newer state cannot contradict it.
function Game.EndGather()
  if not G.gather then return end
  G.gather = nil
  for name, chips in pairs(G.refunds or {}) do Net.Whisper(name, join({"K", G.tid, chips})) end
  G.refunds = nil
end

function Game.Deal()
  local t = G.t
  Game.EndGather()
  if not Engine.StartHand(t, Game.Rng) then return false end
  G.nextDealAt = nil
  for _, s in ipairs(t.seats) do
    if s.inHand and s.hole then
      local D = holeMsg(t, s)
      if s.name == ns.me then handle(ns.me, D) elseif not G.practice then Net.Whisper(s.name, D) end
    end
  end
  afterChange(true)
  return true
end

local function newTid()
  local digits, s = "0123456789abcdefghijklmnopqrstuvwxyz", ""
  for _ = 1, 6 do local d = Game.Rng(36); s = s .. digits:sub(d, d) end
  return s
end

function Game.Open(sb, bb)
  if G.tid then say(L.ALREADY); return end
  sb = math.max(1, math.floor(tonumber(sb) or 10))
  bb = math.max(sb, math.floor(tonumber(bb) or sb * 2))
  reset()
  G.tid, G.host, G.out, G.seq, G.rv, G.epoch = newTid(), ns.me, 0, 0, 0, 1
  G.t = Engine.NewTable(sb, bb)
  G.invited = {}
  Engine.AddPlayer(G.t, ns.me, Game.MyChips())
  ns.db.blinds = {sb, bb}
  sendState()
  remember()
  say(L.OPENED:format(sb, bb))
  if ns.UI then ns.UI.Show() end
  local hint = Lobby.Hint()
  if hint then say(hint) else Lobby.Announce(); Game.Invite() end
end

-- Invite one member of my Questbond group, or without a name all of them (except the
-- unticked ones and those known to be offline).
function Game.Invite(name)
  if G.practice then say(L.PRACTICE_NO_INVITE); return end
  if not G.tid then
    local b = ns.db.blinds or {}
    Game.Open(b[1], b[2])   -- invites the group itself
    if not name or name == "" then return end
  elseif not Game.IsHost() then
    say(L.NOT_HOST); return
  end
  local targets
  if name and name ~= "" then
    local key = Net.Norm(name)
    if not key then say(L.BAD_NAME); return end
    if not Lobby.IsMember(key) then say(L.NOT_MEMBER:format(short(key))); return end
    targets = {key}
    Net.offlineUntil[key] = nil
  else
    local hint = Lobby.Hint()
    if hint then say(hint); return end
    targets = Lobby.InviteTargets(function(n) return Engine.SeatOf(G.t, n) ~= nil end)
  end
  local n = 0
  for _, key in ipairs(targets) do
    if key ~= ns.me and not Engine.SeatOf(G.t, key) then
      G.invited[key] = true
      Net.Whisper(key, join({"I", G.tid, G.t.sb, G.t.bb}))
      n = n + 1
    end
  end
  if n == 0 then say(L.NOBODY)
  elseif n == 1 then say(L.INVITED:format(short(targets[1])))
  else say(L.INVITED_N:format(n)) end
end

function Game.Close()
  if G.practice then Game.EndPractice(); return end
  if not Game.IsHost() then say(L.NOT_HOST); return end
  Net.Broadcast(others(), "C\t" .. G.tid)
  reset(true)
  Lobby.Announce()
  say(L.CLOSED)
  refresh()
end

function Game.Pause()
  if not Game.IsHost() then say(L.NOT_HOST); return end
  G.paused = not G.paused
  G.nextDealAt = not G.paused and now() + 2 or nil
  say(G.paused and L.PAUSED or L.RESUMED)
  sendState()   -- everyone sees "Paused" / the countdown
end

-- Hand the dealer to a seated player (after the running hand).
function Game.Handoff(name)
  if G.practice then say(L.PRACTICE_NO_INVITE); return end
  if not Game.IsHost() then say(L.NOT_HOST); return end
  local key = Net.Norm(name or "")
  if not key or key == ns.me or not Engine.SeatOf(G.t, key) then say(L.NOT_SEATED:format(name or "?")); return end
  if G.t.phase ~= "idle" then
    G.handoffTo = key
    say(L.HANDOFF_LATER:format(short(key)))
    return
  end
  Game.DoHandoff(key)
end

-- Can this seated player take the table? (not away, not leaving, not known to be offline)
local function reachable(name)
  local _, s = Engine.SeatOf(G.t, name)
  return s and not s.away and not s.leaving and (Net.offlineUntil[name] or 0) <= now()
end

function Game.DoHandoff(key)
  local t = G.t
  if not (key and key ~= ns.me and reachable(key)) then
    key = nil
    for _, n in ipairs(others()) do if reachable(n) then key = n; break end end
  end
  local stillSeated = Engine.SeatOf(t, ns.me)
  if not key then   -- nobody can take the table
    if stillSeated then say(L.NOBODY_TO_DEAL); sendState() else Game.Close() end
    return
  end
  local seats = {}
  for _, s in ipairs(t.seats) do seats[#seats + 1] = s.name .. "=" .. s.chips .. "=" .. (s.away and 1 or 0) end
  local epoch = (G.epoch or 0) + 1
  local M = join({"M", G.tid, G.out, G.rv, t.sb, t.bb, t.button, t.hand, table.concat(seats, ";"), G.paused and 1 or 0, epoch,
    encodeLedger(G.ledger)})
  Net.Whisper(key, M)
  Net.Broadcast(others(), join({"N", G.tid, key, epoch}))
  -- M is repeated until the new dealer speaks (a lost M would lose the table).
  Game.pendingM = {to = key, tid = G.tid, msg = M, at = now(), stop = now() + 60}
  G.host, G.t, G.invited, G.deadline, G.nextDealAt, G.sentRoster, G.paused, G.epoch = key, nil, nil, nil, nil, nil, nil, epoch
  G.lastHeard, G.seq, G.rv = now(), 0, -1
  say(L.HANDOFF:format(short(key)))
  if not stillSeated then reset(); say(L.LEFT) else remember() end
  Lobby.Announce()
  refresh()
end

-- A request from a player, or from myself as the dealer.
local function hostRequest(sender, f)
  local kind, t = f[1], G.t
  local i, seat = Engine.SeatOf(t, sender)
  if kind == "J" then
    if seat then                                   -- back after a reload, or lost track: resend
      if not seat.leaving then seat.away = nil end
      sendState(sender)
      if t.phase ~= "idle" and seat.inHand and seat.hole then Net.Whisper(sender, holeMsg(t, seat)) end
      return
    end
    if not Lobby.IsMember(sender) then return end   -- only my Questbond group
    local chips = math.max(0, math.floor(tonumber(f[3]) or 0))
    -- he sat here before: he comes back with what he left with (his saved number may be older)
    if G.ledger and G.ledger[sender] then chips = G.ledger[sender] end   -- at 0: rebuy at the table
    local ok, err = Engine.AddPlayer(t, sender, chips)
    if not ok then Net.Whisper(sender, join({"E", G.tid, err})); return end
    G.invited[sender] = nil
    if G.ledger then G.ledger[sender] = nil end
    if Game.left[G.tid] then Game.left[G.tid][sender] = nil end
    if G.gather then G.gather.joined[sender] = true end
    sendState()
    return
  end
  if not seat then
    -- not at my table (any more): the seat list without him tells him so
    if kind == "L" then
      local c = G.ledger and G.ledger[sender]
      if c then Net.Whisper(sender, join({"K", G.tid, c})) end
    elseif kind ~= "U" and sender ~= ns.me then sendState(sender) end
    return
  end
  if kind ~= "L" and kind ~= "U" and not seat.leaving then seat.away, seat.slow = nil, nil end   -- he is there
  if kind == "A" then
    if tonumber(f[3]) ~= t.hand then return end
    local n = tonumber(f[6] or "")
    if n and n ~= (t.actions or 0) then         -- duplicate or stale (an older decision): show the state
      if sender ~= ns.me then sendState(sender) end
      return
    end
    local ok, err = act(i, f[4], tonumber(f[5]))
    if not ok then
      if sender == ns.me then G.status, G.waiting = L.ERR[err] or err, nil; refresh()
      else Net.Whisper(sender, join({"E", G.tid, err})); sendState(sender) end
    end
  elseif kind == "L" and seat.leaving then
    -- he repeats his L (my K was lost): K again, nothing else changes
    if not (seat.allin and seat.inHand and t.phase ~= "idle") then
      Net.Whisper(sender, join({"K", G.tid, seat.chips}))
    end
  elseif kind == "L" then
    local before = t.toAct
    Engine.RemovePlayer(t, sender)    -- in a hand: folds, the seat goes after the hand
    -- his chips are what is not in the pot; he saves exactly this number (K). All-in, he
    -- plays the hand out: K comes at its end.
    if not (seat.allin and seat.inHand and t.phase ~= "idle") then
      setLeft(sender, seat.chips)
      Net.Whisper(sender, join({"K", G.tid, seat.chips}))
    end
    afterChange(t.phase ~= "idle" and t.toAct ~= before)
  elseif kind == "R" then
    sendState(sender)
    if t.phase ~= "idle" and seat.inHand and seat.hole then
      Net.Whisper(sender, holeMsg(t, seat))
    elseif t.phase == "idle" and G.lastW and G.resultsSent == t.hand then
      Net.Whisper(sender, G.lastW)
    end
  elseif kind == "B" then
    if seat.chips == 0 and not (seat.inHand and t.phase ~= "idle") then
      seat.chips = Game.START_CHIPS
      Game.rebuys = (Game.rebuys or 0) + 1   -- chips that came into the game (tests count them)
    end
    afterChange(false)
  elseif kind == "Y" then
    afterChange(false)
  elseif kind == "U" then
    Game.Fresher(sender, f)
  end
end

-- Turn timer, heartbeat, next hand, dealer silence. Called every second.
function Game.Tick()
  Lobby.Tick(ns.UI and ns.UI.IsShown())
  if ns.UI and ns.UI.TurnTick then ns.UI.TurnTick() end
  local t0 = now()
  -- I was frozen (loading screen, disconnect): my silence is mine, not the dealer's. Ask him
  -- first; take over only if he still does not answer.
  local gap = t0 - (Game.lastTick or t0)
  Game.lastTick = t0
  if gap > 5 and G.lastHeard and not Game.IsHost() and not G.joining then
    G.lastHeard, G.resyncAt = t0, t0
    Net.offlineUntil[G.host] = nil
    Net.Whisper(G.host, "R\t" .. G.tid)
  end
  local lv = Game.leaving
  if lv then  -- I left: repeat L until the dealer tells me my chips (K)
    if t0 - lv.at > 600 or t0 < lv.at then Game.SetLeaving(nil)
    elseif t0 - lv.sent >= (t0 - lv.at < 20 and 3 or 15) then lv.sent = t0; Net.Whisper(lv.host, "L\t" .. lv.tid) end
  end
  local p = Game.pendingM
  if p then   -- my handoff: repeat M until the new dealer speaks
    if t0 > p.stop then Game.pendingM = nil
    elseif t0 - p.at >= 5 then p.at = t0; Net.offlineUntil[p.to] = nil; Net.Whisper(p.to, p.msg) end
  end
  if not G.tid then
    if ns.UI then ns.UI.Tick() end
    return
  end
  if Game.IsHost() then
    local t = G.t
    if G.gather and t0 >= G.gather.ends then Game.EndGather() end
    local s = t.phase ~= "idle" and t.toAct and t.seats[t.toAct]
    if s and ((G.deadline and t0 >= G.deadline) or s.away) then
      if not s.away then s.slow = true end   -- still dealt in, but with a short turn time
      forceAct(t.toAct)
    elseif t.phase == "idle" and not G.paused and Engine.CanStart(t) then
      if not G.nextDealAt then
        G.nextDealAt = t0 + Game.DEAL_DELAY
        sendState()                    -- everyone sees the countdown
      elseif t0 >= G.nextDealAt then
        Game.Deal()
      elseif t0 - (G.lastSent or 0) > Game.HEARTBEAT and #others() > 0 then
        sendState()
      end
    else
      if t.phase == "idle" and G.nextDealAt and not Engine.CanStart(t) then G.nextDealAt = nil; sendState() end
      if t0 - (G.lastSent or 0) > Game.HEARTBEAT and #others() > 0 then
        sendState()   -- also finds players who went offline (the whisper bounces)
      end
    end
    -- Everyone who sat at this table but has no seat here hears every 30 s who deals: if a
    -- second dealer of the table plays on with them (after a takeover while I was offline, or
    -- a split), the two meet, and the lower one gives way (epoch, then name).
    if G.known and not G.practice and t0 - (G.probedAt or 0) > 30 then
      G.probedAt = t0
      for n in pairs(G.known) do
        if not Engine.SeatOf(t, n) then Net.Whisper(n, join({"N", G.tid, ns.me, G.epoch or 0})) end
      end
    end
    -- In a group the client knows who is disconnected without a bounced whisper.
    if G.t and t.phase ~= "idle" then
      local group, gone = Net.GroupMembers(), {}
      for _, x in ipairs(t.seats) do
        local unit = group[x.name]
        if unit and not x.away and UnitIsConnected and UnitIsConnected(unit) == false then gone[#gone + 1] = x.name end
      end
      for _, name in ipairs(gone) do Game.OnOffline(name) end
    end
  elseif G.joining then
    -- repeat the join request; no answer for 30 s: give up
    if t0 - (G.joinStart or t0) > Game.JOIN_GIVEUP then
      local host, back = G.host, G.rejoining
      reset()
      if back then Game.TableLost() else say(L.JOIN_FAILED:format(short(host or "?"))) end
      refresh()
    elseif t0 - (G.joinSent or 0) >= Game.JOIN_RETRY then
      G.joinSent = t0
      Net.offlineUntil[G.host] = nil
      Net.Whisper(G.host, join({"J", G.tid, Game.MyChips()}))
    end
  elseif G.lastHeard then
    -- Self-healing: no word from the dealer for 15 s -> ask again; 30 s -> the next player in
    -- seat order takes over (every further 30 s the one after him); nobody left -> table lost.
    local silent = t0 - G.lastHeard
    if silent > Game.RESYNC_AFTER and (not G.resyncAt or t0 - G.resyncAt > Game.RESYNC_AFTER) then
      G.resyncAt = t0
      Net.offlineUntil[G.host] = nil
      Net.Whisper(G.host, "R\t" .. G.tid)
    end
    if silent > Game.TAKEOVER_AFTER then
      local k = math.floor((silent - Game.TAKEOVER_AFTER) / Game.TAKEOVER_AFTER) + 1
      local cand = Game.Successor(k)
      if not cand then
        reset(); Game.TableLost(); refresh(); return
      elseif cand == ns.me then
        Game.TakeOver()
      end
    end
  end
  if ns.UI then ns.UI.Tick() end
end

-- A whisper bounced: the character is offline. Seated player: away, checks/folds on his turn.
function Game.OnOffline(key)
  if Game.IsHost() then
    local i, s = Engine.SeatOf(G.t, key)
    if not s then return end
    s.away = true
    if G.t.phase ~= "idle" and G.t.toAct == i then forceAct(i) else afterChange(false) end
  elseif G.tid and key == G.host and G.lastHeard and not G.joining then
    -- the dealer is offline: skip straight to the takeover
    G.lastHeard = math.min(G.lastHeard, now() - Game.TAKEOVER_AFTER - 1)
  end
end

-- k-th player after the dealer in seat order (the dealer's successor), nil if none. After the
-- last one it starts again with the first: a player who was frozen for minutes (loading screen,
-- disconnect) still finds himself, instead of losing a table that he could take over.
function Game.Successor(k)
  local roster = G.roster or {}
  local h
  for i, n in ipairs(roster) do if n == G.host then h = i end end
  if not h then return nil end
  -- who left the table or is away (offline) in my last state is no candidate
  local gone = {}
  if G.snap and G.snapRoster then
    for i, n in ipairs(G.snapRoster) do
      local st = G.snap.seats[i]
      if st and (st.status == "x" or st.status == "w") and n ~= ns.me then gone[n] = true end
    end
  end
  local list = {}
  for d = 1, #roster - 1 do
    local n = roster[(h - 1 + d) % #roster + 1]
    if not gone[n] then list[#list + 1] = n end
  end
  if #list == 0 then return nil end
  return list[(k - 1) % #list + 1]
end

-- A table from a known state (snapshot + the seat list it belongs to): a running hand is void
-- (everyone gets back what he put in), the old dealer has no seat. keep: seats of the current
-- table to keep (players who joined since). The old dealer's chips in that state are kept in
-- Game.left: should he come back, he sits down with them (not with his saved number, which may
-- contain hands that are void here).
local function buildTable(snap, roster, old, keep, ledger)
  G.ledger = copy(ledger)
  G.refunds = {}   -- K to leavers of the void hand: sent when the state is final (Game.EndGather)
  local t = Engine.NewTable(snap and snap.sb or 10, snap and snap.bb or 20)
  t.hand = snap and snap.hand or 0
  local button = 0

  for i, name in ipairs(roster) do
    local st = snap and snap.seats[i]
    if name ~= old and st then
      local chips = st.chips
      if snap.phase ~= "idle" then chips = chips + st.total end
      if st.status == "x" then
        -- he left during the void hand: no seat, but his part of the pot back
        setLeft(name, chips)
        if name ~= ns.me then G.refunds[name] = chips end
      else
        Engine.AddPlayer(t, name, chips)
        if st.status == "w" then t.seats[#t.seats].away = true end
        if snap.button == i then button = #t.seats end
      end
    elseif name == old and st then
      setLeft(name, st.chips + (snap.phase ~= "idle" and st.total or 0))
    end
  end
  for _, s in ipairs(keep or {}) do
    if not Engine.SeatOf(t, s.name) then
      Engine.AddPlayer(t, s.name, G.ledger[s.name] or s.chips)   -- the newer ledger knows him better
      t.seats[#t.seats].away = s.away
    end
  end
  if not Engine.SeatOf(t, ns.me) then Engine.AddPlayer(t, ns.me, G.ledger[ns.me] or Game.MyChips()) end
  for _, s in ipairs(t.seats) do G.ledger[s.name] = nil end   -- seated: the seat counts
  t.button = button
  return t
end

-- The dealer is gone: I take over the table from the last state I know.
function Game.TakeOver()
  local old = G.host
  local snapEpoch = G.snapEpoch
  G.epoch = (G.epoch or 0) + 1
  local t = buildTable(G.snap, G.snapRoster or {}, old, nil, G.snapLedger)
  G.host, G.t, G.invited = ns.me, t, {}
  G.out = G.seq or 0
  G.sentRoster, G.paused, G.deadline, G.handoffTo = nil, nil, nil, nil
  G.nextDealAt = now() + Game.DEAL_DELAY + 4
  -- until the first hand, a newer state from another player (U) replaces mine
  G.gather = {old = old, epoch = snapEpoch or 0, seq = G.snapSeq or 0, joined = {}, ends = now() + Game.DEAL_DELAY + 4}
  G.note, G.noteUntil = L.LOST_NEW:format(L.YOU), now() + 15
  say(G.note)
  Net.Broadcast(others(), join({"N", G.tid, ns.me, G.epoch}))
  sendState()
  remember()
  Lobby.Announce()
end

-- U from a player after a takeover: his last state, if it is newer than the one I built from.
function Game.Fresher(sender, f)
  local g = G.gather
  if not g or G.t.phase ~= "idle" then return end
  local ep, seq = tonumber(f[3]) or 0, tonumber(f[4]) or 0
  if ep < g.epoch or (ep == g.epoch and seq <= g.seq) then return end
  local roster = {}
  for n in (f[5] or ""):gmatch("[^,]+") do roster[#roster + 1] = n end
  local snap = Engine.ParseSnapshot(f[6])
  if not snap or #snap.seats ~= #roster then return end
  g.epoch, g.seq = ep, seq
  local keep = {}
  for _, s in ipairs(G.t.seats) do if g.joined[s.name] then keep[#keep + 1] = s end end
  G.t = buildTable(snap, roster, g.old, keep, decodeLedger(f[7]))
  sendState()
end

-------------------------------------------------------------------------------------------
-- Player side
-------------------------------------------------------------------------------------------
local function send(msg)
  if Game.IsHost() then hostRequest(ns.me, Net.Fields(msg)) else Net.Whisper(G.host, msg) end
end

-- The table is gone for good (no dealer, no answer): say so, with the chips I keep. Not silent:
-- without a server, the last hand may count for some players and not for others.
function Game.TableLost()
  G.note, G.noteUntil = L.LOST:format(Game.MyChips()), now() + 60
  say(G.note)
end

local function startJoin(tid, host, text)
  reset()
  Game.SetLeaving(nil)   -- sitting down again ends an unanswered stand-up (else L would repeat)
  G.tid, G.host, G.seq, G.rv, G.joining, G.epoch = tid, host, 0, -1, true, 0
  G.rejoining = (text == L.REJOINING) or nil
  G.joinStart, G.joinSent = now(), now()
  G.lastHeard = now()
  remember()
  Net.offlineUntil[host] = nil
  Net.Whisper(host, join({"J", tid, Game.MyChips()}))
  say(text:format(short(host)))
  if ns.UI then ns.UI.Show() end
end

function Game.Join()
  if G.tid then say(L.ALREADY); return end
  local inv = Game.invite
  if not inv then say(L.NO_INVITE); return end
  Game.invite = nil
  startJoin(inv.tid, inv.host, L.JOINING)
end

-- After a reload or a disconnect: back to the table I sat at. Was I the dealer, a new one has
-- taken over by now: I ask my successor, who tells me the dealer.
function Game.Rejoin()
  if ns.db and type(ns.db.leaving) == "table" and not Game.leaving then Game.leaving = ns.db.leaving end
  local seat = ns.db and ns.db.seat
  if G.tid or type(seat) ~= "table" or not seat.tid or not seat.host then return end
  local host = seat.host
  local r = seat.roster or {}
  if host == ns.me then
    host = nil
    for k, n in ipairs(r) do if n == ns.me then host = r[k % #r + 1] end end
    if not host or host == ns.me then ns.db.seat = nil; return end
  end
  startJoin(seat.tid, host, L.REJOINING)
  if seat.host == ns.me then
    -- I was the dealer: somebody took over meanwhile; whoever sits there tells me who (N)
    for _, n in ipairs(r) do if n ~= ns.me and n ~= host then Net.Whisper(n, "R\t" .. seat.tid) end end
  end
end

function Game.Decline() Game.invite = nil end

local function mySeat(snap)
  local i = Game.ViewIndex(ns.me)
  return i, snap and i and snap.seats[i]
end

function Game.Leave()
  if not G.tid then say(L.NO_TABLE); return end
  if G.practice then Game.EndPractice(); return end
  if Game.IsHost() then
    local list = others()
    if #list == 0 then Game.Close(); return end
    local t = G.t
    local _, me = Engine.SeatOf(t, ns.me)
    if me then ns.db.chips[ns.me] = me.chips; setLeft(ns.me, me.chips) end   -- in a hand: what is not in the pot
    local before = t.toAct
    Engine.RemovePlayer(t, ns.me)
    G.handoffTo = G.handoffTo or list[1]
    afterChange(t.phase ~= "idle" and t.toAct ~= before)   -- the turn timer of the others runs on
    return
  end
  local _, s = mySeat(G.snap)
  if s and not G.joining then ns.db.chips[ns.me] = s.chips end   -- for now; K brings the exact number
  Game.SetLeaving({tid = G.tid, host = G.host, at = now(), sent = now()})
  Net.Whisper(G.host, "L\t" .. G.tid)
  reset()
  say(L.LEFT)
  refresh()
end

function Game.Do(action, amount)
  if not G.tid or not G.snap then return end
  G.waiting, G.status, G.turnAlerted = true, nil, nil
  send(join({"A", G.tid, G.snap.hand, action, amount or 0, G.actions or ""}))
  refresh()
end

function Game.Back() if G.tid then send("Y\t" .. G.tid) end end

function Game.Rebuy()
  local _, s = mySeat(G.snap)
  local chips = s and s.chips or Game.MyChips()
  if chips > 0 then say(L.REBUY_ONLY_ZERO); return end
  if s and G.snap.phase ~= "idle" and (s.status == "A" or s.total > 0) then say(L.REBUY_AFTER_HAND); return end
  if G.tid then
    send("B\t" .. G.tid)            -- the dealer gives the chips; my saved chips follow his state
  else
    ns.db.chips[ns.me] = Game.START_CHIPS
  end
  say(L.REBUY_DONE:format(Game.START_CHIPS))
end

-- Name of a showdown hand and its best five cards.
function Game.BestHand(hole, board)
  local all = {}
  for _, c in ipairs(hole or {}) do all[#all + 1] = c end
  for _, c in ipairs(board or {}) do all[#all + 1] = c end
  if #all < 5 then return nil end
  local score, cat, best = Engine.Evaluate(all)
  table.sort(best, function(a, b) return Engine.Rank(a) > Engine.Rank(b) end)
  local _, ranks = Engine.ScoreRanks(score)
  local name = (cat == 8 and ranks[1] == 14) and L.CAT_ROYAL or L.CAT[cat + 1]
  return name, best
end

-- Showdown lines in the chat (the only chat lines during play).
local function announce(reveals, results, board)
  for k, r in ipairs(results) do
    if r.cat >= 0 then
      local name, best = Game.BestHand(Engine.ParseCards(reveals[r.names[1]] or ""), board)
      local who = {}
      for _, n in ipairs(r.names) do who[#who + 1] = short(n) end
      local cards = best and (ns.UI and ns.UI.CardsColored(best) or Engine.CardsText(best, " ")) or ""
      local line = (#who == 1 and L.WINS or L.WINS_SPLIT):format(table.concat(who, ", "), r.amount, name or L.CAT[r.cat + 1], cards)
      if k > 1 then line = line .. L.SIDE end
      say(line)
    end
  end
end

-- Ask the dealer for the state again (at most every 3 s).
local function resync()
  if not G.resyncAt or now() - G.resyncAt > 3 then G.resyncAt = now(); send("R\t" .. G.tid) end
end

-- Epoch of a dealer message (nil: none, an older client).
local function epochOf(f)
  local k = f[1]
  if k == "S" then return tonumber(f[9] or "") end
  if k == "T" then return tonumber(f[6] or "") end
  if k == "N" then return tonumber(f[4] or "") end
end

-- Dealer -> player messages (the dealer applies his own too).
local function playerMessage(f)
  local kind = f[1]
  local ep = epochOf(f)
  if ep and (kind == "S" or kind == "T") and ep > (G.epoch or 0) then G.epoch = ep end
  if kind == "T" then
    local seq, rv = tonumber(f[3]), tonumber(f[4])
    if not seq or seq <= G.seq then return end
    local roster = {}
    for n in (f[5] or ""):gmatch("[^,]+") do roster[#roster + 1] = n end
    G.seq, G.rv, G.roster = seq, rv, roster
    if f[7] then G.ledger = decodeLedger(f[7]) end
    G.known = G.known or {}
    for _, n in ipairs(roster) do if n ~= ns.me then G.known[n] = true end end
    if Game.SeatIndex(ns.me) then
      G.joining = nil
      remember()
    elseif not Game.IsHost() and not G.joining then
      -- I have no seat any more (a new dealer took the table without me): sit down again
      startJoin(G.tid, G.host, L.REJOINING)
      return
    end
    refresh()
  elseif kind == "S" then
    local seq, rv = tonumber(f[3]), tonumber(f[4])
    if not seq or seq <= G.seq then return end
    local snap = Engine.ParseSnapshot(f[5])
    if rv ~= G.rv or not snap or #snap.seats ~= #(G.roster or {}) then resync(); return end
    G.seq = seq
    if G.snap and snap.hand ~= G.snap.hand then G.status = nil end
    G.snap, G.snapRaw, G.snapSeq, G.snapEpoch = snap, f[5], seq, G.epoch
    G.snapLedger = copy(G.ledger)
    G.snapRoster = {}
    for i, n in ipairs(G.roster) do G.snapRoster[i] = n end
    local left = tonumber(f[6]) or 0
    if not Game.IsHost() then G.deadline = now() + left end   -- the dealer's own timer is his (no rounding drift)
    local turnKey = snap.hand .. ":" .. tostring(snap.toAct) .. ":" .. (f[10] or "")
    if turnKey ~= G.turnKey then G.turnKey, G.turnMax = turnKey, tonumber(f[11] or "") or math.max(left, Game.TURN_TIME) end
    local dealIn = tonumber(f[8] or "")
    G.pausedView = dealIn == -1
    G.dealAt = (dealIn and dealIn >= 0) and (now() + dealIn) or nil
    G.actions = tonumber(f[10] or "")
    if f[12] == "g" and G.uMsg and not Game.IsHost() then   -- the new dealer still collects states
      if not G.uAt or now() - G.uAt > 4 then G.uAt = now(); Net.Whisper(G.host, G.uMsg) end
    elseif f[12] ~= "g" then G.uMsg = nil end
    local seat, action, amount = (f[7] or ""):match("^(%d+):(%a+):(%d+)$")
    G.last = seat and {seat = tonumber(seat), action = action, amount = tonumber(amount)} or nil
    G.waiting = nil
    local _, s = mySeat(snap)
    if snap.phase == "idle" then
      if s then saveChips(s.chips) end
    elseif s and (s.status == "a" or s.status == "A") and not (G.hole and G.hole.hand == snap.hand) and not Game.IsHost() then
      resync()   -- my cards (D) are missing
    end
    refresh()
    if ns.UI and ns.UI.OnState then ns.UI.OnState(snap) end   -- sound/flash when it is my turn
  elseif kind == "D" then
    G.hole = {hand = tonumber(f[3]), cards = Engine.ParseCards(f[4]) or {}}
    refresh()
  elseif kind == "W" then
    local hand = tonumber(f[3])
    if G.resultHand == hand then return end   -- already shown (a resent result)
    local reveals, results = {}, {}
    for name, cards in (f[4] or ""):gmatch("([^;=]+)=(%w+)") do reveals[name] = cards end
    for amount, names, cat in (f[5] or ""):gmatch("(%d+):([^:;]+):(%-?%d+)") do
      local list = {}
      for n in names:gmatch("[^+]+") do list[#list + 1] = n end
      results[#results + 1] = {amount = tonumber(amount), names = list, cat = tonumber(cat)}
    end
    G.reveal, G.results, G.resultHand, G.resultAt = reveals, results, hand, now()
    announce(reveals, results, Engine.ParseCards(f[6] or "") or {})
    refresh()
  elseif kind == "E" then
    G.waiting = nil
    G.status = L.ERR[f[3]] or f[3]
    if G.joining then reset(); say(L.ERR[f[3]] or f[3]) end
    refresh()
  elseif kind == "C" then
    reset(true)
    say(L.CLOSED)
    refresh()
  elseif kind == "N" then
    local ep = tonumber(f[4] or "")
    if f[3] == ns.me then return end   -- the M message makes me the dealer
    if ep and ep < (G.epoch or 0) then return end
    G.host, G.epoch = f[3], math.max(G.epoch or 0, ep or 0)
    G.lastHeard, G.seq, G.rv = now(), 0, -1
    remember()
    say(L.HANDOFF:format(short(f[3])))
    if G.joining then G.joinSent = 0 end   -- ask the new dealer
    refresh()
  elseif kind == "M" then
    local epoch = tonumber(f[11] or "") or ((G.epoch or 0) + 1)
    if Game.IsHost() and (G.epoch or 0) >= epoch then return end   -- repeated M
    local t = Engine.NewTable(tonumber(f[5]) or 10, tonumber(f[6]) or 20)
    t.button, t.hand = tonumber(f[7]) or 0, tonumber(f[8]) or 0
    for entry in (f[9] or ""):gmatch("[^;]+") do
      local name, chips, away = entry:match("^(.+)=(%d+)=(%d)$")
      if name then
        Engine.AddPlayer(t, name, tonumber(chips))
        if away == "1" then t.seats[#t.seats].away = true end
      end
    end
    G.host, G.t, G.invited, G.epoch, G.joining = ns.me, t, {}, epoch, nil
    if f[12] then G.ledger = decodeLedger(f[12]) end
    G.out = math.max(G.seq or 0, tonumber(f[3]) or 0)
    G.rv = math.max(G.rv or 0, tonumber(f[4]) or 0)
    G.sentRoster = nil
    G.paused = f[10] == "1"
    G.nextDealAt = now() + Game.DEAL_DELAY
    say(L.YOU_DEAL)
    Net.Broadcast(others(), join({"N", G.tid, ns.me, G.epoch}))
    sendState()
    remember()
    Lobby.Announce()
  end
end

-------------------------------------------------------------------------------------------
-- Status: one line that always says what is going on (window top, /poker status).
-------------------------------------------------------------------------------------------
local function playable(snap)
  local n = 0
  for _, s in ipairs(snap.seats) do if s.chips > 0 and s.status ~= "w" then n = n + 1 end end
  return n
end

-- Returns the line and a kind ("turn", "wait", "info", "warn") for the colour.
function Game.StatusLine()
  local t0 = now()
  if not G.tid then
    if G.note and t0 < (G.noteUntil or 0) then return G.note, "warn" end
    return L.S_NO_TABLE, "info"
  end
  local snap = G.snap
  if G.note and t0 < (G.noteUntil or 0) then return G.note, "warn" end
  if not snap then return L.S_WAITING:format(#(G.roster or {}), 2), "wait" end
  local i, me = mySeat(snap)
  local broke = me and me.chips == 0 and snap.phase == "idle" or (me and me.chips == 0 and me.status == "o")
  local tail = broke and ("  -  " .. L.S_BROKE) or ""
  if snap.phase ~= "idle" and snap.toAct then
    local left = math.max(0, math.ceil((G.deadline or 0) - t0))
    if snap.toAct == i then return L.S_YOUR_TURN:format(left), "turn" end
    return L.S_THEIR_TURN:format(short(Game.ViewRoster()[snap.toAct] or "?"), left) .. tail, "wait"
  end
  if G.results and G.resultHand == snap.hand and t0 - (G.resultAt or 0) < 3 then
    local r = G.results[1]
    if r then
      local who = {}
      for _, n in ipairs(r.names) do who[#who + 1] = short(n) end
      return L.S_SHOWDOWN:format(table.concat(who, ", "), r.amount) .. tail, "info"
    end
  end
  if G.pausedView then return L.S_PAUSED .. tail, "warn" end
  local n = playable(snap)
  if n < 2 then return L.S_WAITING:format(n, 2) .. tail, "wait" end
  if G.dealAt then return L.S_NEXT:format(math.max(0, math.ceil(G.dealAt - t0))) .. tail, "info" end
  return L.S_WAITING:format(n, 2) .. tail, "wait"
end

function Game.PrintStatus()
  say(L.S_LINE:format((Game.StatusLine())))
  local snap = G.snap
  if not G.tid or not snap then return end
  say(L.S_TABLE:format(snap.hand, short(G.host), snap.sb, snap.bb))
  local parts = {}
  for i, name in ipairs(Game.ViewRoster()) do
    local st = snap.seats[i]
    if st then
      local extra
      if snap.phase ~= "idle" and snap.toAct == i then extra = L.S_ACTING
      elseif st.chips == 0 and (st.status == "o" or snap.phase == "idle") then extra = L.ST_SPECTATOR
      elseif snap.phase ~= "idle" and st.status == "f" then extra = L.ST_FOLD
      elseif st.status == "A" then extra = L.ST_ALLIN
      elseif st.status == "w" then extra = L.ST_AWAY
      end
      parts[#parts + 1] = short(name) .. " " .. st.chips .. (extra and (" (" .. extra .. ")") or "")
    end
  end
  say(table.concat(parts, ", "))
end

-------------------------------------------------------------------------------------------
-- Practice against the AI (0.4.0): a local heads-up table with the same engine and rules; I am
-- the dealer, nothing goes on the network, own practice chips. The AI (AI.lua) sees only its own
-- cards, the board and the bets; it thinks 1-2 s and spreads its Monte-Carlo samples over that time.
-------------------------------------------------------------------------------------------
local LEVEL_WORDS = {easy = "easy", leicht = "easy", medium = "medium", mittel = "medium", hard = "hard", schwer = "hard"}
function Game.AILevel(word)
  return LEVEL_WORDS[(word or ""):lower()] or (ns.db and ns.db.aiLevel) or "medium"
end

function Game.Practice(level)
  if G.tid then say(L.ALREADY); return end
  level = Game.AILevel(level)
  ns.db.aiLevel = level
  reset()
  local chips = Game.PracticeChips()
  if chips <= 0 then chips = Game.START_CHIPS; ns.db.aiChips[ns.me] = chips end
  G.tid, G.host, G.out, G.seq, G.rv, G.epoch, G.practice = "practice", ns.me, 0, 0, 0, 1, level
  G.bot = L.AI_NAME:format(L["AI_" .. level:upper()])
  G.t = Engine.NewTable(10, 20)
  G.invited = {}
  Engine.AddPlayer(G.t, ns.me, chips)
  Engine.AddPlayer(G.t, G.bot, Game.START_CHIPS)
  sendState()
  say(L.PRACTICE_START:format(short(G.bot), chips))
  if ns.UI then ns.UI.Show() end
  G.botTicker = C_Timer.NewTicker(0.05, Game.BotTick)
end

function Game.EndPractice()
  if not G.practice then return end
  local _, me = Engine.SeatOf(G.t, ns.me)
  local chips = me and me.chips or Game.PracticeChips()   -- in a hand: what is not in the pot (like leaving)
  saveChips(chips)
  if G.botTicker then G.botTicker:Cancel() end
  reset()
  say(L.PRACTICE_END:format(chips))
  refresh()
end

local function aiRng(n) return math.random(n) end

-- The AI's turn: think (equity in steps), then act. Between hands it buys back in at 0.
function Game.BotTick()
  local t = G.practice and G.t
  if not t then return end
  local i, s = Engine.SeatOf(t, G.bot)
  if not i then return end
  if t.phase == "idle" then
    G.think = nil
    if s.chips == 0 then
      s.chips = Game.START_CHIPS
      Game.botRebuys = (Game.botRebuys or 0) + 1
      say(L.AI_REBUY:format(short(G.bot), Game.START_CHIPS))
      sendState()
    end
    return
  end
  if t.toAct ~= i then G.think = nil; return end
  local AI = ns.AI
  local key = t.hand .. ":" .. (t.actions or 0)
  local th = G.think
  if not th or th.key ~= key then
    local view = AI.View(t, i)
    if not view then return end
    th = {key = key, view = view, at = now() + 1 + math.random(),
      eq = AI.NewEquity(view.hole, view.board, aiRng, AI.Range(view, G.practice))}
    G.think = th
  end
  local want = AI.SAMPLES[G.practice] or 200
  if th.eq.n < want then AI.Step(th.eq, math.min(25, want - th.eq.n)) end
  if now() < th.at or th.eq.n < want then return end
  G.think = nil
  local e = th.eq.wins / math.max(1, th.eq.n)
  local action, amount = AI.Decide(th.view, G.practice, e, math.random)
  if not act(i, action, amount) then forceAct(i) end
end

-------------------------------------------------------------------------------------------
-- Dispatch
-------------------------------------------------------------------------------------------
local DEALER_MSG = {T = true, S = true, D = true, W = true, N = true, M = true, C = true, E = true}
local REQUEST = {J = true, A = true, L = true, R = true, B = true, Y = true, U = true}
local answered = {}   -- sender .. kind -> time: answers to stray messages, at most every 5 s

local function answerOnce(sender, msg)
  local key = sender .. "\t" .. msg:sub(1, 1)
  if answered[key] and now() - answered[key] < 5 then return end
  answered[key] = now()
  Net.Whisper(sender, msg)
end

-- S, T or N of my table, but not from my dealer. A dealer with a higher epoch replaces mine
-- (also when I am the dealer); one with a lower epoch is told who the dealer is.
local function otherDealer(sender, f)
  local kind = f[1]
  local claimed = kind == "N" and f[3] or sender
  if claimed == ns.me or not claimed or claimed == "" then return end
  local ep = epochOf(f)
  if claimed == G.host then
    if ep and ep > (G.epoch or 0) then G.epoch = ep end
    return
  end
  if not ep then
    -- an older client: only the claim of a player at my table who lost the dealer like me
    if kind == "N" and claimed == sender and Game.SeatIndex(sender)
      and (Game.IsHost() or (G.lastHeard and now() - G.lastHeard > Game.RESYNC_AFTER)) then
      ep = (G.epoch or 0) + 1
    else return end
  end
  if Game.IsHost() and claimed ~= sender then
    -- a dealer gives way only to the other dealer himself: hearsay is checked with him first
    answerOnce(claimed, "R\t" .. G.tid)
    return
  end
  if outranks(ep, claimed, G.epoch, G.host) then
    if Game.IsHost() then
      Net.Drop("S"); Net.Drop("T")   -- my unsent table states are void
      G.t, G.invited, G.nextDealAt, G.deadline, G.gather, G.handoffTo, G.paused, G.sentRoster = nil, nil, nil, nil, nil, nil, nil, nil
    end
    G.host, G.epoch, G.seq, G.rv, G.lastHeard, G.resyncAt = claimed, ep, 0, -1, now(), nil
    G.note, G.noteUntil = L.LOST_NEW:format(short(claimed)), now() + 15
    say(G.note)
    remember()
    -- tell the new dealer my last state: until his first hand he takes the newest he gets
    if G.snapRaw and G.snapRoster and not G.joining then
      G.uMsg = join({"U", G.tid, G.snapEpoch or 0, G.snapSeq or 0, table.concat(G.snapRoster, ","), G.snapRaw,
        encodeLedger(G.snapLedger)})
      Net.Whisper(claimed, G.uMsg)
    end
    if G.joining then G.joinSent = 0 end
    if kind ~= "N" then Lobby.Heard(sender); playerMessage(f) else Net.Whisper(claimed, "R\t" .. G.tid) end
    refresh()
  else
    answerOnce(sender, join({"N", G.tid, G.host, G.epoch or 0}))
  end
end

-- A message for a table I am not at.
local function stray(sender, f)
  local kind, tid = f[1], f[2]
  local fm = Game.former
  if REQUEST[kind] and kind ~= "U" then
    if fm and fm.tid == tid and fm.host and fm.host ~= sender then
      answerOnce(sender, join({"N", tid, fm.host, fm.epoch or 0}))   -- that table has another dealer
    elseif fm and fm.tid == tid and fm.closed and kind ~= "L" then
      answerOnce(sender, "C\t" .. tid)                                  -- it was closed
    end                                                                 -- else: I know nothing about it
  elseif (kind == "S" or kind == "T") and not (ns.db.seat and ns.db.seat.tid == tid) then
    answerOnce(sender, "L\t" .. tid)   -- I am not at that table: free my seat
  end
end

-- Dispatch a complete message. sender is normalized.
handle = function(sender, msg)
  local f = Net.Fields(msg)
  local kind, tid = f[1], f[2]
  if sender ~= ns.me and Lobby.Handle(sender, f) then return end
  if kind == "I" then
    if sender == ns.me or not Lobby.IsMember(sender) then return end   -- strangers: dropped
    Game.invite = {tid = tid, host = sender, sb = tonumber(f[3]) or 0, bb = tonumber(f[4]) or 0}
    if not G.tid then
      say(L.INVITE_FROM:format(short(sender), Game.invite.sb, Game.invite.bb))
      if ns.UI then ns.UI.ShowInvite(Game.invite) end
    end
    return
  end
  if kind == "L" and not (G.tid == tid and Game.IsHost()) and getLeft(tid, sender) then
    Net.Whisper(sender, join({"K", tid, getLeft(tid, sender)}))   -- he left while I dealt
    return
  end
  if kind == "K" then   -- my chips after leaving that table (or the refund of a void hand)
    local lv, fm = Game.leaving, Game.former
    local chips = tonumber(f[3] or "")
    if chips and (tid ~= G.tid or G.joining) and ((lv and lv.tid == tid) or (fm and fm.tid == tid)) then
      ns.db.chips[ns.me] = chips
      if lv and lv.tid == tid then Game.SetLeaving(nil) end
    end
    return
  end
  local p = Game.pendingM
  if p and sender == p.to and tid == p.tid then
    if kind == "S" or kind == "T" or kind == "N" then Game.pendingM = nil
    elseif REQUEST[kind] then
      -- the new dealer asks me (still his dealer for him): the table again, nothing else
      Net.Whisper(sender, p.msg)
      if not (G.tid == tid and Game.IsHost()) then return end
    end
  end
  if not G.tid or tid ~= G.tid then
    if sender ~= ns.me and tid and tid ~= "" then stray(sender, f) end
    return
  end
  if sender ~= ns.me and sender ~= G.host and (kind == "S" or kind == "T" or kind == "N") then
    otherDealer(sender, f)
    return
  end
  if Game.IsHost() and sender ~= ns.me then
    if REQUEST[kind] then hostRequest(sender, f) end
    return
  end
  if sender ~= G.host then
    -- a request to me, but I am not the dealer: tell who is
    if REQUEST[kind] and kind ~= "U" and G.host then answerOnce(sender, join({"N", G.tid, G.host, G.epoch or 0})) end
    return
  end
  if not DEALER_MSG[kind] then return end
  if kind == "N" and (tonumber(f[4] or "") or math.huge) < (G.epoch or 0) then return end   -- stale news
  G.lastHeard = now()
  Lobby.Heard(sender)
  playerMessage(f)
end
Game.Handle = handle

local buffers = {}
function Game.OnAddonMessage(prefix, text, channel, sender)
  if prefix ~= Net.PREFIX then return end
  if channel ~= "WHISPER" and channel ~= "PARTY" and channel ~= "RAID" then return end
  if not Net.open(text) or not Net.open(sender) then return end
  local who = Net.Norm(sender)
  if not who or who == ns.me then return end
  Net.offlineUntil[who] = nil
  local msg = Net.Join(buffers, who, text)
  if not msg then return end
  local ok, err = pcall(handle, who, msg)
  if not ok and ns.debug then print("TavernHoldem: " .. tostring(err)) end
end

return Game
