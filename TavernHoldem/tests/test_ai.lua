-- AI tests (0.4.0): the fast evaluator equals Engine.Evaluate; starting hands and equity are
-- sane; fuzz: the AI only takes legal actions and chips are conserved, against a random player
-- and against itself (10,000 hands each by default); the hard AI clearly beats a random player.
-- Usage (from the TavernHoldem folder): luajit tests/test_ai.lua [hands=10000] [seed=1]
local HANDS = tonumber(arg and arg[1]) or 10000
local SEED = tonumber(arg and arg[2]) or 1

local ns = {}
for _, file in ipairs({"Engine.lua", "AI.lua"}) do assert(loadfile(file))("TavernHoldem", ns) end
local E, AI = ns.Engine, ns.AI

local passed, failed = 0, 0
local function check(name, cond, extra)
  if cond then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. (extra ~= nil and (": " .. tostring(extra)) or "")) end
end

-- own generator (Park-Miller): reproducible, independent of math.random
local rs = SEED % 2147483646 + 1
local function rnd() rs = rs * 16807 % 2147483647; return (rs - 1) / 2147483646 end
local function rint(n) return math.floor(rnd() * n) + 1 end
local C = E.ParseCards

-------------------------------------------------------------------------------------------
-- Fast evaluation = Engine.Evaluate
-------------------------------------------------------------------------------------------
do
  local bad = 0
  for k = 1, 60000 do
    local n = 5 + k % 3
    local deck = E.Shuffle(rint)
    local cards = {}
    for i = 1, n do cards[i] = deck[i] end
    local want = E.Evaluate(cards)
    if AI.Score(cards, n) ~= want then
      bad = bad + 1
      if bad <= 3 then print("  score differs: " .. E.CardsText(cards, " ")) end
    end
  end
  check("fast evaluation equals Engine.Evaluate (60000 hands of 5, 6, 7 cards)", bad == 0, bad)
  -- the tricky ones explicitly
  for _, h in ipairs({"AsKsQsJsTs9h2c", "5d4d3d2dAd9s9h", "9s9h9d9cKsKhKd", "QsQhQd3c3s3d2h", "Ks9s7s4s2sKhKd",
    "As2h3d4c5s6h9c", "JsJh4d4cAsAh2c", "7s7h7dKc2s3h9d", "AsKhQdJc9s8h2c", "TsJsQsKsAs9s8s"}) do
    check("fast evaluation " .. h, AI.Score(C(h), 7) == (E.Evaluate(C(h))))
  end
end

-------------------------------------------------------------------------------------------
-- Starting hands (Chen points) and equity
-------------------------------------------------------------------------------------------
check("Chen AA = 20", AI.Chen(C("As")[1], C("Ah")[1]) == 20)
check("Chen AKs = 12", AI.Chen(C("As")[1], C("Ks")[1]) == 12)
check("Chen 72o < 0", AI.Chen(C("7s")[1], C("2h")[1]) < 0)
check("Chen KK > QJs > 94o", AI.Chen(C("Ks")[1], C("Kh")[1]) > AI.Chen(C("Qs")[1], C("Js")[1]) and AI.Chen(C("Qs")[1], C("Js")[1]) > AI.Chen(C("9s")[1], C("4h")[1]))
do
  local aa = AI.Equity(C("AsAh"), {}, 4000, rint)
  local s72 = AI.Equity(C("7s2h"), {}, 4000, rint)
  check("equity AA vs a random hand about 85 %", aa > 0.81 and aa < 0.89, aa)
  check("equity 72o vs a random hand about 35 %", s72 > 0.30 and s72 < 0.40, s72)
  local nuts = AI.Equity(C("AsKs"), C("QsJsTs"), 500, rint)
  check("royal flush on the flop: equity 1", nuts == 1, nuts)
  local quads = AI.Equity(C("9s9h"), C("9d9c2h3s4h"), 300, rint)
  check("quads on the river: equity close to 1", quads > 0.97, quads)
end

-------------------------------------------------------------------------------------------
-- Players: AI (level, samples) and a random player (any legal action).
-------------------------------------------------------------------------------------------
local function aiPlayer(level, samples)
  return function(t, i)
    local view = AI.View(t, i)
    local eq = AI.NewEquity(view.hole, view.board, rint, AI.Range(view, level))
    local e = AI.Step(eq, samples or AI.SAMPLES[level])
    return AI.Decide(view, level, e, rnd)
  end
end

local function randomPlayer(t, i)
  local L = E.Legal(t, i)
  local r = rnd()
  if r < 0.2 and not L.check then return "fold" end
  if r < 0.6 then return L.check and "check" or "call" end
  if L.canRaise then
    if r < 0.9 then return "raise", L.minTo + math.floor(rnd() * (L.maxTo - L.minTo + 1)) end
    return "allin"
  end
  return L.check and "check" or "call"
end

-- Heads-up match: returns net chips of player 1 (stacks reset to 1000 when one busts).
local function match(hands, p1, p2, name)
  local t = E.NewTable(10, 20)
  E.AddPlayer(t, "A", 1000); E.AddPlayer(t, "B", 1000)
  local players = {p1, p2}
  local illegal, broken, net, bought = 0, 0, 0, 0
  for h = 1, hands do
    for k, s in ipairs(t.seats) do if s.chips == 0 then s.chips = 1000; bought = bought + (k == 1 and -1000 or 0) end end
    local before = t.seats[1].chips
    local total = t.seats[1].chips + t.seats[2].chips
    E.StartHand(t, rint)
    local guard = 0
    while t.phase ~= "idle" and guard < 200 do
      guard = guard + 1
      local i = t.toAct
      local action, amount = players[i](t, i)
      local ok, err = E.Act(t, i, action, amount)
      if not ok then
        illegal = illegal + 1
        if illegal <= 3 then print(("  %s: illegal %s %s (%s)"):format(name, tostring(action), tostring(amount), tostring(err))) end
        E.ForceFold(t, i)
      end
      local sum = 0
      for _, s in ipairs(t.seats) do sum = sum + s.chips + (t.phase ~= "idle" and s.total or 0) end
      if sum ~= total then broken = broken + 1 end
    end
    if t.phase ~= "idle" then broken = broken + 1 end
    net = net + (t.seats[1].chips - before)
  end
  return illegal, broken, net
end

-------------------------------------------------------------------------------------------
-- Fuzz: only legal actions, chips conserved (few samples: legality does not depend on them).
-------------------------------------------------------------------------------------------
do
  local t0 = os.clock()
  local ill, br = 0, 0
  local per = math.floor(HANDS / 3)
  for k, level in ipairs(AI.LEVELS) do
    local n = (k < 3) and per or (HANDS - 2 * per)
    local a, b = match(n, aiPlayer(level, 24), randomPlayer, level .. " vs random")
    ill, br = ill + a, br + b
  end
  check(("AI vs random player: only legal actions (%d hands)"):format(HANDS), ill == 0, ill)
  check("AI vs random player: chips conserved, every hand ends", br == 0, br)
  ill, br = 0, 0
  for k = 1, 3 do
    local la, lb = AI.LEVELS[k], AI.LEVELS[k % 3 + 1]
    local n = (k < 3) and per or (HANDS - 2 * per)
    local a, b = match(n, aiPlayer(la, 24), aiPlayer(lb, 24), la .. " vs " .. lb)
    ill, br = ill + a, br + b
  end
  check(("AI vs AI: only legal actions (%d hands)"):format(HANDS), ill == 0, ill)
  check("AI vs AI: chips conserved, every hand ends", br == 0, br)
  print(("  fuzz: %d + %d hands in %.1f s"):format(HANDS, HANDS, os.clock() - t0))
end

-------------------------------------------------------------------------------------------
-- Strength: the hard AI (full samples) clearly beats a random player.
-------------------------------------------------------------------------------------------
do
  local t0 = os.clock()
  local hands = 1500
  local _, _, net = match(hands, aiPlayer("hard"), randomPlayer, "hard vs random")
  local bb100 = net / 20 / hands * 100
  check(("hard AI beats a random player clearly (%.0f bb/100 over %d hands)"):format(bb100, hands), bb100 >= 300, bb100)
  -- for information (heads-up variance is about +-100 bb/100 over 1000 hands)
  local _, _, net2 = match(1000, aiPlayer("hard"), aiPlayer("easy"), "hard vs easy")
  print(("  hard vs easy: %.0f bb/100 over 1000 hands"):format(net2 / 20 / 1000 * 100))
  print(("  strength: %.1f s"):format(os.clock() - t0))
end

print(("ai: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
