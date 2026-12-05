-- Engine tests: hand evaluation (all categories, kickers, wheel, split), betting rounds,
-- minimum raise, all-in with side pots, showdown. Run from the TavernHoldem folder:
--   luajit tests/test_engine.lua   (or lua 5.1+)
local E = dofile("Engine.lua")

local passed, failed = 0, 0
local function check(name, cond, extra)
  if cond then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. (extra and (": " .. tostring(extra)) or "")) end
end
local function C(s) local t = E.ParseCards(s); assert(t, "bad cards " .. s); return t end
local function ev(s) local score, cat, best = E.Evaluate(C(s)); return score, cat, best end
local function beats(a, b) return (ev(a)) > (ev(b)) end
local function ties(a, b) return (ev(a)) == (ev(b)) end

-------------------------------------------------------------------------------------------
-- Cards
-------------------------------------------------------------------------------------------
check("card roundtrip", E.CardText(E.ParseCard("As")) == "As" and E.CardText(E.ParseCard("2c")) == "2c")
for c = 0, 51 do check("card text " .. c, E.ParseCard(E.CardText(c)) == c) end
check("parse invalid", E.ParseCard("1s") == nil and E.ParseCard("Ax") == nil and E.ParseCards("AsK") == nil)
check("parse with spaces", #E.ParseCards("As Kd, 2c") == 3)

do -- shuffle is a permutation
  math.randomseed(7)
  local d = E.Shuffle(function(n) return math.random(n) end)
  local seen, n = {}, 0
  for _, c in ipairs(d) do if not seen[c] then seen[c] = true; n = n + 1 end end
  check("shuffle permutation", #d == 52 and n == 52)
  -- uniformity smoke test: position of the ace of spades over many shuffles
  local counts = {}
  for _ = 1, 52000 do
    local x = E.Shuffle(function(k) return math.random(k) end)
    for i, c in ipairs(x) do if c == 12 then counts[i] = (counts[i] or 0) + 1 end end
  end
  local ok = true
  for i = 1, 52 do if not counts[i] or counts[i] < 800 or counts[i] > 1200 then ok = false end end
  check("shuffle roughly uniform", ok)
end

-------------------------------------------------------------------------------------------
-- Categories
-------------------------------------------------------------------------------------------
local cats = {
  {"AsKsQsJsTs", 8, "royal flush"}, {"9h8h7h6h5h", 8, "straight flush"}, {"5d4d3d2dAd", 8, "steel wheel"},
  {"9s9h9d9cKs", 7, "quads"}, {"QsQhQd3c3s", 6, "full house"}, {"Ks9s7s4s2s", 5, "flush"},
  {"9s8h7d6c5s", 4, "straight"}, {"As2h3d4c5s", 4, "wheel"}, {"AsKhQdJcTs", 4, "broadway"},
  {"7s7h7dKc2s", 3, "trips"}, {"JsJh4d4cAs", 2, "two pair"}, {"TsTh8d5c2s", 1, "pair"},
  {"AsJh8d5c2s", 0, "high card"},
}
for _, c in ipairs(cats) do
  local _, cat = ev(c[1])
  check("category " .. c[3], cat == c[2], cat)
end
-- Each category beats the one below.
for i = 1, #cats - 1 do
  local a, b = cats[i], cats[i + 1]
  if a[2] > b[2] then check("order " .. a[3] .. " > " .. b[3], beats(a[1], b[1])) end
end
check("not a straight: K-A-2-3-4", select(2, ev("Ks As 2d 3c 4h")) == 0)
check("not a straight: wraparound Q-K-A-2-3", select(2, ev("Qs Kd As 2c 3h")) == 0)

-------------------------------------------------------------------------------------------
-- Kickers and ties
-------------------------------------------------------------------------------------------
check("wheel loses to six-high straight", beats("6s5h4d3c2s", "As2h3d4c5s"))
check("straight flush wheel loses to 6-high SF", beats("6d5d4d3d2d", "5d4d3d2dAd"))
check("broadway beats king-high straight", beats("AsKhQdJcTs", "KsQhJdTc9s"))
check("pair kicker", beats("TsTh Ad 5c 2s", "TcTd Kd 5h 2h"))
check("pair third kicker", beats("TsTh Ad 9c 3s", "TcTd Ah 9h 2h"))
check("higher pair beats kickers", beats("JsJh 2d 3c 4s", "TcTd Ad Kh Qh"))
check("two pair: top pair", beats("KsKh 2d 2c 3s", "QsQh Jd Jc As"))
check("two pair: second pair", beats("KsKh 5d 5c 3s", "KdKc 4d 4c As"))
check("two pair: kicker", beats("KsKh 5d 5c As", "KdKc 5h 5s Qs"))
check("trips kicker", beats("7s7h7d Ac 2s", "7c7h7d Kc Qs"))
check("full house: trips first", beats("3s3h3d 2c 2s", "2h2d2c As Ah"))
check("full house: pair second", beats("QsQhQd 9c 9s", "QsQhQc 8c 8s"))
check("quads kicker", beats("9s9h9d9c Ks", "9s9h9d9c Qs"))
check("flush: all five cards count", beats("Ks9s7s4s3s", "Kh9h7h4h2h"))
check("flush: first difference", beats("AsQs7s4s2s", "AhJh9h8h6h"))
check("high card: fifth kicker", beats("AsJh8d5c3s", "AhJd8c5s2h"))
check("equal straights tie", ties("9s8h7d6c5s", "9h8d7c6s5h"))
check("equal flushes in different suits tie", ties("Ks9s7s4s2s", "Kh9h7h4h2h"))

-- Best five of seven
do
  local score, cat, best = ev("As Ks Qs Js Ts 9s 8s")
  check("7 cards: royal flush", cat == 8 and E.ScoreRanks(score) == 8)
  local _, cat2 = ev("2h 2d 2c 2s Ah Kd 3c")
  check("7 cards: quads", cat2 == 7)
  local _, cat3 = ev("Ah Kh 7h 7d 7c 2h 9h")
  check("7 cards: flush beats trips on the same board", cat3 == 5)
  local _, cat4 = ev("As 2d 3c 4h 5s 9d Kd")
  check("7 cards: wheel found", cat4 == 4)
  local s6, cat5 = ev("As 2d 3c 4h 5s 6d Kd")
  check("7 cards: six-high straight preferred over wheel", cat5 == 4 and select(2, E.ScoreRanks(s6))[1] == 6)
  local _, cat6 = ev("Ks Kd Kh Qs Qd Qh 2c")
  check("7 cards: two trips = full house", cat6 == 6)
  check("7 cards: kings full of queens", beats("Ks Kd Kh Qs Qd Qh 2c", "Ks Kd Kh Js Jd Jh Ac"))
  local _, cat7 = ev("As Ad Ks Kd Qs Qd 2c")
  check("7 cards: three pairs = two pair", cat7 == 2)
  check("7 cards: three pairs, best kicker from the third pair", ties("As Ad Ks Kd Qs Qd 2c", "Ac Ah Kc Kh Qh 3d 4d"))
  check("board plays: split", ties("2c 3d  Ah Kh Qh Jh Th", "4c 5d  Ah Kh Qh Jh Th"))
  check("kicker on the board decides", beats("Ac 2d  Ks Kh 9c 7d 4s", "Qc 3d  Ks Kh 9c 7d 4s"))
  check("kicker counterfeited by the board: split", ties("4c 2d  Ks Kh Qc Jd 9s", "5c 3d  Ks Kh Qc Jd 9s"))
  check("board straight plays for both: split", ties("2c 2d  9s 8h 7c 6d 5s", "Ac Kd  9s 8h 7c 6d 5s")
    and select(2, ev("2c 2d 9s 8h 7c 6d 5s")) == 4)
  check("same two pair on board, kicker plays", beats("Ac 2d  Ks Kh Qc Qd 3s", "Jc 2h  Ks Kh Qc Qd 3s"))
  check("same two pair on board, kicker on board: split", ties("4c 2d  Ks Kh Qc Qd As", "5c 3h  Ks Kh Qc Qd As"))
end

-------------------------------------------------------------------------------------------
-- Betting
-------------------------------------------------------------------------------------------
-- A deck order for tests: rng that produces the identity shuffle (j = i), so the deck is
-- 0..51 in order: draw 1 = card 0 (2s), etc. stackDeck builds an rng that yields a given
-- deck order instead.
local function stackDeck(cards)
  -- Fisher-Yates from i=52..2 swaps d[i] with d[j]. We want final order = cards (+ the rest).
  local want = {}
  local used = {}
  for i, c in ipairs(cards) do want[i] = c; used[c] = true end
  for c = 0, 51 do if not used[c] then want[#want + 1] = c end end
  -- Simulate: choose j so that d[i] becomes want[i] going down from 52.
  local d = {}
  for i = 1, 52 do d[i] = i - 1 end
  local js = {}
  for i = 52, 2, -1 do
    local j
    for k = 1, i do if d[k] == want[i] then j = k end end
    js[#js + 1] = j
    d[i], d[j] = d[j], d[i]
  end
  local n = 0
  return function() n = n + 1; return js[n] end
end

local function seats(t, list)
  for _, p in ipairs(list) do E.AddPlayer(t, p[1], p[2]) end
end
local function chips(t) local r = {} for _, s in ipairs(t.seats) do r[#r + 1] = s.chips end return table.concat(r, ",") end
local function act(t, name, a, amt)
  local i = E.SeatOf(t, name)
  local ok, err = E.Act(t, i, a, amt)
  if not ok then print("  act failed", name, a, amt, err) end
  return ok
end
local function toActName(t) return t.toAct and t.seats[t.toAct].name end

do -- three players, button / blinds / order, fold to the big blind
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 1000}, {"C", 1000}})
  check("start", E.StartHand(t, function(n) return n end))
  check("button A", t.button == 1 and t.sbSeat == 2 and t.bbSeat == 3)
  check("blinds posted", t.seats[2].bet == 10 and t.seats[3].bet == 20 and t.seats[2].chips == 990)
  check("UTG (button with 3) acts first", toActName(t) == "A")
  check("two cards each", #t.seats[1].hole == 2 and #t.seats[3].hole == 2)
  local L = E.Legal(t, 1)
  check("legal UTG", L.call == 20 and not L.check and L.minTo == 40 and L.maxTo == 1000 and L.canRaise)
  check("not B's turn", E.Act(t, 2, "call") == false)
  act(t, "A", "fold"); act(t, "B", "fold")
  check("BB wins blinds", t.phase == "idle" and chips(t) == "1000,990,1010")
  check("result no showdown", t.results[1].noShow and t.results[1].amount == 20)
  -- next hand: button moves to B
  E.StartHand(t, function(n) return n end)
  check("button moves", t.button == 2 and t.sbSeat == 3 and t.bbSeat == 1)
end

do -- heads-up: button posts SB and acts first preflop, last postflop
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 500}, {"B", 500}})
  E.StartHand(t, function(n) return n end)
  check("HU button is SB", t.button == 1 and t.sbSeat == 1 and t.bbSeat == 2)
  check("HU SB acts first preflop", toActName(t) == "A")
  act(t, "A", "call")
  check("HU BB option", toActName(t) == "B" and E.Legal(t, 2).check and E.Legal(t, 2).canRaise)
  act(t, "B", "check")
  check("HU flop dealt", t.phase == "flop" and #t.board == 3)
  check("HU BB acts first postflop", toActName(t) == "B")
end

do -- minimum raise and re-raise sizes
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 1000}, {"C", 1000}})
  E.StartHand(t, function(n) return n end)
  check("raise below min rejected", select(2, E.Act(t, 1, "raise", 30)) == "too_small")
  act(t, "A", "raise", 60)            -- raise by 40
  local L = E.Legal(t, 2)
  check("min re-raise = 60 + 40", L.minTo == 100 and L.call == 50)
  act(t, "B", "raise", 200)           -- raise by 140
  check("min re-raise follows the last raise", E.Legal(t, 3).minTo == 340)
  act(t, "C", "call")
  act(t, "A", "call")
  check("preflop over, pot 600", t.phase == "flop" and E.PotTotal(t) == 600)
  check("postflop first: left of button", toActName(t) == "B")
  check("min bet = big blind", E.Legal(t, 2).minTo == 20 and E.Legal(t, 2).check)
  act(t, "B", "check"); act(t, "C", "raise", 50); act(t, "A", "call")
  check("checker can raise after a bet", E.Legal(t, 2).canRaise and E.Legal(t, 2).minTo == 100)
  act(t, "B", "call")
  check("turn", t.phase == "turn" and #t.board == 4)
  act(t, "B", "check"); act(t, "C", "check"); act(t, "A", "check")
  check("river", t.phase == "river" and #t.board == 5)
  act(t, "B", "check"); act(t, "C", "check"); act(t, "A", "check")
  check("showdown done", t.phase == "idle" and t.results and #t.results >= 1)
  local sum = 0
  for _, s in ipairs(t.seats) do sum = sum + s.chips end
  check("chips conserved", sum == 3000, sum)
end

do -- incomplete all-in raise does not reopen betting
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 130}, {"C", 1000}})
  E.StartHand(t, function(n) return n end)  -- A button/UTG, B SB, C BB
  act(t, "A", "raise", 100)                  -- raise by 80
  act(t, "B", "allin")                       -- to 130: raise by 30 < 80, incomplete
  check("incomplete all-in sets current bet", t.curBet == 130 and t.seats[2].allin)
  local LC = E.Legal(t, 3)
  check("BB not yet acted may raise", LC.canRaise and LC.minTo == 210)
  act(t, "C", "call")
  local LA = E.Legal(t, 1)
  check("A must act again but cannot re-raise", toActName(t) == "A" and LA.call == 30 and not LA.canRaise)
  check("A raise rejected", select(2, E.Act(t, 1, "raise", 400)) == "cannot_raise")
  act(t, "A", "call")
  check("flop after calls", t.phase == "flop" and E.PotTotal(t) == 390)
end

do -- full all-in raise reopens
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 200}, {"C", 1000}})
  E.StartHand(t, function(n) return n end)
  act(t, "A", "raise", 100)
  act(t, "B", "allin")                       -- to 200: raise by 100 >= 80, full
  act(t, "C", "call")
  check("full all-in raise reopens", E.Legal(t, 1).canRaise and E.Legal(t, 1).minTo == 300)
end

do -- short blinds: BB all-in for less than the big blind
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 1000}, {"C", 15}})
  E.StartHand(t, function(n) return n end)
  check("short BB all-in", t.seats[3].allin and t.seats[3].bet == 15 and t.curBet == 20)
  check("call is still the full big blind", E.Legal(t, 1).call == 20)
end

do -- side pots: three all-ins of different sizes, known cards
  -- Seats: A 100, B 300, C 600 (button A, SB B, BB C). Deal order starts at SB:
  -- card 1 -> B, 2 -> C, 3 -> A, 4 -> B, 5 -> C, 6 -> A, then burn, flop, burn, turn, burn, river.
  -- A: AsAh (best), B: KsKh (second), C: QsQh (worst). Board: 2c 7d 9c / 3h / 4s.
  local deck = C("Ks Qs As Kh Qh Ah  5c 2c 7d 9c  5d 3h  5h 4s")
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 100}, {"B", 300}, {"C", 600}})
  E.StartHand(t, stackDeck(deck))
  check("dealt known cards", E.CardsText(t.seats[1].hole) == "AsAh" and E.CardsText(t.seats[2].hole) == "KsKh")
  act(t, "A", "allin"); act(t, "B", "allin"); act(t, "C", "allin")
  check("board run out", #t.board == 5 and E.CardsText(t.board) == "2c7d9c3h4s")
  check("hand over", t.phase == "idle")
  -- Pots: main 300 (A,B,C) -> A; side 400 (B,C) -> B; C's uncalled 300 back.
  check("side pots paid", chips(t) == "300,400,300", chips(t))
  check("three results (main, side) ", #t.results == 2 and t.results[1].amount == 300 and t.results[2].amount == 400)
end

do -- side pot won by the shorter stack only for the main pot; split side pot
  -- A short all-in with the best hand, B and C tie the side pot (same straight on board).
  -- A: AsAd... make board 9-8-7-6-5 straight: A has pair aces -> board straight plays for all.
  -- Use: A: 9s 9d (quads? no) -> A gets a full house with board 9h 9c 5d 5h Kc; B: Ks Kd -> kings full? no...
  -- Simpler: board Kc Kh 7d 7h 2s; A: As Ac (aces up... A-A-K-K-7 two pair? no: AA KK 7 = two pair aces & kings)
  -- B: Qs 3c, C: Qd 3d -> both K K 7 7 Q: split the side pot.
  local deck = C("Qs Qd As 3c 3d Ac  5c Kc Kh 7d  5d 7h  5h 2s")
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 100}, {"B", 501}, {"C", 500}})
  E.StartHand(t, stackDeck(deck))
  act(t, "A", "allin"); act(t, "B", "call"); act(t, "C", "call")
  -- flop: B and C bet the rest
  check("flop with A all-in", t.phase == "flop")
  act(t, "B", "allin"); act(t, "C", "call")
  check("hand over after all-ins", t.phase == "idle")
  -- Main pot 300 -> A. Side: B 400 + C 400 = 800 split -> 400 each; B's uncalled 1 back.
  check("split side pot", chips(t) == "300,401,400", chips(t))
  local sum = 0
  for _, s in ipairs(t.seats) do sum = sum + s.chips end
  check("chips conserved", sum == 1101)
end

do -- odd chip goes to the first winner left of the button
  local deck = C("Qs Qd 2h 3c 3d 4h  5c Kc Kh 7d  5d 7h  5h 2s")
  local t = E.NewTable(5, 10)
  seats(t, {{"A", 1000}, {"B", 1000}, {"C", 1000}})
  E.StartHand(t, stackDeck(deck))
  -- A folds after... A posts nothing (button). SB B 5, BB C 10. A folds, B calls 5 more, C checks.
  act(t, "A", "raise", 25); act(t, "B", "call"); act(t, "C", "call")
  -- pot 75; A has 2h 4h, B Qs 3c, C Qd 3d -> B and C split, A folds on the flop.
  act(t, "B", "check"); act(t, "C", "check"); act(t, "A", "fold")
  for _ = 1, 2 do act(t, "B", "check"); act(t, "C", "check") end
  check("split hand over", t.phase == "idle")
  -- 75 split: 37 + 38; the odd chip goes to B (first left of the button A).
  check("odd chip left of button", t.seats[2].chips == 1013 and t.seats[3].chips == 1012, chips(t))
end

do -- uncalled bet is returned, fold on the river
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 1000}})
  E.StartHand(t, function(n) return n end)
  act(t, "A", "call"); act(t, "B", "check")
  act(t, "B", "raise", 500); act(t, "A", "fold")
  check("uncalled bet back", chips(t) == "980,1020", chips(t))
end

do -- player leaves during the hand: folds, seat removed at hand end
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 1000}, {"C", 1000}})
  E.StartHand(t, function(n) return n end)
  E.RemovePlayer(t, "C")                   -- not to act: folds silently
  check("leaver folded, game goes on", t.seats[3].folded and toActName(t) == "A" and t.phase == "preflop")
  act(t, "A", "fold")
  check("leaver still seated for the results", #t.seats == 3 and t.results[1].winners[1].seat == 2)
  E.Cleanup(t)
  check("leaver removed at hand end", #t.seats == 2 and t.phase == "idle" and t.seats[2].chips == 1020)
end

do -- busted players sit out; away players are skipped; snapshot roundtrip
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 0}, {"B", 1000}, {"C", 1000}})
  check("can start with two", E.CanStart(t))
  E.StartHand(t, function(n) return n end)
  check("busted player not dealt", not t.seats[1].inHand and t.seats[1].hole == nil)
  local snap = E.ParseSnapshot(E.Snapshot(t))
  check("snapshot parse", snap and snap.phase == "preflop" and #snap.seats == 3 and snap.seats[1].status == "o"
    and snap.seats[3].bet == 20 and snap.toAct == t.toAct and #snap.board == 0)
  act(t, "B", "call"); act(t, "C", "check")
  snap = E.ParseSnapshot(E.Snapshot(t))
  check("snapshot with board", snap and #snap.board == 3 and snap.phase == "flop")
  t.seats[2].away = true
  act(t, "C", "check"); act(t, "B", "fold")
  check("away player not dealt", not E.CanStart(t))
end

-- Random games: chips are conserved and the game never stalls.
do
  math.randomseed(42)
  local bad, hands = 0, 0
  for g = 1, 300 do
    local t = E.NewTable(5, 10)
    local n = math.random(2, 8)
    for p = 1, n do E.AddPlayer(t, "P" .. p, math.random(1, 400)) end
    local total = 0
    for _, s in ipairs(t.seats) do total = total + s.chips end
    for _ = 1, 30 do
      if not E.StartHand(t, function(k) return math.random(k) end) then break end
      hands = hands + 1
      local steps = 0
      while t.phase ~= "idle" and steps < 500 do
        steps = steps + 1
        local i = t.toAct
        local L = E.Legal(t, i)
        if not L then bad = bad + 1; break end
        local r = math.random()
        if r < 0.15 then E.Act(t, i, "fold")
        elseif r < 0.6 then E.Act(t, i, "call")
        elseif r < 0.8 and L.canRaise then assert(E.Act(t, i, "raise", math.random(L.minTo, L.maxTo)))
        elseif L.canRaise then E.Act(t, i, "allin")
        else E.Act(t, i, "call") end
      end
      if t.phase ~= "idle" then bad = bad + 1; break end
      local sum = 0
      for _, s in ipairs(t.seats) do sum = sum + s.chips; if s.chips < 0 then bad = bad + 1 end end
      if sum ~= total then bad = bad + 1; print("  chips not conserved", g, sum, total); break end
    end
  end
  check("random games: conserved and no stall (" .. hands .. " hands)", bad == 0, bad)
end


-------------------------------------------------------------------------------------------
-- 0.3.2 regressions (found by the review and tests/test_fuzz.lua)
-------------------------------------------------------------------------------------------
do -- a spectator (0 chips) or a player who just sat down leaves during the hand: the table
   -- must go on (before: seat indexes moved, the player to act pointed elsewhere, and the
   -- dealer tried to time out a player who could not act - every second, forever)
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 0}, {"C", 1000}, {"D", 1000}})
  E.StartHand(t, function(n) return n end)
  E.AddPlayer(t, "E", 1000)                  -- joins during the hand
  local who = toActName(t)
  E.RemovePlayer(t, "B")
  E.RemovePlayer(t, "E")
  check("spectator leaves: same player to act", toActName(t) == who and E.Legal(t, t.toAct) ~= nil, toActName(t))
  check("spectator leaves: seats stay until the hand is over", #t.seats == 5 and E.SeatStatus(t.seats[2]) == "x")
  local guard = 0
  while t.phase ~= "idle" and guard < 30 do guard = guard + 1; E.Act(t, t.toAct, "call") end
  check("spectator leaves: hand finishes", t.phase == "idle")
  E.Cleanup(t)
  check("spectator leaves: seats gone after the hand", #t.seats == 3 and not E.SeatOf(t, "B") and not E.SeatOf(t, "E"))
end

do -- an all-in player who leaves stays in the pot and wins it (before: he folded and lost it)
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 100}, {"B", 1000}, {"C", 1000}})
  -- deal order from the small blind B: B, C, A, B, C, A; then burn, flop, burn, turn, burn, river
  E.StartHand(t, stackDeck(C("KsQsAsKhQhAh" .. "2c" .. "2d7c9s" .. "3c" .. "4h" .. "3h" .. "5c")))
  act(t, "A", "allin"); act(t, "B", "call"); act(t, "C", "call")
  E.RemovePlayer(t, "A")
  check("all-in leaver still in the hand", not t.seats[1].folded and t.phase == "flop")
  for _ = 1, 3 do act(t, "B", "check"); act(t, "C", "check") end
  check("all-in leaver wins the main pot", t.phase == "idle" and t.seats[1].chips == 300, chips(t))
  E.Cleanup(t)
  check("all-in leaver's seat goes after the hand", #t.seats == 2)
end

do -- short all-ins that add up to a full raise reopen the betting (TDA); one alone does not
  local function setup()
    local t = E.NewTable(10, 20)
    seats(t, {{"A", 1000}, {"B", 150}, {"C", 200}, {"D", 1000}})   -- A button, B SB, C BB, D first
    E.StartHand(t, function(n) return n end)
    act(t, "D", "raise", 100); act(t, "A", "call")
    act(t, "B", "allin")                     -- to 150: +50, less than the last raise (80)
    return t
  end
  local t = setup()
  act(t, "C", "fold")
  check("one short all-in: no re-raise for D", toActName(t) == "D" and not E.Legal(t, 4).canRaise and E.Legal(t, 4).call == 50)
  t = setup()
  act(t, "C", "allin")                       -- to 200: D now faces +100 >= 80 since he acted
  check("two short all-ins = a full raise: D may raise again", toActName(t) == "D" and E.Legal(t, 4).canRaise and E.Legal(t, 4).minTo == 280)
end

do -- time out: check when that is free (before: fold, e.g. the big blind lost his option)
  local t = E.NewTable(10, 20)
  seats(t, {{"A", 1000}, {"B", 1000}})
  E.StartHand(t, function(n) return n end)
  act(t, "A", "call")
  E.ForceFold(t, 2)
  check("timeout with a free check: checks", not t.seats[2].folded and t.phase == "flop")
  act(t, "B", "raise", 40)
  E.ForceFold(t, 1)
  check("timeout facing a bet: folds", t.seats[1].folded and t.phase == "idle")
end

print(("engine: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
