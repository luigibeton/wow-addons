-- Layout of the table window (0.5.0), without the WoW client: the real addon runs on the
-- geometry stub (tests/wowui.lua). For 2, 3, 6 and 8 players at a group table and for the
-- practice table against the AI it plays at least 4 hands and checks after every step, in the
-- window of every player:
--   * no two visible elements overlap (seats with their glow, small cards, bets, dealer button,
--     pot/banner, board, my cards, buttons, status lines, rebuy, menu button), none leaves the window;
--   * the lines inside a seat (name, chips, action, time bar) stay inside it and apart;
--   * the action text stands at the seat of the player who acted;
--   * a new hand starts clean (no banner, no action texts, no "won", no board, one dealer button);
--   * the pot shows the chips of this hand once: sum of all contributions (bets in front of the
--     seats included, not added a second time); stacks + pot stay constant.
-- Run from TavernHoldem/: luajit tests/test_layout.lua
package.path = "tests/?.lua;" .. package.path
local H = dofile("tests/layout_harness.lua")

local passed, failed = 0, 0
local function check(name, cond, extra)
  if cond then passed = passed + 1; print("ok   " .. name)
  else failed = failed + 1; print("FAIL " .. name .. (extra ~= nil and (": " .. tostring(extra)) or "")) end
end

local function sumTotals(snap) local n = 0 for _, s in ipairs(snap.seats) do n = n + s.total end return n end

-- Fill every zone with the widest content at once and open the menu; the problems then.
-- Then put the window back as it was (Refresh).
local function fillAll(c)
  local reg = c.ns.UI.Regions()
  local L = c.ns.L
  for _, s in ipairs(reg.seatList) do
    if s:IsVisible() then
      s.name:SetText("Friedhelmina Sandsteiner")
      s.chips:SetText("999999  " .. L.ST_SPECTATOR)
      s.action:SetText(L.ACT_RAISE:format(99999))
      s.timer:Show(); s.glow:Show()
      s.bet:SetAmount(99999); s.bet:Show()
      s.dealer:Show()
      s.cards[1]:Set("back", true); s.cards[2]:Set("back", true)
    end
  end
  for k, card in ipairs(reg.board) do card:Set(k, true) end
  reg.pot:SetText("")   -- pot and banner share one line, never both (UI.Refresh)
  reg.banner:SetText(L.BANNER_SPLIT:format("Maximiliane, Friedhelmina", 99999) .. " - " .. L.CAT[9])
  reg.topStatus:SetText(L.S_THEIR_TURN:format("Friedhelmina Sandsteiner", 60))
  reg.status:SetText(L.ERR.cannot_raise)
  reg.handName:SetText(L.CAT[7])
  reg.rebuy:Show()
  c.ns.UI.ToggleMenu()
  if not reg.menu:IsShown() then c.ns.UI.ToggleMenu() end
  local p = H.Problems(c)
  reg.menu:Hide()
  c.ns.UI.Refresh()
  return p
end

-- One scenario: play until `hands` hands are over, check every client after every step.
local function scenario(label, list, hands, seed)
  local rnd = H.rng(seed)
  local host = list[1]
  local problems, seen, checks = {}, {}, 0
  local resetBad, actionBad, potBad, conserveBad, newHands = {}, 0, 0, 0, 0
  local lastHand, conserve = {}, {}
  local seenBanner, seenRebuy, seenAction = 0, 0, 0
  local guard = 0
  while (host.ns.G.t.hand or 0) <= hands and guard < hands * 2000 do
    guard = guard + 1
    H.drive(list, rnd)
    H.step(0.2)
    for _, c in ipairs(list) do
      local g = c.ns.G
      local snap = g.tid and g.snap
      if snap and c.ns.UI.IsShown() then
        checks = checks + 1
        for _, p in ipairs(H.Problems(c)) do
          if not seen[p.text] then seen[p.text] = true; problems[#problems + 1] = ("hand %d, %s: %s"):format(snap.hand, c.full, p.text) end
        end
        local reg = c.ns.UI.Regions()
        -- the pot: every chip of this hand once
        local want = sumTotals(snap)
        local pot = reg.pot.text and c.ui.Plain(reg.pot.text) or ""
        local banner = reg.banner and reg.banner.text and c.ui.Plain(reg.banner.text) or ""
        if banner == "" and snap.phase ~= "idle" and pot ~= c.ns.L.POT:format(want) then potBad = potBad + 1 end
        if snap.phase ~= "idle" then
          local stacks = 0
          -- players in the hand only: a spectator (status o) may rebuy during the hand
          for _, s in ipairs(snap.seats) do if s.status ~= "o" and s.status ~= "w" then stacks = stacks + s.chips end end
          local key = snap.hand
          conserve[c] = conserve[c] or {}
          if conserve[c][key] and conserve[c][key] ~= stacks + want then conserveBad = conserveBad + 1 end
          conserve[c][key] = stacks + want
        end
        if banner ~= "" then seenBanner = seenBanner + 1 end
        if reg.rebuy:IsVisible() then seenRebuy = seenRebuy + 1 end
        -- action text at the actor's seat (only there, and never at an empty one)
        if snap.phase ~= "idle" and g.last and reg.seatList then
          local s = reg.seatList[g.last.seat]
          local roster = c.ns.Game.ViewRoster()
          for i, st in ipairs(reg.seatList) do
            local t = st.action and st.action.text and c.ui.Plain(st.action.text) or ""
            if t ~= "" and (not st:IsVisible() or not roster[i]) then actionBad = actionBad + 1 end
          end
          if not s then actionBad = actionBad + 1 end
          if s and s.action.text and c.ui.Plain(s.action.text) ~= "" then seenAction = seenAction + 1 end
        end
        -- a new hand starts clean
        if snap.hand ~= lastHand[c] and snap.phase == "preflop" and not g.last then
          lastHand[c] = snap.hand
          newHands = newHands + 1
          local bad = {}
          if banner ~= "" then bad[#bad + 1] = "banner '" .. banner .. "'" end
          local dealers = 0
          for i, st in ipairs(reg.seatList) do
            if st:IsVisible() then
              local t = st.action and st.action.text and c.ui.Plain(st.action.text) or ""
              if t ~= "" then bad[#bad + 1] = "action '" .. t .. "' at seat " .. i end
              local chips = c.ui.Plain(st.chips.text or "")
              if chips:find(c.ns.L.WON:format(0):gsub("0", ""), 1, true) then bad[#bad + 1] = "'won' at seat " .. i end
              if st.dealer.shown then dealers = dealers + 1 end
              for _, card in ipairs(st.cards) do if card.shown and card.face.shown then bad[#bad + 1] = "open card at seat " .. i end end
            end
          end
          for _, card in ipairs(reg.board) do if card.shown then bad[#bad + 1] = "board card" end end
          if dealers ~= 1 then bad[#bad + 1] = dealers .. " dealer buttons" end
          if #bad > 0 then resetBad[#resetBad + 1] = ("hand %d, %s: %s"):format(snap.hand, c.full, table.concat(bad, ", ")) end
        end
      end
    end
  end
  check(("%s: %d hands played"):format(label, hands), host.ns.G.t.hand > hands, host.ns.G.t.hand)
  check(("%s: no overlaps, nothing outside (%d window checks)"):format(label, checks), #problems == 0,
    #problems .. "\n    " .. table.concat(problems, "\n    ", 1, math.min(#problems, 25)))
  check(("%s: every new hand starts clean (%d hand starts seen)"):format(label, newHands), #resetBad == 0 and newHands >= hands,
    table.concat(resetBad, "\n    "))
  check(label .. ": action texts only at seated players", actionBad == 0, actionBad)
  check(label .. ": pot = sum of this hand's contributions (bets counted once)", potBad == 0, potBad)
  check(label .. ": stacks + pot constant during each hand", conserveBad == 0, conserveBad)
  check(("%s: seen in the run: action texts %d, showdown banners %d, rebuy button %d"):format(label, seenAction, seenBanner, seenRebuy),
    seenAction > 0 and seenBanner > 0)
  -- worst case in every player's window: all zones filled at once
  local bad = {}
  for _, c in ipairs(list) do
    for _, p in ipairs(fillAll(c)) do bad[#bad + 1] = c.full .. ": " .. p.text end
  end
  check(label .. ": all zones filled at once (every seat: dealer button, cards, bet 99999, longest action; banner; menu open)",
    #bad == 0, table.concat(bad, "\n    ", 1, math.min(#bad, 25)))
end

-------------------------------------------------------------------------------------------
-- The owner's case: practice heads-up against the AI (easy), English client
-------------------------------------------------------------------------------------------
scenario("practice vs AI", H.practice("easy"), 5, 3)
for _, n in ipairs({2, 3, 6, 8}) do
  scenario(n .. " players", H.world(n), 4, 10 + n)
end
scenario("8 players, German client", H.world(8, "deDE"), 3, 99)

-------------------------------------------------------------------------------------------
-- The photo, rebuilt: heads-up, hand 2, the AI has the button, both have 20 in front.
-- The AI's bet must not touch the pot, the dealer button not the cards, "calls" stands at the AI.
-------------------------------------------------------------------------------------------
do
  local list = H.practice("easy")
  local c = list[1]
  local g = c.ns.G
  local guard = 0
  -- play hand 1 out quickly (call/check), then in hand 2 wait for the AI's call
  while guard < 5000 do
    guard = guard + 1
    local snap = g.snap
    if snap and snap.hand >= 2 and snap.phase == "preflop" and g.last and g.last.action == "call" and snap.toAct == c.ns.Game.ViewIndex(c.full) then break end
    local lg = c.ns.UI.MyLegal()
    if lg and not g.waiting then c.ns.Game.Do(lg.check and "check" or "call") end
    H.step(0.1)
  end
  local snap = g.snap
  local reg = c.ns.UI.Regions()
  local ai = 3 - c.ns.Game.ViewIndex(c.full)
  check("photo: hand 2, AI has the button and called", snap and snap.hand == 2 and snap.button == ai and g.last and g.last.seat == ai,
    snap and (snap.hand .. "/" .. tostring(snap.button)))
  local problems = H.Problems(c)
  local txt = {}
  for _, p in ipairs(problems) do txt[#txt + 1] = p.text end
  check("photo: no overlaps", #problems == 0, table.concat(txt, "; "))
  local s = reg.seatList[ai]
  check("photo: 'calls' stands in the AI's seat", s.action.text and c.ui.Plain(s.action.text):find(c.ns.L.ACT_CALL:format(20), 1, true) ~= nil,
    s.action.text)
  check("photo: my seat has no action text", (reg.seatList[3 - ai].action.text or "") == "")
  check("photo: pot 40 = 20 + 20 (the bets in front are part of it)", c.ui.Plain(reg.pot.text) == c.ns.L.POT:format(40), reg.pot.text)
end

print(("layout: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
