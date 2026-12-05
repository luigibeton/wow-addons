-- Minimap button (0.5.0): opens the window without a command. Own code, no library (like
-- Questbond/Minimap.lua, LibDBIcon style): sits on the minimap rim, drag moves it around the rim
-- (angle in TavernHoldemDB.minimap.angle), hidden with the window menu or /poker minimap off.
-- Left click: window on/off; right click: window with the menu open. Tooltip: table status.
local _, ns = ...
local L = ns.L
local M = {}
ns.Minimap = M

local btn
local function cfg() return ns.db.minimap end

function M.Defaults(db)
  db.minimap = type(db.minimap) == "table" and db.minimap or {}
  local c = db.minimap
  if type(c.angle) ~= "number" then c.angle = 225 end   -- bottom left, away from Questbond's 200
  c.hide = c.hide == true
  return c
end

local function place()
  if not btn then return end
  local a = math.rad(cfg().angle)
  local w = Minimap:GetWidth()
  local r = (type(w) == "number" and w > 0 and w or 140) / 2 + 10
  btn:ClearAllPoints()
  btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function dragUpdate()
  local mx, my = Minimap:GetCenter()
  local cx, cy = GetCursorPosition()
  local s = Minimap:GetEffectiveScale()
  if type(mx) ~= "number" or type(my) ~= "number" or type(cx) ~= "number" or type(s) ~= "number" or s <= 0 then return end
  cfg().angle = math.floor(math.deg(math.atan2(cy / s - my, cx / s - mx)) % 360 + 0.5)
  place()
end

local function onEnter(self)
  if not GameTooltip then return end
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine(L.TITLE, 1, 0.82, 0)
  if ns.G and ns.G.tid then
    local line = ns.Game.StatusLine()
    if line then GameTooltip:AddLine(line, 1, 1, 1) end
  end
  GameTooltip:AddLine(L.MM_CLICK, 0.5, 0.5, 0.5)
  GameTooltip:AddLine(L.MM_RCLICK, 0.5, 0.5, 0.5)
  GameTooltip:AddLine(L.MM_DRAG, 0.5, 0.5, 0.5)
  GameTooltip:Show()
end

-- Left click: window on/off. Right click: window open and its menu shown.
function M.Click(button)
  if not ns.UI then return end
  if button == "RightButton" then
    if not ns.UI.IsShown() then ns.UI.Show() end
    ns.UI.OpenMenu()
  else
    ns.UI.Toggle()
  end
end

local function build()
  btn = CreateFrame("Button", "TavernHoldemMinimapButton", Minimap)
  btn:SetSize(31, 31)
  btn:SetFrameStrata("MEDIUM"); btn:SetFrameLevel(8)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")
  btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local bg = btn:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background"); bg:SetSize(20, 20); bg:SetPoint("CENTER")
  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01"); icon:SetSize(18, 18); icon:SetPoint("CENTER")
  if icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
  local border = btn:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); border:SetSize(53, 53); border:SetPoint("TOPLEFT")
  btn:SetScript("OnClick", function(_, button) M.Click(button) end)
  btn:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", dragUpdate) end)
  btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  btn:SetScript("OnEnter", onEnter)
  btn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  place()
end

function M.Button() return btn end
function M.Shown() return ns.db ~= nil and not cfg().hide end

function M.SetShown(on)
  cfg().hide = not on
  if on and not btn and Minimap then build() end
  if btn then if on then btn:Show(); place() else btn:Hide() end end
  ns.Print(L.MM_STATE:format(on and L.ON or L.OFF))
end

function M.Init(db)
  M.Defaults(db)
  if not Minimap then return end   -- no minimap (a replaced UI): /poker still opens the window
  if not cfg().hide then build() end
end

-- /poker minimap [on|off]
function M.Slash(arg)
  arg = (arg or ""):lower()
  if arg == "on" or arg == "an" then M.SetShown(true)
  elseif arg == "off" or arg == "aus" then M.SetShown(false)
  else M.SetShown(not M.Shown()) end
end
