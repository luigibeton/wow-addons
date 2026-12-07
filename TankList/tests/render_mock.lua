-- Mock pictures of the TankList window without the WoW client.
-- Loads the real Locales.lua and TankList.lua into a small WoW API mock that keeps frame
-- geometry, colours and texts, plays a scene (enemies, cast events, time) and writes one
-- ImageMagick MVG drawing per picture. render_mock.sh turns them into PNG files.
-- Secret values carry the value only the client knows: the mock "client" draws it, the
-- addon code cannot read it (every operation on it raises an error, as in Forever).
-- Usage (from the repo root): TankList/tests/render_mock.sh [out_dir]   (default build/tanklist-mock)
-- Approximations: Arial Narrow Bold instead of Friz Quadrata, flat textures instead of
-- Blizzard's bar art, a simple shield instead of the atlas "nameplates-InterruptShield".
local addonDir, outDir, locale = arg[1], arg[2], arg[3] or "deDE"
local unpack = table.unpack or unpack
local S = 2 -- pixels per UI unit in the pictures

------------------------------------------------------------------ secret values
local SECRET_MT = {}
for _, k in ipairs{"__lt", "__le", "__add", "__sub", "__mul", "__div", "__concat", "__index", "__newindex",
  "__call", "__len", "__unm", "__eq"} do
  SECRET_MT[k] = function() error("operation on secret value", 2) end
end
local clientValue = setmetatable({}, {__mode = "k"})
local function secretOf(v) local s = setmetatable({}, SECRET_MT); clientValue[s] = v; return s end
function issecretvalue(v) return type(v) == "table" and clientValue[v] ~= nil end
local function reveal(v) if issecretvalue(v) then return clientValue[v] end return v end

------------------------------------------------------------------ frames and regions
local FONTS = { -- template -> size, colour, shadow
  GameFontHighlightSmall = {10, {1, 1, 1}},
  GameFontNormalSmall = {10, {1, 0.82, 0}},
  GameFontDisableSmall = {10, {0.5, 0.5, 0.5}},
  GameFontNormal = {12, {1, 0.82, 0}},
}
local LAYERS = {BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5}
local M = {}
local function new(kind, parent, extra)
  local o = setmetatable({kind = kind, parent = parent, points = {}, shown = true, alpha = 1,
    children = {}, regions = {}, scripts = {}}, {__index = M})
  for k, v in pairs(extra or {}) do o[k] = v end
  if parent then
    local list = (kind == "texture" or kind == "font") and parent.regions or parent.children
    list[#list + 1] = o
  end
  return o
end
function CreateFrame(frameType, _, parent) return new(frameType == "StatusBar" and "statusbar" or "frame", parent or UIParent) end
function M:CreateTexture(_, layer, _, sub) return new("texture", self, {layer = LAYERS[layer or "ARTWORK"] + (sub or 0) / 10}) end
function M:CreateFontString(_, layer, template)
  local t = FONTS[template] or FONTS.GameFontHighlightSmall
  return new("font", self, {layer = LAYERS[layer or "OVERLAY"], size = t[1], color = {t[2][1], t[2][2], t[2][3], 1},
    shadow = true, justify = "CENTER", text = "", flags = ""})
end
local function norm(point, a, b, c, d)
  if type(a) == "table" then return point, a, b or point, c or 0, d or 0 end
  if type(a) == "string" and a ~= "" then return point, nil, a, b or 0, c or 0 end
  return point, nil, point, a or 0, b or 0
end
function M:SetPoint(point, a, b, c, d)
  local p, rel, rp, x, y = norm(point, a, b, c, d)
  self.points[p] = {rel = rel, rp = rp, x = x, y = y}
end
function M:ClearAllPoints() self.points = {} end
function M:SetAllPoints(rel) self.points = {}; self.all = rel or true end
function M:SetSize(w, h) self.w, self.h = w, h end
function M:SetWidth(w) self.w = w end
function M:SetHeight(h) self.h = h end
function M:GetWidth() return self.w or 0 end
function M:GetHeight() return self.h or 0 end
function M:GetPoint() local p, v = next(self.points); if p then return p, v.rel, v.rp, v.x, v.y end end
function M:Show() self.shown = true end
function M:Hide() self.shown = false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
function M:IsShown() return self.shown end
function M:IsVisible() return self.shown end
function M:SetShown(v) self.shown = v and true or false end
function M:SetAlpha(a) self.alpha = a end
function M:GetAlpha() return self.alpha end
function M:SetAlphaFromBoolean(v, ifTrue, ifFalse) self.alpha = reveal(v) and ifTrue or ifFalse end
function M:SetScript(ev, fn) self.scripts[ev] = fn end
function M:GetScript(ev) return self.scripts[ev] end
function M:SetFrameLevel(l) self.level = l end
function M:GetFrameLevel() return self.level or (self.parent and self.parent:GetFrameLevel() + 1 or 0) end
function M:SetClipsChildren(c) self.clips = c end
function M:SetColorTexture(r, g, b, a) self.fill = {r, g, b, a or 1}; self.atlas = nil end
function M:SetTexture(path) self.path = path end
function M:SetAtlas(atlas) self.atlas = atlas end
function M:SetVertexColor(r, g, b, a) self.tint = {r, g, b, a or 1} end
function M:SetVertexColorFromBoolean(v, ifTrue, ifFalse)
  local c = reveal(v) and ifTrue or ifFalse
  self.tint = {c.r, c.g, c.b, c.a or 1}
end
-- StatusBar
function M:SetStatusBarTexture(path)
  self.barTex = self.barTex or new("texture", self, {layer = LAYERS.ARTWORK, isFill = true})
  self.barTex.path = path
end
function M:GetStatusBarTexture() if not self.barTex then self:SetStatusBarTexture("") end return self.barTex end
function M:SetStatusBarColor(r, g, b, a) self:GetStatusBarTexture().tint = {reveal(r), reveal(g), reveal(b), a or 1} end
function M:SetMinMaxValues(lo, hi) self.min, self.max = reveal(lo), reveal(hi) end
function M:SetValue(v) self.value = reveal(v) end
-- FontString
function M:SetText(t)
  t = tostring(reveal(t) or "")
  -- WoW colour escape |cAARRGGBB...|r (healer alert)
  local a, r, g, b, inner = t:match("^|c(%x%x)(%x%x)(%x%x)(%x%x)(.-)|r$")
  if inner then
    t = inner
    self.color = {tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255, tonumber(a, 16) / 255}
  end
  self.text = t
end
function M:SetTextColor(r, g, b, a) self.color = {reveal(r), reveal(g), reveal(b), a or 1} end
function M:SetFormattedText(fmt, ...)
  local args = {...}
  for i = 1, select("#", ...) do args[i] = reveal(args[i]) end
  self:SetText(fmt:format((table.unpack or unpack)(args, 1, select("#", ...))))
end
function M:GetFont() return "Fonts\\FRIZQT__.TTF", self.size, self.flags end
function M:SetFont(_, size, flags) self.size, self.flags = size, flags or "" end
function M:SetJustifyH(j) self.justify = j end
function M:GetStringWidth() return #tostring(self.text):gsub("[\128-\191]", "") * (self.size or 10) * 0.47 end
-- Backdrop
function M:SetBackdrop(b) self.backdrop = b end
function M:SetBackdropColor(r, g, b, a) self.bdColor = {r, g, b, a or 1} end
function M:SetBackdropBorderColor(r, g, b, a) self.bdBorder = {r, g, b, a or 1} end
-- Every other API method (capitalised name) is a no-op; plain fields stay nil as in WoW.
local function noop() end
setmetatable(M, {__index = function(_, k) if type(k) == "string" and k:match("^%u") then return noop end end})

------------------------------------------------------------------ WoW API (scene state)
W = {units = {}, tgt = {}, threat = {}, casts = {}}
local time = 0
function GetTime() return time end
function GetLocale() return locale end
function InCombatLockdown() return false end
-- 1.7: secure key path (no effect on the picture) and key bindings (none bound).
function SecureHandlerSetFrameRef() end
function SecureHandlerWrapScript() end
function GetBindingKey() return nil end
function UnitExists(u) local b = u:match("^(.-)target$"); if b then return W.tgt[b] ~= nil end return W.units[u] ~= nil end
local function base(u) local b = u:match("^(.-)target$"); if b then return W.tgt[b] end return u end
function UnitCanAttack(_, u) u = base(u); return u and W.units[u] and W.units[u].enemy or false end
function UnitIsDead() return false end
-- 1.9: UnitIsUnit answers nothing for enemy targets (older mock, GUIDs decide), unless the scene
-- plays a dungeon (W.cmpSecret): a compound token makes the answer secret, only the client knows it.
function UnitIsUnit(a, b)
  if W.cmpSecret and (a:find("target$") or b:find("target$")) then return secretOf(base(a) == base(b)) end
  return nil
end
function UnitGUID(u) local b = u:match("^(.-)target$"); u = b and W.tgt[b] or u; return W.units[u] and u end
function UnitName(u)
  local b = u:match("^(.-)target$"); u = b and W.tgt[b] or u
  local x = W.units[u]; if x then return x.name end
end
function UnitIsPlayer(u) local b = u:match("^(.-)target$"); u = b and W.tgt[b] or u; return W.units[u] and W.units[u].player or false end
function UnitPlayerControlled(u) return UnitIsPlayer(u) end
function UnitAffectingCombat() return true end
function UnitReaction() return 2 end
function UnitGroupRolesAssigned(u) return W.units[u] and W.units[u].role or "NONE" end
-- 1.10: W.tankSecret makes the tank's threat secret (worst case): only the client knows it.
local function tankPair(g) return W.tankSecret and W.units[g] and W.units[g].role == "TANK" end
function UnitDetailedThreatSituation(g, u)
  local r = W.threat[g .. ">" .. u]
  if tankPair(g) then return secretOf(r and r[1] or false), secretOf(r and r[2] or 0), secretOf(r and r[3] or 0) end
  if not r then return nil end
  return r[1], r[2], r[3]
end
function UnitThreatSituation(g, u)
  local r = W.threat[g .. ">" .. u]
  if tankPair(g) then return secretOf(r and r[2]) end
  return r and r[2]
end
function UnitHealthMax() return 100 end
function UnitHealth(u) return W.units[u] and W.units[u].hp or 100 end
function IsInRaid() return false end
function IsInGroup() return true end
function GetNumSubgroupMembers() return 1 end
function CreateColor(r, g, b, a) return {r = r, g = g, b = b, a = a} end
-- 1.8: healer mana (Forever 1.60.1, UnitDocumentation.lua): UnitPower secret when the scene
-- says so (W.manaSecret), UnitPowerMax readable for players; UnitPowerPercent evaluates the
-- curve in the "client". Curves: points with Step or Linear interpolation.
Enum = {PowerType = {Mana = 0}, LuaCurveType = {Linear = 0, Step = 1}}
local curveMT = {__index = {SetType = function(c, k) c.kind = k end,
  AddPoint = function(c, x, y) c.points[#c.points + 1] = {x, y}; table.sort(c.points, function(a, b) return a[1] < b[1] end) end}}
local function evaluate(c, x)
  local p, out = c.points, c.points[1][2]
  for i, q in ipairs(p) do
    if x >= q[1] then
      out = q[2]
      local n = p[i + 1]
      if c.kind ~= 1 and n and type(q[2]) == "number" then out = q[2] + (n[2] - q[2]) * (x - q[1]) / (n[1] - q[1]) end
    end
  end
  return out
end
C_CurveUtil = {CreateCurve = function() return setmetatable({points = {}, kind = 0}, curveMT) end,
  CreateColorCurve = function() return setmetatable({points = {}, kind = 0}, curveMT) end}
local function mana(u) local x = W.units[u]; return x and x.mana or 0, x and x.maxMana or 0 end
function UnitPower(u) local cur = mana(u); return W.manaSecret and secretOf(cur) or cur end
function UnitPowerMax(u) local _, max = mana(u); return max end
function UnitPowerPercent(u, _, _, curve)
  local cur, max = mana(u)
  local v = evaluate(curve, max > 0 and cur / max or 0)
  if not W.manaSecret then return v end
  if type(v) == "table" then return {r = secretOf(v.r), g = secretOf(v.g), b = secretOf(v.b)} end
  return secretOf(v)
end
function UnitPowerType(u) return W.units[u] and W.units[u].maxMana and 0 or 1 end
function UnitClass(u) local x = W.units[u]; if x and x.class then return x.class, x.class end end
function UnitIsConnected(u) return not (W.units[u] and W.units[u].offline) end
function UnitIsDeadOrGhost(u) return W.units[u] and W.units[u].dead or false end
RAID_CLASS_COLORS = {PRIEST = {r = 1, g = 1, b = 1}, DRUID = {r = 1, g = 0.49, b = 0.04},
  SHAMAN = {r = 0, g = 0.44, b = 0.87}, PALADIN = {r = 0.96, g = 0.55, b = 0.73},
  MAGE = {r = 0.25, g = 0.78, b = 0.92}, ROGUE = {r = 1, g = 0.96, b = 0.41}}
C_Spell = {GetSpellName = function(id) if id == 430 then return "Trinken" end end}
C_UnitAuras = {GetAuraDataBySpellName = function(u, name)
  if W.units[u] and W.units[u].drinking and name == "Trinken" then return {icon = 132794} end
end}
-- Casts: documented return order (UnitDocumentation.lua, Forever 1.60.1). Enemy values are
-- secret except the NeverSecret fields, unless the scene marks the spell "readable".
function UnitCastingInfo(u)
  local c = W.casts[u]; if not c or c.kind ~= "cast" then return end
  local function s(v) if c.readable then return v end return secretOf(v) end
  return s(c.name), s(c.name), s(136197), s(c.start), s(c.finish), false, s("Cast-3"), s(c.blocked), s(123), 1, 0
end
function UnitChannelInfo(u)
  local c = W.casts[u]; if not c or c.kind ~= "channel" then return end
  local function s(v) if c.readable then return v end return secretOf(v) end
  return s(c.name), s(c.name), s(136197), s(c.start), s(c.finish), false, s(c.blocked), s(123), false, 0, 1
end
UIParent = new("frame", nil)
SlashCmdList = {}
C_AddOns = {GetAddOnMetadata = function() return "mock" end}

local ns = {}
assert(loadfile(addonDir .. "/Locales.lua"))("TankList", ns)
TankList_TEST = {}
assert(loadfile(addonDir .. "/TankList.lua"))("TankList", ns)
local T = TankList_TEST
local window = T.window
local function fire(ev, unit)
  if ev:find("^UNIT_SPELLCAST") then
    local w = T.castWatch[unit]
    w.scripts.OnEvent(w, ev, unit, secretOf("Cast-3"), secretOf(123), 1)
  else
    window.scripts.OnEvent(window, ev, unit)
  end
end
TankListDB = {mode = "tank", locked = true}
window.scripts.OnEvent(window, "ADDON_LOADED", "TankList")

------------------------------------------------------------------ geometry
local OFFSET = {
  TOPLEFT = {0, 1}, TOP = {0.5, 1}, TOPRIGHT = {1, 1}, LEFT = {0, 0.5}, CENTER = {0.5, 0.5},
  RIGHT = {1, 0.5}, BOTTOMLEFT = {0, 0}, BOTTOM = {0.5, 0}, BOTTOMRIGHT = {1, 0},
}
local rectOf
local function anchorPos(o, p)
  local rel = p.rel or o.parent
  local r = rectOf(rel)
  local f = OFFSET[p.rp]
  return r.l + (r.r - r.l) * f[1] + p.x, r.b + (r.t - r.b) * f[2] + p.y
end
function rectOf(o)
  if o == UIParent then return {l = 0, r = UIParent.w, b = 0, t = UIParent.h} end
  if o.all then
    local r = rectOf(o.all == true and o.parent or o.all)
    return {l = r.l, r = r.r, b = r.b, t = r.t}
  end
  if o.isFill then -- status bar fill: left part of the bar
    local r = rectOf(o.parent)
    local bar = o.parent
    local lo, hi, v = bar.min or 0, bar.max or 1, bar.value or 0
    local frac = hi > lo and math.max(0, math.min(1, (v - lo) / (hi - lo))) or 0
    return {l = r.l, r = r.l + (r.r - r.l) * frac, b = r.b, t = r.t}
  end
  local xs, ys = {}, {}
  for name, p in pairs(o.points) do
    local x, y = anchorPos(o, p)
    local f = OFFSET[name]
    xs[#xs + 1] = {f[1], x}; ys[#ys + 1] = {f[2], y}
  end
  local w, h = o.w, o.h
  if o.kind == "font" then
    h = h or o.size * 1.25
    w = w or o:GetStringWidth()
  end
  local function solve(list, size)
    if #list >= 2 then
      table.sort(list, function(a, b) return a[1] < b[1] end)
      local a, b = list[1], list[#list]
      if b[1] > a[1] then
        local lo = a[2] - (b[2] - a[2]) / (b[1] - a[1]) * a[1]
        return lo, lo + (b[2] - a[2]) / (b[1] - a[1])
      end
    end
    if #list >= 1 then return list[1][2] - list[1][1] * (size or 0), list[1][2] + (1 - list[1][1]) * (size or 0) end
    return 0, size or 0
  end
  local l, r = solve(xs, w)
  local b, t = solve(ys, h)
  return {l = l, r = r, b = b, t = t}
end

------------------------------------------------------------------ MVG output
local out
local function px(x) return x * S end
local function py(y) return (UIParent.h - y) * S end
local function colour(c) return ("#%02x%02x%02x"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end
local function rect(r, c, a)
  if a <= 0.003 or r.r - r.l <= 0 or r.t - r.b <= 0 then return end
  out[#out + 1] = ("fill '%s' fill-opacity %.3f stroke none stroke-opacity 0 stroke-width 0 rectangle %.1f,%.1f %.1f,%.1f"):format(colour(c), a,
    px(r.l), py(r.t), px(r.r) - 0.01, py(r.b) - 0.01)
end
local FONT_FILE = "/System/Library/Fonts/Supplemental/Arial Narrow Bold.ttf"
local function quote(s) return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"' end
local clipId = 0
local function text(o, r, a, clip)
  local s = tostring(o.text or "")
  if s == "" or a <= 0.003 then return end
  -- The client shortens a one-line FontString of fixed width with "…" (also secret texts).
  if o.w then
    local function width(t) local _, n = t:gsub("[^\128-\191]", ""); return n * (o.size or 10) * 0.47 end
    if width(s) > o.w then
      repeat s = s:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") until s == "" or width(s .. "…") <= o.w
      s = s .. "…"
    end
  end
  local size = (o.size or 10) * S
  local cx = o.justify == "RIGHT" and "east" or o.justify == "LEFT" and "west" or "west"
  local x = o.justify == "RIGHT" and px(r.r) or px(r.l)
  local y = py((r.t + r.b) / 2) + size * 0.36
  local anchor = o.justify == "RIGHT" and "end" or "start"
  local _ = cx
  if clip then
    clipId = clipId + 1
    out[#out + 1] = ('push defs\npush clip-path "c%d"\npush graphic-context'):format(clipId)
    out[#out + 1] = ("rectangle %.1f,%.1f %.1f,%.1f"):format(px(clip.l), py(clip.t), px(clip.r), py(clip.b))
    out[#out + 1] = "pop graphic-context\npop clip-path\npop defs"
  end
  out[#out + 1] = "push graphic-context"
  if clip then out[#out + 1] = ("clip-path url(#c%d)"):format(clipId) end
  out[#out + 1] = ("font %s font-size %.1f text-anchor %s"):format(quote(FONT_FILE), size, anchor)
  if (o.flags or ""):find("OUTLINE") then
    out[#out + 1] = ("fill '#000000' fill-opacity %.3f stroke '#000000' stroke-opacity %.3f stroke-width %.1f text %.1f,%.1f %s")
      :format(a, a, S * 1.6, x, y, quote(s))
  elseif o.shadow then
    out[#out + 1] = ("fill '#000000' fill-opacity %.3f stroke none stroke-opacity 0 stroke-width 0 text %.1f,%.1f %s"):format(a * 0.9, x + S, y + S, quote(s))
  end
  out[#out + 1] = ("fill '%s' fill-opacity %.3f stroke none stroke-opacity 0 stroke-width 0 text %.1f,%.1f %s"):format(colour(o.color), a * (o.color[4] or 1), x, y, quote(s))
  out[#out + 1] = "pop graphic-context"
end
local function shield(r, a)
  -- Simple heater shield (grey with a light rim), standing in for the atlas.
  local l, t, w, h = px(r.l), py(r.t), px(r.r) - px(r.l), py(r.b) - py(r.t)
  local pts = {{0.1, 0.05}, {0.9, 0.05}, {0.9, 0.45}, {0.5, 0.98}, {0.1, 0.45}}
  local p = {}
  for _, q in ipairs(pts) do p[#p + 1] = ("%.1f,%.1f"):format(l + q[1] * w, t + q[2] * h) end
  out[#out + 1] = ("fill '#8f949c' fill-opacity %.3f stroke '#e8e8e8' stroke-opacity %.3f stroke-width %.1f polygon %s")
    :format(a, a, S * 0.9, table.concat(p, " "))
end
-- Drink icon stand-in: dark square, light blue cup (Blizzard's INV_Drink icon in the client).
function cup(r, a)
  rect(r, {0.10, 0.12, 0.16}, a)
  local w, h = r.r - r.l, r.t - r.b
  rect({l = r.l + w * 0.28, r = r.r - w * 0.28, b = r.b + h * 0.15, t = r.t - h * 0.25}, {0.55, 0.80, 1.00}, a)
  rect({l = r.l + w * 0.22, r = r.r - w * 0.22, b = r.t - h * 0.32, t = r.t - h * 0.18}, {0.85, 0.93, 1.00}, a)
end
local function intersect(a, b)
  if not a then return b end
  return {l = math.max(a.l, b.l), r = math.min(a.r, b.r), b = math.max(a.b, b.b), t = math.min(a.t, b.t)}
end
local function drawRegion(o, alpha, clip)
  if not o.shown then return end
  local a = alpha * (o.alpha or 1)
  local r = rectOf(o)
  if o.kind == "font" then text(o, r, a, clip); return end
  if o.atlas == "nameplates-InterruptShield" then shield(r, a); return end
  if o.path == "Interface\\Icons\\INV_Drink_07" or o.path == 132794 then cup(r, a); return end
  local c = o.tint or o.fill
  if o.isFill then c = o.tint or {1, 1, 1, 1} end
  if not c then return end
  if o.path == "Interface\\TargetingFrame\\UI-StatusBar" then
    -- Blizzard's bar art: lighter top half.
    local mid = (r.t + r.b) / 2
    rect({l = r.l, r = r.r, b = mid, t = r.t}, {math.min(1, c[1] * 1.25), math.min(1, c[2] * 1.25), math.min(1, c[3] * 1.25)}, a * (c[4] or 1))
    rect({l = r.l, r = r.r, b = r.b, t = mid}, c, a * (c[4] or 1))
    return
  end
  rect(r, c, a * (c[4] or 1))
end
local function drawFrame(o, alpha, clip)
  if not o.shown then return end
  local a = alpha * (o.alpha or 1)
  if a <= 0.003 then return end
  local r = rectOf(o)
  if o.backdrop then
    if o.bdColor then rect(r, o.bdColor, a * o.bdColor[4]) end
    if o.bdBorder then
      local e = o.backdrop.edgeSize or 1
      rect({l = r.l, r = r.r, b = r.t - e, t = r.t}, o.bdBorder, a * o.bdBorder[4])
      rect({l = r.l, r = r.r, b = r.b, t = r.b + e}, o.bdBorder, a * o.bdBorder[4])
      rect({l = r.l, r = r.l + e, b = r.b, t = r.t}, o.bdBorder, a * o.bdBorder[4])
      rect({l = r.r - e, r = r.r, b = r.b, t = r.t}, o.bdBorder, a * o.bdBorder[4])
    end
  end
  local inner = o.clips and intersect(clip, r) or clip
  local regs = {}
  for i, g in ipairs(o.regions) do regs[#regs + 1] = {g, i} end
  table.sort(regs, function(x, y) if x[1].layer ~= y[1].layer then return x[1].layer < y[1].layer end return x[2] < y[2] end)
  for _, g in ipairs(regs) do drawRegion(g[1], a, inner) end
  local kids = {}
  for i, k in ipairs(o.children) do kids[#kids + 1] = {k, i} end
  table.sort(kids, function(x, y)
    local lx, ly = x[1]:GetFrameLevel(), y[1]:GetFrameLevel()
    if lx ~= ly then return lx < ly end
    return x[2] < y[2]
  end)
  for _, k in ipairs(kids) do drawFrame(k[1], a, inner) end
end

------------------------------------------------------------------ scenes
local PAD = 16
local function place()
  UIParent.w, UIParent.h = window.w + 2 * PAD + 60, (T.panel.h or window.h) + 2 * PAD -- room for "+ Heiler"
  window:ClearAllPoints()
  window:SetPoint("TOPLEFT", UIParent, "TOPLEFT", PAD, -PAD)
end
local function render(name)
  place()
  out = {"viewbox 0 0 " .. px(UIParent.w) .. " " .. py(0), "encoding UTF-8"}
  drawFrame(window, 1, nil)
  local fh = assert(io.open(outDir .. "/" .. name .. ".mvg", "w"))
  fh:write(table.concat(out, "\n"), "\n")
  fh:close()
  print(name, px(UIParent.w), py(0))
end
local MOBS = {
  {name = "Defias-Schläger"}, {name = "Defias-Hexer"}, {name = "Kobold-Geomant"},
  {name = "Murloc-Orakel"}, {name = "Defias-Wache"}, {name = "Gnoll-Mystiker"}, {name = "Wolf"},
}
-- state: interruptible | blocked | secret-true | secret-false | neutral | interrupted | melee
local CASTS = {
  interruptible = {kind = "cast", name = "Schattenblitz", blocked = false, readable = true},
  blocked = {kind = "cast", name = "Erdbeben", blocked = true, readable = true},
  ["secret-true"] = {kind = "cast", name = "Steinhaut", blocked = true},
  ["secret-false"] = {kind = "cast", name = "Heilende Welle", blocked = false},
  neutral = {kind = "channel", name = "Arkane Salve", blocked = nil},
  interrupted = {kind = "cast", name = "Frostblitz", blocked = false},
}
local healerScene -- 1.8: extra group members of a healer picture (else only Bert, 72 %)
local function scene(states)
  for i = 1, 40 do
    local u = "nameplate" .. i
    W.units[u], W.tgt[u], W.casts[u] = nil, nil, nil
    if T.casts[u] then fire("NAME_PLATE_UNIT_REMOVED", u) end
  end
  W.units.player = {name = "Luigi", player = true}
  W.units.party1 = {name = "Bert", player = true, role = "HEALER", class = "PRIEST", mana = 7200, maxMana = 10000}
  for k, v in pairs(healerScene or {}) do W.units[k] = v end
  fire("GROUP_ROSTER_UPDATE")
  time = 100
  for i, state in ipairs(states) do
    local u = "nameplate" .. i
    local mob = MOBS[i]
    W.units[u] = {name = mob.name, enemy = true, hp = ({82, 64, 45, 91, 30, 70, 55})[i]}
    -- The tank holds aggro; the healer's threat grows row by row (the lead gauge varies).
    W.tgt[u] = "player"; W.threat["player>" .. u] = {true, 3, 100}; W.threat["party1>" .. u] = {false, 0, 15 + 10 * i}
    local c = CASTS[state]
    if c then
      W.casts[u] = {kind = c.kind, name = c.name, blocked = c.blocked, readable = c.readable,
        start = 98000 + 200 * i, finish = 101500 + 300 * i}
      fire(c.kind == "channel" and "UNIT_SPELLCAST_CHANNEL_START" or "UNIT_SPELLCAST_START", u)
    end
  end
  T.draw()
  for i, state in ipairs(states) do
    if state == "neutral" then
      -- Neutral fallback: the flag is missing (Nilable) or the boolean call failed.
      local _ = i
    elseif state == "interrupted" then
      fire("UNIT_SPELLCAST_INTERRUPTED", "nameplate" .. i)
    end
  end
  time = 100.1 -- interrupted: red, still within the 0.2 s hold before the 0.3 s fade
  T.draw()
  window.scripts.OnUpdate(window, 0.01)
end

local backgrounds = {}
local STATES = {
  {"unterbrechbar", "interruptible"}, {"nicht-unterbrechbar", "blocked"},
  {"geheim-nicht-unterbrechbar", "secret-true"}, {"geheim-unterbrechbar", "secret-false"},
  {"neutral-rueckfall", "neutral"}, {"unterbrochen-blendet-aus", "interrupted"}, {"kein-zauber-nahkampf", "melee"},
}
for _, s in ipairs(STATES) do
  scene({s[2], "melee"})
  render("zustand-" .. s[1])
end
local all = {}
for i, s in ipairs(STATES) do all[i] = s[2] end
scene(all)
render("uebersicht")
-- 1.6.1: the same scene at three window widths (minimal, medium, wide), with distances and
-- a second group member as aggro target so every column has content.
IsPlayerSpell = function(id) return id == 23922 or id == 100 or id == 355 end
C_Spell = {IsSpellInRange = function(id, u)
  local band = W.units[u] and W.units[u].band or 1
  return (id == 23922 and band <= 1) or (id == 100 and band <= 2) or (id == 355 and band <= 3)
end}
GetNumSubgroupMembers = function() return 2 end
local BANDS = {1, 1, 2, 1, 3, 1, 4}
for _, width in ipairs{{"minimal", 160}, {"mittel", 260}, {"breit", 440}} do
  TankListDB.width = width[2]
  window.scripts.OnEvent(window, "ADDON_LOADED", "TankList")
  window.scripts.OnEvent(window, "SPELLS_CHANGED")
  scene(all)
  W.units.party2 = {name = "Annabell", player = true, role = "DAMAGER"}
  for i, band in ipairs(BANDS) do
    local u = "nameplate" .. i
    W.units[u].band = band
    if i == 3 or i == 7 then -- these two hit Annabell (a damage dealer): red row, target name shown
      W.tgt[u] = "party2"; W.threat["party2>" .. u] = {true, 3, 100}; W.threat["player>" .. u] = {false, 0, 80}
    end
  end
  T.draw()
  window.scripts.OnUpdate(window, 0.01)
  render(("breite-%d-%s"):format(width[2], width[1]))
end
local _ = backgrounds
-- 1.8: healer mana strip (tank mode). Two healers: Bert 72 %, Lena 18 % and drinking (red).
-- Then the same with secret mana (the client draws text and colour), narrow, dead/offline.
local function healers(name, units, width, secretMana)
  healerScene, W.manaSecret = units, secretMana
  TankListDB.width = width
  window.scripts.OnEvent(window, "ADDON_LOADED", "TankList")
  scene({"melee", "interruptible", "melee"})
  for i = 1, 3 do W.units["nameplate" .. i].band = 1 end
  T.draw()
  window.scripts.OnUpdate(window, 0.01)
  render(name)
  healerScene, W.manaSecret = nil, nil
  W.units.party2 = nil
end
GetNumSubgroupMembers = function() return 2 end
local LENA = {name = "Lena", player = true, role = "HEALER", class = "DRUID", mana = 1800, maxMana = 10000, drinking = true}
healers("heiler-mana", {party2 = LENA}, 340)
healers("heiler-mana-geheim", {party2 = LENA}, 340, true)
healers("heiler-mana-schmal", {party2 = LENA}, 160)
healers("heiler-tot-offline", {party1 = {name = "Bert", player = true, role = "HEALER", class = "PRIEST", mana = 7200,
  maxMana = 10000, dead = true}, party2 = {name = "Lena", player = true, role = "HEALER", class = "DRUID", mana = 0,
  maxMana = 10000, offline = true}}, 340)
-- 1.9: group targets. Bert (priest) and Annabell (mage) target the Defias-Hexer, Lena (druid)
-- the Defias-Schläger, Kurt (rogue) nothing. Readable, secret (dungeon: the client draws the
-- dots from the secret answer) and at the minimum width.
local function targets(name, width, secretCompare)
  healerScene = {
    party2 = {name = "Annabell", player = true, role = "DAMAGER", class = "MAGE"},
    party3 = {name = "Lena", player = true, role = "DAMAGER", class = "DRUID"},
    party4 = {name = "Kurt", player = true, role = "DAMAGER", class = "ROGUE"},
  }
  GetNumSubgroupMembers = function() return 4 end
  W.cmpSecret = secretCompare
  TankListDB.width = width
  window.scripts.OnEvent(window, "ADDON_LOADED", "TankList")
  W.tgt.party1, W.tgt.party2, W.tgt.party3, W.tgt.party4 = "nameplate2", "nameplate2", "nameplate1", nil
  scene({"melee", "interruptible", "melee", "melee"})
  for i = 1, 4 do W.units["nameplate" .. i].band = 1 end
  T.draw()
  window.scripts.OnUpdate(window, 0.01)
  render(name)
  healerScene, W.cmpSecret = nil, nil
  for i = 2, 4 do W.units["party" .. i] = nil end
  W.tgt.party1, W.tgt.party2, W.tgt.party3 = nil, nil, nil
  GetNumSubgroupMembers = function() return 2 end
end
targets("gruppenziele", 340)
targets("gruppenziele-geheim", 340, true)
targets("gruppenziele-schmal", 160)
-- 1.10: tank aggro in DD/healer mode. Anna (warrior) tanks, Bert heals, Kurt (rogue) and I deal damage.
-- "tank-aggro": Anna holds two, one is on Kurt, one on me (header "1 on you!"). "-alle": Anna holds all.
-- "-geheim": WoW keeps Anna's threat secret; the client colours the edges green where she has it,
-- one enemy is on Bert (readable). "-schmal": the mixed scene at the minimum width.
local function tankAggro(name, width, holders, secretTank)
  healerScene = {
    party2 = {name = "Anna", player = true, role = "TANK", class = "WARRIOR"},
    party3 = {name = "Kurt", player = true, role = "DAMAGER", class = "ROGUE"},
  }
  RAID_CLASS_COLORS.WARRIOR = {r = 0.78, g = 0.61, b = 0.43}
  GetNumSubgroupMembers = function() return 3 end
  TankListDB.mode, TankListDB.width = "dd", width
  W.tankSecret = secretTank
  window.scripts.OnEvent(window, "ADDON_LOADED", "TankList")
  scene({"melee", "interruptible", "melee", "melee"})
  for i, holder in ipairs(holders) do
    local u = "nameplate" .. i
    W.units[u].band = 1
    W.tgt[u] = holder
    for _, g in ipairs{"player", "party1", "party2", "party3"} do
      W.threat[g .. ">" .. u] = {g == holder, g == holder and 3 or 0, g == holder and 100 or ({player = 35, party1 = 20, party2 = 70, party3 = 55})[g]}
    end
  end
  local watch = T.aggro.watch
  watch.scripts.OnEvent(watch, "UNIT_THREAT_SITUATION_UPDATE", "party2")
  T.draw()
  window.scripts.OnUpdate(window, 0.01)
  render(name)
  healerScene, W.tankSecret = nil, nil
  W.units.party2, W.units.party3 = nil, nil
  for i = 1, 4 do W.threat["party2>nameplate" .. i], W.threat["party3>nameplate" .. i] = nil, nil end
  TankListDB.mode = "tank"
  GetNumSubgroupMembers = function() return 2 end
end
tankAggro("tank-aggro", 340, {"party2", "party3", "party2", "player"})
tankAggro("tank-aggro-alle", 340, {"party2", "party2", "party2", "party2"})
tankAggro("tank-aggro-geheim", 340, {"party2", "party1", "party2", "party2"}, true)
tankAggro("tank-aggro-schmal", 160, {"party2", "party3", "party2", "player"})
