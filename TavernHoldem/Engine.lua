-- Tavern Hold'em engine: cards, hand evaluation, betting rounds, side pots, showdown.
-- Pure Lua 5.1 without any WoW API, so it runs in the tests as well as in the client.
-- The dealer (host) runs the authoritative table; the other clients only display snapshots.
local _, ns = ...
ns = ns or {}
local Engine = {}
ns.Engine = Engine

local floor, sort, concat = math.floor, table.sort, table.concat

-------------------------------------------------------------------------------------------
-- Cards: 0..51, rank = c % 13 + 2 (2..14 = Ace), suit = floor(c / 13): 0 s, 1 h, 2 d, 3 c.
-- Text form "As", "Td", "2c" (also the wire format: two characters per card).
-------------------------------------------------------------------------------------------
local RANKS, SUITS = "23456789TJQKA", "shdc"
Engine.RANKS, Engine.SUITS = RANKS, SUITS

function Engine.Rank(c) return c % 13 + 2 end
function Engine.Suit(c) return floor(c / 13) end

function Engine.CardText(c)
  return RANKS:sub(c % 13 + 1, c % 13 + 1) .. SUITS:sub(floor(c / 13) + 1, floor(c / 13) + 1)
end

function Engine.ParseCard(s)
  if type(s) ~= "string" or #s ~= 2 then return nil end
  local r = RANKS:find(s:sub(1, 1):upper(), 1, true)
  local u = SUITS:find(s:sub(2, 2):lower(), 1, true)
  if not r or not u then return nil end
  return (u - 1) * 13 + (r - 1)
end

-- "AsKd" or "As Kd" -> {c1, c2}; nil if any card is invalid.
function Engine.ParseCards(s)
  local out = {}
  s = (s or ""):gsub("[%s,]", "")
  if #s % 2 ~= 0 then return nil end
  for i = 1, #s, 2 do
    local c = Engine.ParseCard(s:sub(i, i + 1))
    if not c then return nil end
    out[#out + 1] = c
  end
  return out
end

function Engine.CardsText(cards, sep)
  local t = {}
  for i, c in ipairs(cards or {}) do t[i] = Engine.CardText(c) end
  return concat(t, sep or "")
end

-- Fisher-Yates. rng(n) must return a uniform integer 1..n.
function Engine.Shuffle(rng)
  local d = {}
  for i = 1, 52 do d[i] = i - 1 end
  for i = 52, 2, -1 do
    local j = rng(i)
    d[i], d[j] = d[j], d[i]
  end
  return d
end

-------------------------------------------------------------------------------------------
-- Hand evaluation. Score = category * 15^5 + tiebreak ranks (base 15), higher is better.
-- Categories 0..8: high card, pair, two pair, trips, straight, flush, full house, quads,
-- straight flush. The wheel A-2-3-4-5 is a five-high straight.
-------------------------------------------------------------------------------------------
Engine.HIGH, Engine.PAIR, Engine.TWO_PAIR, Engine.TRIPS, Engine.STRAIGHT = 0, 1, 2, 3, 4
Engine.FLUSH, Engine.FULL_HOUSE, Engine.QUADS, Engine.STRAIGHT_FLUSH = 5, 6, 7, 8

local function pack(cat, k)
  local s = cat
  for i = 1, 5 do s = s * 15 + (k[i] or 0) end
  return s
end

-- Exactly five cards -> score, category.
function Engine.Eval5(cards)
  local ranks, counts, flush = {}, {}, true
  local s0 = floor(cards[1] / 13)
  for i = 1, 5 do
    local c = cards[i]
    local r = c % 13 + 2
    ranks[i] = r
    counts[r] = (counts[r] or 0) + 1
    if floor(c / 13) ~= s0 then flush = false end
  end
  sort(ranks, function(a, b) return a > b end)
  -- Straight: five distinct ranks spanning 4, or the wheel.
  local straightHigh
  local distinct = true
  for i = 2, 5 do if ranks[i] == ranks[i - 1] then distinct = false end end
  if distinct then
    if ranks[1] - ranks[5] == 4 then straightHigh = ranks[1]
    elseif ranks[1] == 14 and ranks[2] == 5 then straightHigh = 5 end
  end
  if straightHigh and flush then return pack(8, {straightHigh}), 8 end
  -- Groups sorted by count, then rank.
  local groups = {}
  for r, n in pairs(counts) do groups[#groups + 1] = {r = r, n = n} end
  sort(groups, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.r > b.r end)
  local k = {}
  for i, g in ipairs(groups) do k[i] = g.r end
  if groups[1].n == 4 then return pack(7, k), 7 end
  if groups[1].n == 3 and groups[2].n == 2 then return pack(6, k), 6 end
  if flush then return pack(5, ranks), 5 end
  if straightHigh then return pack(4, {straightHigh}), 4 end
  if groups[1].n == 3 then return pack(3, k), 3 end
  if groups[1].n == 2 and groups[2].n == 2 then return pack(2, k), 2 end
  if groups[1].n == 2 then return pack(1, k), 1 end
  return pack(0, ranks), 0
end

-- Best five of 5..7 cards -> score, category, best five cards.
function Engine.Evaluate(cards)
  local n = #cards
  assert(n >= 5 and n <= 7, "need 5 to 7 cards")
  local best, bestCat, bestHand = -1, nil, nil
  local h = {}
  for a = 1, n - 4 do for b = a + 1, n - 3 do for c = b + 1, n - 2 do for d = c + 1, n - 1 do for e = d + 1, n do
    h[1], h[2], h[3], h[4], h[5] = cards[a], cards[b], cards[c], cards[d], cards[e]
    local s, cat = Engine.Eval5(h)
    if s > best then best, bestCat, bestHand = s, cat, {h[1], h[2], h[3], h[4], h[5]} end
  end end end end end
  return best, bestCat, bestHand
end

-- Tiebreak ranks of a score (for display).
function Engine.ScoreRanks(score)
  local k = {}
  for i = 5, 1, -1 do k[i] = score % 15; score = floor(score / 15) end
  return score, k   -- category, ranks
end

-------------------------------------------------------------------------------------------
-- Table. Seats are a list in clockwise order:
--   {name, chips (stack behind), bet (this street), total (this hand), folded, allin,
--    inHand, acted, actedLevel, hole = {c1, c2} (dealer only), away}
-- Phases: "idle" (between hands), "preflop", "flop", "turn", "river".
-------------------------------------------------------------------------------------------
Engine.MAX_SEATS = 8

function Engine.NewTable(sb, bb)
  return {seats = {}, sb = sb or 10, bb = bb or 20, button = 0, phase = "idle", board = {},
    deck = {}, hand = 0, curBet = 0, minRaise = 0, toAct = nil, level = 0, results = nil}
end

function Engine.SeatOf(t, name)
  for i, s in ipairs(t.seats) do if s.name == name then return i, s end end
end

function Engine.AddPlayer(t, name, chips)
  if Engine.SeatOf(t, name) then return false, "seated" end
  if #t.seats >= Engine.MAX_SEATS then return false, "full" end
  t.seats[#t.seats + 1] = {name = name, chips = chips or 0, bet = 0, total = 0}
  return true
end

-- Remove a player. During a hand the seat stays until the hand is over (seat indexes, the
-- player to act and the blinds must not move): a player in the hand folds first - unless he is
-- all-in, then his chips are in the pot and he plays it out like at a real table; a player who
-- watches only gets the mark. Engine.Cleanup removes the marked seats between hands.
function Engine.RemovePlayer(t, name)
  local i, s = Engine.SeatOf(t, name)
  if not i then return false end
  if t.phase ~= "idle" then
    s.leaving = true
    if s.inHand and not s.folded and not s.allin then
      if t.toAct == i then Engine.Act(t, i, "fold")
      else
        s.folded = true   -- the player to act is still pending, only the end of the hand can follow
        if Engine.CountLive(t) <= 1 then Engine.Advance(t) end
      end
    end
    return true
  end
  table.remove(t.seats, i)
  if t.button >= i and t.button > 0 then t.button = t.button - 1 end
  return true
end

local function nextSeat(t, from, pred)
  local n = #t.seats
  for k = 1, n do
    local i = (from + k - 1) % n + 1
    if pred(t.seats[i], i) then return i end
  end
end

local function canPlay(s) return s.chips > 0 and not s.away and not s.leaving end
local function live(s) return s.inHand and not s.folded end              -- still in the pot
local function active(s) return s.inHand and not s.folded and not s.allin end -- can still bet

function Engine.CountLive(t)
  local n = 0
  for _, s in ipairs(t.seats) do if live(s) then n = n + 1 end end
  return n
end

function Engine.CanStart(t)
  if t.phase ~= "idle" then return false end
  local n = 0
  for _, s in ipairs(t.seats) do if canPlay(s) then n = n + 1 end end
  return n >= 2
end

local function commit(s, amount)
  amount = math.min(amount, s.chips)
  s.chips = s.chips - amount
  s.bet = s.bet + amount
  s.total = s.total + amount
  if s.chips == 0 then s.allin = true end
  return amount
end

-- Start a hand: move the button, post blinds, shuffle, deal two cards each.
function Engine.StartHand(t, rng)
  Engine.Cleanup(t)
  if not Engine.CanStart(t) then return false end
  for _, s in ipairs(t.seats) do
    s.bet, s.total, s.folded, s.allin, s.acted, s.actedAt, s.hole = 0, 0, false, false, false, nil, nil
    s.inHand = canPlay(s)
    s.shown, s.won, s.handName = nil, nil, nil
  end
  t.hand = t.hand + 1
  t.board, t.results, t.last, t.actions = {}, nil, nil, 0
  t.button = nextSeat(t, t.button > #t.seats and 0 or t.button, function(s) return s.inHand end)
  local players = 0
  for _, s in ipairs(t.seats) do if s.inHand then players = players + 1 end end
  local sbSeat, bbSeat
  if players == 2 then
    sbSeat = t.button   -- heads-up: the button posts the small blind and acts first preflop
  else
    sbSeat = nextSeat(t, t.button, function(s) return s.inHand end)
  end
  bbSeat = nextSeat(t, sbSeat, function(s) return s.inHand end)
  t.sbSeat, t.bbSeat = sbSeat, bbSeat
  commit(t.seats[sbSeat], t.sb)
  commit(t.seats[bbSeat], t.bb)
  t.curBet, t.minRaise, t.level = t.bb, t.bb, 1
  t.deck = Engine.Shuffle(rng)
  t.deckPos = 0
  local function draw() t.deckPos = t.deckPos + 1; return t.deck[t.deckPos] end
  for _ = 1, 2 do
    local i = sbSeat
    for _ = 1, players do
      local s = t.seats[i]
      s.hole = s.hole or {}
      s.hole[#s.hole + 1] = draw()
      i = nextSeat(t, i, function(x) return x.inHand end)
    end
  end
  t.phase = "preflop"
  t.toAct = bbSeat
  Engine.Advance(t)   -- first to act: left of the big blind   -- e.g. everyone all-in from the blinds
  return true
end

-- What may seat i do? -> {check, call (amount to add), minTo, maxTo, canRaise}
function Engine.Legal(t, i)
  local s = t.seats[i]
  if not s or t.toAct ~= i or not active(s) then return nil end
  local toCall = math.max(0, t.curBet - s.bet)
  local r = {check = toCall == 0, call = math.min(toCall, s.chips)}
  local maxTo = s.bet + s.chips
  -- Raise only if someone else can still respond, and - for a player who has acted on this
  -- street - only if the bet has gone up by at least a full raise since his action (one full
  -- raise, or several short all-ins that add up to one). A short all-in alone does not reopen.
  local others = 0
  for j, x in ipairs(t.seats) do if j ~= i and active(x) then others = others + 1 end end
  local reopened = not s.acted or t.curBet - (s.actedAt or 0) >= t.minRaise
  r.canRaise = reopened and maxTo > t.curBet and others > 0
  r.minTo = math.min(t.curBet + math.max(t.minRaise, t.bb), maxTo)
  r.maxTo = maxTo
  return r
end

local function streetDone(t)
  for _, s in ipairs(t.seats) do
    if active(s) and (not s.acted or s.bet < t.curBet) then return false end
  end
  return true
end

-- Return the part of the highest bet nobody could match (uncalled bet).
local function refundUncalled(t)
  local top, topI, second = -1, nil, 0
  for i, s in ipairs(t.seats) do
    if s.inHand then
      if s.bet > top then second = math.max(second, top); top, topI = s.bet, i
      elseif s.bet > second then second = s.bet end
    end
  end
  if topI and top > second and live(t.seats[topI]) then   -- a folded bet stays in the pot
    local s = t.seats[topI]
    local back = top - second
    s.bet, s.total, s.chips = s.bet - back, s.total - back, s.chips + back
    if s.chips > 0 then s.allin = false end
  end
end

-- Side pots from the contributions: list of {amount, eligible = {seat indexes}}.
function Engine.Pots(t)
  local levels, seen = {}, {}
  for _, s in ipairs(t.seats) do
    if live(s) and s.total > 0 and not seen[s.total] then seen[s.total] = true; levels[#levels + 1] = s.total end
  end
  sort(levels)
  local pots, prev = {}, 0
  for li, lv in ipairs(levels) do
    local amount, elig = 0, {}
    local cap = lv
    if li == #levels then cap = math.huge end   -- dead money above the last level goes here
    for i, s in ipairs(t.seats) do
      amount = amount + math.max(0, math.min(s.total, cap) - prev)
      if live(s) and s.total >= lv then elig[#elig + 1] = i end
    end
    if amount > 0 then pots[#pots + 1] = {amount = amount, eligible = elig} end
    prev = lv
  end
  if #levels == 0 then
    local amount = 0
    for _, s in ipairs(t.seats) do amount = amount + s.total end
    if amount > 0 then pots[1] = {amount = amount, eligible = {}} end
  end
  return pots
end

function Engine.PotTotal(t)
  local n = 0
  for _, s in ipairs(t.seats) do n = n + s.total end
  return n
end

-- Split a pot between winners; odd chips go to the first winner clockwise from the button.
local function award(t, amount, winners)
  sort(winners, function(a, b)
    local n = #t.seats
    return (a - t.button - 1) % n < (b - t.button - 1) % n
  end)
  local share = floor(amount / #winners)
  local odd = amount - share * #winners
  local paid = {}
  for k, i in ipairs(winners) do
    local x = share + (k <= odd and 1 or 0)
    t.seats[i].chips = t.seats[i].chips + x
    t.seats[i].won = (t.seats[i].won or 0) + x
    paid[k] = {seat = i, amount = x}
  end
  return paid
end

local function finish(t, showdown)
  refundUncalled(t)
  local results = {}
  if not showdown then
    local winner
    for i, s in ipairs(t.seats) do if live(s) then winner = i end end
    local amount = Engine.PotTotal(t)
    results[1] = {amount = amount, winners = award(t, amount, {winner}), noShow = true}
  else
    local scores = {}
    for i, s in ipairs(t.seats) do
      if live(s) then
        local all = {s.hole[1], s.hole[2]}
        for _, c in ipairs(t.board) do all[#all + 1] = c end
        local score, cat, best = Engine.Evaluate(all)
        scores[i] = score
        s.shown, s.category, s.best = true, cat, best
      end
    end
    for _, pot in ipairs(Engine.Pots(t)) do
      local top, winners = -1, {}
      for _, i in ipairs(pot.eligible) do
        if scores[i] > top then top, winners = scores[i], {i}
        elseif scores[i] == top then winners[#winners + 1] = i end
      end
      if #winners > 0 then
        results[#results + 1] = {amount = pot.amount, winners = award(t, pot.amount, winners),
          category = floor(top / 759375)}
      end
    end
  end
  for _, s in ipairs(t.seats) do s.bet = 0 end
  t.results = results
  t.phase = "idle"
  t.toAct = nil
  return results
end

-- Between hands: remove the seats of players who left during the hand. Seat indexes in
-- t.results are only valid before this.
function Engine.Cleanup(t)
  if t.phase ~= "idle" then return false end
  local changed = false
  for i = #t.seats, 1, -1 do
    if t.seats[i].leaving then
      table.remove(t.seats, i)
      if t.button >= i and t.button > 0 then t.button = t.button - 1 end
      changed = true
    end
  end
  return changed
end

local function dealStreet(t)
  local function draw() t.deckPos = t.deckPos + 1; return t.deck[t.deckPos] end
  draw() -- burn
  local n = (#t.board == 0) and 3 or 1
  for _ = 1, n do t.board[#t.board + 1] = draw() end
  t.phase = (#t.board == 3 and "flop") or (#t.board == 4 and "turn") or "river"
end

-- Move the game forward after an action: next player, next street, or the end of the hand.
function Engine.Advance(t)
  if t.phase == "idle" then return end
  if Engine.CountLive(t) <= 1 then return finish(t, false) end
  if not streetDone(t) then
    t.toAct = nextSeat(t, t.toAct or t.button, function(s) return active(s) and (not s.acted or s.bet < t.curBet) end)
    return
  end
  refundUncalled(t)
  -- Next street. If at most one player can still bet, run out the board.
  local bettors = 0
  for _, s in ipairs(t.seats) do if active(s) then bettors = bettors + 1 end end
  if #t.board == 5 then return finish(t, true) end
  for _, s in ipairs(t.seats) do s.bet, s.acted, s.actedAt = 0, false, nil end
  t.curBet, t.minRaise, t.level = 0, t.bb, 0
  if bettors <= 1 then
    while #t.board < 5 do dealStreet(t) end
    return finish(t, true)
  end
  dealStreet(t)
  t.toAct = nextSeat(t, t.button, active)
end

-- action: "fold", "check", "call", "raise" (amount = total bet to raise to; also a bet),
-- "allin". Returns true or false, error.
function Engine.Act(t, i, action, amount)
  local L = Engine.Legal(t, i)
  if not L then return false, "not_your_turn" end
  local s = t.seats[i]
  if action == "allin" then
    if s.bet + s.chips <= t.curBet or not L.canRaise then action = "call"
    else action, amount = "raise", s.bet + s.chips end
  end
  if action == "fold" then
    s.folded = true
  elseif action == "check" then
    if not L.check then return false, "cannot_check" end
  elseif action == "call" then
    if L.check then action = "check" else commit(s, L.call) end
  elseif action == "raise" then
    amount = floor(tonumber(amount) or 0)
    if not L.canRaise then return false, "cannot_raise" end
    if amount > L.maxTo then amount = L.maxTo end
    local allin = amount == L.maxTo
    if amount < L.minTo and not allin then return false, "too_small" end
    if amount <= t.curBet then return false, "too_small" end
    local raise = amount - t.curBet
    commit(s, amount - s.bet)
    if raise >= t.minRaise then
      t.minRaise = raise
      t.level = t.level + 1   -- full raise: everyone else may act (and raise) again
    end
    t.curBet = amount
  else
    return false, "bad_action"
  end
  s.acted, s.actedAt = true, t.curBet
  t.actions = (t.actions or 0) + 1   -- numbers the decisions of a hand (stale requests are refused)
  t.last = {seat = i, action = action, amount = (action == "raise") and amount or (action == "call" and s.bet or nil)}
  Engine.Advance(t)
  return true
end

-- The player to act did not act in time or is gone: check if that is free, else fold.
function Engine.ForceFold(t, i)
  if t.phase == "idle" or t.toAct ~= i then return false end
  local L = Engine.Legal(t, i)
  return Engine.Act(t, i, (L and L.check) and "check" or "fold")
end

-------------------------------------------------------------------------------------------
-- Public snapshot (no hole cards) for the wire. Status: a active, f folded, A all-in,
-- o out of this hand, w away, x left the table (the seat goes after the hand).
-------------------------------------------------------------------------------------------
local PHASES = {idle = "i", preflop = "p", flop = "f", turn = "t", river = "r"}
local PHASE_OF = {i = "idle", p = "preflop", f = "flop", t = "turn", r = "river"}

function Engine.SeatStatus(s)
  if s.leaving then return "x" end
  if s.inHand and s.folded then return "f" end
  if s.inHand and s.allin then return "A" end
  if s.inHand then return "a" end
  if s.away then return "w" end
  return "o"
end

function Engine.Snapshot(t)
  local seats = {}
  for i, s in ipairs(t.seats) do seats[i] = s.chips .. "." .. s.bet .. "." .. Engine.SeatStatus(s) .. "." .. s.total end
  local L = t.toAct and Engine.Legal(t, t.toAct)
  return concat({t.hand, PHASES[t.phase] or "i", t.button, t.toAct or 0, t.curBet,
    L and L.canRaise and L.minTo or 0, Engine.CardsText(t.board), t.sb, t.bb, concat(seats, ",")}, " ")
end

function Engine.ParseSnapshot(str)
  local f = {}
  for w in (str or ""):gmatch("%S+") do f[#f + 1] = w end
  -- The board may be empty: then there are 9 fields.
  if #f == 9 then table.insert(f, 7, "") end
  if #f ~= 10 then return nil end
  local snap = {hand = tonumber(f[1]), phase = PHASE_OF[f[2]], button = tonumber(f[3]), toAct = tonumber(f[4]),
    curBet = tonumber(f[5]), minTo = tonumber(f[6]), board = Engine.ParseCards(f[7]), sb = tonumber(f[8]),
    bb = tonumber(f[9]), seats = {}}
  if not snap.hand or not snap.phase or not snap.board then return nil end
  if snap.toAct == 0 then snap.toAct = nil end
  for part in f[10]:gmatch("[^,]+") do
    local c, b, st, tot = part:match("^(%d+)%.(%d+)%.(%a)%.(%d+)$")
    if not c then return nil end
    snap.seats[#snap.seats + 1] = {chips = tonumber(c), bet = tonumber(b), status = st, total = tonumber(tot)}
  end
  return snap
end

Engine.CATEGORY_KEYS = {"HIGH", "PAIR", "TWO_PAIR", "TRIPS", "STRAIGHT", "FLUSH", "FULL_HOUSE", "QUADS", "STRAIGHT_FLUSH"}

return Engine
