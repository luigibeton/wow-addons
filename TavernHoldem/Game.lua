-- Table protocol. The player who opens the table is the dealer and the authority: he runs
-- the engine, shuffles, whispers each player his two cards and sends the public state to
-- everyone at the table. The others only send requests (join, action, leave) to the dealer.
--
-- Dealer -> players                          Player -> dealer
--   I tid sb bb          invitation (whisper)  J tid chips            join
--   T tid seq rv names   seat list             A tid hand action amt  action
--   S tid seq rv snapshot timeLeft last        L tid                  leave
--   D tid hand cards     hole cards (whisper)  R tid                  resend seat list + state
--   W tid hand reveals results board           B tid                  rebuy (at 0 chips)
--   E tid code           error (whisper)       Y tid                  back from "away"
--   C tid                table closed
--   N tid newDealer      dealer handed over; M (whisper to the new dealer) carries the table
-- seq orders the dealer's messages, rv is the version of the seat list the snapshot uses.
local _, ns = ...
local Engine, Net, L, Lobby = ns.Engine, ns.Net, ns.L, ns.Lobby
local Game = {}
ns.Game = Game

Game.START_CHIPS = 1000
Game.TURN_TIME = 60          -- seconds to act, then the player folds and is marked away
Game.SLOW_TIME = 15          -- turn time of a player who timed out before ("slow", until he acts)
Game.RESYNC_AFTER = 15       -- seconds without a word from the dealer: ask him for the state again
Game.TAKEOVER_AFTER = 30     -- ... then the next player in seat order takes over (30 s per candidate)
Game.HEARTBEAT = 10          -- the dealer resends the state when nothing happened for this long
Game.DEAL_DELAY = 6          -- seconds between hands (visible countdown)

local G = {}                 -- the table I am at (empty: none)
ns.G = G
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
function Game.MyChips()
  local v = ns.db.chips[ns.me]
  if v == nil then v = Game.START_CHIPS; ns.db.chips[ns.me] = v end
  return v
end

local function reset() for k in pairs(G) do G[k] = nil end end
function Game.AtTable() return G.tid ~= nil end
function Game.IsHost() return G.tid ~= nil and G.host == ns.me end

function Game.SeatIndex(name)
  for i, n in ipairs(G.roster or {}) do if n == name then return i end end
end

local function others()
  local list = {}
  for _, s in ipairs(G.t.seats) do if s.name ~= ns.me then list[#list + 1] = s.name end end
  return list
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
  local changed = not sameList(G.sentRoster, names)
  if changed then G.rv = G.rv + 1; G.sentRoster = names end
  G.out = G.out + 1
  local T = join({"T", G.tid, G.out, G.rv, table.concat(names, ",")})
  local left = 0
  if t.phase ~= "idle" and G.deadline then left = math.max(0, math.ceil(G.deadline - now())) end
  local last = t.last and (t.last.seat .. ":" .. t.last.action .. ":" .. (t.last.amount or 0)) or ""
  G.out = G.out + 1
  local dealIn = ""
  if t.phase == "idle" then
    if G.paused then dealIn = -1
    elseif G.nextDealAt then dealIn = math.max(0, math.ceil(G.nextDealAt - now())) end
  end
  local S = join({"S", G.tid, G.out, G.rv, Engine.Snapshot(t), left, last, dealIn})
  if target then
    Net.Whisper(target, T); Net.Whisper(target, S)
    return
  end
  if changed then Net.Broadcast(others(), T) end
  Net.Broadcast(others(), S)
  handle(ns.me, T); handle(ns.me, S)
  G.lastSent = now()
end

Game.SendState = sendState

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

-- After every change of the table. acted: a player acted (new turn timer).
local function afterChange(acted)
  local t = G.t
  if t.phase == "idle" and t.results and G.resultsSent ~= t.hand then
    G.resultsSent = t.hand
    local W = resultsMsg(t)
    Net.Broadcast(others(), W)
    handle(ns.me, W)
    local _, me = Engine.SeatOf(t, ns.me)
    if me then ns.db.chips[ns.me] = me.chips end
    Engine.Cleanup(t)                      -- leavers go only now (results name their seats)
    G.nextDealAt = now() + Game.DEAL_DELAY
    G.deadline = nil
  elseif acted and t.phase ~= "idle" then
    local s = t.toAct and t.seats[t.toAct]
    G.deadline = now() + ((s and s.slow) and Game.SLOW_TIME or Game.TURN_TIME)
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

function Game.Deal()
  local t = G.t
  if not Engine.StartHand(t, Game.Rng) then return false end
  G.nextDealAt = nil
  for _, s in ipairs(t.seats) do
    if s.inHand and s.hole then
      local D = join({"D", G.tid, t.hand, Engine.CardsText(s.hole)})
      if s.name == ns.me then handle(ns.me, D) else Net.Whisper(s.name, D) end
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
  G.tid, G.host, G.out, G.seq, G.rv = newTid(), ns.me, 0, 0, 0
  G.t = Engine.NewTable(sb, bb)
  G.invited = {}
  Engine.AddPlayer(G.t, ns.me, Game.MyChips())
  ns.db.blinds = {sb, bb}
  sendState()
  say(L.OPENED:format(sb, bb))
  if ns.UI then ns.UI.Show() end
  local hint = Lobby.Hint()
  if hint then say(hint) else Lobby.Announce(); Game.Invite() end
end

-- Invite one member of my Questbond group, or without a name all of them (except the
-- unticked ones and those known to be offline).
function Game.Invite(name)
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
  if not Game.IsHost() then say(L.NOT_HOST); return end
  Net.Broadcast(others(), "C\t" .. G.tid)
  reset()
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

function Game.DoHandoff(key)
  local t = G.t
  if not Engine.SeatOf(t, key) then
    key = others()[1]
    if not key then Game.Close(); return end
  end
  local seats = {}
  for _, s in ipairs(t.seats) do seats[#seats + 1] = s.name .. "=" .. s.chips .. "=" .. (s.away and 1 or 0) end
  Net.Whisper(key, join({"M", G.tid, G.out, G.rv, t.sb, t.bb, t.button, t.hand, table.concat(seats, ";"), G.paused and 1 or 0}))
  Net.Broadcast(others(), join({"N", G.tid, key}))
  local stillSeated = Engine.SeatOf(t, ns.me)
  G.host, G.t, G.invited, G.deadline, G.nextDealAt, G.sentRoster, G.paused = key, nil, nil, nil, nil, nil, nil
  G.lastHeard = now()
  say(L.HANDOFF:format(short(key)))
  if not stillSeated then reset(); say(L.LEFT) end
  Lobby.Announce()
  refresh()
end

-- A request from a player, or from myself as the dealer.
local function hostRequest(sender, f)
  local kind, t = f[1], G.t
  local i, seat = Engine.SeatOf(t, sender)
  if kind == "J" then
    if seat then sendState(sender); return end    -- lost track: resend
    if not Lobby.IsMember(sender) then return end   -- only my Questbond group
    local ok, err = Engine.AddPlayer(t, sender, math.max(0, math.floor(tonumber(f[3]) or 0)))
    if not ok then Net.Whisper(sender, join({"E", G.tid, err})); return end
    G.invited[sender] = nil
    sendState()
    return
  end
  if not seat then return end
  if kind ~= "L" then seat.away, seat.slow = nil, nil end   -- he is there
  if kind == "A" then
    if tonumber(f[3]) ~= t.hand then return end
    local ok, err = act(i, f[4], tonumber(f[5]))
    if not ok then
      if sender == ns.me then G.status, G.waiting = L.ERR[err] or err, nil; refresh()
      else Net.Whisper(sender, join({"E", G.tid, err})) end
    end
  elseif kind == "L" then
    Engine.RemovePlayer(t, sender)    -- in a hand: folds, the seat goes after the hand
    afterChange(t.phase ~= "idle" and t.toAct ~= nil)
  elseif kind == "R" then
    sendState(sender)
  elseif kind == "B" then
    if seat.chips == 0 and not (seat.inHand and t.phase ~= "idle") then seat.chips = Game.START_CHIPS end
    afterChange(false)
  elseif kind == "Y" then
    afterChange(false)
  end
end

-- Turn timer, heartbeat, next hand, dealer silence. Called every second.
function Game.Tick()
  Lobby.Tick(ns.UI and ns.UI.IsShown())
  if ns.UI and ns.UI.TurnTick then ns.UI.TurnTick() end
  if not G.tid then
    if ns.UI then ns.UI.Tick() end
    return
  end
  local t0 = now()
  if Game.IsHost() then
    local t = G.t
    if t.phase ~= "idle" and t.toAct and G.deadline and t0 >= G.deadline then
      t.seats[t.toAct].slow = true     -- still dealt in, but with a short turn time
      act(t.toAct, "fold")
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
    -- In a group the client knows who is disconnected without a bounced whisper.
    if G.t and t.phase ~= "idle" then
      local group, gone = Net.GroupMembers(), {}
      for _, s in ipairs(t.seats) do
        local unit = group[s.name]
        if unit and not s.away and UnitIsConnected and UnitIsConnected(unit) == false then gone[#gone + 1] = s.name end
      end
      for _, name in ipairs(gone) do Game.OnOffline(name) end
    end
  elseif G.lastHeard and not G.joining then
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
        reset(); say(L.LOST); refresh(); return
      elseif cand == ns.me then
        Game.TakeOver()
      end
    end
  end
  if ns.UI then ns.UI.Tick() end
end

-- A whisper bounced: the character is offline. Seated player: away, folds on his turn.
function Game.OnOffline(key)
  if Game.IsHost() then
    local i, s = Engine.SeatOf(G.t, key)
    if not s then return end
    s.away = true
    if G.t.phase ~= "idle" and G.t.toAct == i then act(i, "fold") else afterChange(false) end
  elseif G.tid and key == G.host and G.lastHeard then
    -- the dealer is offline: skip straight to the takeover
    G.lastHeard = math.min(G.lastHeard, now() - Game.TAKEOVER_AFTER - 1)
  end
end

-- k-th player after the dealer in seat order (the dealer's successor), nil if none.
function Game.Successor(k)
  local roster = G.roster or {}
  local h
  for i, n in ipairs(roster) do if n == G.host then h = i end end
  if not h then return nil end
  local list = {}
  for d = 1, #roster - 1 do list[#list + 1] = roster[(h - 1 + d) % #roster + 1] end
  return list[k]
end

-- The dealer is gone: I take over the table from the last state I know. A running hand is
-- void (everyone gets back what he put in), the old dealer loses his seat.
function Game.TakeOver()
  local snap, roster, old = G.snap, G.roster or {}, G.host
  local t = Engine.NewTable(snap and snap.sb or 10, snap and snap.bb or 20)
  t.hand = snap and snap.hand or 0
  local button = 0
  for i, name in ipairs(roster) do
    local st = snap and snap.seats[i]
    if name ~= old then
      local chips = st and st.chips or 0
      if st and snap.phase ~= "idle" then chips = chips + st.total end
      Engine.AddPlayer(t, name, chips)
      if st and st.status == "w" then t.seats[#t.seats].away = true end
      if snap and snap.button == i then button = #t.seats end
    end
  end
  t.button = button
  G.host, G.t, G.invited = ns.me, t, {}
  G.out = G.seq or 0
  G.sentRoster, G.paused, G.deadline, G.handoffTo = nil, nil, nil, nil
  G.nextDealAt = now() + Game.DEAL_DELAY
  G.note, G.noteUntil = L.LOST_NEW:format(L.YOU), now() + 15
  say(G.note)
  Net.Broadcast(others(), join({"N", G.tid, ns.me}))
  sendState()
  Lobby.Announce()
end

-------------------------------------------------------------------------------------------
-- Player side
-------------------------------------------------------------------------------------------
local function send(msg)
  if Game.IsHost() then hostRequest(ns.me, Net.Fields(msg)) else Net.Whisper(G.host, msg) end
end

function Game.Join()
  if G.tid then say(L.ALREADY); return end
  local inv = Game.invite
  if not inv then say(L.NO_INVITE); return end
  Game.invite = nil
  reset()
  G.tid, G.host, G.seq, G.rv, G.joining = inv.tid, inv.host, 0, -1, true
  G.lastHeard = now()
  Net.offlineUntil[inv.host] = nil
  Net.Whisper(inv.host, join({"J", inv.tid, Game.MyChips()}))
  say(L.JOINING:format(short(inv.host)))
  if ns.UI then ns.UI.Show() end
end

function Game.Decline() Game.invite = nil end

local function mySeat(snap)
  local i = Game.SeatIndex(ns.me)
  return i, snap and i and snap.seats[i]
end

function Game.Leave()
  if not G.tid then say(L.NO_TABLE); return end
  if Game.IsHost() then
    local list = others()
    if #list == 0 then Game.Close(); return end
    local t = G.t
    local _, me = Engine.SeatOf(t, ns.me)
    if me then ns.db.chips[ns.me] = me.chips end   -- in a hand: what is not in the pot
    Engine.RemovePlayer(t, ns.me)
    G.handoffTo = G.handoffTo or list[1]
    afterChange(t.phase ~= "idle")
    return
  end
  local _, s = mySeat(G.snap)
  if s then ns.db.chips[ns.me] = s.chips end
  Net.Whisper(G.host, "L\t" .. G.tid)
  reset()
  say(L.LEFT)
  refresh()
end

function Game.Do(action, amount)
  if not G.tid or not G.snap then return end
  G.waiting, G.status, G.turnAlerted = true, nil, nil
  send(join({"A", G.tid, G.snap.hand, action, amount or 0}))
  refresh()
end

function Game.Back() if G.tid then send("Y\t" .. G.tid) end end

function Game.Rebuy()
  local _, s = mySeat(G.snap)
  local chips = s and s.chips or Game.MyChips()
  if chips > 0 then say(L.REBUY_ONLY_ZERO); return end
  ns.db.chips[ns.me] = Game.START_CHIPS
  if G.tid then send("B\t" .. G.tid) end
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

-- Dealer -> player messages (the dealer applies his own too).
local function playerMessage(f)
  local kind = f[1]
  if kind == "T" then
    local seq, rv = tonumber(f[3]), tonumber(f[4])
    if not seq or seq <= G.seq then return end
    local roster = {}
    for n in (f[5] or ""):gmatch("[^,]+") do roster[#roster + 1] = n end
    G.seq, G.rv, G.roster = seq, rv, roster
    if Game.SeatIndex(ns.me) then G.joining = nil
    elseif not G.joining and not Game.IsHost() then reset(); say(L.LEFT) end
    refresh()
  elseif kind == "S" then
    local seq, rv = tonumber(f[3]), tonumber(f[4])
    if not seq or seq <= G.seq then return end
    local snap = Engine.ParseSnapshot(f[5])
    if rv ~= G.rv or not snap or #snap.seats ~= #(G.roster or {}) then
      if not G.resyncAt or now() - G.resyncAt > 3 then G.resyncAt = now(); send("R\t" .. G.tid) end
      return
    end
    G.seq = seq
    if G.snap and snap.hand ~= G.snap.hand then G.status = nil end
    G.snap = snap
    G.deadline = now() + (tonumber(f[6]) or 0)
    local dealIn = tonumber(f[8] or "")
    G.pausedView = dealIn == -1
    G.dealAt = (dealIn and dealIn >= 0) and (now() + dealIn) or nil
    local seat, action, amount = (f[7] or ""):match("^(%d+):(%a+):(%d+)$")
    G.last = seat and {seat = tonumber(seat), action = action, amount = tonumber(amount)} or nil
    G.waiting = nil
    if snap.phase == "idle" then
      local _, s = mySeat(snap)
      if s then ns.db.chips[ns.me] = s.chips end
    end
    refresh()
    if ns.UI and ns.UI.OnState then ns.UI.OnState(snap) end   -- sound/flash when it is my turn
  elseif kind == "D" then
    G.hole = {hand = tonumber(f[3]), cards = Engine.ParseCards(f[4]) or {}}
    refresh()
  elseif kind == "W" then
    local reveals, results = {}, {}
    for name, cards in (f[4] or ""):gmatch("([^;=]+)=(%w+)") do reveals[name] = cards end
    for amount, names, cat in (f[5] or ""):gmatch("(%d+):([^:;]+):(%-?%d+)") do
      local list = {}
      for n in names:gmatch("[^+]+") do list[#list + 1] = n end
      results[#results + 1] = {amount = tonumber(amount), names = list, cat = tonumber(cat)}
    end
    G.reveal, G.results, G.resultHand, G.resultAt = reveals, results, tonumber(f[3]), now()
    announce(reveals, results, Engine.ParseCards(f[6] or "") or {})
    refresh()
  elseif kind == "E" then
    G.waiting = nil
    G.status = L.ERR[f[3]] or f[3]
    if G.joining then reset(); say(L.ERR[f[3]] or f[3]) end
    refresh()
  elseif kind == "C" then
    reset()
    say(L.CLOSED)
    refresh()
  elseif kind == "N" then
    if f[3] == ns.me then return end   -- the M message makes me the dealer
    G.host = f[3]
    G.lastHeard = now()
    say(L.HANDOFF:format(short(f[3])))
    refresh()
  elseif kind == "M" then
    local t = Engine.NewTable(tonumber(f[5]) or 10, tonumber(f[6]) or 20)
    t.button, t.hand = tonumber(f[7]) or 0, tonumber(f[8]) or 0
    for entry in (f[9] or ""):gmatch("[^;]+") do
      local name, chips, away = entry:match("^(.+)=(%d+)=(%d)$")
      if name then
        Engine.AddPlayer(t, name, tonumber(chips))
        if away == "1" then t.seats[#t.seats].away = true end
      end
    end
    G.host, G.t, G.invited = ns.me, t, {}
    G.out = math.max(G.seq or 0, tonumber(f[3]) or 0)
    G.rv = math.max(G.rv or 0, tonumber(f[4]) or 0)
    G.sentRoster = nil
    G.paused = f[10] == "1"
    G.nextDealAt = now() + Game.DEAL_DELAY
    say(L.YOU_DEAL)
    sendState()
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
    return L.S_THEIR_TURN:format(short(G.roster[snap.toAct] or "?"), left) .. tail, "wait"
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
  for i, name in ipairs(G.roster or {}) do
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
  if not G.tid or tid ~= G.tid then return end
  if kind == "N" and sender ~= G.host and f[3] == sender and Game.SeatIndex(sender) then
    -- takeover claim of a player: accept if I lost the dealer too (or I am the old dealer)
    if Game.IsHost() or (G.lastHeard and now() - G.lastHeard > Game.RESYNC_AFTER) then
      if Game.IsHost() then G.t, G.invited, G.nextDealAt, G.deadline = nil, nil, nil, nil end
      G.host, G.seq, G.rv, G.lastHeard = sender, 0, -1, now()
      G.note, G.noteUntil = L.LOST_NEW:format(short(sender)), now() + 15
      say(G.note)
      refresh()
    end
    return
  end
  if Game.IsHost() and sender ~= ns.me then
    if ("JALRBY"):find(kind, 1, true) then hostRequest(sender, f) end
    return
  end
  if sender ~= G.host then return end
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
