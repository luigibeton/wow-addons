-- A small WoW frame stub that keeps the geometry: sizes, anchors (SetPoint/SetAllPoints),
-- visibility, texts, colours and frame levels. With it the real UI.lua runs outside the client
-- and every region gets a screen rectangle. Used by test_layout.lua (overlap check) and
-- render_mock.lua (mock pictures). Never starts or talks to the WoW client.
--
-- Text sizes are estimates: per character a share of the font size (wide letters more,
-- narrow ones less), a little wider than Friz Quadrata really is, so the check errs on the safe
-- side. Colour codes (|cffRRGGBB, |r) do not count.
local M = {}

local FONT_SIZE = {GameFontNormal = 12, GameFontHighlight = 12, GameFontNormalLarge = 16, GameFontHighlightSmall = 10,
  GameFontNormalSmall = 10, GameFontDisableSmall = 10, GameFontDisable = 12, GameFontHighlightLarge = 16}
local FONT_COLOR = {GameFontNormal = {1, 0.82, 0}, GameFontNormalLarge = {1, 0.82, 0}, GameFontNormalSmall = {1, 0.82, 0},
  GameFontDisableSmall = {0.5, 0.5, 0.5}, GameFontDisable = {0.5, 0.5, 0.5}}

-- Visible text (no colour codes) and its estimated width in pixels.
function M.Plain(s)
  return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

function M.TextWidth(s, size)
  local w = 0
  for ch in M.Plain(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    local f
    if ch == " " then f = 0.30
    elseif ch:match("^[iIl1%.,'|:!]$") then f = 0.32
    elseif ch:match("^[mwMW@%%]$") then f = 0.90
    elseif ch:match("^[A-Z]$") then f = 0.70
    elseif ch:match("^%d$") then f = 0.60
    elseif #ch > 1 then f = 0.70        -- umlauts, suit symbols
    else f = 0.56 end
    w = w + f * size
  end
  return math.floor(w + 0.5)
end

local all = {}           -- every region, in creation order
M.all = all
local serial = 0

local Region = {}
Region.__index = function(t, k)
  local v = Region[k]
  if v ~= nil then return v end
  if type(k) == "string" and k:match("^%u") then
    return function() end   -- unknown API method: a no-op (backdrops, drag, ...); fields stay nil
  end
end

local function new(kind, parent, template)
  serial = serial + 1
  local r = setmetatable({kind = kind, parent = parent, points = {}, w = 0, h = 0, shown = true,
    level = parent and (parent.level or 0) + 1 or 0, id = serial, template = template, scripts = {},
    children = {}}, Region)
  if parent then parent.children[#parent.children + 1] = r end
  all[#all + 1] = r
  return r
end
M.new = new

-- size and position
function Region:SetSize(w, h)
  self.w, self.h = w or 0, h or 0
  M.Invalidate()
  local f = self.scripts and self.scripts.OnSizeChanged
  if f then f(self, self.w, self.h) end
end
function Region:SetWidth(w) self.w = w; self.fixedW = true end
function Region:SetHeight(h) self.h = h end
function Region:GetWidth() local l, b, r = M.Rect(self); return l and (r - l) / M.Scale(self) or self.w end
function Region:GetHeight() local _, b, _, t = M.Rect(self); return b and (t - b) / M.Scale(self) or self.h end
function Region:SetResizable(v) self.resizable = v end
function Region:IsResizable() return self.resizable == true end
function Region:SetResizeBounds(a, b, c, d) self.bounds = {a, b, c, d} end
function Region:StartSizing(p) self.sizing = p end
function Region:StopMovingOrSizing() self.sizing = nil end
function Region:SetScale(k) self.scale = k; M.Invalidate() end
function Region:GetScale() return self.scale or 1 end
function Region:ClearAllPoints() self.points = {} end
function Region:SetPoint(point, a, b, c, d)
  local rel, relPoint, x, y
  if type(a) == "number" or a == nil then rel, relPoint, x, y = self.parent, point, a, b
  elseif type(b) == "number" or b == nil then rel, relPoint, x, y = a, point, b, c
  else rel, relPoint, x, y = a, b, c, d end
  if type(rel) == "string" then rel = M.globals[rel] end
  for i, p in ipairs(self.points) do if p.point == point then table.remove(self.points, i); break end end
  self.points[#self.points + 1] = {point = point, rel = rel or self.parent, relPoint = relPoint or point, x = x or 0, y = y or 0}
end
function Region:SetAllPoints(rel)
  self:SetPoint("TOPLEFT", rel or self.parent, "TOPLEFT", 0, 0)
  self:SetPoint("BOTTOMRIGHT", rel or self.parent, "BOTTOMRIGHT", 0, 0)
end
function Region:GetPoint(i)
  local p = self.points[i or 1]
  if p then return p.point, p.rel, p.relPoint, p.x, p.y end
end
function Region:GetNumPoints() return #self.points end
function Region:GetCenter() local l, b, r, t = M.Rect(self); local k = M.Scale(self); return (l + r) / 2 / k, (b + t) / 2 / k end
function Region:GetEffectiveScale() return M.Scale(self) end
function Region:SetParent(p) self.parent = p end
function Region:GetParent() return self.parent end
-- visibility
function Region:Show() self.shown = true end
function Region:Hide() self.shown = false end
function Region:SetShown(v) self.shown = v and true or false end
function Region:IsShown() return self.shown end
function Region:IsVisible()
  local r = self
  while r do if not r.shown then return false end; r = r.parent end
  return true
end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha or 1 end
-- frames
function Region:SetFrameLevel(l) self.level = l end
function Region:GetFrameLevel() return self.level end
function Region:SetScript(ev, fn) self.scripts[ev] = fn end
function Region:GetScript(ev) return self.scripts[ev] end
function Region:HookScript(ev, fn)
  local old = self.scripts[ev]
  self.scripts[ev] = function(...) if old then old(...) end; return fn(...) end
end
function Region:RegisterEvent(e) self.events = self.events or {}; self.events[e] = true end
function Region:Enable() self.enabled = true end
function Region:Disable() self.enabled = false end
function Region:SetEnabled(v) self.enabled = v and true or false end
function Region:IsEnabled() return self.enabled ~= false end
function Region:Click() local f = self.scripts.OnClick; if f and self.enabled ~= false then f(self, "LeftButton") end end
function Region:SetChecked(v) self.checked = v and true or false end
function Region:GetChecked() return self.checked end
function Region:SetMinMaxValues(a, b) self.min, self.max = a, b end
function Region:GetMinMaxValues() return self.min or 0, self.max or 1 end
function Region:SetValue(v)
  self.value = v
  local f = self.scripts.OnValueChanged
  if f then f(self, v) end
end
function Region:GetValue() return self.value or 0 end
function Region:SetStatusBarColor(r, g, b) self.barColor = {r, g, b} end
-- textures
function Region:SetTexture(path) self.path = path; return true end
function Region:SetColorTexture(r, g, b, a) self.color = {r, g, b, a or 1} end
function Region:SetVertexColor(r, g, b, a) self.color = {r, g, b, a or 1} end
function Region:AddMaskTexture() self.masked = true end
function Region:CreateTexture(_, layer) local t = new("Texture", self); t.layer = layer or "ARTWORK"; return t end
function Region:CreateMaskTexture() local t = new("Mask", self); t.shown = false; return t end
function Region:CreateFontString(_, layer, template)
  local f = new("FontString", self, template)
  f.layer = layer or "OVERLAY"
  f.size = FONT_SIZE[template or ""] or 12
  f.textColor = FONT_COLOR[template or ""] or {1, 1, 1}
  return f
end
function Region:CreateAnimationGroup()
  local g = setmetatable({}, Region)
  function g.CreateAnimation() return setmetatable({}, Region) end
  return g
end
-- text
function Region:SetText(t)
  self.text = t
  if self.textFS then self.textFS.text = t end
end
function Region:GetText() return self.text end
function Region:SetFormattedText(fmt, ...) self:SetText(fmt:format(...)) end
function Region:SetFont(_, size) self.size = size end
function Region:SetTextColor(r, g, b) self.textColor = {r, g, b} end
function Region:SetJustifyH(j) self.justify = j end
function Region:GetStringWidth() return M.TextWidth(self.text, self.size or 12) end
function Region:GetStringHeight() return (self.size or 12) + 1 end

-- Templates the addon uses.
local function applyTemplate(f, template)
  template = template or ""
  if template:find("UIPanelButtonTemplate") then
    f.kind = "Button"; f.textFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.textFS:SetPoint("CENTER")
    f.textFS.inButton = true
  elseif template:find("UIPanelCloseButton") then
    f.kind = "Button"; f.close = true; f:SetSize(24, 24)
  elseif template:find("BasicFrameTemplate") then
    f.TitleText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.TitleText:SetPoint("TOP", 0, -5)
    f.CloseButton = new("Button", f, "UIPanelCloseButton"); f.CloseButton.close = true
    f.CloseButton:SetSize(24, 24); f.CloseButton:SetPoint("TOPRIGHT", 2, 1)
    f.basic = true
  elseif template:find("InputBoxTemplate") then
    f.kind = "EditBox"
  elseif template:find("UICheckButtonTemplate") then
    f.kind = "CheckButton"; f:SetSize(32, 32)
  end
end

function M.CreateFrame(kind, name, parent, template)
  local f = new(kind or "Frame", parent or M.globals.UIParent, template)
  applyTemplate(f, template)
  if name then M.globals[name] = f end
  return f
end

-- Rectangle of a region on the screen: left, bottom, right, top (y up, UIParent from 0,0).
local cache
function M.Invalidate() cache = {} end
local function edgeX(point, l, r)
  if point:find("LEFT") then return l elseif point:find("RIGHT") then return r end
  return (l + r) / 2
end
local function edgeY(point, b, t)
  if point:find("TOP") then return t elseif point:find("BOTTOM") then return b end
  return (b + t) / 2
end

-- Effective scale: own scale times the parents' (like GetEffectiveScale).
function M.Scale(r)
  local k = 1
  while r do k = k * (r.scale or 1); r = r.parent end
  return k
end

function M.Rect(r, depth)
  cache = cache or {}
  if cache[r] then return unpack(cache[r]) end
  depth = (depth or 0) + 1
  if depth > 40 then error("anchor loop") end
  if r == M.globals.UIParent then return 0, 0, M.screenW, M.screenH end
  -- sizes and offsets are in the region's own units: times its effective scale (SetScale)
  local k = M.Scale(r)
  local w, h = (r.w or 0) * k, (r.h or 0) * k
  if r.kind == "FontString" and not r.fixedW then w = M.TextWidth(r.text, r.size or 12) * k end
  if r.kind == "FontString" then h = ((r.size or 12) + 1) * k end
  local L, R, CX, B, T, CY
  for _, p in ipairs(r.points) do
    local l, b, rr, t = M.Rect(p.rel, depth)
    local ax, ay = edgeX(p.relPoint, l, rr) + p.x * k, edgeY(p.relPoint, b, t) + p.y * k
    if p.point:find("LEFT") then L = ax elseif p.point:find("RIGHT") then R = ax else CX = ax end
    if p.point:find("TOP") then T = ay elseif p.point:find("BOTTOM") then B = ay else CY = ay end
  end
  if #r.points == 0 then
    local l, b, rr, t = M.Rect(r.parent, depth)
    CX, CY = (l + rr) / 2, (b + t) / 2
  end
  if L and R then w = R - L end
  if B and T then h = T - B end
  L = L or (R and R - w) or (CX - w / 2)
  B = B or (T and T - h) or (CY - h / 2)
  local res = {L, B, L + w, B + h}
  cache[r] = res
  return unpack(res)
end

function M.Install(env, screenW, screenH)
  M.screenW, M.screenH = screenW or 1600, screenH or 1000
  M.globals = env
  serial = 0
  for k in pairs(all) do all[k] = nil end
  local ui = new("Frame", nil); ui.level = 0
  env.UIParent = ui
  env.CreateFrame = M.CreateFrame
  local mm = new("Frame", ui); mm:SetSize(140, 140); mm:SetPoint("TOPRIGHT", ui, "TOPRIGHT", -20, -20)
  env.Minimap = mm
  env.UISpecialFrames = env.UISpecialFrames or {}
  env.StaticPopupDialogs = env.StaticPopupDialogs or {}
  env.StaticPopup_Show = function(which, text) M.popup = {which = which, text = text} end
  M.Invalidate()
end

return M
