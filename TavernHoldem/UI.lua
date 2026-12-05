-- Table window (0.3.0): an oval felt table with the seats around it (me always at the bottom),
-- drawn cards (face: light card with rank and suit, red/black; others: card backs), board and
-- pot in the middle, my two cards large at the bottom left, action bar at the bottom right
-- (Fold, Check/Call with amount, Raise with slider and amount, 1/2 Pot, Pot, All-in).
-- The active player glows and has a 60 s time bar. Showdown: winner glows, the winning five
-- cards are framed in gold, the hand name is shown in the middle.
-- Sound + taskbar flash when it is my turn, a softer sound 10 s before the time is up
-- (/poker sound on|off). Only built-in textures, fonts and sounds. Movable, closable (Esc).
-- 0.5.0: fixed zones per seat (SLOTS), the action text inside the seat, a "Menu" button with every
-- command that has no own button, Rebuy under my seat, a blinds button in the start area.
-- See DESIGN.md for the UX notes (section 2: zones, section 5: command -> place in the window).
local _, ns = ...
local Engine, L = ns.Engine, ns.L
local UI = {}
ns.UI = UI

local W, H = 680, 536
local TITLE_H = 24                                 -- title bar of the frame template (does not scale)
local FELT_W, FELT_H, FELT_Y = 560, 250, -171      -- felt centre, from the top of the canvas (under the title bar)
local SEAT_W, SEAT_H = 118, 48                     -- name, chips (+ status), action, time bar
local CARD_GAP = 26                                -- small cards: centre to centre

-- Fixed zones per screen slot (0 = me at the bottom, then clockwise), offsets from the felt
-- centre. seat: centre of the seat box; cards: centre of the two small cards; bet: where the
-- bet chip starts ("LEFT": the amount grows to the right, "RIGHT": to the left); dealer: centre
-- of the dealer button. Every zone has its own place: the bet lies offset towards the middle,
-- the dealer button beside the cards, never under them; the pot line (y 38) and the board
-- (y -6) stay free. tests/test_layout.lua checks all of it for 2 to 8 players.
local SLOTS = {
  [0] = {seat = {0, -118}, cards = {0, -73}, bet = {"LEFT", 32, -68}, dealer = {-40, -68}},
  [1] = {seat = {-190, -96}, cards = {-100, -96}, bet = {"LEFT", -175, -56}, dealer = {-230, -58}},
  [2] = {seat = {-262, 0}, cards = {-172, 0}, bet = {"LEFT", -190, -30}, dealer = {-180, 30}},
  [3] = {seat = {-190, 96}, cards = {-100, 96}, bet = {"LEFT", -170, 56}, dealer = {-230, 56}},
  [4] = {seat = {0, 118}, cards = {0, 73}, bet = {"LEFT", 32, 66}, dealer = {-40, 66}},
}
for p = 5, 7 do   -- the right side mirrors the left
  local m = SLOTS[8 - p]
  SLOTS[p] = {seat = {-m.seat[1], m.seat[2]}, cards = {-m.cards[1], m.cards[2]}, bet = {"RIGHT", -m.bet[2], m.bet[3]},
    dealer = {-m.dealer[1], m.dealer[2]}}
end
local POT_Y, BOARD_Y = 38, -6
local CARD_FONT = "Fonts\\ARIALN.TTF"
local MASK = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"   -- round mask, stretched to an oval
local SUIT_SYM = {"\226\153\160", "\226\153\165", "\226\153\166", "\226\153\163"}   -- ♠ ♥ ♦ ♣
local SUIT_COL = {"ffe6e6e6", "ffff5050", "ffff5050", "ffe6e6e6"}                   -- chat text
local RED, BLACK = {0.80, 0.08, 0.08}, {0.08, 0.08, 0.10}
local MUTED, YELLOW, GREEN = "ff9a9a9a", "ffffd100", "ff50d070"
local MAX_SEATS = 8

-- Sounds (SOUNDKIT names, numeric fallbacks). Turn: the friendly "invite" chime on the master
-- channel (audible with game sounds turned down); 10 s left: soft alarm-clock tick.
local SOUND_TURN = {"IG_PLAYER_INVITE", 880}
local SOUND_WARN = {"ALARM_CLOCK_WARNING_2", 12867}

local frame, felt, header, statusText, topStatus, potText, banner, handName, waitText
local seats, boardCards, myCards = {}, {}, {}
local bFold, bCall, bRaise, bHalf, bPot, bAllin, bHost, bBack, bInvite, bLeave, bRebuy, bMenu, amount, slider
local menu, closeButton, canvas, grip   -- canvas: everything of the window that scales (0.5.1)
local lobby
local LOBBY_TABLES, LOBBY_MEMBERS = 4, 8
local BLIND_STEPS = {{5, 10}, {10, 20}, {25, 50}, {50, 100}, {100, 200}}

local function color(c, t) return "|c" .. c .. t .. "|r" end
local function G() return ns.G end

-- Chat / list form of a card (used for the showdown line in the chat).
function UI.CardText(c)
  local r = Engine.RANKS:sub(c % 13 + 1, c % 13 + 1)
  if r == "T" then r = "10" end
  local s = math.floor(c / 13) + 1
  local sym = (ns.db and ns.db.letters) and Engine.SUITS:sub(s, s) or SUIT_SYM[s]
  return color(SUIT_COL[s], r .. sym)
end

function UI.CardsColored(cards)
  local t = {}
  for i, c in ipairs(cards or {}) do t[i] = UI.CardText(c) end
  return table.concat(t, " ")
end

-------------------------------------------------------------------------------------------
-- Drawing helpers
-------------------------------------------------------------------------------------------
-- Texture from a built-in file, or a plain colour if the file is missing on this client.
local function texture(parent, layer, path, r, g, b, a)
  local t = parent:CreateTexture(nil, layer)
  if path and t:SetTexture(path) ~= false then
    if r then t:SetVertexColor(r, g, b, a or 1) end
  else
    t:SetColorTexture(r or 0, g or 0, b or 0, a or 1)
  end
  return t
end

-- An oval (or circle): colour texture with the round portrait mask.
local function oval(parent, layer, w, h, r, g, b, a, path)
  local t = texture(parent, layer, path or "Interface\\Buttons\\WHITE8x8", r, g, b, a)
  t:SetSize(w, h)
  if parent.CreateMaskTexture then
    local m = parent:CreateMaskTexture()
    m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    m:SetAllPoints(t)
    t:AddMaskTexture(m)
  end
  return t
end

local function font(parent, template, size, flags)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
  if size then fs:SetFont(CARD_FONT, size, flags or "") end
  return fs
end

-- A playing card of w x h. card:Set(c) shows the face, card:Set("back") the back, card:Set(nil) hides.
local function makeCard(parent, w, h)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(w, h)
  f.gold = texture(f, "BACKGROUND", nil, 1, 0.82, 0.1, 1)
  f.gold:SetPoint("TOPLEFT", -2, 2); f.gold:SetPoint("BOTTOMRIGHT", 2, -2)
  f.edge = texture(f, "BORDER", nil, 0.15, 0.13, 0.10, 1); f.edge:SetAllPoints()
  f.face = texture(f, "ARTWORK", nil, 0.97, 0.95, 0.89, 1)
  f.face:SetPoint("TOPLEFT", 1, -1); f.face:SetPoint("BOTTOMRIGHT", -1, 1)
  f.back = texture(f, "ARTWORK", nil, 0.16, 0.27, 0.58, 1)
  f.back:SetPoint("TOPLEFT", 1, -1); f.back:SetPoint("BOTTOMRIGHT", -1, 1)
  f.backIn = texture(f, "OVERLAY", nil, 0.10, 0.17, 0.40, 1)
  local inset = math.max(3, math.floor(w / 8))
  f.backIn:SetPoint("TOPLEFT", inset, -inset); f.backIn:SetPoint("BOTTOMRIGHT", -inset, inset)
  f.rank = font(f, nil, math.floor(h * 0.36), "")
  f.rank:SetPoint("TOPLEFT", math.max(2, math.floor(w * 0.1)), -math.max(1, math.floor(h * 0.05)))
  f.small = font(f, nil, math.floor(h * 0.24), "")
  f.small:SetPoint("TOP", f.rank, "BOTTOM", 0, 1)
  f.big = font(f, nil, math.floor(h * 0.5), "")
  f.big:SetPoint("BOTTOMRIGHT", -math.max(2, math.floor(w * 0.08)), math.max(1, math.floor(h * 0.04)))
  f.gold:Hide()
  function f:Set(c, highlight, dim)
    if c == nil then self:Hide(); return end
    self:Show()
    self.gold:SetShown(highlight and true or false)
    self:SetAlpha(dim and 0.45 or 1)
    local isBack = c == "back"
    self.back:SetShown(isBack); self.backIn:SetShown(isBack); self.face:SetShown(not isBack)
    if isBack then self.rank:SetText(""); self.small:SetText(""); self.big:SetText(""); return end
    local r = Engine.RANKS:sub(c % 13 + 1, c % 13 + 1)
    if r == "T" then r = "10" end
    local s = math.floor(c / 13) + 1
    local col = (s == 2 or s == 3) and RED or BLACK
    local sym = (ns.db and ns.db.letters) and Engine.SUITS:sub(s, s) or SUIT_SYM[s]
    self.rank:SetText(r); self.small:SetText(sym); self.big:SetText(sym)
    for _, fs in ipairs({self.rank, self.small, self.big}) do fs:SetTextColor(col[1], col[2], col[3]) end
  end
  f:Hide()
  return f
end

-- A poker chip with an amount next to it.
local function makeBet(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(60, 16)
  local ring = oval(f, "ARTWORK", 14, 14, 0.95, 0.95, 0.95, 1); ring:SetPoint("LEFT", 0, 0)
  local chip = oval(f, "OVERLAY", 10, 10, 0.75, 0.12, 0.12, 1); chip:SetPoint("CENTER", ring, "CENTER")
  f.text = font(f, "GameFontNormalSmall"); f.text:SetPoint("LEFT", ring, "RIGHT", 3, 0)
  f.text:SetTextColor(1, 0.95, 0.75)
  -- the frame is exactly as wide as chip + amount, so its zone is what one sees
  function f:SetAmount(v)
    self.text:SetText(tostring(v))
    self:SetWidth(17 + math.ceil(tonumber(self.text:GetStringWidth()) or 0))
  end
  f:Hide()
  return f
end

local function makeSeat(parent)
  local s = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  s:SetSize(SEAT_W, SEAT_H)
  s:SetFrameLevel(parent:GetFrameLevel() + 3)
  s.glow = texture(s, "BACKGROUND", nil, 1, 1, 1, 1)
  s.glow:SetPoint("TOPLEFT", -3, 3); s.glow:SetPoint("BOTTOMRIGHT", 3, -3)
  s.bg = texture(s, "BORDER", nil, 0.05, 0.05, 0.06, 0.88); s.bg:SetAllPoints()
  -- three lines and the time bar, each in its own row of the box
  s.name = font(s, "GameFontHighlightSmall"); s.name:SetPoint("TOP", 0, -3); s.name:SetWidth(SEAT_W - 8); s.name:SetWordWrap(false)
  s.chips = font(s, "GameFontNormalSmall"); s.chips:SetPoint("TOP", 0, -15); s.chips:SetWidth(SEAT_W - 8); s.chips:SetWordWrap(false)
  s.action = font(s, "GameFontHighlightSmall"); s.action:SetPoint("TOP", 0, -27); s.action:SetWidth(SEAT_W - 8); s.action:SetWordWrap(false)
  s.timer = CreateFrame("StatusBar", nil, s)
  s.timer:SetPoint("BOTTOMLEFT", 3, 3); s.timer:SetPoint("BOTTOMRIGHT", -3, 3); s.timer:SetHeight(4)
  s.timer:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  s.timer:SetMinMaxValues(0, ns.Game and ns.Game.TURN_TIME or 60)
  s.timer:Hide()
  s.pulse = s.glow:CreateAnimationGroup()
  local a = s.pulse:CreateAnimation("Alpha")
  a:SetFromAlpha(1); a:SetToAlpha(0.3); a:SetDuration(0.6)
  s.pulse:SetLooping("BOUNCE")
  s.cards = {makeCard(parent, 22, 30), makeCard(parent, 22, 30)}
  for _, c in ipairs(s.cards) do c:SetFrameLevel(s:GetFrameLevel() + 1) end
  s.bet = makeBet(parent)
  s.bet:SetFrameLevel(s:GetFrameLevel() + 1)
  s.dealer = CreateFrame("Frame", nil, parent)
  s.dealer:SetSize(18, 18)
  s.dealer:SetFrameLevel(s:GetFrameLevel() + 2)   -- above everything else on the felt
  local d = oval(s.dealer, "ARTWORK", 18, 18, 0.97, 0.95, 0.89, 1); d:SetAllPoints()
  local dt = font(s.dealer, nil, 11, ""); dt:SetPoint("CENTER", 0, 0); dt:SetText("D"); dt:SetTextColor(0.1, 0.1, 0.1)
  s.dealer:Hide()
  s:Hide()
  return s
end

-------------------------------------------------------------------------------------------
-- Legal actions for me (from the public snapshot)
-------------------------------------------------------------------------------------------
local function myLegal()
  local g = G()
  local snap = g.snap
  local i = ns.Game.ViewIndex(ns.me)
  if not snap or not i or snap.toAct ~= i or snap.phase == "idle" or g.waiting then return nil end
  local s = snap.seats[i]
  local toCall = math.max(0, snap.curBet - s.bet)
  local pot = 0
  for _, x in ipairs(snap.seats) do pot = pot + x.total end
  return {check = toCall == 0, call = math.min(toCall, s.chips), minTo = snap.minTo, maxTo = s.bet + s.chips,
    canRaise = snap.minTo > 0, pot = pot, toCall = toCall, bet = s.bet, curBet = snap.curBet}
end

UI.MyLegal = myLegal   -- for the tests

local function enable(w, on) if on then w:Enable() else w:Disable() end end

local function clampAmount(v, lg) return math.max(lg.minTo, math.min(lg.maxTo, math.floor(v))) end
local function readAmount() return math.floor(tonumber(amount:GetText()) or 0) end

local settingSlider = false
local function setAmount(v)
  amount:SetText(tostring(v))
  settingSlider = true
  slider:SetValue(v)
  settingSlider = false
end

-- Raise to "fraction of the pot": call first, then raise by that part of the pot after the call.
local function potRaise(lg, part)
  return clampAmount(lg.curBet + math.floor((lg.pot + lg.toCall) * part), lg)
end

-------------------------------------------------------------------------------------------
-- Building
-------------------------------------------------------------------------------------------
local function button(parent, text, w, h, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, h or 22); b:SetText(text); b:SetScript("OnClick", onClick)
  return b
end

-- A one-line text question (name of a group member) with OK / Cancel; fn(text) on OK.
local function ask(key, text, fn)
  if not StaticPopupDialogs or not StaticPopup_Show then return end
  local function textOf(self)
    local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
    return eb and eb:GetText() or ""
  end
  StaticPopupDialogs[key] = {
    text = "%s", button1 = L.OK, button2 = L.CANCEL, hasEditBox = 1, editBoxWidth = 220,
    OnAccept = function(self) fn(textOf(self)) end,
    EditBoxOnEnterPressed = function(self) local p = self:GetParent(); fn(textOf(p)); p:Hide() end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
  }
  StaticPopup_Show(key, text)
end

local function onOff(v) return v and L.ON or L.OFF end

-- The window menu (button "Menu" at the top right): everything the slash command can do and the
-- window has no own button for. Entries depend on the situation (dealer, practice, no table).
local MENU_ITEMS = {
  {key = "sound", text = function() return L.MENU_SOUND:format(onOff(ns.db.sound ~= false)) end, run = function() ns.SetSound() end},
  {key = "letters", text = function() return L.MENU_LETTERS:format(onOff(ns.db.letters)) end, run = function() ns.ToggleLetters() end},
  {key = "status", text = function() return L.MENU_STATUS end, run = function() ns.Game.PrintStatus() end,
    when = function(g) return g.tid ~= nil end},
  {key = "inviteName", text = function() return L.MENU_INVITE_NAME end,
    run = function() ask("TAVERNHOLDEM_INVITE_NAME", L.ASK_INVITE, function(name) if name ~= "" then ns.Game.Invite(name) end end) end,
    when = function(g) return not g.practice end},
  {key = "handoff", text = function() return L.MENU_HANDOFF end,
    run = function() ask("TAVERNHOLDEM_HANDOFF", L.ASK_HANDOFF, function(name) if name ~= "" then ns.Game.Handoff(name) end end) end,
    when = function(g) return ns.Game.IsHost() and not g.practice end},
  {key = "close", text = function() return L.MENU_CLOSE end, run = function() ns.Game.Close() end,
    when = function(g) return ns.Game.IsHost() end},
  {key = "minimap", text = function() return L.MENU_MINIMAP:format(onOff(ns.Minimap and ns.Minimap.Shown())) end,
    run = function() ns.Minimap.SetShown(not ns.Minimap.Shown()) end, when = function() return ns.Minimap ~= nil end},
  {key = "size", text = function() return L.MENU_SIZE:format(math.floor(UI.GetScale() * 100 + 0.5)) end,
    run = function() UI.SetScale(1, true) end},
  {key = "help", text = function() return L.MENU_HELP end, run = function() ns.PrintHelp() end},
  {key = "debug", text = function() return L.MENU_DEBUG:format(onOff(ns.debug)) end, run = function() ns.ToggleDebug() end},
}
local MENU_W, MENU_ROW = 210, 22

local function createMenu()
  bMenu = button(canvas, L.MENU_BTN, 64, 20, function() UI.ToggleMenu() end)
  bMenu:SetPoint("TOPRIGHT", -10, -2)
  menu = CreateFrame("Frame", nil, canvas)
  menu:SetFrameLevel(canvas:GetFrameLevel() + 40)
  menu:SetPoint("TOPRIGHT", bMenu, "BOTTOMRIGHT", 0, -2)
  menu:SetWidth(MENU_W)
  local bg = texture(menu, "BACKGROUND", nil, 0.04, 0.04, 0.05, 0.96); bg:SetAllPoints()
  local edge = texture(menu, "BORDER", nil, 0.55, 0.45, 0.2, 1)
  edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1)
  menu.items = {}
  for k, item in ipairs(MENU_ITEMS) do
    local b = button(menu, "", MENU_W - 8, MENU_ROW - 2, function() menu:Hide(); item.run(); UI.Refresh() end)
    b.item = item
    menu.items[k] = b
  end
  menu:Hide()
end

function UI.OpenMenu()
  if menu and menu:IsShown() then menu:Hide() end
  UI.ToggleMenu()
end

function UI.ToggleMenu()
  if not menu then return end
  if menu:IsShown() then menu:Hide(); return end
  local g, n = G(), 0
  for _, b in ipairs(menu.items) do
    if not b.item.when or b.item.when(g) then
      b:ClearAllPoints(); b:SetPoint("TOP", menu, "TOP", 0, -4 - n * MENU_ROW)
      b:SetText(b.item.text()); b:Show()
      n = n + 1
    else
      b:Hide()
    end
  end
  menu:SetHeight(8 + n * MENU_ROW)
  menu:Show()
end

local function createTable()
  felt = CreateFrame("Frame", nil, canvas)
  felt:SetSize(FELT_W + 24, FELT_H + 24)
  felt:SetPoint("CENTER", canvas, "TOP", 0, FELT_Y)
  -- wooden rim, felt, a darker inner line
  local rim = oval(felt, "BACKGROUND", FELT_W + 24, FELT_H + 24, 0.36, 0.22, 0.11, 1, "Interface\\FrameGeneral\\UI-Background-Marble")
  rim:SetPoint("CENTER")
  local cloth = oval(felt, "BORDER", FELT_W, FELT_H, 0.12, 0.42, 0.22, 1, "Interface\\FrameGeneral\\UI-Background-Rock")
  cloth:SetPoint("CENTER")
  local inner = oval(felt, "ARTWORK", FELT_W - 70, FELT_H - 60, 0.10, 0.36, 0.19, 0.55)
  inner:SetPoint("CENTER")

  -- centre zone: one line for the pot (during the showdown the winner banner takes it), the board
  potText = font(felt, "GameFontNormalLarge"); potText:SetPoint("CENTER", 0, POT_Y)
  for k = 1, 5 do
    local c = makeCard(felt, 40, 56)
    c:SetPoint("CENTER", (k - 3) * 46, BOARD_Y)
    c:SetFrameLevel(felt:GetFrameLevel() + 2)
    boardCards[k] = c
  end
  banner = font(felt, "GameFontNormal"); banner:SetPoint("CENTER", 0, POT_Y); banner:SetWidth(300); banner:SetWordWrap(false)
  waitText = font(felt, "GameFontHighlight"); waitText:SetPoint("CENTER", 0, BOARD_Y)
  for i = 1, MAX_SEATS do seats[i] = makeSeat(felt) end
  -- rebuy, under my seat (only at 0 chips and not in a hand)
  bRebuy = button(felt, L.REBUY_BTN:format(ns.Game and ns.Game.START_CHIPS or 1000), 140, 22, function() ns.Game.Rebuy() end)
  bRebuy:SetPoint("TOP", felt, "CENTER", 0, SLOTS[0].seat[2] - SEAT_H / 2 - 6)
  bRebuy:SetFrameLevel(felt:GetFrameLevel() + 6)
  bRebuy:Hide()

  -- my cards, large, bottom left
  for k = 1, 2 do
    local c = makeCard(canvas, 60, 84)
    c:SetPoint("BOTTOMLEFT", 16 + (k - 1) * 66, 96)
    myCards[k] = c
  end
  handName = font(canvas, "GameFontNormal"); handName:SetPoint("BOTTOMLEFT", 18, 76)
  header = font(canvas, "GameFontDisableSmall"); header:SetPoint("BOTTOMLEFT", 14, 42)
  -- status line: between "Stand up" (left) and "Invite group" + "Menu" (right); long names are cut
  topStatus = font(canvas, "GameFontNormalLarge"); topStatus:SetPoint("TOPLEFT", 116, -5); topStatus:SetPoint("TOPRIGHT", -194, -5)
  topStatus:SetJustifyH("CENTER"); topStatus:SetWordWrap(false)
  statusText = font(canvas, "GameFontHighlight"); statusText:SetPoint("BOTTOMRIGHT", -16, 72); statusText:SetJustifyH("RIGHT")

  local Game = ns.Game
  -- Action bar: row 2 (big buttons), row 1 (amount: slider, box, 1/2 pot, pot, all-in)
  bRaise = button(canvas, L.RAISE, 126, 28, function()
    local lg = myLegal(); if not lg or not lg.canRaise then return end
    local v = clampAmount(readAmount(), lg)
    if v >= lg.maxTo then Game.Do("allin") else Game.Do("raise", v) end
  end)
  bRaise:SetPoint("BOTTOMRIGHT", -24, 12)   -- room for the size grip in the corner
  bCall = button(canvas, L.CHECK, 136, 28, function()
    local lg = myLegal(); if not lg then return end
    Game.Do(lg.check and "check" or "call")
  end)
  bCall:SetPoint("RIGHT", bRaise, "LEFT", -6, 0)
  bFold = button(canvas, L.FOLD, 92, 28, function() Game.Do("fold") end)
  bFold:SetPoint("RIGHT", bCall, "LEFT", -6, 0)

  bAllin = button(canvas, L.ALLIN, 58, 20, function()
    local lg = myLegal(); if lg and lg.canRaise then setAmount(lg.maxTo) end
  end)
  bAllin:SetPoint("BOTTOMRIGHT", -24, 46)
  bPot = button(canvas, L.POT_BTN, 46, 20, function()
    local lg = myLegal(); if lg and lg.canRaise then setAmount(potRaise(lg, 1)) end
  end)
  bPot:SetPoint("RIGHT", bAllin, "LEFT", -3, 0)
  bHalf = button(canvas, L.HALF_POT, 52, 20, function()
    local lg = myLegal(); if lg and lg.canRaise then setAmount(potRaise(lg, 0.5)) end
  end)
  bHalf:SetPoint("RIGHT", bPot, "LEFT", -3, 0)
  amount = CreateFrame("EditBox", nil, canvas, "InputBoxTemplate")
  amount:SetSize(58, 20); amount:SetPoint("RIGHT", bHalf, "LEFT", -8, 0); amount:SetAutoFocus(false); amount:SetNumeric(true)
  amount:SetScript("OnEnterPressed", function(s) s:ClearFocus(); bRaise:Click() end)
  amount:SetScript("OnEscapePressed", amount.ClearFocus)
  amount:SetScript("OnTextChanged", function(s, user)
    if not user then return end
    local v = tonumber(s:GetText())
    if v then settingSlider = true; slider:SetValue(v); settingSlider = false end
  end)
  slider = CreateFrame("Slider", nil, canvas, "BackdropTemplate")
  slider:SetOrientation("HORIZONTAL"); slider:SetSize(150, 16)
  slider:SetPoint("RIGHT", amount, "LEFT", -12, 0)
  if slider.SetBackdrop then
    slider:SetBackdrop({bgFile = "Interface\\Buttons\\UI-SliderBar-Background", edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
      tile = true, tileSize = 8, edgeSize = 8, insets = {left = 3, right = 3, top = 6, bottom = 6}})
  end
  slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  slider:SetMinMaxValues(0, 1); slider:SetValueStep(1)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:SetScript("OnValueChanged", function(_, v)
    if settingSlider then return end
    amount:SetText(tostring(math.floor(v + 0.5)))
  end)

  bHost = button(canvas, L.PAUSE, 76, 22, function() Game.Pause() end)
  bHost:SetPoint("BOTTOMLEFT", 14, 12)
  bBack = button(canvas, L.BACK, 112, 22, function() Game.Back() end)
  bBack:SetPoint("LEFT", bHost, "RIGHT", 4, 0)
  bInvite = button(canvas, L.INVITE_BTN, 112, 20, function() Game.Invite() end)
  bInvite:SetPoint("TOPRIGHT", bMenu, "TOPLEFT", -4, 0)
  bLeave = button(canvas, L.LEAVE_BTN, 100, 20, function() Game.Leave() end)
  bLeave:SetPoint("TOPLEFT", 10, -2)

  -- smooth time bar
  local acc = 0
  frame:SetScript("OnUpdate", function(_, e)
    acc = acc + e
    if acc < 0.1 then return end
    acc = 0
    UI.UpdateTimer()
  end)
end

local function createLobby()
  local Game, Lobby = ns.Game, ns.Lobby
  lobby = CreateFrame("Frame", nil, canvas)
  lobby:SetPoint("TOPLEFT", 0, -2); lobby:SetPoint("BOTTOMRIGHT")
  local function text(template, x, y)
    local fs = lobby:CreateFontString(nil, "OVERLAY", template); fs:SetPoint("TOPLEFT", x, y); fs:SetJustifyH("LEFT")
    return fs
  end
  -- Way 1: practice against the AI (works alone, without the group)
  lobby.practiceTitle = text("GameFontNormal", 20, -10); lobby.practiceTitle:SetText(L.PRACTICE_TITLE)
  lobby.levels = {}
  for k, level in ipairs({"easy", "medium", "hard"}) do
    local b = CreateFrame("Button", nil, lobby, "UIPanelButtonTemplate")
    b:SetSize(96, 22); b:SetPoint("TOPLEFT", 20 + (k - 1) * 102, -30); b:SetText(L["AI_" .. level:upper()])
    b:SetScript("OnClick", function() Game.Practice(level) end)
    lobby.levels[k] = b
  end
  lobby.practiceChips = text("GameFontDisableSmall", 334, -36)
  -- Way 2: play with the group
  local G0 = -66
  lobby.groupTitle = text("GameFontNormalLarge", 20, G0); lobby.groupTitle:SetText(L.GROUP_TITLE)
  lobby.tablesTitle = text("GameFontNormal", 20, G0 - 24); lobby.tablesTitle:SetText(L.LOBBY_TABLES)
  lobby.none = text("GameFontDisableSmall", 20, G0 - 46)
  lobby.tables = {}
  for i = 1, LOBBY_TABLES do
    local y = G0 - 44 - (i - 1) * 26
    local r = {label = text("GameFontHighlight", 20, y - 4)}
    r.label:SetWidth(W - 160); r.label:SetWordWrap(false)
    r.join = CreateFrame("Button", nil, lobby, "UIPanelButtonTemplate")
    r.join:SetSize(110, 22); r.join:SetPoint("TOPRIGHT", -20, y); r.join:SetText(L.JOIN_BTN)
    r.join:SetScript("OnClick", function() if r.host then Lobby.JoinTable(r.host) end end)
    lobby.tables[i] = r
  end
  local yMembers = G0 - 58 - LOBBY_TABLES * 26
  lobby.membersTitle = text("GameFontNormal", 20, yMembers); lobby.membersTitle:SetText(L.ONLINE_TITLE)
  lobby.hint = text("GameFontHighlightSmall", 20, yMembers - 22); lobby.hint:SetWidth(W - 40); lobby.hint:SetWordWrap(true)
  lobby.members = {}
  for i = 1, LOBBY_MEMBERS do
    local y = yMembers - 20 - (i - 1) * 22
    local cb = CreateFrame("CheckButton", nil, lobby, "UICheckButtonTemplate")
    cb:SetSize(22, 22); cb:SetPoint("TOPLEFT", 16, y)
    cb.label = lobby:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    cb.label:SetPoint("LEFT", cb, "RIGHT", 4, 0); cb.label:SetWidth(W - 80); cb.label:SetJustifyH("LEFT")
    cb:SetScript("OnClick", function(self) if self.member then Lobby.SetSkip(self.member, not self:GetChecked()) end end)
    lobby.members[i] = cb
  end
  lobby.open = CreateFrame("Button", nil, lobby, "UIPanelButtonTemplate")
  lobby.open:SetSize(160, 28); lobby.open:SetPoint("BOTTOM", 0, 14); lobby.open:SetText(L.OPEN_BTN)
  lobby.open:SetScript("OnClick", function()
    local b = ns.db.blinds or {}
    Game.Open(b[1], b[2])
  end)
  -- blinds for the next table (/poker open small big): each click the next step
  lobby.blinds = CreateFrame("Button", nil, lobby, "UIPanelButtonTemplate")
  lobby.blinds:SetSize(120, 28); lobby.blinds:SetPoint("RIGHT", lobby.open, "LEFT", -10, 0)
  lobby.blinds:SetScript("OnClick", function()
    local b, next = ns.db.blinds or {10, 20}, 1
    for k, s in ipairs(BLIND_STEPS) do if s[1] == b[1] and s[2] == b[2] then next = k % #BLIND_STEPS + 1 end end
    ns.db.blinds = {BLIND_STEPS[next][1], BLIND_STEPS[next][2]}
    UI.RefreshLobby()
  end)
  lobby:Hide()
end

-------------------------------------------------------------------------------------------
-- Window size (0.5.1). The whole table lies on one canvas of W x H that is scaled as a piece:
-- seats, cards, chips, buttons and fonts grow and shrink together, so the fixed zones keep
-- their distances at every size. The window is resizable with a grip at the bottom right (like
-- Blizzard's chat frames: SetResizable, SetResizeBounds, StartSizing), keeps its aspect ratio,
-- never gets bigger than the screen and remembers the scale in TavernHoldemDB.scale.
-- Out of combat only, like TankList: the grip hides while in combat.
-------------------------------------------------------------------------------------------
local MIN_SCALE, MAX_SCALE = 0.8, 1.6     -- 0.8: the smallest text (10) is still 8 units high
UI.W, UI.H, UI.MIN_SCALE, UI.MAX_SCALE = W, H, MIN_SCALE, MAX_SCALE
local resizing

local function inCombat() return InCombatLockdown and InCombatLockdown() and true or false end

-- Scale range for this screen: at most what fits UIParent (with a small margin).
local function scaleRange()
  local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
  local hi = MAX_SCALE
  if type(sw) == "number" and type(sh) == "number" and sw > 0 and sh > 0 then
    hi = math.min(MAX_SCALE, sw * 0.98 / W, (sh * 0.98 - TITLE_H) / (H - TITLE_H))
  end
  return math.min(MIN_SCALE, hi), hi
end

local function clampScale(k)
  local lo, hi = scaleRange()
  return math.max(lo, math.min(hi, tonumber(k) or 1))
end

-- Scale the canvas. Anchor offsets count in the canvas' own (scaled) units: the title bar
-- offset is divided by k so the canvas always starts right under the title bar.
local function scaleCanvas(k)
  canvas:SetScale(k)
  canvas:ClearAllPoints(); canvas:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -TITLE_H / k)
end

-- Set the size (as scale of W x H); save = remember it in the SavedVariables.
function UI.SetScale(k, save)
  if not frame then return end
  k = clampScale(k)
  scaleCanvas(k)
  frame:SetSize(W * k, TITLE_H + (H - TITLE_H) * k)
  if save then ns.db.scale = k end
  return k
end

function UI.GetScale() return canvas and canvas:GetScale() or 1 end

local function finishResize()
  if not resizing then return end
  resizing = nil
  frame:StopMovingOrSizing()
  local k = math.min((frame:GetWidth() or W) / W, ((frame:GetHeight() or H) - TITLE_H) / (H - TITLE_H))
  UI.SetScale(k, true)
  local p, _, rp, x, y = frame:GetPoint(); ns.db.pos = {p, rp, x, y}
end

local function createGrip()
  grip = CreateFrame("Button", nil, canvas)
  grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetFrameLevel(canvas:GetFrameLevel() + 10)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function(_, button)
    if button ~= "LeftButton" or inCombat() then return end
    local lo, hi = scaleRange()
    local function hOf(k) return TITLE_H + (H - TITLE_H) * k end
    if frame.SetResizeBounds then frame:SetResizeBounds(W * lo, hOf(lo), W * hi, hOf(hi))
    elseif frame.SetMinResize then frame:SetMinResize(W * lo, hOf(lo)); frame:SetMaxResize(W * hi, hOf(hi)) end
    resizing = true
    frame:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function(_, button) if button == "LeftButton" then finishResize() end end)
  grip:SetScript("OnHide", finishResize)
  grip:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine(L.SIZE_GRIP, 1, 1, 1); GameTooltip:Show()
  end)
  grip:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  -- while dragging: the content follows (aspect kept, the window snaps to it when let go)
  frame:SetScript("OnSizeChanged", function(_, w, h)
    if resizing and w and h then scaleCanvas(clampScale(math.min(w / W, (h - TITLE_H) / (H - TITLE_H)))) end
  end)
  frame:RegisterEvent("PLAYER_REGEN_DISABLED"); frame:RegisterEvent("PLAYER_REGEN_ENABLED")
  frame:SetScript("OnEvent", function(_, ev)
    if ev == "PLAYER_REGEN_DISABLED" then finishResize(); grip:Hide() else grip:Show() end
  end)
  if inCombat() then grip:Hide() end
end

local function create()
  local ok, f = pcall(CreateFrame, "Frame", "TavernHoldemFrame", UIParent, "BasicFrameTemplateWithInset")
  if not ok or not f then f = CreateFrame("Frame", "TavernHoldemFrame", UIParent, "BackdropTemplate") end
  frame = f
  frame:SetSize(W, H)
  frame:SetResizable(true)
  canvas = CreateFrame("Frame", nil, frame)
  canvas:SetSize(W, H - TITLE_H); canvas:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -TITLE_H)
  frame:SetFrameStrata("MEDIUM"); frame:SetToplevel(true)
  frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton"); frame:SetClampedToScreen(true)
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(s)
    s:StopMovingOrSizing(); local p, _, rp, x, y = s:GetPoint(); ns.db.pos = {p, rp, x, y}
  end)
  local pos = ns.db.pos
  if pos then frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else frame:SetPoint("CENTER") end
  tinsert(UISpecialFrames, "TavernHoldemFrame")
  local title = frame.TitleText or frame.title
  if type(title) ~= "table" then
    title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal"); title:SetPoint("TOP", 0, -6)
  end
  title:SetText(L.TITLE)
  if type(frame.CloseButton) ~= "table" then
    closeButton = CreateFrame("Button", nil, frame, "UIPanelCloseButton"); closeButton:SetPoint("TOPRIGHT", 2, 2)
  end
  createMenu()
  createTable()
  createLobby()
  createGrip()
  UI.SetScale(ns.db.scale or 1)   -- saved size, or the standard size (smaller if the screen is small)
  frame:SetScript("OnShow", function() UI.Refresh() end)
  frame:Hide()
end

-------------------------------------------------------------------------------------------
-- Refresh
-------------------------------------------------------------------------------------------
local STATUS = {f = "ST_FOLD", A = "ST_ALLIN", o = "ST_OUT", w = "ST_AWAY", x = "ST_LEFT"}

-- Action texts at the seats: the last action of every player in the current betting round
-- ("calls 20" at the seat of the one who called). A new round or a new hand clears them. An
-- action that closed the previous round arrives together with the new board: not shown.
local seatAction, streetKey, actionKey = {}, nil, nil

local function actionText(l)
  if l.action == "check" then return L.ACT_CHECK
  elseif l.action == "call" then return L.ACT_CALL:format(l.amount or 0)
  elseif l.action == "raise" then return color(YELLOW, L.ACT_RAISE:format(l.amount or 0)) end
  -- fold: the status in the chips line says "folded"
end

local function trackActions(g, snap)
  local sk = snap.phase ~= "idle" and (snap.hand .. ":" .. #snap.board) or nil
  local fresh = sk ~= streetKey
  if fresh then streetKey = sk; seatAction = {} end
  local l = g.last
  local ak = l and sk and (sk .. ":" .. l.seat .. ":" .. l.action .. ":" .. (l.amount or 0)) or nil
  if ak ~= actionKey then
    actionKey = ak
    if ak and not fresh then seatAction[l.seat] = actionText(l) end
  end
end

-- Screen position (0 = bottom centre, clockwise) of seat i: me at the bottom, the others
-- spread evenly in seat order (clockwise = to my left first, like at a real table).
local function slot(i, me, n)
  local k = ((i - (me or 1)) % n)
  return math.floor(k * MAX_SEATS / n + 0.5) % MAX_SEATS
end

local function placeSeat(s, p)
  local z = SLOTS[p]
  s:ClearAllPoints(); s:SetPoint("CENTER", felt, "CENTER", z.seat[1], z.seat[2])
  s.bet:ClearAllPoints(); s.bet:SetPoint(z.bet[1], felt, "CENTER", z.bet[2], z.bet[3])
  s.dealer:ClearAllPoints(); s.dealer:SetPoint("CENTER", felt, "CENTER", z.dealer[1], z.dealer[2])
  for k, c in ipairs(s.cards) do
    c:ClearAllPoints(); c:SetPoint("CENTER", felt, "CENTER", z.cards[1] + (k - 1.5) * CARD_GAP, z.cards[2])
  end
end

-- Winners of the shown result: name -> amount; best five cards of the first winner.
local function results(g, snap)
  if not (g.results and g.resultHand == snap.hand) then return nil end
  local won, first, cat = {}, nil, nil
  for _, r in ipairs(g.results) do
    local share = math.floor(r.amount / #r.names)
    for _, n in ipairs(r.names) do won[n] = (won[n] or 0) + share end
    if not first then first, cat = r, r.cat end
  end
  local best, name = {}, nil
  if first and cat and cat >= 0 then
    local hole = g.reveal and g.reveal[first.names[1]] and Engine.ParseCards(g.reveal[first.names[1]])
    if first.names[1] == ns.me and g.hole and g.hole.hand == snap.hand then hole = g.hole.cards end
    if hole then
      local n, five = ns.Game.BestHand(hole, snap.board)
      name = n
      for _, c in ipairs(five or {}) do best[c] = true end
    end
  end
  return {won = won, first = first, best = best, name = name}
end

local function hideTable()
  felt:Hide()
  for _, c in ipairs(myCards) do c:Set(nil) end
  for _, b in ipairs({bFold, bCall, bRaise, bHalf, bPot, bAllin, bHost, bBack, bLeave, amount, slider}) do b:Hide() end
  handName:SetText(""); header:SetText(""); statusText:SetText(""); topStatus:SetText("")
end

local lastTurnKey
function UI.Refresh()
  if not frame or not frame:IsShown() then return end
  local g, Game = G(), ns.Game
  local snap = g.tid and g.snap
  local roster = Game.ViewRoster()
  bInvite:SetShown(Game.IsHost() and not g.practice)
  if not g.tid then
    hideTable()
    UI.RefreshLobby()
    return
  end
  lobby:Hide()
  felt:Show()
  if not snap then
    hideTable(); felt:Show(); bLeave:Show()
    for _, s in ipairs(seats) do s:Hide(); s.bet:Hide(); s.dealer:Hide(); s.cards[1]:Set(nil); s.cards[2]:Set(nil) end
    for _, c in ipairs(boardCards) do c:Set(nil) end
    potText:SetText(""); banner:SetText(""); bRebuy:Hide()
    waitText:SetText(L.WAIT_PLAYERS)
    statusText:SetText(g.status or "")
    UI.Tick()
    return
  end
  waitText:SetText("")
  bLeave:Show()
  local who = g.practice and L.PRACTICE_HEADER:format(ns.Net.Short(g.bot or "?")) or L.TABLE_OF:format(ns.Net.Short(g.host))
  header:SetText(L.BLINDS:format(snap.sb, snap.bb) .. "   " .. (snap.hand > 0 and L.HAND:format(snap.hand) or "") .. "   " .. who)
  local res = results(g, snap)
  -- Pot and board. The pot is everything put in during this hand, the bets in front of the
  -- seats included (they are part of it, shown where they lie; not counted twice).
  local total = 0
  for _, s in ipairs(snap.seats) do total = total + s.total end
  for k, c in ipairs(boardCards) do
    local card = snap.board[k]
    c:Set(card, res and res.best[card], res and res.name and not res.best[card])
  end
  -- Banner: winner and hand name during the showdown pause
  if res and res.first then
    local who = {}
    for _, n in ipairs(res.first.names) do who[#who + 1] = ns.Net.Short(n) end
    local t = (#who > 1 and L.BANNER_SPLIT or L.BANNER):format(table.concat(who, ", "), res.first.amount)
    if res.name then t = t .. " - " .. res.name end
    banner:SetText(color(YELLOW, t))
    potText:SetText("")                 -- the banner takes the pot line
  else
    banner:SetText("")
    potText:SetText(total > 0 and L.POT:format(total) or "")
  end
  trackActions(g, snap)
  -- Seats
  local me = Game.ViewIndex(ns.me)
  local n = #roster
  for i, s in ipairs(seats) do
    local name, st = roster[i], snap.seats[i]
    if name and st and i <= n then
      placeSeat(s, slot(i, me, n))
      s:Show()
      local out = st.status == "f" or st.status == "o" or st.status == "w" or st.status == "x"
      local short = ns.Net.Short(name)
      s.name:SetText(name == ns.me and color(YELLOW, short) or out and color(MUTED, short) or short)
      local key = (st.chips == 0 and (st.status == "o" or snap.phase == "idle")) and "ST_SPECTATOR" or STATUS[st.status]
      local info = key and ("  " .. color(MUTED, L[key])) or ""
      if res and res.won[name] then info = "  " .. color(GREEN, L.WON:format(res.won[name])) end
      s.chips:SetText(tostring(st.chips) .. info)
      local active = snap.phase ~= "idle" and snap.toAct == i
      local winner = res and res.won[name]
      s.glow:SetShown(active or winner and true or false)
      if winner then s.glow:SetVertexColor(1, 0.82, 0.1, 1) elseif active then s.glow:SetVertexColor(0.4, 1, 0.4, 0.95) end
      if active and i == me then
        if not s.pulsing then s.pulse:Play(); s.pulsing = true end
      elseif s.pulsing then
        s.pulse:Stop(); s.pulsing = false; s.glow:SetAlpha(1)
      end
      s.timer:SetShown(active and true or false)
      s:SetAlpha(out and 0.6 or 1)
      s.action:SetText(snap.phase ~= "idle" and seatAction[i] or "")
      if st.bet > 0 then s.bet:SetAmount(st.bet); s.bet:Show() else s.bet:Hide() end
      s.dealer:SetShown(snap.button == i)
      -- small cards: backs while the player is in the hand, faces at the showdown
      local shown = g.reveal and res and g.reveal[name] and Engine.ParseCards(g.reveal[name])
      for k, c in ipairs(s.cards) do
        if i == me then c:Set(nil)
        elseif shown then c:Set(shown[k], res.best[shown[k]] and winner, false)
        elseif snap.phase ~= "idle" and (st.status == "a" or st.status == "A") then c:Set("back")
        else c:Set(nil) end
      end
    else
      s:Hide(); s.bet:Hide(); s.dealer:Hide(); s.cards[1]:Set(nil); s.cards[2]:Set(nil); s.action:SetText("")
      if s.pulsing then s.pulse:Stop(); s.pulsing = false end
    end
  end
  -- Rebuy at my seat: at 0 chips and nothing of mine in the pot (Game.Rebuy checks it again)
  local mine = me and snap.seats[me]
  bRebuy:SetShown(mine and mine.chips == 0 and (snap.phase == "idle" or mine.status == "o") and true or false)
  -- My cards (running or just finished hand)
  local hole = g.hole and g.hole.hand == snap.hand and g.hole.cards
  if hole and #hole == 2 then
    local folded = me and snap.seats[me] and snap.seats[me].status == "f"
    for k, c in ipairs(myCards) do c:Set(hole[k], res and res.best[hole[k]] and res.won[ns.me], folded) end
    handName:SetText(#snap.board >= 3 and (Game.BestHand(hole, snap.board) or "") or "")
  else
    for _, c in ipairs(myCards) do c:Set(nil) end
    handName:SetText("")
  end
  -- Action bar
  local lg = myLegal()
  for _, b in ipairs({bFold, bCall, bRaise, bHalf, bPot, bAllin}) do b:Show(); b:SetEnabled(lg ~= nil) end
  amount:Show(); slider:Show()
  if lg then
    bCall:SetText(lg.check and L.CHECK or L.CALL:format(lg.call))
    bRaise:SetText(lg.curBet == 0 and L.BET or L.RAISE)
    -- All-in only when raising is allowed: else it would silently call or check.
    for _, b in ipairs({bRaise, bHalf, bPot, bAllin}) do b:SetEnabled(lg.canRaise) end
    enable(slider, lg.canRaise)
    local key = snap.hand .. ":" .. snap.phase .. ":" .. snap.curBet
    if key ~= lastTurnKey then
      lastTurnKey = key
      if lg.canRaise then
        settingSlider = true
        slider:SetMinMaxValues(lg.minTo, lg.maxTo); slider:SetValueStep(math.max(1, snap.bb))
        settingSlider = false
        setAmount(lg.minTo)
      else
        amount:SetText("")
      end
    end
  else
    bCall:SetText(L.CHECK)
    enable(slider, false)
  end
  if Game.IsHost() then bHost:Show(); bHost:SetText(g.paused and L.RESUME or L.PAUSE) else bHost:Hide() end
  if me and snap.seats[me] and snap.seats[me].status == "w" then bBack:Show() else bBack:Hide() end
  UI.UpdateTimer()
  UI.Tick()
end

-- Time bar of the active seat (smooth, from OnUpdate).
function UI.UpdateTimer()
  local g = G()
  local snap = g.tid and g.snap
  if not frame or not snap or snap.phase == "idle" or not snap.toAct then return end
  local s = seats[snap.toAct]
  if not s then return end
  local left = math.max(0, (g.deadline or 0) - GetTime())
  local max = g.turnMax or ns.Game.TURN_TIME      -- 15 s for a player who timed out before
  s.timer:SetMinMaxValues(0, max)
  s.timer:SetValue(left)
  local f = left / max
  if f > 0.34 then s.timer:SetStatusBarColor(0.25, 0.85, 0.3) elseif f > 0.17 then s.timer:SetStatusBarColor(1, 0.8, 0.1)
  else s.timer:SetStatusBarColor(0.95, 0.2, 0.15) end
end

-- Status line at the top (every second), errors at the bottom right.
local KIND_COLOR = {turn = GREEN, wait = "ffffffff", info = YELLOW, warn = "ffff8040"}
function UI.Tick()
  if not frame or not frame:IsShown() then return end
  local g = G()
  local line, kind = ns.Game.StatusLine()
  topStatus:SetText(g.tid and color(KIND_COLOR[kind] or "ffffffff", line) or "")
  statusText:SetText(g.status and color("ffff6060", g.status) or "")
end

-------------------------------------------------------------------------------------------
-- Your turn: sound, taskbar flash, window, glow (the glow is in Refresh). 10 s left: soft sound.
-------------------------------------------------------------------------------------------
local function play(sound, channel)
  if ns.db and ns.db.sound == false then return end
  local id = (SOUNDKIT and SOUNDKIT[sound[1]]) or sound[2]
  if PlaySound then pcall(PlaySound, id, channel) end
  UI.lastSound = sound[1]
end

local function myTurn(snap)
  local i = ns.Game.ViewIndex(ns.me)
  return snap and i and snap.phase ~= "idle" and snap.toAct == i
end

function UI.OnState(snap)
  local g = G()
  if myTurn(snap) then
    if not g.turnAlerted then
      g.turnAlerted, g.turnWarned = true, false
      play(SOUND_TURN, "Master")
      if FlashClientIcon then pcall(FlashClientIcon) end
      if frame == nil or not frame:IsShown() then UI.Show() end
    end
  else
    g.turnAlerted = nil
  end
end

function UI.TurnTick()
  local g = G()
  if not g.tid or not g.turnAlerted or g.turnWarned or not myTurn(g.snap) or g.waiting then return end
  local left = (g.deadline or 0) - GetTime()
  if left <= 10 and left > 0 then
    g.turnWarned = true
    play(SOUND_WARN, "SFX")
  end
end

-------------------------------------------------------------------------------------------
-- Lobby: open tables of the group and the online members with their tick boxes.
-------------------------------------------------------------------------------------------
function UI.RefreshLobby()
  local Lobby = ns.Lobby
  lobby:Show()
  lobby.practiceChips:SetText(L.PRACTICE_CHIPS:format(ns.Game.PracticeChips()))
  local b = ns.db.blinds or {10, 20}
  lobby.blinds:SetText(L.BLINDS:format(b[1] or 10, b[2] or 20))
  local tables = Lobby.OpenTables()
  lobby.none:SetText(#tables == 0 and L.LOBBY_NONE or "")
  for i, r in ipairs(lobby.tables) do
    local t = tables[i]
    r.host = t and t.host
    if t then
      r.label:SetText(L.LOBBY_TABLE:format(ns.Net.Short(t.host), t.sb, t.bb, t.n))
      r.label:Show(); r.join:Show()
    else
      r.label:Hide(); r.join:Hide()
    end
  end
  local hint = Lobby.Hint()
  local list = hint and {} or Lobby.List()
  local shown = {}
  for _, m in ipairs(list) do if m.online == true then shown[#shown + 1] = m end end
  if not hint and #shown == 0 then hint = L.NOBODY_ONLINE end
  lobby.hint:SetText(hint or "")
  for i, cb in ipairs(lobby.members) do
    local m = shown[i]
    cb.member = m and m.name
    if m then
      cb:Show(); cb:SetChecked(not m.skip)
      cb.label:SetText(m.skip and color(MUTED, ns.Net.Short(m.name)) or ns.Net.Short(m.name))
    else
      cb:Hide(); cb.label:SetText("")
    end
  end
end

-- Every slash command (Main.lua) and the place in the window that does the same; DESIGN.md
-- section 5 has the table for people, tests/test_commands.lua keeps both complete.
UI.COMMANDS = {
  show = "minimapButton",                            -- minimap button: click window on/off, right-click menu
  minimap = "menu.minimap",                          -- menu "Minimap button: on/off"; drag it to move it
  open = "lobbyOpen", new = "lobbyOpen",             -- "Open a table" with the blinds button next to it
  invite = "invite", inv = "invite",                 -- "Invite group"; one member: menu "Invite a member ..."
  join = "lobbyJoin", accept = "lobbyJoin",          -- "Join" in the list of tables, and the invitation popup
  leave = "leave",                                   -- "Stand up"
  host = "menu.handoff", dealer = "menu.handoff",
  ki = "level1", ai = "level1",                      -- Easy / Medium / Hard
  rebuy = "rebuy",                                   -- under my seat at 0 chips
  pause = "host",                                    -- "Pause" / "Deal" (dealer)
  close = "menu.close",
  letters = "menu.letters",
  status = "menu.status",
  sound = "menu.sound",
  debug = "menu.debug",
  help = "menu.help",
}

-- Named regions of the window, for the layout test and the mock pictures (tests/).
function UI.Regions()
  local r = {felt = felt, lobby = lobby, menu = menu, pot = potText, banner = banner, board = boardCards, seatList = seats,
    topStatus = topStatus, status = statusText, header = header, handName = handName, rebuy = bRebuy, gear = bMenu,
    blinds = lobby and lobby.blinds, myCard1 = myCards[1], myCard2 = myCards[2], fold = bFold, call = bCall, raise = bRaise,
    half = bHalf, potBtn = bPot, allin = bAllin, amount = amount, slider = slider, host = bHost, back = bBack,
    invite = bInvite, leave = bLeave, wait = waitText, window = frame, close = frame and (frame.CloseButton or closeButton)}
  if lobby then
    r.lobbyOpen = lobby.open
    for k, b in ipairs(lobby.levels) do r["level" .. k] = b end
    r.lobbyJoin = lobby.tables[1].join
  end
  if menu then for _, b in ipairs(menu.items) do r["menu." .. b.item.key] = b end end
  r.minimapButton = ns.Minimap and ns.Minimap.Button()
  r.canvas, r.grip = canvas, grip
  for i, s in ipairs(seats) do
    r["seat" .. i] = s; r["seat" .. i .. ".bet"] = s.bet; r["seat" .. i .. ".dealer"] = s.dealer
    r["seat" .. i .. ".card1"] = s.cards[1]; r["seat" .. i .. ".card2"] = s.cards[2]
    r["seat" .. i .. ".name"] = s.name; r["seat" .. i .. ".chips"] = s.chips; r["seat" .. i .. ".action"] = s.action
    r["seat" .. i .. ".timer"] = s.timer
  end
  for k, c in ipairs(boardCards) do r["board" .. k] = c end
  return r
end

function UI.IsShown() return frame ~= nil and frame:IsShown() and true or false end

function UI.Show()
  if not frame then create() end
  frame:Show()
  if not ns.G.tid then ns.Lobby.Probe() end
  UI.Refresh()
end

function UI.Toggle()
  if not frame then create() end
  if frame:IsShown() then frame:Hide() else UI.Show() end
end

function UI.ShowInvite(inv)
  if not StaticPopupDialogs or not StaticPopup_Show then return end
  StaticPopupDialogs.TAVERNHOLDEM_INVITE = StaticPopupDialogs.TAVERNHOLDEM_INVITE or {
    text = "%s", button1 = L.JOIN, button2 = L.DECLINE,
    OnAccept = function() ns.Game.Join() end, OnCancel = function() ns.Game.Decline() end,
    timeout = 60, whileDead = true, hideOnEscape = true, preferredIndex = 3,
  }
  StaticPopup_Show("TAVERNHOLDEM_INVITE", L.POPUP:format(ns.Net.Short(inv.host), inv.sb, inv.bb))
end

return UI
