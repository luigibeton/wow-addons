-- Guard (0.5.0): every slash command has a way in the window. Reads the sub-commands from
-- Main.lua (every `cmd == "word"`), and fails as soon as one of them
--   * has no entry in UI.COMMANDS,
--   * points to a window element that does not exist,
--   * has no row in the table "Befehl -> Ort in der UI" in DESIGN.md (section 5).
-- Then it clicks the elements and checks that they do what the command does, and checks the
-- start area (lobby, with the new blinds button) and the open menu for overlaps.
-- Run from TavernHoldem/: luajit tests/test_commands.lua
local H = dofile("tests/layout_harness.lua")

local passed, failed = 0, 0
local function check(name, cond, extra)
  if cond then passed = passed + 1; print("ok   " .. name)
  else failed = failed + 1; print("FAIL " .. name .. (extra ~= nil and (": " .. tostring(extra)) or "")) end
end

local function read(path) local f = assert(io.open(path, "r")); local s = f:read("*a"); f:close(); return s end

-- the registered sub-commands, straight from the code
local main = read("Main.lua")
local words, seen = {}, {}
for w in main:gmatch('cmd == "(%w*)"') do
  if w ~= "" and not seen[w] then seen[w] = true; words[#words + 1] = w end
end
words[#words + 1] = "help"   -- the else branch: everything unknown prints the help
check(("commands read from Main.lua: %d (%s)"):format(#words, table.concat(words, ", ")), #words >= 15)

-- the DESIGN.md table: rows "| `/poker word ...` | ... |"
local design = read("DESIGN.md")
local rows = {}
for line in design:gmatch("[^\n]+") do
  if line:match("^| `/poker") then
    local cell = line:match("^|([^|]*)|")
    for w in cell:gmatch("`/poker ([%w]+)") do rows[w] = line end
    for w in cell:gmatch("`([%w]+)`") do rows[w] = line end   -- aliases in the same cell
  end
end

local list = H.world(2)
local A, B = list[1], list[2]
local reg = A.ns.UI.Regions()
local COMMANDS = A.ns.UI.COMMANDS
for _, w in ipairs(words) do
  local key = COMMANDS[w]
  check(("/poker %s -> UI element %s"):format(w, tostring(key)), key ~= nil and reg[key] ~= nil)
  check(("/poker %s has a row in DESIGN.md (Befehl -> Ort in der UI)"):format(w), rows[w] ~= nil)
end
for w in pairs(COMMANDS) do
  check(("UI.COMMANDS.%s is a real command"):format(w), seen[w] or w == "help")
end

-------------------------------------------------------------------------------------------
-- The elements do what the commands do
-------------------------------------------------------------------------------------------
local function click(r) r:Click() end
local L = A.ns.L
local function openMenu(c) local m = c.ns.UI.Regions().menu; if m:IsShown() then m:Hide() end; c.ns.UI.ToggleMenu() end

openMenu(A)
local menuProblems = H.Problems(A)
check("menu open: inside the window, entries apart", #menuProblems == 0, menuProblems[1] and menuProblems[1].text)
for _, k in ipairs({"sound", "letters", "status", "inviteName", "handoff", "close", "help", "debug"}) do
  check("menu (dealer) has " .. k, reg["menu." .. k]:IsVisible())
end
local sound = A.db.sound ~= false
click(reg["menu.sound"])
check("menu: sound toggles like /poker sound", (A.db.sound ~= false) ~= sound and not reg.menu:IsShown())
openMenu(A); click(reg["menu.letters"])
check("menu: card letters like /poker letters", A.db.letters == true)
openMenu(A); local n0 = #A.printed; click(reg["menu.status"])
check("menu: status to chat like /poker status", #A.printed > n0)
openMenu(A); n0 = #A.printed; click(reg["menu.help"])
check("menu: help like /poker help", #A.printed > n0 + 5)
openMenu(A); click(reg["menu.debug"])
check("menu: debug like /poker debug", A.ns.debug == true)
openMenu(A); click(reg["menu.handoff"])
check("menu: dealer handoff asks for the name", A.ui.popup and A.ui.popup.which == "TAVERNHOLDEM_HANDOFF")
local dlg = A.env.StaticPopupDialogs.TAVERNHOLDEM_HANDOFF
dlg.OnAccept({editBox = {GetText = function() return B.full end}})
H.run(8)
check("handoff popup: B is the dealer after the hand", B.ns.Game.IsHost() or A.ns.G.handoffTo == B.full, A.ns.G.host)
-- B (not the dealer) gets no dealer entries
local host, guest = A.ns.Game.IsHost() and A or B, A.ns.Game.IsHost() and B or A
openMenu(guest)
local gr = guest.ns.UI.Regions()
check("menu (not dealer): no handoff, no close", not gr["menu.handoff"]:IsVisible() and not gr["menu.close"]:IsVisible())
gr.menu:Hide()
check("pause button = /poker pause (dealer)", host.ns.UI.Regions().host:IsVisible())

-- rebuy: shows at 0 chips and calls Game.Rebuy
local called = 0
local rebuy = guest.ns.Game.Rebuy
guest.ns.Game.Rebuy = function() called = called + 1 end
click(gr.rebuy)
guest.ns.Game.Rebuy = rebuy
check("rebuy button calls /poker rebuy", called == 1)

-- stand up = /poker leave; then the start area: blinds button, open with those blinds
click(gr.leave)
H.run(3)
check("stand up button = /poker leave", not guest.ns.G.tid)
openMenu(host); click(host.ns.UI.Regions()["menu.close"])
H.run(3)
check("menu: close the table = /poker close", not host.ns.G.tid)
H.run(12)
host.ns.UI.Show(); guest.ns.UI.Show()
local hr = host.ns.UI.Regions()
check("start area: blinds button shows the blinds", hr.blinds:IsVisible() and hr.blinds.text == L.BLINDS:format(10, 20), hr.blinds.text)
click(hr.blinds)
check("blinds button: next step 25/50", host.db.blinds[1] == 25 and host.db.blinds[2] == 50 and hr.blinds.text == L.BLINDS:format(25, 50))
local lp = H.Problems(host)
check("start area: no overlaps", #lp == 0, lp[1] and lp[1].text)
click(hr.lobbyOpen)
H.run(4)
check("open a table = /poker open, with the chosen blinds", host.ns.G.tid and host.ns.G.t.sb == 25 and host.ns.G.t.bb == 50)
guest.ns.Lobby.Probe()
H.run(4)
guest.ns.UI.Refresh()
local glp = H.Problems(guest)
check("start area with an open table listed: no overlaps", #glp == 0, glp[1] and glp[1].text)
local join = guest.ns.UI.Regions().lobbyJoin
check("join button listed", join:IsVisible())
click(join)
H.run(4)
check("join button = /poker join", guest.ns.G.tid == host.ns.G.tid)

-- practice: the level buttons = /poker ki
local P = H.practice("hard")[1]
check("practice table runs", P.ns.G.practice == "hard")
openMenu(P)
local pr = P.ns.UI.Regions()
check("practice menu: close, no invite/handoff", pr["menu.close"]:IsVisible() and not pr["menu.inviteName"]:IsVisible() and not pr["menu.handoff"]:IsVisible())
click(pr["menu.close"])
check("practice: close ends the practice", not P.ns.G.practice)
click(pr.level1)
check("level button Easy = /poker ki leicht", P.ns.G.practice == "easy")

print(("commands: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
