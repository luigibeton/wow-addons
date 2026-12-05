-- Tavern Hold'em practice opponent (0.4.0): a heads-up AI that plays solid, honest poker. It
-- knows only its own two cards, the board and the public bets - never the player's cards or the
-- deck. Pure Lua without WoW API (runs in the tests as well as in the client).
--   * starting hands: Chen formula (a simple points table) -> preflop strength
--   * equity: Monte-Carlo against a random hand, in small steps (AI.NewEquity / AI.Step), so the
--     client spreads the work over its think time and no frame stutters
--   * decision: pot odds, value bets sized by strength, occasional bluffs and semi-bluffs
--   * three levels: easy (loose, noisy, rarely raises), medium, hard (tighter, better sizing)
local _, ns = ...
ns = ns or {}
local Engine = ns.Engine
local AI = {}
ns.AI = AI

local floor, max, min = math.floor, math.max, math.min

AI.LEVELS = {"easy", "medium", "hard"}
AI.SAMPLES = {easy = 80, medium = 200, hard = 400}   -- Monte-Carlo samples per decision (cap)

-------------------------------------------------------------------------------------------
-- Fast evaluation of the best five of 5..7 cards. Same score as Engine.Evaluate (tested), but
-- without trying all 21 five-card combinations.
-------------------------------------------------------------------------------------------
local function pack(cat, a, b, c, d, e)
  return ((((cat * 15 + (a or 0)) * 15 + (b or 0)) * 15 + (c or 0)) * 15 + (d or 0)) * 15 + (e or 0)
end

local function straightHigh(has)   -- has[r] for r = 2..14
  for hi = 14, 6, -1 do
    if has[hi] and has[hi - 1] and has[hi - 2] and has[hi - 3] and has[hi - 4] then return hi end
  end
  if has[14] and has[2] and has[3] and has[4] and has[5] then return 5 end
end

function AI.Score(cards, n)
  n = n or #cards
  local cnt, suitCnt, has = {}, {0, 0, 0, 0}, {}
  for r = 2, 14 do cnt[r] = 0 end
  for i = 1, n do
    local c = cards[i]
    local r, s = c % 13 + 2, floor(c / 13) + 1
    cnt[r] = cnt[r] + 1
    suitCnt[s] = suitCnt[s] + 1
    has[r] = true
  end
  -- flush / straight flush
  for s = 1, 4 do
    if suitCnt[s] >= 5 then
      local fh, fr = {}, {}
      for i = 1, n do
        local c = cards[i]
        if floor(c / 13) + 1 == s then fh[c % 13 + 2] = true end
      end
      local sh = straightHigh(fh)
      if sh then return pack(8, sh) end
      for r = 14, 2, -1 do if fh[r] then fr[#fr + 1] = r end end
      -- a flush beats everything below except quads and full house: check those first
      local quads, trips, pairs = nil, {}, {}
      for r = 14, 2, -1 do
        if cnt[r] == 4 then quads = quads or r elseif cnt[r] == 3 then trips[#trips + 1] = r elseif cnt[r] == 2 then pairs[#pairs + 1] = r end
      end
      if quads then
        local k = 0
        for r = 14, 2, -1 do if r ~= quads and cnt[r] > 0 then k = r; break end end
        return pack(7, quads, k)
      end
      if trips[1] and (trips[2] or pairs[1]) then
        return pack(6, trips[1], max(trips[2] or 0, pairs[1] or 0))
      end
      return pack(5, fr[1], fr[2], fr[3], fr[4], fr[5])
    end
  end
  local quads, trips, pairs = nil, {}, {}
  for r = 14, 2, -1 do
    if cnt[r] == 4 then quads = quads or r elseif cnt[r] == 3 then trips[#trips + 1] = r elseif cnt[r] == 2 then pairs[#pairs + 1] = r end
  end
  if quads then
    local k = 0
    for r = 14, 2, -1 do if r ~= quads and cnt[r] > 0 then k = r; break end end
    return pack(7, quads, k)
  end
  if trips[1] and (trips[2] or pairs[1]) then return pack(6, trips[1], max(trips[2] or 0, pairs[1] or 0)) end
  local sh = straightHigh(has)
  if sh then return pack(4, sh) end
  local function kickers(skip1, skip2, k)
    local out = {}
    for r = 14, 2, -1 do
      if cnt[r] > 0 and r ~= skip1 and r ~= skip2 then out[#out + 1] = r; if #out == k then break end end
    end
    return out
  end
  if trips[1] then
    local k = kickers(trips[1], nil, 2)
    return pack(3, trips[1], k[1], k[2])
  end
  if pairs[2] then
    local k = kickers(pairs[1], pairs[2], 1)
    return pack(2, pairs[1], pairs[2], k[1])
  end
  if pairs[1] then
    local k = kickers(pairs[1], nil, 3)
    return pack(1, pairs[1], k[1], k[2], k[3])
  end
  local k = kickers(nil, nil, 5)
  return pack(0, k[1], k[2], k[3], k[4], k[5])
end

-------------------------------------------------------------------------------------------
-- Preflop: Chen formula (Bill Chen's points for a starting hand), -1.5 .. 20.
-------------------------------------------------------------------------------------------
local CHEN_HIGH = {[14] = 10, [13] = 8, [12] = 7, [11] = 6}
function AI.Chen(c1, c2)
  local r1, r2 = c1 % 13 + 2, c2 % 13 + 2
  if r2 > r1 then r1, r2 = r2, r1 end
  local pts = CHEN_HIGH[r1] or r1 / 2
  if r1 == r2 then pts = max(5, pts * 2) end
  if floor(c1 / 13) == floor(c2 / 13) then pts = pts + 2 end
  local gap = r1 - r2 - 1
  if r1 ~= r2 then
    if gap == 1 then pts = pts - 1 elseif gap == 2 then pts = pts - 2 elseif gap == 3 then pts = pts - 4 elseif gap >= 4 then pts = pts - 5 end
    if gap <= 1 and r1 < 12 then pts = pts + 1 end
  end
  return pts
end

-------------------------------------------------------------------------------------------
-- Equity: share of the pot I win against one random hand, by sampling the unknown cards.
-------------------------------------------------------------------------------------------
-- hole, board: my two cards and the board (0..5 cards). rng(n) -> 1..n. range: nil (any hand) or
-- a function(opp1, opp2, board) -> true for hands the opponent may hold (see AI.Range).
function AI.NewEquity(hole, board, rng, range)
  local known = {}
  for _, c in ipairs(hole) do known[c] = true end
  for _, c in ipairs(board) do known[c] = true end
  local rest = {}
  for c = 0, 51 do if not known[c] then rest[#rest + 1] = c end end
  return {hole = hole, board = board, rest = rest, rng = rng, wins = 0, n = 0,
    mine = {}, theirs = {}, range = range}
end

function AI.Step(eq, samples)
  local rest, rng, nb = eq.rest, eq.rng, #eq.board
  local need = 2 + (5 - nb)
  local mine, theirs = eq.mine, eq.theirs
  for _ = 1, samples do
    -- partial Fisher-Yates on the rest: the first `need` cards are the draw
    local m = #rest
    for try = 1, 12 do   -- a hand from the opponent's range (a few tries, then any)
      for i = 1, need do
        local j = i - 1 + rng(m - i + 1)
        rest[i], rest[j] = rest[j], rest[i]
      end
      if not eq.range or try == 12 or eq.range(rest[1], rest[2], eq.board) then break end
    end
    mine[1], mine[2] = eq.hole[1], eq.hole[2]
    theirs[1], theirs[2] = rest[1], rest[2]
    local k = 2
    for i = 1, nb do k = k + 1; mine[k] = eq.board[i]; theirs[k] = eq.board[i] end
    for i = 3, need do k = k + 1; mine[k] = rest[i]; theirs[k] = rest[i] end
    local a, b = AI.Score(mine, 7), AI.Score(theirs, 7)
    if a > b then eq.wins = eq.wins + 1 elseif a == b then eq.wins = eq.wins + 0.5 end
    eq.n = eq.n + 1
  end
  return eq.n > 0 and eq.wins / eq.n or 0.5
end

function AI.Equity(hole, board, samples, rng)
  local eq = AI.NewEquity(hole, board, rng)
  return AI.Step(eq, samples)
end

-- The hands an opponent plausibly holds after what he did (public bets only). Easy: any hand.
-- Preflop raise: enough Chen points (more for bigger raises). After the flop, facing a bet of a
-- third of the pot or more: a made hand (a pair or better), some bluffs and draws allowed.
local made = {}
function AI.Range(view, level)
  if level == "easy" then return nil end
  local strict = level == "hard" and 0.8 or 0.6
  if view.street == "preflop" then
    local raise = view.curBet / view.bb
    if raise <= 1 then return nil end
    local need = (3 + math.min(6, raise * 0.6)) * strict
    return function(a, b) return AI.Chen(a, b) >= need end
  end
  local toCall, pot = view.toCall, view.pot
  if toCall <= 0 or toCall < pot * 0.33 then return nil end
  local bluffs = level == "hard" and 0.28 or 0.35
  local count = 0
  return function(a, b, board)
    count = count + 1
    made[1], made[2] = a, b
    for i = 1, #board do made[i + 2] = board[i] end
    if AI.Score(made, #board + 2) >= 759375 then return true end   -- category >= 1: a pair or better
    return (count * 0.618) % 1 < bluffs                              -- deterministic share of bluffs/draws
  end
end

-------------------------------------------------------------------------------------------
-- Decision. view (public info + my cards only):
--   hole, board, pot (all chips put in this hand, incl. this street), toCall, check (bool),
--   canRaise, minTo, maxTo, bb, curBet, myBet, myStack, oppStack, street ("preflop" ..)
-- equity: from AI.Step (0..1). rnd(): uniform 0..1. Returns action, amount (raise to).
-------------------------------------------------------------------------------------------
local function clampTo(v, view) return max(view.minTo, min(view.maxTo, floor(v + 0.5))) end

function AI.Decide(view, level, equity, rnd)
  level = level or "medium"
  local e = equity
  if view.street == "preflop" then
    -- blend in the starting-hand table: Chen 0..20 -> about 0.3..0.85 heads-up
    local chen = AI.Chen(view.hole[1], view.hole[2])
    local pre = 0.30 + max(-1.5, min(20, chen)) * 0.0275
    e = 0.5 * e + 0.5 * pre
  end
  if level == "easy" then e = max(0, min(1, e + (rnd() - 0.5) * 0.3)) end
  local pot = view.pot
  local toCall = view.toCall
  local odds = toCall > 0 and toCall / (pot + toCall) or 0
  local raiseOk = view.canRaise
  local function raiseTo(frac)   -- bet/raise by frac of the pot (after calling)
    return clampTo(view.curBet + toCall + (pot + toCall) * frac, view)
  end
  local function passive()
    if view.check then return "check" end
    return "fold"
  end
  local r = rnd()
  if level == "easy" then
    if raiseOk and e > 0.78 and r < 0.6 then return "raise", raiseTo(0.6) end
    if view.check then return "check" end
    if e + 0.12 >= odds or r < 0.25 then return "call" end
    return "fold"
  end
  local hard = level == "hard"
  local valueAt = hard and 0.62 or 0.66
  local spr = view.myStack / max(1, pot)
  -- strong: value bet / raise; very strong with a short stack behind: all-in
  if raiseOk and e >= valueAt then
    if hard and e > 0.85 and spr < 2.5 then return "raise", view.maxTo end
    local frac = hard and (0.45 + (e - valueAt) * 1.6) or 0.6
    if r < (hard and 0.9 or 0.75) then return "raise", raiseTo(frac) end
  end
  -- bluffs: nobody bet (checked to me), weak hand; semi-bluffs with drawing equity on flop/turn
  if raiseOk and view.check then
    local bluff = hard and 0.08 or 0.06
    if view.street == "river" and e < 0.3 and r < bluff then return "raise", raiseTo(0.65) end
    if (view.street == "flop" or view.street == "turn") and e > 0.36 and e < 0.55 and r < (hard and 0.2 or 0.15) then
      return "raise", raiseTo(0.55)
    end
  end
  if view.check then return "check" end
  -- facing a bet: call with the right odds (a little extra preflop for the hand to come)
  local margin = view.street == "preflop" and (hard and 0.04 or 0.06) or (hard and 0.0 or 0.02)
  if e + margin >= odds then
    -- a re-raise with the best hands
    if raiseOk and hard and e > 0.75 and r < 0.5 then return "raise", raiseTo(0.8) end
    return "call"
  end
  return passive()
end

-- The view of seat i at an engine table, built only from what the AI may know.
function AI.View(t, i)
  local E = Engine or ns.Engine
  local s = t.seats[i]
  local L = E.Legal(t, i)
  if not L then return nil end
  local pot, opp = 0, 0
  for j, x in ipairs(t.seats) do
    pot = pot + x.total
    if j ~= i and x.inHand and not x.folded then opp = max(opp, x.chips) end
  end
  local board = {}
  for k, c in ipairs(t.board) do board[k] = c end
  return {hole = {s.hole[1], s.hole[2]}, board = board,
    pot = pot, toCall = L.call, check = L.check, canRaise = L.canRaise, minTo = L.minTo,
    maxTo = L.maxTo, bb = t.bb, curBet = t.curBet, myBet = s.bet, myStack = s.chips, oppStack = opp,
    street = t.phase}
end

return AI
