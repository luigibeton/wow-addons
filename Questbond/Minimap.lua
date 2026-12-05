-- Minimap button (0.8.0): opens the window. Own code, no library (LibDBIcon style): sits on the
-- minimap rim, drag moves it around the rim (angle in QuestbondDB.minimap.angle), hidden with
-- /qb minimap off or the tracker menu. Left click: window; right click: tracker menu.
-- Tooltip: short state of the current zone ("3 quests to catch up here").
local _, ns = ...
local L = ns.L
local M = {}
ns.Minimap = M

local btn
local function cfg() return ns.db.minimap end

function M.Defaults(db)
  db.minimap = db.minimap or {}
  local c = db.minimap
  if type(c.angle) ~= "number" then c.angle = 200 end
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

-- Short state of the current zone for the tooltip (also used by the tests).
function M.Summary()
  local o = ns.Tracker and ns.Tracker.Overview and ns.Tracker.Overview()
  if not o then return nil end
  if o.status then return nil, o end
  if #o.list == 0 then return L.MM_NOTHING, o end
  return (#o.list == 1 and L.MM_ONE or L.MM_MANY):format(#o.list), o
end

local function onEnter(self)
  if not GameTooltip then return end
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine(L.TITLE, 1, 0.82, 0)
  local text, o = M.Summary()
  if o and o.zone then GameTooltip:AddLine(o.zone, 0.6, 0.8, 1) end
  if text then
    GameTooltip:AddLine(text, 1, 1, 1)
    if o and o.others >= 2 and #o.list > 0 then
      GameTooltip:AddLine(L.MM_SPLIT:format(#o.all, #o.some), 0.7, 0.7, 0.7)
    end
  elseif o and o.status then
    local key = ({NEED_QUESTIE = "TR_NEED_QUESTIE", LOADING = "TR_LOADING", NO_ZONE = "TR_NO_ZONE",
      NO_FRIENDS = "TR_NO_FRIENDS"})[o.status]
    if key then GameTooltip:AddLine(L[key], 0.7, 0.7, 0.7) end
  end
  GameTooltip:AddLine(L.MM_CLICK, 0.5, 0.5, 0.5)
  GameTooltip:AddLine(L.MM_RCLICK, 0.5, 0.5, 0.5)
  GameTooltip:AddLine(L.MM_DRAG, 0.5, 0.5, 0.5)
  GameTooltip:Show()
end

local function build()
  btn = CreateFrame("Button", "QuestbondMinimapButton", Minimap)
  btn:SetSize(31, 31)
  btn:SetFrameStrata("MEDIUM"); btn:SetFrameLevel(8)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")
  btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local bg = btn:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background"); bg:SetSize(20, 20); bg:SetPoint("CENTER")
  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon"); icon:SetSize(17, 17); icon:SetPoint("CENTER")
  local border = btn:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); border:SetSize(53, 53); border:SetPoint("TOPLEFT")
  btn:SetScript("OnClick", function(self, button)
    if button == "RightButton" then
      if ns.Tracker then ns.Tracker.Menu(self) end
    elseif ns.UI then ns.UI.Toggle() end
  end)
  btn:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", dragUpdate) end)
  btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  btn:SetScript("OnEnter", onEnter)
  btn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  place()
end

function M.Shown() return ns.db and not cfg().hide end

function M.SetShown(on)
  cfg().hide = not on
  if on and not btn and Minimap then build() end
  if btn then if on then btn:Show(); place() else btn:Hide() end end
  ns.Print(L.MM_STATE:format(on and L.TR_ON or L.TR_OFF))
end

function M.Init(db)
  M.Defaults(db)
  if not Minimap then return end   -- no minimap (e.g. a replaced UI): /qb still opens the window
  if not cfg().hide then build() end
end

-- /qb minimap [on|off]
function M.Slash(arg)
  arg = (arg or ""):lower()
  if arg == "on" or arg == "an" then M.SetShown(true)
  elseif arg == "off" or arg == "aus" then M.SetShown(false)
  elseif arg == "" then M.SetShown(not M.Shown())
  else ns.Print(L.MM_HELP) end
end
