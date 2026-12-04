-- Table window: board, pot, players as a list, own two cards, buttons. Movable, closable
-- (also with Escape). Cards as text with coloured suit symbols (/poker letters: letters).
local _, ns = ...
local Engine, L = ns.Engine, ns.L
local UI = {}
ns.UI = UI

local W, ROW_H, MAX_ROWS = 400, 16, 8
local CARD_FONT = "Fonts\\ARIALN.TTF"
local SUIT_SYM = {"\226\153\160", "\226\153\165", "\226\153\166", "\226\153\163"}   -- ♠ ♥ ♦ ♣
local SUIT_COL = {"ffe6e6e6", "ffff5050", "ff5aa0ff", "ff50d070"}                   -- four-colour deck
local MUTED, YELLOW, GREEN = "ff9a9a9a", "ffffd100", "ff50d070"
local frame, rows, board, pot, header, mine, mineName, statusText
local bFold, bCall, bRaise, bPot, bAllin, bHost, bBack, bInvite, amount
local lobby   -- panel shown when I am at no table: open tables of my group, online members, "open table"
local LOBBY_TABLES, LOBBY_MEMBERS = 4, 8

local function color(c, t) return "|c" .. c .. t .. "|r" end
local function G() return ns.G end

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
-- Building
-------------------------------------------------------------------------------------------
local function button(text, w, onClick)
  local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  b:SetSize(w, 22); b:SetText(text); b:SetScript("OnClick", onClick)
  return b
end

local function cardString(parent, size)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  fs:SetFont(CARD_FONT, size, "")
  return fs
end

local function readAmount()
  return math.floor(tonumber(amount:GetText()) or 0)
end

local function myLegal()
  local g = G()
  local snap = g.snap
  local i = ns.Game.SeatIndex(ns.me)
  if not snap or not i or snap.toAct ~= i or snap.phase == "idle" or g.waiting then return nil end
  local s = snap.seats[i]
  local toCall = math.max(0, snap.curBet - s.bet)
  local pot = 0
  for _, x in ipairs(snap.seats) do pot = pot + x.total end
  return {check = toCall == 0, call = math.min(toCall, s.chips), minTo = snap.minTo, maxTo = s.bet + s.chips,
    canRaise = snap.minTo > 0, pot = pot, toCall = toCall, bet = s.bet, curBet = snap.curBet}
end

local function clampAmount(v, lg)
  return math.max(lg.minTo, math.min(lg.maxTo, v))
end

local function create()
  local ok, f = pcall(CreateFrame, "Frame", "TavernHoldemFrame", UIParent, "BasicFrameTemplateWithInset")
  if not ok or not f then f = CreateFrame("Frame", "TavernHoldemFrame", UIParent, "BackdropTemplate") end
  frame = f
  frame:SetSize(W, 120 + MAX_ROWS * ROW_H + 110)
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
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton"); close:SetPoint("TOPRIGHT", 2, 2)
  end

  header = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  header:SetPoint("TOPLEFT", 14, -30); header:SetPoint("RIGHT", -128, 0); header:SetJustifyH("LEFT")
  board = cardString(frame, 22)
  board:SetPoint("TOP", 0, -50)
  pot = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  pot:SetPoint("TOP", board, "BOTTOM", 0, -4)

  rows = {}
  for i = 1, MAX_ROWS do
    local r = {}
    local y = -100 - (i - 1) * ROW_H
    r.mark = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); r.mark:SetPoint("TOPLEFT", 14, y); r.mark:SetWidth(22); r.mark:SetJustifyH("LEFT")
    r.name = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.name:SetPoint("TOPLEFT", 36, y); r.name:SetWidth(140); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
    r.chips = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.chips:SetPoint("TOPLEFT", 176, y); r.chips:SetWidth(56); r.chips:SetJustifyH("RIGHT")
    r.bet = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); r.bet:SetPoint("TOPLEFT", 236, y); r.bet:SetWidth(50); r.bet:SetJustifyH("RIGHT")
    r.info = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.info:SetPoint("TOPLEFT", 296, y); r.info:SetPoint("RIGHT", frame, "RIGHT", -10, 0); r.info:SetJustifyH("LEFT"); r.info:SetWordWrap(false)
    r.info:SetFont(CARD_FONT, 12, "")
    rows[i] = r
  end

  local yMine = -104 - MAX_ROWS * ROW_H
  mine = cardString(frame, 20)
  mine:SetPoint("TOPLEFT", 14, yMine)
  mineName = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  mineName:SetPoint("LEFT", mine, "RIGHT", 10, 0)
  statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusText:SetPoint("TOPLEFT", 14, yMine - 28); statusText:SetPoint("RIGHT", -14, 0); statusText:SetJustifyH("LEFT")

  local Game = ns.Game
  bFold = button(L.FOLD, 64, function() Game.Do("fold") end)
  bFold:SetPoint("BOTTOMLEFT", 12, 12)
  bCall = button(L.CHECK, 96, function()
    local lg = myLegal(); if not lg then return end
    Game.Do(lg.check and "check" or "call")
  end)
  bCall:SetPoint("LEFT", bFold, "RIGHT", 4, 0)
  bRaise = button(L.RAISE, 74, function()
    local lg = myLegal(); if not lg or not lg.canRaise then return end
    local v = clampAmount(readAmount(), lg)
    if v >= lg.maxTo then Game.Do("allin") else Game.Do("raise", v) end
  end)
  bRaise:SetPoint("LEFT", bCall, "RIGHT", 4, 0)
  amount = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
  amount:SetSize(52, 20); amount:SetPoint("LEFT", bRaise, "RIGHT", 8, 0); amount:SetAutoFocus(false); amount:SetNumeric(true)
  amount:SetScript("OnEnterPressed", function(s) s:ClearFocus(); bRaise:Click() end)
  amount:SetScript("OnEscapePressed", amount.ClearFocus)
  bPot = button(L.POT_BTN, 38, function()
    local lg = myLegal(); if not lg or not lg.canRaise then return end
    -- pot-sized raise: call, then raise by the pot after the call
    amount:SetText(tostring(clampAmount(lg.curBet + lg.pot + lg.toCall, lg)))
  end)
  bPot:SetPoint("LEFT", amount, "RIGHT", 4, 0)
  bAllin = button(L.ALLIN, 50, function()
    local lg = myLegal(); if not lg then return end
    amount:SetText(tostring(lg.maxTo))
    if not lg.canRaise then Game.Do("call") end
  end)
  bAllin:SetPoint("LEFT", bPot, "RIGHT", 2, 0)
  bHost = button(L.PAUSE, 70, function() Game.Pause() end)
  bHost:SetPoint("BOTTOMRIGHT", -12, 38)
  bBack = button(L.BACK, 110, function() Game.Back() end)
  bBack:SetPoint("RIGHT", bHost, "LEFT", -4, 0)
  bInvite = button(L.INVITE_BTN, 112, function() Game.Invite() end)
  bInvite:SetPoint("TOPRIGHT", -10, -26)

  -- Lobby panel
  local Lobby = ns.Lobby
  lobby = CreateFrame("Frame", nil, frame)
  lobby:SetPoint("TOPLEFT", 0, -26); lobby:SetPoint("BOTTOMRIGHT")
  local function text(template, x, y)
    local fs = lobby:CreateFontString(nil, "OVERLAY", template); fs:SetPoint("TOPLEFT", x, y); fs:SetJustifyH("LEFT")
    return fs
  end
  lobby.tablesTitle = text("GameFontNormal", 14, -6); lobby.tablesTitle:SetText(L.LOBBY_TABLES)
  lobby.none = text("GameFontDisableSmall", 14, -28)
  lobby.tables = {}
  for i = 1, LOBBY_TABLES do
    local y = -26 - (i - 1) * 24
    local r = {label = text("GameFontHighlightSmall", 14, y - 4)}
    r.label:SetWidth(W - 130); r.label:SetWordWrap(false)
    r.join = CreateFrame("Button", nil, lobby, "UIPanelButtonTemplate")
    r.join:SetSize(96, 22); r.join:SetPoint("TOPRIGHT", -12, y); r.join:SetText(L.JOIN_BTN)
    r.join:SetScript("OnClick", function() if r.host then Lobby.JoinTable(r.host) end end)
    lobby.tables[i] = r
  end
  local yMembers = -34 - LOBBY_TABLES * 24
  lobby.membersTitle = text("GameFontNormal", 14, yMembers); lobby.membersTitle:SetText(L.ONLINE_TITLE)
  lobby.hint = text("GameFontHighlightSmall", 14, yMembers - 22); lobby.hint:SetWidth(W - 28); lobby.hint:SetWordWrap(true)
  lobby.members = {}
  for i = 1, LOBBY_MEMBERS do
    local y = yMembers - 18 - (i - 1) * 20
    local cb = CreateFrame("CheckButton", nil, lobby, "UICheckButtonTemplate")
    cb:SetSize(20, 20); cb:SetPoint("TOPLEFT", 12, y)
    cb.label = lobby:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cb.label:SetPoint("LEFT", cb, "RIGHT", 4, 0); cb.label:SetWidth(W - 60); cb.label:SetJustifyH("LEFT")
    cb:SetScript("OnClick", function(self) if self.member then Lobby.SetSkip(self.member, not self:GetChecked()) end end)
    lobby.members[i] = cb
  end
  lobby.open = CreateFrame("Button", nil, lobby, "UIPanelButtonTemplate")
  lobby.open:SetSize(140, 24); lobby.open:SetPoint("BOTTOM", 0, 12); lobby.open:SetText(L.OPEN_BTN)
  lobby.open:SetScript("OnClick", function()
    local b = ns.db.blinds or {}
    Game.Open(b[1], b[2])
  end)
  lobby:Hide()

  frame:SetScript("OnShow", function() UI.Refresh() end)
  frame:Hide()
end

-------------------------------------------------------------------------------------------
-- Refresh
-------------------------------------------------------------------------------------------
local STATUS = {f = "ST_FOLD", A = "ST_ALLIN", o = "ST_OUT", w = "ST_AWAY"}

local function lastActionText(g)
  local l = g.last
  if not l or not g.roster[l.seat] then return nil end
  local who = ns.Net.Short(g.roster[l.seat])
  if l.action == "fold" then return L.LAST_FOLD:format(who)
  elseif l.action == "check" then return L.LAST_CHECK:format(who)
  elseif l.action == "call" then return L.LAST_CALL:format(who)
  elseif l.action == "raise" then return L.LAST_RAISE:format(who, l.amount) end
end

local lastTurnKey
function UI.Refresh()
  if not frame or not frame:IsShown() then return end
  local g, Game = G(), ns.Game
  local snap = g.tid and g.snap
  local roster = g.roster or {}
  bInvite:SetShown(Game.IsHost())
  if not g.tid then
    UI.RefreshLobby()
  else
    lobby:Hide()
  end
  if not snap then
    header:SetText(g.tid and L.WAIT_PLAYERS or "")
    board:SetText(""); pot:SetText(""); mine:SetText(""); mineName:SetText(""); statusText:SetText(g.status or "")
    for _, r in ipairs(rows) do r.mark:SetText(""); r.name:SetText(""); r.chips:SetText(""); r.bet:SetText(""); r.info:SetText("") end
    for _, b in ipairs({bFold, bCall, bRaise, bPot, bAllin, bHost, bBack}) do b:Hide() end
    amount:Hide()
    return
  end
  header:SetText(L.BLINDS:format(snap.sb, snap.bb) .. "   " .. (snap.hand > 0 and L.HAND:format(snap.hand) or "")
    .. "   " .. L.TABLE_OF:format(ns.Net.Short(g.host)))
  -- Board: five places, missing ones as dots.
  local parts = {}
  for k = 1, 5 do parts[k] = snap.board[k] and UI.CardText(snap.board[k]) or color(MUTED, "\194\183") end
  board:SetText(table.concat(parts, "  "))
  local total = 0
  for _, s in ipairs(snap.seats) do total = total + s.total end
  pot:SetText(total > 0 and L.POT:format(total) or "")
  local showResults = g.results and g.resultHand == snap.hand
  local won = {}
  if showResults then
    for _, r in ipairs(g.results) do
      local share = math.floor(r.amount / #r.names)
      for _, n in ipairs(r.names) do won[n] = (won[n] or 0) + share end
    end
  end
  for i, r in ipairs(rows) do
    local name, s = roster[i], snap.seats[i]
    if name and s then
      local mark = ""
      if snap.button == i then mark = color(YELLOW, "D") end
      if snap.toAct == i then mark = mark .. color(GREEN, ">") end
      r.mark:SetText(mark)
      local shortName = ns.Net.Short(name)
      r.name:SetText(name == ns.me and color(YELLOW, shortName) or (s.status == "f" or s.status == "o" or s.status == "w") and color(MUTED, shortName) or shortName)
      r.chips:SetText(tostring(s.chips))
      r.bet:SetText(s.bet > 0 and tostring(s.bet) or "")
      local info = STATUS[s.status] and color(MUTED, L[STATUS[s.status]]) or ""
      if showResults and g.reveal and g.reveal[name] then
        info = UI.CardsColored(Engine.ParseCards(g.reveal[name]) or {})
      end
      if showResults and won[name] then info = info .. " " .. color(GREEN, L.WON:format(won[name])) end
      r.info:SetText(info)
    else
      r.mark:SetText(""); r.name:SetText(""); r.chips:SetText(""); r.bet:SetText(""); r.info:SetText("")
    end
  end
  -- Own cards (only for the running or just finished hand).
  local hole = g.hole and g.hole.hand == snap.hand and g.hole.cards
  if hole and #hole == 2 then
    mine:SetText(UI.CardsColored(hole))
    local name = #snap.board >= 3 and Game.BestHand(hole, snap.board)
    mineName:SetText(name or "")
  else
    mine:SetText(""); mineName:SetText("")
  end
  -- Buttons
  local lg = myLegal()
  local me = Game.SeatIndex(ns.me)
  for _, b in ipairs({bFold, bCall, bRaise, bPot, bAllin}) do b:Show(); b:SetEnabled(lg ~= nil) end
  amount:Show()
  if lg then
    bCall:SetText(lg.check and L.CHECK or L.CALL:format(lg.call))
    bRaise:SetText(lg.curBet == 0 and L.BET or L.RAISE)
    bRaise:SetEnabled(lg.canRaise); bPot:SetEnabled(lg.canRaise)
    local key = snap.hand .. ":" .. snap.phase .. ":" .. snap.curBet
    if key ~= lastTurnKey then
      lastTurnKey = key
      if lg.canRaise then amount:SetText(tostring(lg.minTo)) else amount:SetText("") end
    end
  else
    bCall:SetText(L.CHECK)
  end
  if Game.IsHost() then
    bHost:Show(); bHost:SetText(g.paused and L.RESUME or L.PAUSE)
  else
    bHost:Hide()
  end
  if me and snap.seats[me] and snap.seats[me].status == "w" then bBack:Show() else bBack:Hide() end
  UI.Tick()
end

-- Status line with the countdown (every second).
function UI.Tick()
  if not frame or not frame:IsShown() then return end
  local g = G()
  local snap = g.tid and g.snap
  if not snap then return end
  local text
  local left = math.max(0, math.ceil((g.deadline or 0) - GetTime()))
  if g.status then
    text = color("ffff6060", g.status)
  elseif snap.phase ~= "idle" and snap.toAct then
    local name = g.roster[snap.toAct]
    if name == ns.me then text = color(GREEN, L.YOUR_TURN:format(left))
    else text = L.WAITING:format(ns.Net.Short(name or "?"), left) end
    local la = lastActionText(g)
    if la then text = color(MUTED, la) .. "   " .. text end
  else
    if g.results and g.resultHand == snap.hand then
      local r = g.results[1]
      if r and r.cat < 0 then text = L.NO_SHOW_WIN:format(ns.Net.Short(r.names[1]), r.amount) end
    end
    local extra
    if ns.Game.IsHost() and g.paused then extra = L.PAUSED_SHORT
    elseif ns.Game.IsHost() and g.nextDealAt and ns.Engine.CanStart(g.t) then
      extra = L.NEXT_HAND:format(math.max(0, math.ceil(g.nextDealAt - GetTime())))
    elseif #g.roster < 2 then extra = L.WAIT_PLAYERS end
    if extra then text = text and (text .. "   " .. color(MUTED, extra)) or color(MUTED, extra) end
  end
  statusText:SetText(text or "")
end

-------------------------------------------------------------------------------------------
-- Lobby: open tables of the group and the online members with their tick boxes.
function UI.RefreshLobby()
  local Lobby = ns.Lobby
  lobby:Show()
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
