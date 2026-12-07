-- Test der reinen Logik von TankList mit nachgebauter WoW-API (Forever / 12.0 Secrets).
-- Aufruf: lua TankList/tests/test_logic.lua TankList/TankList.lua neu   (auch luajit)
local file, label = arg[1], arg[2]
local unpack = table.unpack or unpack
local SECRET_MT = {}
for _, k in ipairs{"__lt","__le","__add","__sub","__mul","__div","__concat","__index","__newindex","__call","__len","__unm"} do
  SECRET_MT[k] = function() error("operation on secret value", 2) end
end
local function S() return setmetatable({}, SECRET_MT) end -- geheimer Wert
local secrets = setmetatable({}, {__mode = "k"})
local function mk() local s = S(); secrets[s] = true; return s end
function issecretvalue(v) return type(v) == "table" and secrets[v] == true end

W = nil -- Welt
local function U(t) return W.units[t] or (t:match("target$") and W.units[W.tgt[t:gsub("target$","")] or ""]) end
local function val(x) if x == "SECRET" then return mk() end return x end
local function resolve(t) local base = t:match("^(.-)target$"); if base then return W.tgt[base] end; return t end
local function rec(t) local r = resolve(t); return r and W.units[r] end
function UnitExists(t) return rec(t) ~= nil end
function UnitCanAttack(_, t) local u = rec(t); return u and val(u.enemy) or false end
function UnitIsDead() return false end
function UnitIsUnit(a, b) -- Forever: nichts für Gegnerziele
  local ra, rb = resolve(a), resolve(b)
  if not ra or not rb then return nil end
  if rec(a).enemy or rec(b).enemy or a:find("target") or b:find("target") then return nil end
  return ra == rb
end
function UnitGUID(t) local u = rec(t); if not u then return nil end
  if t:find("nameplate") or u.enemy then return W.guidSecret and mk() or u.guid end
  return u.guid end
function UnitName(t) local u = rec(t); if not u then return nil end
  if W.nameSecret and (t:find("nameplate") or u.enemy) then return mk(), mk() end
  return u.name, u.surname end
function UnitIsPlayer(t) local u = rec(t); return u and u.player or false end
function UnitPlayerControlled(t) local u = rec(t); return u and (u.player or u.pet) or false end
function UnitAffectingCombat(t) local u = rec(t); return u and val(u.combat) or false end
function UnitReaction(t) local u = rec(t); return u and val(u.reaction or 2) end
function UnitGroupRolesAssigned(t) local u = rec(t); return u and val(u.role) or "NONE" end
local function th(g, t) local r = W.threat[resolve(g) .. ">" .. resolve(t)]; return r end
function UnitDetailedThreatSituation(g, t) local r = th(g, t)
  if W.threatMode == "secret" then return mk(), mk(), mk() end
  if W.threatMode == "nil" then return nil end
  if not r then return W.threatMode == "zero" and false or nil, W.threatMode == "zero" and 0 or nil end
  return val(r[1]), val(r[2]), val(r[3]) end
function UnitThreatSituation(g, t) local r = th(g, t)
  if W.threatMode == "secret" then return mk() end
  if W.threatMode == "nil" then return nil end
  if not r then return W.threatMode == "zero" and 0 or nil end
  return val(r[2]) end
function IsInRaid() return false end
function IsInGroup() return true end
-- IsInInstance (InstanceDocumentation.lua:170, no secret flag): isInInstance, instanceType.
function IsInInstance() if W and W.instance then return true, W.instance end return false, "none" end
function GetNumSubgroupMembers() return 2 end
-- Frame-Stubs, gebunden an Blizzards Forever-Dokumentation 1.60.1 (wow-ui-source, Zweig
-- forever, Commit e52e9b10ac9a, Blizzard_APIDocumentationGenerated/*.lua):
-- * Geheime Argumente nimmt aus Addon-Code (tainted) nur ein Setter mit
--   SecretArguments = "AllowedWhenTainted" an; alle anderen Methoden werfen einen Fehler.
-- * IsProtectedFunction: auf geschützten Frames (sichere Vorlage oder deren Eltern) im Kampf
--   blockiert (ADDON_ACTION_BLOCKED).
local ALLOWED_WHEN_TAINTED = { -- SimpleFontString/SimpleStatusBar/SimpleRegion/SimpleFrame-API
  SetText = true, SetValue = true, SetMinMaxValues = true, SetStatusBarColor = true,
  SetAlpha = true, SetAlphaFromBoolean = true, SetVertexColorFromBoolean = true,
  SetFormattedText = true, SetTextColor = true, -- 1.8 (SimpleFontStringAPIDocumentation.lua 539, 675)
}
local PROTECTED = { -- SimpleFrame-API, SimpleScriptRegion(Resizing)-API
  StartSizing = true, StartMoving = true, StopMovingOrSizing = true, SetFrameLevel = true,
  EnableMouse = true, ClearAllPoints = true, SetPoint = true, SetSize = true, SetWidth = true,
  SetHeight = true,
}
local combat = false
function InCombatLockdown() return combat end
local frameMethods = {}
local function guard(self, k, f)
  return function(obj, ...)
    for i = 1, select("#", ...) do
      if issecretvalue((select(i, ...))) and not ALLOWED_WHEN_TAINTED[k] then
        error(k .. ": secret argument not allowed from addon code", 2)
      end
    end
    if PROTECTED[k] and combat and rawget(obj, "protected") then error("ADDON_ACTION_BLOCKED " .. k, 2) end
    return f(obj, ...)
  end
end
local allFrames = {}
local named = {} -- global frame names (CreateFrame's second argument), for CLICK bindings
local function frame(_, name, parent, template)
  local fr = setmetatable({scripts = {}, units = {}, events = {}, attrs = {}}, {__index = function(self, k)
    return guard(self, k, frameMethods[k] or function() end)
  end})
  if type(name) == "string" then named[name] = fr; fr.name = name end
  fr.template = template
  if type(parent) == "table" and parent ~= UIParent then fr.parent = parent end
  if type(template) == "string" and template:find("Secure") then
    local p = fr
    while p do p.protected = true; p = rawget(p, "parent") end
  end
  allFrames[#allFrames + 1] = fr
  return fr
end
function frameMethods:SetScript(event, callback) self.scripts[event] = callback end
function frameMethods:GetScript(event) return self.scripts[event] end
function frameMethods:SetSize(w, h) self.width, self.height = w, h end
function frameMethods:SetWidth(w) self.width = w end
function frameMethods:SetHeight(h) self.height = h end
function frameMethods:SetClipsChildren(clips) self.clips = clips end
function frameMethods:SetMaxLines(lines) self.lines = lines end
-- GetWidth/GetHeight: SecretWhenAnchoringSecret (SimpleScriptRegionAPIDocumentation.lua).
-- A font string with secret text has secret extents; the client returns a secret value
-- and comparing it (~=) is a Lua error. Plain Lua cannot raise on table ~= number, so
-- the mock raises at the call: addon code must not read the size of secret text.
function frameMethods:GetWidth()
  if issecretvalue(rawget(self, "text")) then error("GetWidth: secret (anchoring secret), compare = Lua error", 2) end
  return rawget(self, "width") or 0
end
function frameMethods:GetHeight() return rawget(self, "height") or 0 end
function frameMethods:SetFrameLevel(level) self.level = level end
function frameMethods:GetFrameLevel()
  local parent = rawget(self, "parent")
  return rawget(self, "level") or (parent and parent:GetFrameLevel() + 1) or 1
end
function frameMethods:GetFrameStrata() return "MEDIUM" end
function frameMethods:EnableMouse(enabled) self.mouse = enabled end
function frameMethods:IsMouseEnabled() return self.mouse == true end
function frameMethods:IsVisible() return self.visible == true end
function frameMethods:SetScale(scale) self.scale = scale end
function frameMethods:GetScale() return rawget(self, "scale") or 1 end
function frameMethods:SetResizable(resizable) self.resizable = resizable end
function frameMethods:IsResizable() return self.resizable end
function frameMethods:SetResizeBounds(minWidth, minHeight, maxWidth, maxHeight)
  self.bounds = {minWidth, minHeight, maxWidth, maxHeight}
end
function frameMethods:GetResizeBounds() return unpack(self.bounds) end
-- StartSizing(resizePoint FramePoint nilable, alwaysStartFromMouse bool default false)
function frameMethods:StartSizing(point, alwaysStartFromMouse)
  assert(self.resizable, "StartSizing on a frame that is not resizable")
  assert(point == "BOTTOMRIGHT" and alwaysStartFromMouse == nil)
  self.sizing = true
end
function frameMethods:StopMovingOrSizing() self.sizing = false end
function frameMethods:SetPoint(...) self.point = {...} end
function frameMethods:GetPoint() return unpack(self.point) end
function frameMethods:GetLeft() return 100 end
function frameMethods:GetTop() return 500 end
function frameMethods:GetEffectiveScale() return 2 end
function frameMethods:GetFont() return "Fonts/mock.ttf", 10 end
function frameMethods:SetText(value) self.text = value end
-- SetAlphaFromBoolean(value bool Nilable=false, alphaIfTrue SingleColorValue, alphaIfFalse
-- SingleColorValue), SimpleFrameAPIDocumentation.lua: records what the renderer receives.
function frameMethods:SetAlphaFromBoolean(value, alphaIfTrue, alphaIfFalse)
  assert(issecretvalue(value) or type(value) == "boolean", "SetAlphaFromBoolean: bool expected")
  assert(type(alphaIfTrue) == "number" and type(alphaIfFalse) == "number")
  self.alphaFrom = {value, alphaIfTrue, alphaIfFalse}
end
function frameMethods:SetValue(value) self.value = value end
-- StatusBar:GetStatusBarTexture returns the fill texture; SetStatusBarColor tints it.
function frameMethods:GetStatusBarTexture()
  local fill = rawget(self, "fill")
  if not fill then fill = frame(nil, nil, self); self.fill = fill end
  return fill
end
function frameMethods:SetStatusBarColor(r, g, b)
  self.color = {r, g, b}
  self:GetStatusBarTexture().tint = {r, g, b}
end
-- Texture:SetVertexColorFromBoolean(value bool, colorIfTrue colorRGBA, colorIfFalse colorRGBA),
-- SimpleRegionAPIDocumentation.lua: records what the renderer receives.
function frameMethods:SetVertexColorFromBoolean(value, ifTrue, ifFalse)
  assert(issecretvalue(value) or type(value) == "boolean", "SetVertexColorFromBoolean: bool expected")
  assert(type(ifTrue) == "table" and ifTrue.GetRGBA and type(ifFalse) == "table" and ifFalse.GetRGBA,
    "SetVertexColorFromBoolean: ColorMixin expected")
  self.tint = {from = value, ifTrue, ifFalse}
end
function frameMethods:SetAlpha(alpha) self.alpha = alpha end
function frameMethods:SetAtlas(atlas) self.atlas = atlas end
function frameMethods:SetTextColor(r, g, b) self.textColor = {r, g, b} end
function frameMethods:SetFont(_, size, flags) self.fontSize, self.fontFlags = size, flags end
function CreateColor(r, g, b, a)
  return {r = r, g = g, b = b, a = a, GetRGBA = function(c) return c.r, c.g, c.b, c.a end}
end
function frameMethods:SetMinMaxValues(low, high) self.min, self.max = low, high end
function frameMethods:GetStringWidth()
  assert(not issecretvalue(self.text))
  local _, chars = self.text:gsub("[^\128-\191]", "")
  return chars * self.fontSize * 0.6
end
function frameMethods:Hide() self.visible = false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
function frameMethods:Show() self.visible = true end
function frameMethods:RegisterEvent(ev) self.events[ev] = true end
function frameMethods:RegisterUnitEvent(ev, unit1, unit2)
  self.units[ev] = {[unit1] = true}
  if unit2 then self.units[ev][unit2] = true end
end
frameMethods.CreateTexture, frameMethods.CreateFontString = frame, frame
CreateFrame = frame

-- 1.7: secure buttons, key bindings and restricted snippets, after Blizzard's Forever
-- 1.60.1 sources (wow-ui-source e52e9b1, Interface/AddOns/...):
-- * Frame:SetAttribute/GetAttribute; EnableMouse, SetMouseClickEnabled and
--   SetMouseMotionEnabled are IsProtectedFunction (SimpleScriptRegionAPIDocumentation.lua,
--   Zeile 73, 631, 642).
-- * SecureFrameTemplate is protected="true" (Blizzard_FrameXML/SecureTemplatesBase.xml),
--   SecureActionButtonTemplate and SecureUnitButtonTemplate inherit it (SecureTemplates.xml).
-- * SecureHandlerWrapScript(frame, script, header, preBody, postBody) and
--   SecureHandlerSetFrameRef(frame, label, refFrame) (Blizzard_RestrictedAddOnEnvironment/
--   SecureHandlers.lua, Zeile 602 and 702): the header must be explicitly protected.
-- * Wrapped_Click (SecureHandlers.lua, Zeile 272): the pre-body runs with the signature
--   "self,button,down" in the header's environment, "owner" is the header
--   (RestrictedInfrastructure.lua, Zeile 610); returning false cancels the click.
-- * Restricted functions: UnitExists, UnitIsDead, ... (RestrictedEnvironment.lua, Zeile
--   81-92); frame handles offer GetAttribute, GetFrameRef, SetAttribute (string, number,
--   boolean or nil, no name starting with "_"; RestrictedFrames.lua, Zeile 192, 205, 522).
-- * SecureActionButton_OnClick acts on the down click when ActionButtonUseKeyDown is set,
--   else on the up click (SecureTemplates.lua, Zeile 802-822); SECURE_ACTIONS.target calls
--   TargetUnit(unit) only with a unit (Zeile 506-520). SecureUnitButton_OnClick acts on
--   every registered click (Zeile 841-886).
PROTECTED.SetMouseClickEnabled, PROTECTED.SetMouseMotionEnabled = true, true
function frameMethods:SetAttribute(k, v) self.attrs[k] = v end
function frameMethods:GetAttribute(k) return self.attrs[k] end
function frameMethods:IsProtected() local p = rawget(self, "protected") == true; return p, p end
function frameMethods:SetMouseClickEnabled(on) self.mouseClick = on end
function frameMethods:SetMouseMotionEnabled(on) self.mouseMotion = on end
function frameMethods:RegisterForClicks(...) self.clicks = {...} end
function frameMethods:HookScript(event, callback)
  self.hooks = rawget(self, "hooks") or {}
  self.hooks[event] = callback
end
function SecureHandlerSetFrameRef(fr, label, ref)
  assert(type(label) == "string" and type(ref) == "table")
  fr.attrs["frameref-" .. label] = ref
end
function SecureHandlerWrapScript(fr, script, header, preBody, postBody)
  assert(type(script) == "string", "Invalid script id")
  assert(select(2, header:IsProtected()), "Header frame must be explicitly protected")
  assert(type(preBody) == "string", "Invalid pre-handler body")
  assert(postBody == nil or type(postBody) == "string", "Invalid post-handler body")
  fr.wraps = rawget(fr, "wraps") or {}
  fr.wraps[script] = {header = header, pre = preBody}
end
local deadUnits = {}
function UnitIsDead(t) return deadUnits[t] == true end
local function handle(fr)
  return {
    GetAttribute = function(_, k) return fr.attrs[k] end,
    GetFrameRef = function(_, label) local ref = fr.attrs["frameref-" .. label]; return ref and handle(ref) end,
    SetAttribute = function(_, k, v)
      local tv = type(v)
      assert(type(k) == "string" and not k:match("^_"), "Invalid attribute name")
      assert(tv == "string" or tv == "nil" or tv == "number" or tv == "boolean", "Invalid attribute value")
      fr.attrs[k] = v
    end,
  }
end
-- Runs a wrapped pre-body like Wrapped_Click. Only the restricted functions exist.
local function restricted(header, fr, body, button, down)
  local env = setmetatable({UnitExists = UnitExists, UnitIsDead = UnitIsDead, owner = handle(header)},
    {__index = function(_, k) error("not in the restricted environment: " .. tostring(k), 2) end})
  local code = "local self, button, down = ...\n" .. body
  local fn
  if setfenv then fn = assert(loadstring(code)); setfenv(fn, env)
  else fn = assert(load(code, "snippet", "t", env)) end
  return fn(handle(fr), button, down)
end
local targeted = {} -- units passed to TargetUnit by secure clicks, in order
-- One mouse or key click (down or up) on a secure button, keyDown = ActionButtonUseKeyDown.
local function secureClick(fr, down, keyDown)
  local w = rawget(fr, "wraps") and fr.wraps.OnClick
  if w and restricted(w.header, fr, w.pre, "LeftButton", down) == false then return end
  local acts = fr.template == "SecureUnitButtonTemplate" or (down and keyDown) or (not down and not keyDown)
  local unit, kind = fr.attrs.unit, fr.attrs.type or fr.attrs.type1
  if acts and kind == "target" and unit then targeted[#targeted + 1] = unit end
end
local boundKeys = {}
function GetBindingKey(binding) return boundKeys[binding] end
GameTooltip = {lines = {}}
function GameTooltip:SetOwner(owner) self.owner, self.lines = owner, {} end
function GameTooltip:AddLine(text) self.lines[#self.lines + 1] = text end
function GameTooltip:Show() self.shown = true end
function GameTooltip:Hide() self.shown = false; self.owner = nil end
function GameTooltip:IsOwned(owner) return self.owner == owner end
UIParent = frame(); SlashCmdList = {}

-- Cast-API nach UnitDocumentation.lua (Forever 1.60.1): Rückgaben in dokumentierter
-- Reihenfolge, NeverSecret-Felder bleiben lesbar. SecretWhenUnitSpellCastRestricted
-- (SecretPredicatesDocumentation.lua): geheim für jede Unit außer Spieler und Begleiter,
-- außer der Zauber ist als nie geheim markiert.
local CAST_RETURNS = {"name", "displayName", "textureID", "startTimeMs", "endTimeMs",
  "isTradeskill*", "castID", "notInterruptible", "castingSpellID", "castBarID*", "delayTimeMs*"}
local CHANNEL_RETURNS = {"name", "displayName", "textureID", "startTimeMs", "endTimeMs",
  "isTradeskill*", "notInterruptible", "spellID", "isEmpowered*", "numEmpowerStages*", "castBarID*"}
local function castRestricted(unit, c) return not (unit == "player" or unit == "pet" or c.neverSecret) end
local function castReturns(unit, kind, names)
  local c = W.casts and W.casts[unit]
  if not c or c.kind ~= kind then
    -- Worst case, not documented: secret placeholders although nothing is cast. NeverSecret
    -- fields stay readable nil. Such an answer must never count as a cast.
    if W.castGhost and unit ~= "player" then
      local out = {}
      for i, field in ipairs(names) do if field:sub(-1) ~= "*" then out[i] = mk() end end
      return unpack(out, 1, #names)
    end
    return
  end
  local data = {name = c.name, displayName = c.name, textureID = 136197, startTimeMs = c.start,
    endTimeMs = c.finish, isTradeskill = false, castID = "Cast-3-0-0-0-123-0", notInterruptible = c.blocked,
    castingSpellID = 123, spellID = 123, castBarID = 1, delayTimeMs = 0, isEmpowered = false, numEmpowerStages = 0}
  local out = {}
  for i, field in ipairs(names) do
    local never = field:sub(-1) == "*"
    local v = data[field:gsub("%*$", "")]
    if not never and castRestricted(unit, c) then v = mk() end
    out[i] = v
  end
  return unpack(out, 1, #names)
end
function UnitCastingInfo(unit) return castReturns(unit, "cast", CAST_RETURNS) end
function UnitChannelInfo(unit) return castReturns(unit, "channel", CHANNEL_RETURNS) end
-- UNIT_SPELLCAST_* payload: unitTarget, castGUID, spellID, castBarID (castBarID NeverSecret).
local function fire(ev, unit)
  local c = W.casts and W.casts[unit] or {}
  local restricted = castRestricted(unit, c)
  for _, fr in ipairs(allFrames) do
    local handler = fr.scripts.OnEvent
    if handler and ((fr.units[ev] and fr.units[ev][unit]) or fr.events[ev]) then
      if ev:find("^UNIT_SPELLCAST") then
        handler(fr, ev, unit, restricted and mk() or "Cast-3", restricted and mk() or 123, 1)
      else
        handler(fr, ev, unit)
      end
    end
  end
end

-- 1.8: mana of group members, after Blizzard's Forever 1.60.1 sources (wow-ui-source e52e9b1,
-- Blizzard_APIDocumentationGenerated/...):
-- * UnitPower(unitToken, powerType, unmodified) -> power: SecretWhenUnitPowerRestricted, secret
--   unless the power type is flagged never secret (UnitDocumentation.lua 2732-2748,
--   SecretPredicatesDocumentation.lua 150-153). W.manaSecret: the client treats mana as secret.
-- * UnitPowerMax(unitToken, powerType, unmodified) -> maxPower: SecretWhenUnitPowerMaxRestricted,
--   secret only for units that are not player-controlled (UnitDocumentation.lua 2801-2816,
--   SecretPredicatesDocumentation.lua 145-148). W.maxSecret forces it (worst case).
-- * UnitPowerPercent(unitToken, powerType, unmodified, curve) -> result: 0-1 without a curve,
--   else the curve evaluated with it; secret like UnitPower (UnitDocumentation.lua 2838-2857).
-- * UnitPowerType(unit, index) -> powerType, powerTypeToken, ...: no secret flag (2859-2877).
-- * UnitIsConnected, UnitIsDeadOrGhost: bool, no secret flag (1855-1867, 1931-1943).
-- * C_UnitAuras.GetAuraDataBySpellName(unit, spellName, filter) -> aura or nil:
--   RequiresNonSecretAura, returns nothing under restrictions (UnitAuraDocumentation.lua 245-262,
--   SecretPredicatesDocumentation.lua 28-31). W.auraRestricted: combat restrictions in effect.
-- * C_CurveUtil.CreateCurve/CreateColorCurve, curve:SetType/AddPoint (CurveUtilDocumentation.lua,
--   LuaCurveObjectAPIDocumentation.lua, LuaColorCurveObjectAPIDocumentation.lua); Step snaps
--   to the last point at or below x (LuaCurveObjectConstantsDocumentation.lua 13-16).
-- Secret results keep the value only the "client" knows in clientValue (tests may reveal it).
local clientValue = setmetatable({}, {__mode = "k"})
local function secretOf(v) local s = mk(); clientValue[s] = v; return s end
Enum = {PowerType = {Mana = 0, Rage = 1, Energy = 3}, LuaCurveType = {Linear = 0, Step = 1}}
local function member(u) return W and W.units[u] end
local function manaOf(u) local m = member(u); return m and m.mana, m and (m.maxMana or 0) end
function UnitPower(u, powerType)
  assert(powerType == 0, "UnitPower: TankList asks for mana explicitly")
  local cur = manaOf(u) or 0
  if W.manaSecret and u ~= "player" then return secretOf(cur) end
  return cur
end
function UnitPowerMax(u, powerType)
  assert(powerType == 0)
  local _, max = manaOf(u)
  local m = member(u)
  if W.maxSecret or (m and not m.player) then return secretOf(max or 0) end
  return max or 0
end
local curveMT = {__index = {
  SetType = function(c, kind) c.kind = kind end,
  AddPoint = function(c, x, y) c.points[#c.points + 1] = {x, y}; table.sort(c.points, function(a, b) return a[1] < b[1] end) end,
}}
local function evaluate(c, x)
  local p = c.points
  if #p == 0 then return 0 end
  if x <= p[1][1] then return p[1][2] end
  for i = #p, 1, -1 do
    if x >= p[i][1] then
      local n = p[i + 1]
      if c.kind == 1 or not n or type(p[i][2]) == "table" then return p[i][2] end
      return p[i][2] + (n[2] - p[i][2]) * (x - p[i][1]) / (n[1] - p[i][1])
    end
  end
end
C_CurveUtil = {
  CreateCurve = function() return setmetatable({points = {}, kind = 0}, curveMT) end,
  CreateColorCurve = function() return setmetatable({points = {}, kind = 0, color = true}, curveMT) end,
}
function UnitPowerPercent(u, powerType, _, curve)
  assert(powerType == 0)
  local cur, max = manaOf(u)
  local pct = (max and max > 0) and (cur or 0) / max or 0
  local value = curve and evaluate(curve, pct) or pct
  if not (W.manaSecret and u ~= "player") then return value end
  if type(value) == "table" then -- colour: a ColorMixin whose components are secret
    return {r = secretOf(value.r), g = secretOf(value.g), b = secretOf(value.b), a = secretOf(value.a)}
  end
  return secretOf(value)
end
function UnitPowerType(u) local m = member(u); if not m then return end
  local p = m.power or (m.maxMana and 0 or 1); return p, p == 0 and "MANA" or "RAGE" end
function UnitIsConnected(u) local m = member(u); return m ~= nil and not m.offline end
function UnitIsDeadOrGhost(u) local m = member(u); return m ~= nil and m.dead == true end
RAID_CLASS_COLORS = {PRIEST = {r = 1, g = 1, b = 1}, PALADIN = {r = 0.96, g = 0.55, b = 0.73},
  SHAMAN = {r = 0, g = 0.44, b = 0.87}, DRUID = {r = 1, g = 0.49, b = 0.04}, WARRIOR = {r = 0.78, g = 0.61, b = 0.43}}
C_Spell = {GetSpellName = function(id) return ({[430] = "Drink"})[id] end}
C_UnitAuras = {GetAuraDataBySpellName = function(u, name, filter)
  assert(type(name) == "string" and filter == "HELPFUL")
  local m = member(u)
  if W.auraRestricted or not (m and m.drinking and name == "Drink") then return end
  return {name = "Drink", icon = 132794, spellId = 430}
end}
C_Secrets = {GetPowerTypeSecrecy = function() return W.manaSecret and 2 or 0 end,
  ShouldUnitPowerBeSecret = function(u) return W.manaSecret and u ~= "player" or false end}
function frameMethods:SetFormattedText(fmt, ...)
  self.formatted = {fmt, ...}
  if select("#", ...) == 1 and issecretvalue((...)) then self.text = (...) -- the client formats it
  else self.text = fmt:format(...) end
end
function frameMethods:UnregisterAllEvents() self.units, self.events = {}, {} end
function frameMethods:SetTexture(tex) self.texture = tex end
local raidMode, subgroupMembers = false, nil
function IsInRaid() return raidMode end
function IsInGroup() return W == nil or W.solo ~= true end
function GetNumSubgroupMembers() return subgroupMembers or 2 end

function GetTime() return 0 end
function UnitHealthMax() return 100 end
function UnitHealth() return 60 end

TankList_TEST = {}
local src = io.open(file):read("a")
if not src:find("TankList_TEST") then -- alte Version: Hook anhängen
  src = src .. "\nTankList_TEST.info, TankList_TEST.colorFor, TankList_TEST.C = info, colorFor, C\nTankList_TEST.setdb = function(t) db = t end\n"
end
-- Locales.lua next to TankList.lua (1.2+): same ns as in the client (GetLocale stubbed).
local ns = {}
local locFile = file:gsub("[^/\\]*$", "") .. "Locales.lua"
local lf = io.open(locFile)
if lf then
  lf:close()
  GetLocale = function() return os.getenv("TL_LOCALE") or "enUS" end
  assert(loadfile(locFile))("TankList", ns)
end
assert(load(src, "=" .. file))("TankList", ns)
local T = TankList_TEST
local function colorName(c) for k, v in pairs(T.C) do if v == c then return k end end return "?" end

local group = {"player", "party1", "party2"}
local function base()
  return {
    units = {
      player = {guid = "Player-6941-01", name = "Luigi", surname = "Beton", player = true, combat = true},
      party1 = {guid = "Player-6941-02", name = "Bert", surname = "Stein", player = true, combat = true, role = "HEALER"},
      party2 = {guid = "Player-6941-03", name = "Anna", surname = "Fels", player = true, combat = true, role = "TANK"},
      stranger = {guid = "Player-6941-99", name = "Kurt", surname = "Fremd", player = true, combat = true},
      stranger2 = {guid = "Player-6941-98", name = "Luigi", surname = "Anders", player = true, combat = true},
      nameplate1 = {guid = "Creature-0-1", name = "Defias Thug", enemy = true, combat = true},
    },
    tgt = {}, threat = {}, threatMode = "open",
  }
end
local results, fails = {}, 0
local mode = "tank" -- mode of the following cases (1.3+: tank or dd)
local function case(name, want, setup)
  W = base(); setup(W); T.setdb({all = W.all == true, mode = mode})
  local ok, e = pcall(T.info, "nameplate1", group)
  local got
  if not ok then got = "ERROR(" .. tostring(e):sub(1, 60) .. ")"
  elseif not e then got = "hidden" else
    ok, got = pcall(function() return colorName(T.colorFor(e, mode)) end)
    if not ok then got = "ERROR(" .. tostring(got):sub(1, 60) .. ")" end
  end
  name = (T.classify and mode .. ": " or "") .. name
  local pass = got == want
  if not pass then fails = fails + 1 end
  print(string.format("%-4s %-62s want=%-6s got=%s", pass and "ok" or "FAIL", name, want, got))
end

case("Mob kämpft mit Fremdem, Threat lesbar", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threat["stranger>nameplate1"] = {true, 3, 100} end)
case("Mob kämpft mit Fremdem, Threat geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret" end)
case("Mob kämpft mit Fremdem, Threat geheim, GUID geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.guidSecret = true end)
case("Mob kämpft mit Fremdem, Client meldet 0 statt nil", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "zero" end)
case("Mob kämpft mit Fremdem 'Luigi Anders' (gleicher Vorname)", "hidden", function(w) w.tgt.nameplate1 = "stranger2"; w.threatMode = "nil"; w.guidSecret = true end)
case("Mob kämpft mit Fremdem, mit /tl all", "idle", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.all = true end)
case("Ich habe Aggro, Threat lesbar", "mine", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 3, 100} end)
case("Ich habe Aggro, Threat geheim, GUID geheim (Name)", "mine", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true end)
case("Ich habe Aggro, Threat nil", "mine", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "nil" end)
case("Heiler (party1) hat Aggro, Threat lesbar", "other", function(w) w.tgt.nameplate1 = "party1"; w.threat["party1>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 40} end)
case("Heiler hat Aggro, Threat geheim", "other", function(w) w.tgt.nameplate1 = "party1"; w.threatMode = "secret" end)
case("Aggro-Ziel hat unbekannte Rolle", "none", function(w) w.tgt.nameplate1 = "party1"; w.units.party1.role = "SECRET"; w.threatMode = "secret" end)
case("Mob läuft auf Heiler zu, selbst nicht im Kampf", "other", function(w) w.tgt.nameplate1 = "party1"; w.units.nameplate1.combat = false; w.threatMode = "nil" end)
case("Anderer Tank hat Aggro", "tank2", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 50} end)
case("Ich knapp vorn (st 1), Heiler wird gehauen", "high", function(w) w.tgt.nameplate1 = "party1"; w.threat["player>nameplate1"] = {false, 1, 110}; w.threat["party1>nameplate1"] = {true, 2, 100} end)
case("Ich habe Aggro, wackelig (st 2)", "shaky", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 2, 100} end)
case("Ich ziele im Kampf drauf, kein Ziel, Threat geheim", "none", function(w) w.tgt.player = "nameplate1"; w.threatMode = "secret" end)
case("Ich ziele drauf, kein Kampf (Pull-Vorbereitung)", "hidden", function(w) w.tgt.player = "nameplate1"; w.units.player.combat = false; w.threatMode = "nil" end)
case("Gruppe auf Threat-Liste, Ziel unbekannt (geheim)", "none", function(w) w.threat["player>nameplate1"] = {false, 0, 30}; w.tgt.nameplate1 = "stranger"; w.guidSecret = true; w.nameSecret = true end)
case("Alles geheim (Threat, GUID, Namen): kein Beleg", "hidden", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true; w.nameSecret = true; w.tgt.player = "nameplate1" end)
case("UnitCanAttack geheim", "hidden", function(w) w.units.nameplate1.enemy = "SECRET"; w.tgt.nameplate1 = "party1" end)
case("Idle-Mob, Reaktion geheim, /tl all", "hidden", function(w) w.all = true; w.units.nameplate1.reaction = "SECRET" end)
case("Idle-Mob ohne Bezug, Standard", "hidden", function(w) end)
if T.classify then
  -- Mode dd (I am a damage dealer or healer): party2 is the tank, party1 the healer.
  mode = "dd"
  case("Tank hat Aggro, Threat lesbar", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 40} end)
  case("Tank hat Aggro, Threat geheim", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threatMode = "secret" end)
  case("Tank hat Aggro, Threat nil", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threatMode = "nil" end)
  case("Tank hat Aggro, meine Bedrohung 85 %", "pull", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 85} end)
  case("Tank hat Aggro, meine Bedrohung 79 %", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 79} end)
  case("Tank hat Aggro, meine Bedrohung geheim", "tankok", function(w) w.tgt.nameplate1 = "party2"; w.threat["party2>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, "SECRET"} end)
  case("Ich knapp vorn (st 1), Tank wird noch gehauen", "pull", function(w) w.tgt.nameplate1 = "party2"; w.threat["player>nameplate1"] = {false, 1, 105}; w.threat["party2>nameplate1"] = {true, 2, 100} end)
  case("Ich habe Aggro, Threat lesbar", "danger", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 3, 100} end)
  case("Ich habe Aggro, wackelig (st 2)", "danger", function(w) w.tgt.nameplate1 = "player"; w.threat["player>nameplate1"] = {true, 2, 100} end)
  case("Ich habe Aggro, Threat geheim, GUID geheim (Name)", "danger", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true end)
  case("Ich habe Aggro, Threat nil", "danger", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "nil" end)
  case("Heiler hat Aggro, Threat lesbar", "warn", function(w) w.tgt.nameplate1 = "party1"; w.threat["party1>nameplate1"] = {true, 3, 100}; w.threat["player>nameplate1"] = {false, 0, 40} end)
  case("Heiler hat Aggro, Threat geheim", "warn", function(w) w.tgt.nameplate1 = "party1"; w.threatMode = "secret" end)
  case("Heiler hat Aggro, Threat nil", "warn", function(w) w.tgt.nameplate1 = "party1"; w.threatMode = "nil" end)
  case("Gruppe auf Threat-Liste, Ziel unbekannt (geheim)", "none", function(w) w.threat["player>nameplate1"] = {false, 0, 30}; w.tgt.nameplate1 = "stranger"; w.guidSecret = true; w.nameSecret = true end)
  case("Ich ziele im Kampf drauf, Threat geheim", "none", function(w) w.tgt.player = "nameplate1"; w.threatMode = "secret" end)
  case("Alles geheim (Threat, GUID, Namen): kein Rot", "hidden", function(w) w.tgt.nameplate1 = "player"; w.threatMode = "secret"; w.guidSecret = true; w.nameSecret = true; w.tgt.player = "nameplate1" end)
  case("Mob kämpft mit Fremdem, Threat geheim", "hidden", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret" end)
  case("Mob kämpft mit Fremdem, mit /tl all", "idle", function(w) w.tgt.nameplate1 = "stranger"; w.threatMode = "secret"; w.all = true end)

  local function check(name, ok)
    if not ok then fails = fails + 1 end
    print(string.format("%-4s %s", ok and "ok" or "FAIL", name))
  end
  local function lead(mode, my, first, second, victim)
    W = base()
    W.tgt.nameplate1 = victim or (mode == "tank" and "player" or "party2")
    local holder = W.tgt.nameplate1
    for i, g in ipairs(group) do
      local pct = ({[1] = my, [2] = first, [3] = second})[i]
      if pct ~= nil then
        local owns = g == holder
        W.threat[g .. ">nameplate1"] = {owns, owns and 3 or 0, pct}
      end
    end
    local e = assert(T.info("nameplate1", group))
    return T.leadFor(e, mode, T.classify(e, mode))
  end
  for _, m in ipairs{"tank", "dd"} do
    local function sample(pct)
      if m == "tank" then return lead(m, 100, 10, pct) end
      return lead(m, pct, 15, 100)
    end
    local function near(actual, expected) return actual and math.abs(actual - expected) < 1e-8 end
    for _, sampleCase in ipairs{{40, "strong", 0.6}, {41, "good", 0.59}, {75, "good", 0.25},
      {76, "weak", 0.24}, {100, "weak", 0}, {125, "weak", 0}} do
      local state, value = sample(sampleCase[1])
      check(m .. ": Stufe und Füllung bei " .. sampleCase[1], state == sampleCase[2] and near(value, sampleCase[3]))
    end
    local _, a = sample(52.4)
    local _, b = sample(52.5)
    check(m .. ": stufenlos innerhalb derselben Stufe", near(a - b, 0.001))
    local state, value = sample("SECRET")
    check(m .. ": geheimer Wert bleibt neutral", state == "unknown" and value == nil)
    check(m .. ": fehlender Wert bleibt neutral", (m == "tank" and lead(m, 100) or lead(m, nil, 15, 100)) == "unknown")
  end
  check("tank: belegter Aggroverlust auch ohne Bedrohungswerte", lead("tank", nil, nil, nil, "party1") == "lost")
  check("dd: selbst gezogene Aggro auch ohne Bedrohungswerte", lead("dd", nil, nil, nil, "player") == "lost")
  check("tank: andere Tanks lösen kein Rot aus", lead("tank", 50, 20, 100, "party2") == "unknown")
  local oldRaid = IsInRaid
  IsInRaid = function() return true end
  UnitInRaid = function() return 1 end
  GetRaidRosterInfo = function(i)
    local subgroups = {1, 2, 1, mk()}
    return nil, nil, subgroups[i]
  end
  check("Schlachtzug: nur nachweislich eigene Untergruppe", table.concat(T.groupUnits(), ",") == "player,raid3")
  IsInRaid, UnitInRaid, GetRaidRosterInfo = oldRaid, nil, nil
  -- Sort order dd: me, about to pull, other member, tank, unknown, idle.
  local order = {"danger", "pull", "warn", "tankok", "none", "idle"}
  local fake = {danger = {st = 3}, pull = {st = 1}, warn = {st = 0, holder = "party1"}, tankok = {st = 0, holder = "party2"}, none = {}, idle = {idle = true}}
  W = base()
  local okOrder = true
  for i = 2, #order do
    local a, b = fake[order[i - 1]], fake[order[i]]
    if T.classify(a, "dd") ~= order[i - 1] or T.rank(a, "dd") >= T.rank(b, "dd") then okOrder = false end
  end
  check("dd: Reihenfolge Ich > ziehe gleich > Mitglied > Tank > unbekannt > unbeteiligt", okOrder)
  check("tank: Reihenfolge unverändert (st 0 vor st 3)", T.rank({st = 0, holder = "party1"}, "tank") < T.rank({st = 3}, "tank"))
  -- Legend: every colour of a mode has a text in enUS and deDE.
  local loc = ns.Locales
  local okLeg = true
  for m, list in pairs(T.LEGEND) do for _, it in ipairs(list) do
    if not (T.C[it[1]] and loc.enUS[it[2]] and loc.deDE[it[2]]) then okLeg = false; print("   fehlt: " .. m .. " " .. it[2]) end
  end end
  check("Legende: alle Farben beider Modi mit Text (enUS, deDE)", okLeg)

  -- Automatic mode: group role, spec role, class and stance; secret values are skipped.
  local function auto(name, want, role, env)
    W = base(); W.units.player.role = role
    local saved = {}
    for k, v in pairs(env or {}) do saved[k] = _G[k]; _G[k] = v end
    T.setdb({mode = "auto"})
    local ok, got = pcall(T.currentMode)
    for k in pairs(env or {}) do _G[k] = saved[k] end
    if not ok then got = "ERROR(" .. tostring(got):sub(1, 60) .. ")" end
    check(string.format("auto: %-52s want=%-4s got=%s", name, want, got), got == want)
  end
  local function class(c) return function() return "x", c end end
  local function form(id) return function() return id end end
  auto("Gruppenrolle TANK", "tank", "TANK")
  auto("Gruppenrolle HEALER", "dd", "HEALER")
  auto("Gruppenrolle DAMAGER, Krieger in Verteidigung", "dd", "DAMAGER", {UnitClass = class("WARRIOR"), GetShapeshiftFormID = form(18)})
  auto("Rolle geheim, Spezialisierung TANK", "tank", "SECRET", {GetSpecialization = function() return 3 end, GetSpecializationRole = function() return "TANK" end})
  auto("keine Rolle, Spezialisierung geheim, Krieger Verteidigung", "tank", "NONE", {GetSpecialization = function() return mk() end, GetSpecializationRole = function() return "DAMAGER" end, UnitClass = class("WARRIOR"), GetShapeshiftFormID = form(18)})
  auto("keine Rolle, Krieger in Kampfhaltung", "dd", "NONE", {UnitClass = class("WARRIOR"), GetShapeshiftFormID = form(17)})
  auto("keine Rolle, Krieger, Haltung geheim", "dd", "NONE", {UnitClass = class("WARRIOR"), GetShapeshiftFormID = function() return mk() end})
  auto("keine Rolle, Druide in Bärengestalt", "tank", "NONE", {UnitClass = class("DRUID"), GetShapeshiftFormID = form(5)})
  auto("keine Rolle, Paladin mit Zorn der Gerechtigkeit", "tank", "NONE", {UnitClass = class("PALADIN"), C_UnitAuras = {GetPlayerAuraBySpellID = function(id) return id == 25780 and {} or nil end}})
  auto("keine Rolle, Paladin ohne Aura", "dd", "NONE", {UnitClass = class("PALADIN"), C_UnitAuras = {GetPlayerAuraBySpellID = function() return nil end}})
  auto("keine Rolle, Magier", "dd", "NONE", {UnitClass = class("MAGE")})
  auto("keine Rolle, Klasse unbekannt (keine API)", "dd", "NONE")
  -- Saved choice wins over the role; /tl mode switches and saves it.
  W = base(); W.units.player.role = "TANK"
  local db = {mode = "dd"}; T.setdb(db)
  check("gespeichert dd schlägt Rolle TANK", T.currentMode() == "dd")
  local realPrint = print; print = function() end
  T.slash("mode tank"); local m1 = db.mode
  T.slash("mode heiler"); local m2 = db.mode
  T.slash("mode auto"); local m3 = db.mode
  T.slash("mode quatsch"); local m4 = db.mode
  print = realPrint
  check("/tl mode tank | heiler | auto | quatsch -> tank, dd, auto, auto", m1 == "tank" and m2 == "dd" and m3 == "auto" and m4 == "auto")

  local window, grip = T.window, T.grip
  local function event(name) window:GetScript("OnEvent")(window, name, "TankList") end
  local function mouse(name) grip:GetScript(name)(grip, "LeftButton") end
  -- The client sizes the frame and calls OnSizeChanged; the mock does the same.
  local function sizeTo(w2, h2) window:SetSize(w2, h2); window:GetScript("OnSizeChanged")(window, w2, h2) end
  TankListDB = {scale = 2, mode = "dd"} -- 1.8: window sizes without the healer strip (tank mode, own tests)
  event("ADDON_LOADED")
  local row = T.rows[1]
  local w, h = window:GetWidth(), window:GetHeight()
  local oldFont, oldLead, oldPitch = row.stage.fontSize, row.track.width, -T.rows[2].point[3]
  check("Fenster: resizable mit SetResizeBounds (Forever 1.60.1)",
    window:IsResizable() and window.bounds[1] == 160 and window.bounds[3] == 640)
  check("Fenster: sichtbarer 16x16-Griff mit Maus über allen Zeilenebenen", grip:IsVisible() and grip:IsMouseEnabled()
    and grip.width == 16 and grip.height == 16 and grip:GetFrameLevel() > row.bar:GetFrameLevel() + 2)
  mouse("OnMouseDown")
  check("Fenster: OnMouseDown startet StartSizing(\"BOTTOMRIGHT\") am Fenster", window.sizing == true
    and window.point[1] == "TOPLEFT")
  sizeTo(w + 200, h + 360)
  check("Fenster: Zeilen folgen live beim Ziehen", row.stage.fontSize > oldFont and window:GetWidth() == w + 200)
  mouse("OnMouseUp")
  check("Fenster: OnMouseUp beendet mit StopMovingOrSizing und speichert Breite und Höhe",
    not window.sizing and TankListDB.width == w + 200 and TankListDB.height == h + 360)
  check("Fenster: Schrift, Balken und Zeilenhöhe wachsen", row.stage.fontSize > oldFont and row.track.width > oldLead and -T.rows[2].point[3] > oldPitch)
  check("Fenster: Stufentext und Balken liegen nebeneinander", row.stage.point[2] + row.stage.width < row.track.point[2])
  event("ADDON_LOADED")
  check("Fenster: gespeicherte Größe nach Laden", window:GetWidth() == w + 200 and window:GetHeight() == h + 360)
  mouse("OnMouseDown")
  sizeTo(window.bounds[1], window.bounds[2])
  mouse("OnMouseUp")
  check("Fenster: Mindestbreite 160 (1.6.1, vorher 304) und automatische Höhe",
    window.bounds[1] == 160 and window:GetWidth() == 160 and window:GetHeight() == h and TankListDB.height == nil)
  -- 1.6.1: no overlap and nothing cut off at any width. Text widths as the mock measures
  -- them (0.6 em per character, wider than Friz Quadrata).
  local function textW(s, size) local _, n = s:gsub("[^\128-\191]", ""); return n * size * 0.6 end
  local function layoutProblems(width)
    mouse("OnMouseDown"); sizeTo(width, h); mouse("OnMouseUp")
    local r, info, loc = T.rows[1], T.layoutInfo, ns.L
    local font, problems = info.font, {}
    local function span(name, x, w) return {name = name, l = x, r = x + w} end
    local function overlaps(list)
      table.sort(list, function(a, b) return a.l < b.l end)
      for i, s in ipairs(list) do
        if s.l < 0 or s.r > r.width + 0.001 then problems[#problems + 1] = s.name .. " außerhalb der Zeile" end
        local n = list[i + 1]
        if n and s.r > n.l + 0.001 then problems[#problems + 1] = s.name .. " überlappt " .. n.name end
      end
    end
    local mark = span("Marke", 0, 10 + 6 * r.markScale)
    local track = span("Balken", r.track.point[2], r.track.width)
    local dist = info.showDist and span("Entfernung", r.width - 3 - r.dist.width, r.dist.width)
    local stage = info.showStage and span("Stufe", r.stage.point[2], r.stage.width)
    -- Not casting: mark, name, target, threat word, gauge, distance.
    local idle = {mark, span("Name", r.nameColumn.point[2], r.shortNameWidth), span("Ziel", r.whoX, r.targetNameWidth), track}
    if stage then idle[#idle + 1] = stage end
    if dist then idle[#idle + 1] = dist end
    overlaps(idle)
    -- Casting: the name gives room, the target moves left, the spell takes the threat word's place.
    local casting = {mark, span("Name (Zauber)", r.nameColumn.point[2], r.shortNameWidth - r.castInset),
      span("Ziel (Zauber)", r.whoX - r.castInset, r.targetNameWidth), span("Zauber", r.cast.point[2], r.cast.width), track}
    if dist then casting[#casting + 1] = dist end
    overlaps(casting)
    -- Words are never cut: the columns hold the longest word of this language.
    for _, s in ipairs{loc.LEAD_STRONG, loc.LEAD_GOOD, loc.LEAD_WEAK, loc.LEAD_LOST, loc.LEAD_PULLED} do
      if info.showStage and textW(s, font) > r.stage.width then problems[#problems + 1] = "Stufe abgeschnitten: " .. s end
    end
    for _, s in ipairs{loc.BAND_MELEE, loc.BAND_CHARGE, loc.BAND_30, loc.BAND_FAR} do
      if info.showDist and textW(s, font) > r.dist.width then problems[#problems + 1] = "Entfernung abgeschnitten: " .. s end
    end
    if r.castNameWidth < 3 * font then problems[#problems + 1] = "Zaubername zu schmal" end
    if r.shortNameWidth - r.castInset < 2 * font then problems[#problems + 1] = "Name beim Zaubern zu schmal" end
    if info.titleWidth + info.modeWidth > window:GetWidth() - 4 then problems[#problems + 1] = "Kopfzeile überlappt" end
    if r.name.fontSize ~= font or r.castName.fontSize ~= font or r.dist.fontSize ~= font then
      problems[#problems + 1] = "Schrift skaliert nicht einheitlich"
    end
    return problems, info
  end
  local fonts = {}
  for _, width in ipairs{160, 200, 250, 304, 340, 480, 640} do
    local problems, info = layoutProblems(width)
    fonts[#fonts + 1] = info.font
    check(("Breite %d: keine Überlappung, nichts abgeschnitten (Schrift %d, Stufe %s, Entfernung %s)%s"):format(width,
      info.font, tostring(info.showStage), tostring(info.showDist), #problems > 0 and " – " .. table.concat(problems, "; ") or ""),
      #problems == 0)
  end
  check("Schrift wächst mit der Breite (8 bei 160, größer bei 640)", fonts[1] == 8 and fonts[#fonts] > fonts[1]
    and fonts[4] >= fonts[1] and fonts[#fonts] >= fonts[5])
  layoutProblems(160)
  T.paintNames(row, "Defias-Schläger", "Bert")
  check("Mindestbreite: UTF-8-Name endet mit Ellipse und passt neben das Ziel",
    row.name.text:match("…$") and row.name:GetStringWidth() <= row.shortNameWidth and row.who.text == "Bert")
  T.paintNames(row, "Defias-Schläger", nil)
  check("Mindestbreite: freie Zielspalte gibt dem Gegnernamen mehr Platz",
    row.name.width == row.longNameWidth and row.longNameWidth > row.shortNameWidth and row.who.text == "")
  -- The cast checks below run at the default width again.
  layoutProblems(340)
  local secretName = mk()
  T.paintNames(row, secretName, secretName)
  check("Geheime Namen: direkt darstellen und Zielspalte reservieren",
    row.name.width == row.shortNameWidth and issecretvalue(row.name.text) and issecretvalue(row.who.text))
  T.paintNames(row, "Defias-Schläger", nil)
  check("Leere Zielspalte löscht auch einen vorherigen geheimen Namen", row.who.text == "")
  W = base()
  W.tgt.nameplate1 = "party1"
  T.draw()
  check("Fenster: eine Gegnerzeile braucht keinen Leerraum", T.panel:GetHeight() == h)
  check("Leere klickbare Zeilen nehmen keine Mausklicks an (Griff, Spielwelt)",
    row:IsMouseEnabled() and not T.rows[2]:IsMouseEnabled() and not T.rows[10]:IsMouseEnabled())

  -- Enemy casts (1.6): active only between a start and an end event of the token; values
  -- per documented signature; the secret flag only reaches the two boolean setters.
  local function now(ms) GetTime = function() return ms / 1000 end end
  local function frameTick() window:GetScript("OnUpdate")(window, 0.01) end -- one frame, no draw
  local CC = T.CAST_COLOR
  local function same3(a, b) return a and b and a[1] == b[1] and a[2] == b[2] and a[3] == b[3] end
  local function shown(r) return r.cast.visible and r.castBar.visible end
  local function hidden(r) return not r.cast.visible and not r.castBar.visible and not r.castShield.visible end
  local watch = T.castWatch.nameplate1.units
  check("Zauber: Start- und End-Events je Nameplate registriert (auch SUCCEEDED)",
    watch.UNIT_SPELLCAST_START and watch.UNIT_SPELLCAST_CHANNEL_START and watch.UNIT_SPELLCAST_STOP
    and watch.UNIT_SPELLCAST_SUCCEEDED and watch.UNIT_SPELLCAST_FAILED and watch.UNIT_SPELLCAST_INTERRUPTED
    and watch.UNIT_SPELLCAST_CHANNEL_STOP and T.castWatch.nameplate40.units.UNIT_SPELLCAST_CHANNEL_STOP.nameplate40)
  -- Melee only: no cast, threat secret (unknown lead). Nothing about casts, no "Unknown".
  TankListDB.mode = "tank"
  W = base(); W.tgt.nameplate1 = "player"; W.threatMode = "secret"
  now(1000)
  T.draw()
  check("Nahkampf ohne Zauber: keine Leiste, kein Zaubername, kein „Unknown“",
    hidden(row) and row.stage.visible and row.stage.text == "" and not row.track.visible and T.casts.nameplate1 == nil)
  W.castGhost = true
  T.draw()
  fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  T.draw()
  check("Geheime Platzhalter ohne Zauber (schlimmster Fall) gelten nicht als Zauber",
    hidden(row) and T.casts.nameplate1 == nil and row.stage.text == "")
  W.castGhost = nil
  W.casts = {nameplate1 = {kind = "cast", name = "Schattenblitz", start = 1000, finish = 3000, blocked = true}}
  T.draw()
  check("Laufender Zauber ohne Start-Event: geheimer Rückgabewert allein zeigt nichts", hidden(row))

  -- Start, secret everything (Forever: always for enemies).
  fire("UNIT_SPELLCAST_START", "nameplate1")
  now(1500)
  T.draw()
  check("START: Leiste und Zaubername erscheinen, Bedrohungstext weicht",
    shown(row) and not row.stage.visible and T.casts.nameplate1.kind == "cast")
  check("Zaubername geheim direkt an SetText, weiß mit Kontur",
    issecretvalue(row.castName.text) and same3(row.castName.textColor, {1, 1, 1}) and row.castName.fontFlags == "OUTLINE")
  check("Fortschritt: geheime Zeiten an SetMinMaxValues, jetzt an SetValue",
    issecretvalue(row.castProgress.min) and issecretvalue(row.castProgress.max) and row.castProgress.value == 1500)
  local tint = row.castFill.tint
  check("Geheimes Flag: Füllfarbe per SetVertexColorFromBoolean (wahr grau, falsch gelb-orange)",
    tint and issecretvalue(tint.from) and same3({tint[1]:GetRGBA()}, CC.blocked)
    and same3({tint[2]:GetRGBA()}, CC.interruptible))
  check("Geheimes Flag: Schild per SetAlphaFromBoolean(flag, 1, 0), dasselbe Objekt",
    row.castShield.visible and row.castShield.alphaFrom[1] == tint.from
    and row.castShield.alphaFrom[2] == 1 and row.castShield.alphaFrom[3] == 0)
  local flag, stored = tint.from, false
  local function scan(t, seen)
    if type(t) ~= "table" or seen[t] or issecretvalue(t) then return end
    seen[t] = true
    for k, v in pairs(t) do
      if v == flag and k ~= "from" and k ~= 1 then stored = true end
      if k ~= "tint" and k ~= "alphaFrom" and k ~= "parent" then scan(v, seen) end
    end
  end
  scan(row, {}); scan(T.casts, {})
  check("Geheimes Flag nirgends gespeichert", not stored)
  now(2000)
  frameTick()
  check("Füllung wächst jedes Bild (ohne Zeichentakt)", row.castProgress.value == 2000)
  check("Feste Leiste: volle Zeilenbreite unten, Texte darüber",
    row.castBar.point and row.castBar.height >= 4 and row.castBar.point[1] == "BOTTOMRIGHT"
    and row.nameColumn.point[3] == row.castBar.height / 2 and row.stage.point[3] == row.castBar.height / 2)
  check("Platz für Gegner, Aggroziel, Zaubername und Bedrohungsbalken",
    row.name.width > 0 and row.whoColumn.point[2] + row.who.width < row.cast.point[2]
    and row.cast.point[2] + row.cast.width < row.track.point[2])

  -- Normal end: hold, fade, gone; the bar does not jump to full.
  fire("UNIT_SPELLCAST_STOP", "nameplate1")
  now(2100)
  T.draw()
  check("STOP: Leiste bleibt kurz stehen (Alpha 1), Füllung eingefroren",
    shown(row) and row.castBar.alpha == 1 and row.castProgress.value == 2000 and T.casts.nameplate1.how == "done")
  now(2350)
  frameTick()
  check("STOP: blendet aus (nach 0,2 s Halten in 0,3 s)", math.abs(row.castBar.alpha - 0.5) < 1e-9
    and row.castProgress.value == 2000)
  now(2510)
  T.draw()
  check("STOP: nach dem Ausblenden nichts mehr, Bedrohungstext zurück", hidden(row) and row.stage.visible
    and T.casts.nameplate1 == nil and row.name.width == row.longNameWidth)

  -- SUCCEEDED ends a cast.
  fire("UNIT_SPELLCAST_START", "nameplate1")
  T.draw()
  fire("UNIT_SPELLCAST_SUCCEEDED", "nameplate1")
  check("SUCCEEDED beendet einen Zauber", T.casts.nameplate1.ended and T.casts.nameplate1.how == "done")
  now(3100); T.draw()
  check("SUCCEEDED: danach nichts", hidden(row))

  -- Interrupted and failed: red, then fade.
  for _, ev in ipairs{"UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED"} do
    now(4000)
    fire("UNIT_SPELLCAST_START", "nameplate1")
    T.draw()
    fire(ev, "nameplate1")
    T.draw()
    check(ev .. ": rot, Schild weg, blendet aus", shown(row) and same3(row.castFill.tint, CC.interrupted)
      and not row.castShield.visible)
    now(4600); T.draw()
    check(ev .. ": danach nichts", hidden(row) and T.casts.nameplate1 == nil)
  end

  -- Channel, readable flags (spell flagged never secret).
  now(1500)
  W.casts.nameplate1 = {kind = "channel", name = "Blizzard", start = 1000, finish = 3000, blocked = true, neverSecret = true}
  fire("UNIT_SPELLCAST_CHANNEL_START", "nameplate1")
  T.draw()
  check("Kanalisierung lesbar nicht unterbrechbar: grau mit Schild",
    shown(row) and row.castName.text == "Blizzard" and same3(row.castFill.tint, CC.blocked)
    and row.castShield.visible and row.castShield.alpha == 1)
  for _, ev in ipairs{"UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED"} do fire(ev, "nameplate1") end
  T.draw()
  check("STOP, SUCCEEDED und FAILED beenden keine Kanalisierung", shown(row) and not T.casts.nameplate1.ended)
  W.casts.nameplate1.blocked = false
  T.draw()
  check("Lesbar unterbrechbar: gelb-orange, kein Schild", same3(row.castFill.tint, CC.interruptible) and not row.castShield.visible)
  W.casts.nameplate1.blocked = nil
  T.draw()
  check("Fehlendes Flag: neutral, kein Schild", same3(row.castFill.tint, CC.neutral) and not row.castShield.visible)
  fire("UNIT_SPELLCAST_CHANNEL_STOP", "nameplate1")
  check("CHANNEL_STOP beendet die Kanalisierung", T.casts.nameplate1.ended and T.casts.nameplate1.how == "done")
  now(2100); T.draw()

  -- Name missing although a cast provably runs: only then "Unknown".
  W.casts.nameplate1 = {kind = "cast", name = "", start = 1000, finish = 3000, blocked = false, neverSecret = true}
  fire("UNIT_SPELLCAST_START", "nameplate1")
  T.draw()
  check("„Unknown“ nur bei laufendem Zauber ohne Namen", row.castName.text == ns.L.CAST_UNKNOWN and shown(row))

  -- Missed end event: the readable proof (isTradeskill, NeverSecret) ends it.
  W.casts.nameplate1 = nil
  T.draw()
  check("Verpasstes Ende: API ohne Zauber (lesbar) beendet und blendet aus",
    T.casts.nameplate1.ended and T.casts.nameplate1.how == "gone")
  now(2700); T.draw()
  check("Verpasstes Ende: danach nichts", hidden(row))

  -- The token changes owner mid-cast: nameplate removed, another enemy gets it.
  W.casts.nameplate1 = {kind = "cast", name = "Feuerball", start = 1000, finish = 3000}
  fire("UNIT_SPELLCAST_START", "nameplate1")
  T.draw()
  fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
  check("Nameplate verschwindet mitten im Zauber: sofort vergessen", T.casts.nameplate1 == nil)
  W.casts.nameplate1 = nil
  fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  T.draw()
  check("Neuer Gegner auf demselben Token ohne Zauber: nichts", hidden(row))
  fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
  W.casts.nameplate1 = {kind = "channel", name = "Arkane Salve", start = 1000, finish = 3000}
  fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  T.draw()
  check("Nameplate erscheint mitten in Kanalisierung: lesbarer Beleg übernimmt sie",
    shown(row) and issecretvalue(row.castName.text) and T.casts.nameplate1.kind == "channel")
  -- Row swap: the row now shows another enemy while the first one's cast fades.
  fire("UNIT_SPELLCAST_CHANNEL_STOP", "nameplate1")
  W.units.nameplate2 = {guid = "Creature-0-2", enemy = true, combat = true}
  W.tgt.nameplate2 = "party1" -- tank mode: someone else's aggro sorts first
  T.draw()
  check("Zeile wechselt den Gegner während des Ausblendens: kein fremder oder alter Balken",
    rawget(T.rows[1], "castUnit") == nil and hidden(T.rows[1]) and hidden(T.rows[2]) and T.casts.nameplate1.ended)
  W.units.nameplate2, W.tgt.nameplate2 = nil, nil
  W.tgt.nameplate1 = "player"
  now(4000); T.draw()

  -- Colour by boolean fails (API error): neutral fallback, pcall error in the log.
  local oldPrint = print
  print = function() end
  T.slash("debug")
  print = oldPrint
  W.casts.nameplate1 = {kind = "cast", name = "Schattenblitz", start = 3900, finish = 6000, blocked = true}
  fire("UNIT_SPELLCAST_START", "nameplate1")
  rawset(row.castFill, "SetVertexColorFromBoolean", function() error("boom") end)
  T.draw()
  rawset(row.castFill, "SetVertexColorFromBoolean", nil)
  check("SetVertexColorFromBoolean scheitert: neutral, kein Schild",
    same3(row.castFill.tint, CC.neutral) and not row.castShield.visible)
  T.draw()
  fire("UNIT_SPELLCAST_INTERRUPTED", "nameplate1")
  T.draw()
  now(4600); T.draw()
  window:GetScript("OnUpdate")(window, 0.15)
  local log = TankListDB.debugLog
  local text = table.concat(log.entries, "\n")
  check("Debug: Start, Ende und Anzeigezustand je Unit",
    text:find("cast start nameplate1 kind=cast by=UNIT_SPELLCAST_START", 1, true)
    and text:find("cast end nameplate1 kind=cast how=interrupted by=UNIT_SPELLCAST_INTERRUPTED", 1, true)
    and text:find("cast show row=1 nameplate1 active kind=cast name=secret times=secret colour=boolean shield=boolean", 1, true)
    and text:find("cast show row=1 nameplate1 fade how=interrupted", 1, true)
    and text:find("cast show row=1 nameplate1 none", 1, true))
  check("Debug: pcall-Fehler protokolliert, Flag nie als Wert",
    text:find("cast colour by boolean failed", 1, true) and not text:find("notInterruptible=")
    and not text:find("colour=boolean shield=boolean true") and not text:find("colour=blocked shield=on\n.-secret"))
  W.casts.nameplate1 = {kind = "channel", name = "Arkane Salve", start = 1000, finish = 3000}
  fire("UNIT_SPELLCAST_CHANNEL_START", "nameplate1")
  window:GetScript("OnUpdate")(window, 0.15)
  text = table.concat(log.entries, "\n")
  check("Debug: Rohwerte in dokumentierter Reihenfolge, geheim nur als Marker",
    text:find("nameplate1 listed=true why=[a-z]+:[a-z0-9]+ state=channel cast%[true%] channel%[true,secret,secret,secret,secret,secret,false,secret,secret,false,0,1%]"))
  for _ = 1, 500 do fire("UNIT_SPELLCAST_START", "nameplate1") end
  check("Debug: begrenzter Ringpuffer, Event-Payload maskiert",
    #log.entries == 400 and text ~= "" and table.concat(log.entries, "\n"):find("UNIT_SPELLCAST_START nameplate1 state=cast payload=nameplate1,secret,secret,1", 1, true))
  print = function() end
  T.slash("debug off")
  fire("UNIT_SPELLCAST_START", "nameplate1")
  print = oldPrint
  check("Debug aus: nichts mehr protokolliert", log.entries[(log.next - 2) % 400 + 1]:find("debug off$"))
  local realCast = UnitCastingInfo
  UnitCastingInfo = function() error("restricted unit token") end
  fire("UNIT_SPELLCAST_START", "nameplate1")
  T.draw()
  check("Gesperrter Unit-Token: übrige Zeile wird gezeichnet", hidden(row) and row.stage.visible)
  UnitCastingInfo = realCast
  W.casts = nil
  fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
  T.draw()
  GetTime = function() return 0 end

  for i = 2, 5 do
    local token = "nameplate" .. i
    W.units[token] = {guid = "Creature-0-" .. i, enemy = true}
    W.tgt[token] = "party1"
  end
  T.draw()
  -- 1.8: tank mode with a healer in the group: the mana strip adds one line below the rows.
  local strip = select(3, T.healers()) * 20
  check("Fenster: wächst automatisch auf fünf Gegnerzeilen (plus Heiler-Leiste im Tank-Modus)",
    strip == 20 and T.panel:GetHeight() == h + 4 * 20 + strip)
  print = function() end
  T.slash("lock")
  mouse("OnMouseDown")
  mouse("OnMouseUp")
  print = realPrint
  check("Fenster: gesperrter Griff verändert Größe nicht", grip.visible == false and not window.sizing and window:GetWidth() == 340)
  print = function() end
  T.slash("unlock")
  print = realPrint
  mouse("OnMouseDown")
  sizeTo(400, h + 4 * 20 + strip)
  -- PLAYER_REGEN_DISABLED runs before the lockdown: stop sizing there, then combat starts.
  event("PLAYER_REGEN_DISABLED")
  combat = true
  check("Fenster: Kampfbeginn beendet Ziehen und behält die Größe",
    grip.visible == false and not window.sizing and TankListDB.width == 400)
  W.units.nameplate6 = {guid = "Creature-0-6", enemy = true}
  W.tgt.nameplate6 = "party1"
  local ok, err = pcall(T.draw)
  check("Fenster: Kampfnachzügler wächst nur im Hintergrund, keine geschützten Aufrufe",
    ok and T.panel:GetHeight() == h + 5 * 20 + strip and window:GetHeight() == h + 4 * 20 + strip or print(err))
  mouse("OnMouseDown")
  check("Fenster: im Kampf kein StartSizing", not window.sizing)
  combat = false
  event("PLAYER_REGEN_ENABLED")
  check("Fenster: Griff nach dem Kampf wieder sichtbar", grip.visible == true)
end
-- 1.6.2 regression (FB-JZZ8, owner in a dungeon with 1.6.1: "zeigt nichts an"). On an
-- addon-restricted map enemy names and GUIDs are secret. After the first draw a row holds
-- a secret name; the next draw read r.name:GetWidth() (secret) and compared it: Lua error
-- before r:SetAlpha, every row stayed invisible. Several enemies, group, nameplates, casts.
if T.hint then
  local function check(name, ok) -- writes directly: print is captured below
    if not ok then fails = fails + 1 end
    io.write(string.format("%-4s %s\n", ok and "ok" or "FAIL", name))
  end
  local window = T.window
  local printed = {}
  local realPrint = print
  print = function(s) printed[#printed + 1] = tostring(s) end
  local function tick() window:GetScript("OnUpdate")(window, 0.15) end
  local function dungeon(modeName)
    W = base()
    W.nameSecret, W.guidSecret = true, true
    for i = 1, 4 do
      local token = "nameplate" .. i
      W.units[token] = {guid = "Creature-0-" .. i, name = "Mob " .. i, enemy = true, combat = true}
      W.threat["player>" .. token] = {i == 1, i == 1 and 3 or 1, i == 1 and 100 or 60}
      W.threat["party2>" .. token] = {i ~= 1, i ~= 1 and 3 or 1, i ~= 1 and 100 or 40}
      W.tgt[token] = i == 1 and "player" or "party2"
    end
    W.casts = {nameplate3 = {kind = "cast", name = "Schattenblitz", start = 0, finish = 2000}}
    local d = {mode = modeName, all = false}
    T.setdb(d)
    combat = false
    for _ = 1, 3 do tick() end -- pull: rows get the secret names
    combat = true
    for _ = 1, 3 do tick() end -- in combat: the next draws must still paint every row
    local visible = 0
    for i = 1, 4 do if (T.rows[i].alpha or 0) > 0 then visible = visible + 1 end end
    combat = false
    W.casts = nil
    return visible, d
  end
  for _, modeName in ipairs{"tank", "dd"} do
    printed = {}
    local visible = dungeon(modeName)
    -- 1.10: in mode dd with a tank (party2) the title carries the tank-aggro phrase: Mob 1 is on me.
    local wantTitle = modeName == "dd" and ns.L.AGGRO_ON_ME:format(1) or ns.L.TITLE_N:format(4)
    check(("Dungeon (%s): geheime Namen und GUIDs, 4 Gegner in Gruppe, alle Zeilen sichtbar"):format(modeName),
      visible == 4 and T.title.text == wantTitle and #printed == 0 and not T.hint.visible
      or realPrint(visible, T.title.text, printed[1]))
  end

  -- One row's error does not empty the list; the error shows once in the chat.
  printed = {}
  W = base()
  for i = 1, 3 do
    local token = "nameplate" .. i
    W.units[token] = {guid = "Creature-0-" .. i, name = "Mob " .. i, enemy = true, combat = true}
    W.tgt[token] = "party1"
  end
  T.setdb({mode = "tank", all = false})
  local realHealthMax = UnitHealthMax
  UnitHealthMax = function(unit) if unit == "nameplate2" then error("boom in row") end return 100 end
  for _ = 1, 4 do tick() end
  UnitHealthMax = realHealthMax
  local errLines = 0
  for _, s in ipairs(printed) do if s:find(ns.L.ERROR, 1, true) and s:find("row: ", 1, true) then errLines = errLines + 1 end end
  check("Fehler in einer Zeile: übrige Zeilen gezeichnet, Gegner bleibt sichtbar, Meldung genau einmal",
    T.rows[1].alpha == 1 and T.rows[2].alpha == 1 and T.rows[3].alpha == 1 and errLines == 1
    and T.title.text == ns.L.TITLE_N:format(3) or realPrint(errLines, T.rows[2].alpha, T.title.text))

  -- An error in the per-frame cast animation shows once and the list still draws.
  printed = {}
  local r16 = T.allRows[16]
  T.casts.nameplate9 = {kind = "cast"}
  r16.castUnit, r16.castTimed = "nameplate9", true
  rawset(r16.castProgress, "SetValue", function() error("boom in animation") end)
  W.units.nameplate4 = {guid = "Creature-0-4", name = "Mob 4", enemy = true, combat = true}
  W.tgt.nameplate4 = "party1"
  for _ = 1, 3 do tick() end
  local castLines = 0
  for _, s in ipairs(printed) do if s:find("cast: ", 1, true) then castLines = castLines + 1 end end
  check("Fehler in der Zauberanimation: Meldung einmal, Liste zeichnet weiter",
    castLines == 1 and T.title.text == ns.L.TITLE_N:format(4) or realPrint(castLines, T.title.text))
  rawset(r16.castProgress, "SetValue", nil)
  r16.castUnit, r16.castTimed = nil, false
  T.casts.nameplate9 = nil

  -- Empty list explains itself; /tl debug names list state, hidden reasons and the last error.
  W = base()
  W.tgt.nameplate1 = "stranger"
  W.units.nameplate2 = {guid = "Creature-0-2", name = "Mob 2", enemy = true, combat = true}
  W.tgt.nameplate2 = "stranger"
  W.threatMode = "secret"; W.guidSecret = true
  local d = {mode = "tank", all = false}
  T.setdb(d)
  tick()
  check("Leere Liste: graue Hinweiszeile in Spielsprache", T.hint.visible and T.hint.text == ns.L.HINT_EMPTY)
  T.slash("debug"); tick()
  local log = table.concat(d.debugLog.entries, "\n")
  check("/tl debug: Snapshot mit Listenstand, Gründen und letztem Fehler",
    log:find("list total=2 shown=0 nolink=0 secret=2 friendly=0 dead=0", 1, true)
    and log:find("lastError=cast: ", 1, true) or realPrint(log))
  W.threatMode = "open"; W.guidSecret = false
  tick()
  log = table.concat(d.debugLog.entries, "\n")
  check("/tl debug: lesbar ohne Gruppenbezug heißt nolink", log:find("list total=2 shown=0 nolink=2", 1, true) or realPrint(log))
  W.tgt.nameplate1 = "party1"
  tick()
  check("Hinweiszeile verschwindet, sobald ein Gegner gelistet ist", not T.hint.visible)
  log = table.concat(d.debugLog.entries, "\n")
  check("/tl debug: je Gegner ein Eintrag bei jedem Statuswechsel (Grund, dann gelistet mit Farbe)",
    log:find("nameplate1 listed=false why=secret state=none", 1, true)
    and log:find("nameplate1 listed=false why=nolink state=none", 1, true)
    and log:find("nameplate1 listed=true why=target:other state=none", 1, true)
    and log:find("nameplate2 listed=false why=nolink", 1, true) or realPrint(log))
  T.slash("debug off")

  -- 1.6.3 regression (FB-TSN0, 1.6.1 in a dungeon): the party fights, the player not yet;
  -- threat, target GUIDs and names are secret; enemies cast. Nothing was listed. In a
  -- dungeon/raid instance only the group fights, so an enemy in combat is linked.
  local function tsn0(instance)
    W = base()
    W.instance = instance
    W.nameSecret, W.guidSecret, W.threatMode = true, true, "secret"
    W.units.player.combat = false
    for i = 1, 3 do
      local token = "nameplate" .. i
      W.units[token] = {guid = "Creature-0-" .. i, name = "Mob " .. i, enemy = true, combat = true}
      W.tgt[token] = i == 3 and "stranger" or "party2"
    end
    W.units.nameplate4 = {guid = "Creature-0-4", name = "Mob 4", enemy = true, combat = false}
    W.casts = {nameplate2 = {kind = "cast", name = "Schattenblitz", start = 0, finish = 2000}}
    local d = {mode = "tank", all = false}
    T.setdb(d)
    T.slash("debug"); fire("UNIT_SPELLCAST_START", "nameplate2"); tick(); tick()
    local text = table.concat(d.debugLog.entries, "\n")
    T.slash("debug off")
    W.casts = nil
    return text
  end
  log = tsn0("party")
  check("Dungeon, Party kämpft, Spieler nicht, alles geheim: Gegner im Kampf gelistet (why=instance)",
    T.title.text == ns.L.TITLE_N:format(3) and not T.hint.visible
    and log:find("nameplate1 listed=true why=instance:none", 1, true)
    and log:find("nameplate2 listed=true why=instance:none state=cast", 1, true)
    and log:find("nameplate4 listed=false why=secret", 1, true)
    and log:find("instance=true", 1, true) or realPrint(log))
  log = tsn0("raid")
  check("Schlachtzug: Gegner im Kampf gelistet", T.title.text == ns.L.TITLE_N:format(3) or realPrint(log))
  for _, where in ipairs{false, "pvp", "arena", "scenario"} do
    log = tsn0(where)
    check(("Ohne Dungeon/Schlachtzug (%s): Gegner im Kampf ohne Beleg bleiben verborgen"):format(tostring(where)),
      (T.title.text == ns.L.TITLE and T.hint.visible) or realPrint(log))
  end
  print = realPrint
end
-- 1.7 (owner: "no idea what the tab order is", "I can't tell when I can click"): numbers,
-- footer line and tooltip for the click lock; own keys through the list in list order.
if T.keyNext then
  local function check(name, ok)
    if not ok then fails = fails + 1 end
    io.write(string.format("%-4s %s\n", ok and "ok" or "FAIL", name))
  end
  local L = ns.L
  local rows, extras, keyNext, keyPrev = T.rows, T.extras, T.keyNext, T.keyPrev
  local realPrint = print
  print = function() end
  W = base()
  W.units.nameplate1 = nil
  for i = 1, 4 do
    local token = "nameplate" .. i
    W.units[token] = {guid = "Creature-0-" .. i, name = "Mob " .. i, enemy = true, combat = true}
    W.tgt[token] = "party1"
  end
  T.setdb({mode = "tank", all = false})
  combat = false
  T.draw()
  local function press(b, keyDown) secureClick(b, true, keyDown ~= false); secureClick(b, false, keyDown ~= false) end
  local function last() return targeted[#targeted] end
  check("Tasten: sichere Knöpfe TankListNext/Prev (SecureActionButtonTemplate, type target)",
    named.TankListNext == keyNext and named.TankListPrev == keyPrev and keyNext.template == "SecureActionButtonTemplate"
    and keyNext.attrs.type == "target" and keyPrev.attrs.type == "target")
  local wrapped = keyNext.wraps and keyPrev.wraps and keyNext.wraps.OnClick.header == keyNext and keyPrev.wraps.OnClick.header == keyNext
  for i = 1, 10 do
    wrapped = wrapped and rows[i].wraps and rows[i].wraps.OnClick.header == keyNext
      and keyNext.attrs["frameref-row" .. i] == rows[i] and named["TankListRow" .. i] == rows[i]
  end
  check("Tasten: Schritt-Snippet und Zeilenklick über SecureHandlerWrapScript, Kopf ausdrücklich geschützt", wrapped)
  press(keyNext); local a = last(); press(keyNext); local b = last()
  check("Nächster Eintrag: Zeile 1, dann Zeile 2 (Listenreihenfolge)", a == rows[1].attrs.unit and b == rows[2].attrs.unit)
  press(keyPrev)
  check("Vorheriger Eintrag: zurück auf Zeile 1", last() == rows[1].attrs.unit and keyNext.attrs["tl-index"] == 1)
  press(keyPrev)
  check("Vorheriger Eintrag von Zeile 1: springt auf die letzte belegte Zeile (4), leere übersprungen",
    last() == rows[4].attrs.unit and keyNext.attrs["tl-index"] == 4)
  press(keyNext)
  check("Nächster Eintrag nach der letzten: wieder Zeile 1", last() == rows[1].attrs.unit)
  deadUnits[rows[2].attrs.unit] = true
  press(keyNext)
  check("Tote Gegner werden übersprungen", last() == rows[3].attrs.unit)
  deadUnits = {}
  local n = #targeted
  secureClick(keyNext, true, false); secureClick(keyNext, false, false)
  check("Ein Tastendruck = ein Schritt, auch wenn erst das Loslassen zielt (ActionButtonUseKeyDown aus)",
    #targeted == n + 1 and last() == rows[4].attrs.unit and keyNext.attrs["tl-index"] == 4)
  secureClick(rows[2], true, true)
  press(keyNext)
  check("Klick auf Zeile 2 macht sie zur aktuellen: nächster Eintrag ist Zeile 3", last() == rows[3].attrs.unit)

  -- Out of combat "next" follows the current target (e.g. after Tab).
  W.tgt[""] = rows[1].attrs.unit
  T.draw()
  check("Außerhalb des Kampfes: aktuelles Ziel in Zeile 1 setzt den Zeiger", keyNext.attrs["tl-index"] == 1)
  W.tgt[""] = nil

  -- Numbers and the next marker.
  local function grey(r) return r.key.textColor and r.key.textColor[1] == 0.6 end
  local function yellow(r) return r.key.textColor and r.key.textColor[1] == 1 end
  check("Nummern 1–10 an den anklickbaren Zeilen, Strich an den übrigen",
    rows[1].key.text == "1" and rows[10].key.text == "10" and extras[1].key.text == "–")
  check("Ohne Taste für „nächster Eintrag“: keine gelbe Nummer", grey(rows[1]) and grey(rows[2]) and not yellow(rows[2]))
  boundKeys["CLICK TankListNext:LeftButton"], boundKeys["CLICK TankListRow2:LeftButton"] = "TAB", "2"
  T.window:GetScript("OnEvent")(T.window, "UPDATE_BINDINGS")
  T.draw()
  check("Mit Taste: die Zeile, die als Nächstes kommt, ist gelb (Zeile 2)",
    yellow(rows[2]) and grey(rows[1]) and grey(rows[3]) and T.keys.next == "TAB")
  check("Außerhalb des Kampfes, alle Gegner nummeriert: keine Fußzeile", not T.lockHint.visible)

  -- Combat: rows freeze, a late enemy gets a dash, the footer and the tooltip say why.
  combat = true
  W.units.nameplate5 = {guid = "Creature-0-5", name = "Mob 5", enemy = true, combat = true}
  W.tgt.nameplate5 = "party1"
  local ok, err = pcall(T.draw)
  check("Kampf: Nachzügler ohne geschützten Aufruf in Zusatzzeile, Maus nur Bewegung",
    ok and extras[1].enemy and extras[1].mouseMotion == true and extras[1].mouseClick == false or realPrint(err))
  check("Kampf: Fußzeile „Strich: nach dem Kampf anklickbar“", T.lockHint.visible and T.lockHint.text == L.LOCK_COMBAT)
  local before = #targeted
  for _ = 1, 5 do press(keyNext) end
  local seen = {}
  for i = before + 1, #targeted do seen[targeted[i]] = true end
  check("Kampf: nächster Eintrag läuft nur über die nummerierten Zeilen, nie über den Nachzügler",
    not seen.nameplate5 and seen[rows[1].attrs.unit] and seen[rows[4].attrs.unit])
  extras[1].hooks.OnEnter(extras[1])
  check("Tooltip über Strich-Zeile im Kampf: warum nicht anklickbar",
    GameTooltip.shown and GameTooltip.lines[1] == L.TIP_NOCLICK and GameTooltip.lines[2] == L.TIP_EXTRA_COMBAT)
  rows[2].hooks.OnEnter(rows[2])
  local tip = table.concat(GameTooltip.lines, "\n")
  check("Tooltip über Zeile 2 im Kampf: Nummer, Taste, nächster/vorheriger, eingefroren",
    GameTooltip.lines[1] == L.TIP_ROW:format(2) and tip:find(L.TIP_CLICK_KEY:format("2"), 1, true)
    and tip:find(L.TIP_STEP:format("TAB", "–"), 1, true) and tip:find(L.TIP_FROZEN, 1, true))
  rows[2].hooks.OnLeave(rows[2])
  check("Tooltip verschwindet beim Verlassen", not GameTooltip.shown)
  rows[9].hooks.OnEnter(rows[9])
  check("Leere Zeile: kein Tooltip", not GameTooltip.shown)
  combat = false
  T.draw()
  check("Nach dem Kampf: Nachzügler bekommt eine Nummer, Fußzeile weg",
    not T.lockHint.visible and not extras[1].enemy and extras[1].mouseMotion == false)

  -- Bindings.xml: every binding clicks a named secure button and has a name in both languages.
  local xml = io.open(file:gsub("[^/\\]*$", "") .. "Bindings.xml"):read("a")
  local count, good = 0, true
  for name in xml:gmatch('<Binding name="([^"]+)"') do
    count = count + 1
    local button = name:match("^CLICK ([%w]+):LeftButton$")
    local fr = button and named[button]
    good = good and fr and fr.protected and type(_G["BINDING_NAME_" .. name]) == "string"
  end
  check("Bindings.xml: 12 Tasten (nächster, vorheriger, Zeile 1–10), jede klickt einen sicheren Knopf",
    count == 12 and good and xml:find('category="ADDONS"', 1, true) ~= nil)
  print = realPrint
  -- 1.8: healer mana strip (tank mode). API mocks above, bound to the Forever 1.60.1 sources.
  do
    local Lh = ns.L
    local cells, strip = T.healCells, T.healStrip
    local errors = {}
    print = function(s) s = tostring(s); if s:find(Lh.ERROR, 1, true) then errors[#errors + 1] = s end end
    UnitClass = function(u) local m = W.units[u]; if m and m.class then return m.class, m.class, 1 end end
    UnitInRaid = function(u) local m = W.units[u]; return m and m.raidIndex end
    GetRaidRosterInfo = function(i)
      for _, m in pairs(W.units) do if m.raidIndex == i then return m.name, 0, m.subgroup end end
    end
    MAX_RAID_MEMBERS = 8
    local d
    local function roster(ev) T.window:GetScript("OnEvent")(T.window, ev or "GROUP_ROSTER_UPDATE") end
    -- party1 healer (priest, 8000/10000 mana), party2 tank; the player tanks.
    local function healWorld(modeName, setup)
      W = base()
      W.units.party1.class, W.units.party1.mana, W.units.party1.maxMana = "PRIEST", 8000, 10000
      W.units.party2.class, W.units.party2.power = "WARRIOR", 1
      raidMode, subgroupMembers, combat = false, nil, false
      if setup then setup(W) end
      d = {mode = modeName or "tank", all = false}
      T.setdb(d)
      roster()
      T.draw()
    end
    local function shown() local _, on, lines = T.healers(); return on == true and strip.visible == true and lines > 0 end
    local function units() local list = T.healers(); local t = {}
      for _, h in ipairs(list) do t[#t + 1] = h.unit .. ":" .. h.by end; return table.concat(t, " ") end
    local function rgb(c) return c and ("%.2f,%.2f,%.2f"):format(c[1], c[2], c[3]) end
    local BLUE, RED = "0.30,0.55,1.00", "1.00,0.22,0.17"

    healWorld("tank")
    local c1 = cells[1]
    check("Heiler: Tank-Modus, Heiler per Rolle, Leiste unter der Liste sichtbar",
      shown() and units() == "party1:role" and c1.visible and not cells[2].visible)
    check("Heiler: Name, Klassenfarbe, Balken 8000/10000, 80 % blau",
      c1.name.text == "Bert" and c1.name.textColor[1] == 1 and c1.bar.min == 0 and c1.bar.max == 10000
      and c1.bar.value == 8000 and c1.pct.text == "80%" and rgb(c1.bar.color) == BLUE and rgb(c1.pct.textColor) == BLUE)
    check("Heiler: Leiste sitzt direkt unter der letzten Zeile", strip.point[3] == -20 - 20 - 2)
    W.units.party1.mana = 2900
    fire("UNIT_POWER_UPDATE", "party1")
    check("Heiler: 29 % per UNIT_POWER_UPDATE ohne draw: rot", c1.pct.text == "29%" and rgb(c1.bar.color) == RED and rgb(c1.pct.textColor) == RED)
    W.units.party1.mana = 3000
    fire("UNIT_POWER_UPDATE", "party1")
    check("Heiler: genau 30 % ist nicht niedrig (Schwelle < 30 %)", c1.pct.text == "30%" and rgb(c1.bar.color) == BLUE)
    W.units.party1.mana = 100
    c1.events:GetScript("OnEvent")(c1.events, "UNIT_POWER_UPDATE", "party1", "ENERGY")
    check("Heiler: andere Ressource (Payload ENERGY) löst nichts aus", c1.pct.text == "30%")
    c1.events:GetScript("OnEvent")(c1.events, "UNIT_POWER_UPDATE", "party1", "MANA")
    check("Heiler: Payload MANA zeichnet neu", c1.pct.text == "1%")
    check("Heiler: Events nur für die eigene Unit registriert",
      c1.events.units.UNIT_POWER_UPDATE.party1 and c1.events.units.UNIT_AURA.party1 and c1.events.units.UNIT_HEALTH.party1
      and not next(cells[2].events.units))

    -- Secret mana: setters only, the client formats and colours.
    healWorld("tank", function(w) w.manaSecret = true; w.units.party1.mana = 2500 end)
    local pctText, col = c1.pct.text, c1.bar.color
    check("Heiler geheim: Balken bekommt den geheimen Wert, Maximum lesbar",
      issecretvalue(c1.bar.value) and clientValue[c1.bar.value] == 2500 and c1.bar.max == 10000)
    check("Heiler geheim: Prozent formatiert der Client (25)", issecretvalue(pctText) and clientValue[pctText] == 25
      and c1.pct.formatted[1] == Lh.MANA_PCT_SECRET)
    check("Heiler geheim: Farbe aus der Kurve, rot unter 30 %", issecretvalue(col[1]) and
      ("%.2f,%.2f,%.2f"):format(clientValue[col[1]], clientValue[col[2]], clientValue[col[3]]) == RED)
    W.units.party1.mana = 5000
    fire("UNIT_POWER_UPDATE", "party1")
    col = c1.bar.color
    check("Heiler geheim: 50 % blau, kein Fehler", ("%.2f,%.2f,%.2f"):format(clientValue[col[1]], clientValue[col[2]],
      clientValue[col[3]]) == BLUE and clientValue[c1.pct.text] == 50 and #errors == 0 or realPrint(errors[1]))
    W.maxSecret = true
    fire("UNIT_MAXPOWER", "party1")
    check("Heiler geheim: auch geheimes Maximum nur an SetMinMaxValues", issecretvalue(c1.bar.max) and #errors == 0)

    -- Modes and group make-up.
    healWorld("dd")
    check("Heiler: DD-Modus zeigt keine Leiste", not shown() and not strip.visible and units() == "party1:role")
    d.mode = "tank"; T.draw()
    check("Heiler: Wechsel auf Tank (ohne Event) zeigt sie beim nächsten Zeichnen", shown() and c1.pct.text == "80%")
    d.mode = "dd"; T.draw()
    check("Heiler: zurück auf DD blendet sie aus, Höhe ohne Leiste", not shown() and select(3, T.healers()) == 0)
    healWorld("tank", function(w) w.units.party1.role = "DAMAGER" end)
    check("Heiler: kein Heiler in der Gruppe: keine Leiste", not shown() and units() == "")
    healWorld("tank", function(w) w.units.party1.role = "NONE"; w.units.party2.role = "NONE" end)
    check("Heiler: keine Rollen gesetzt: Priester mit Mana per Klasse, Krieger nicht", shown() and units() == "party1:class")
    healWorld("tank", function(w) w.units.party1.role = "NONE"; w.units.party1.class = "MAGE"; w.units.party2.role = "NONE" end)
    check("Heiler: keine Rollen, Magier: kein Heiler", units() == "")
    healWorld("tank", function(w) w.units.party1.role = "NONE" end)
    check("Heiler: andere haben Rollen, party1 ohne: keine Klassen-Vermutung", units() == "")
    healWorld("tank", function(w) w.units.party1.role = "SECRET" end)
    check("Heiler: Rolle geheim: kein Heiler, kein Fehler", units() == "" and #errors == 0)
    healWorld("tank", function(w) w.solo = true end)
    check("Heiler: solo: keine Leiste", not shown() and units() == "")

    -- Dead, offline, drinking (events only, no draw).
    healWorld("tank")
    W.units.party1.dead = true
    fire("UNIT_HEALTH", "party1")
    check("Heiler tot: „" .. Lh.MANA_DEAD .. "“, leerer Balken, blass", c1.pct.text == Lh.MANA_DEAD and c1.bar.value == 0 and c1.alpha == 0.6)
    W.units.party1.dead, W.units.party1.offline = false, true
    fire("UNIT_CONNECTION", "party1")
    check("Heiler offline: „" .. Lh.MANA_OFFLINE .. "“", c1.pct.text == Lh.MANA_OFFLINE and c1.bar.value == 0)
    W.units.party1.offline = false
    W.units.party1.drinking = true
    fire("UNIT_AURA", "party1")
    check("Heiler trinkt: Becher mit dem Symbol der Aura", c1.drink.visible and c1.drink.texture == 132794 and c1.alpha == 1)
    W.auraRestricted = true
    fire("UNIT_AURA", "party1")
    check("Heiler: Auren unter Kampfsperre (nichts zurück): kein Becher, kein Fehler", not c1.drink.visible and #errors == 0)

    -- Group change: party1 leaves, party2 becomes the healer.
    healWorld("tank", function(w) w.units.party2.role = "HEALER"; w.units.party2.class = "SHAMAN"
      w.units.party2.power = 0; w.units.party2.mana, w.units.party2.maxMana = 6000, 6000 end)
    check("Heiler: zwei Heiler, zwei Zellen", units() == "party1:role party2:role" and cells[2].visible and cells[2].pct.text == "100%")
    W.units.party1 = nil; W.units.party2.role = "HEALER"
    subgroupMembers = 1
    W.units.party1, W.units.party2 = W.units.party2, nil -- WoW renumbers: the shaman is party1 now
    roster()
    check("Heiler: Gruppenwechsel: neue Liste, alte Events abgemeldet",
      units() == "party1:role" and not cells[2].visible and not next(cells[2].events.units) and c1.pct.text == "100%")
    roster("PLAYER_ROLES_ASSIGNED")
    check("Heiler: PLAYER_ROLES_ASSIGNED baut neu", units() == "party1:role")

    -- Raid: only your own subgroup (like the enemy list).
    healWorld("tank", function(w)
      raidMode = true
      w.units.player.raidIndex, w.units.player.subgroup = 1, 1
      w.units.raid1 = w.units.player
      w.units.raid2 = {guid = "Player-6941-20", name = "Gruppe", player = true, role = "HEALER", class = "DRUID",
        mana = 5000, maxMana = 10000, raidIndex = 2, subgroup = 1}
      w.units.raid3 = {guid = "Player-6941-30", name = "Fremd", player = true, role = "HEALER", class = "PALADIN",
        mana = 100, maxMana = 10000, raidIndex = 3, subgroup = 2}
    end)
    check("Heiler im Schlachtzug: nur die eigene Untergruppe", units() == "raid2:role" and c1.name.text == "Gruppe")

    -- Narrow window, four healers: cells wrap, nothing leaves the row.
    healWorld("tank", function(w)
      raidMode = true
      w.units.player.raidIndex, w.units.player.subgroup = 1, 1
      w.units.raid1 = w.units.player
      for i = 2, 5 do
        w.units["raid" .. i] = {guid = "Player-6941-4" .. i, name = "Heilerin" .. i, player = true, role = "HEALER",
          class = "PRIEST", mana = 1000 * i, maxMana = 10000, raidIndex = i, subgroup = 1}
      end
    end)
    local function stripFits()
      local width = strip.width
      for i = 1, 4 do
        local cell = cells[i]
        if not cell.visible or cell.point[2] < 0 or cell.point[2] + cell.width > width + 0.001
          or cell.nameWidth + cell.pct.width + cell.drink.width + 6 > cell.width + 0.001 then return false end
      end
      return true
    end
    -- 1.9: joining a group lays the window out at its saved size (here the default 340, font 11):
    -- a cell needs 8 font widths, so three fit per line and the fourth wraps (DESIGN.md, 1.8 rule).
    check("Heiler: vier Zellen bei Standardgröße (Schrift 11): drei je Zeile, alles in der Zeile",
      T.layoutInfo.font == 11 and select(3, T.healers()) == 2 and stripFits())
    T.window:SetSize(160, 54); T.window:GetScript("OnSizeChanged")(T.window, 160, 54)
    T.grip:GetScript("OnMouseDown")(T.grip, "LeftButton"); T.window:GetScript("OnSizeChanged")(T.window, 160, 54)
    T.grip:GetScript("OnMouseUp")(T.grip, "LeftButton")
    T.draw()
    check("Heiler: Breite 160: zwei Zeilen à zwei Zellen, alles in der Zeile", select(3, T.healers()) == 2 and stripFits())
    local function wordFits(cell)
      for _, word in ipairs{Lh.MANA_PCT:format(100), Lh.MANA_DEAD, Lh.MANA_OFFLINE} do
        local _, n = word:gsub("[^\128-\191]", "")
        if n * cell.pct.fontSize * 0.6 > cell.pct.width then return false end
      end
      return true
    end
    check("Heiler: Breite 160: „100%“, „" .. Lh.MANA_DEAD .. "“, „" .. Lh.MANA_OFFLINE .. "“ passen ungekürzt", wordFits(cells[1]) and wordFits(cells[4]))
    T.grip:GetScript("OnMouseDown")(T.grip, "LeftButton"); T.window:SetSize(340, 54); T.window:GetScript("OnSizeChanged")(T.window, 340, 54)
    T.grip:GetScript("OnMouseUp")(T.grip, "LeftButton")

    -- Combat: the strip changes without protected calls.
    healWorld("tank")
    combat = true
    W.units.party1.mana = 1000
    local okCombat = pcall(function() fire("UNIT_POWER_UPDATE", "party1"); roster(); T.draw() end)
    combat = false
    check("Heiler: im Kampf ohne geschützte Aufrufe aktualisiert", okCombat and c1.pct.text == "10%" and #errors == 0)

    -- /tl debug records detection and readable mana (secret only as "secret").
    healWorld("tank")
    T.slash("debug")
    roster()
    W.units.party1.mana = 2000
    fire("UNIT_POWER_UPDATE", "party1")
    local logText = table.concat(d.debugLog.entries, "\n")
    check("Debug: Heiler-Erkennung und Manawerte",
      logText:find("healers GROUP_ROSTER_UPDATE raid=false n=1 party1:role", 1, true)
      and logText:find("healer party1 by=role role=HEALER class=PRIEST mana=2000/10000 pct=20 low=true drink=false secrecy=0/false", 1, true))
    W.manaSecret = true
    fire("UNIT_POWER_UPDATE", "party1")
    logText = table.concat(d.debugLog.entries, "\n")
    check("Debug: geheimes Mana nur als „secret“, Kurven-Herkunft und Geheimhaltung",
      logText:find("mana=secret/10000 text=client colour=client drink=false secrecy=2/true", 1, true) ~= nil)
    T.slash("debug off")
    check("Heiler: keine Fehlermeldungen im ganzen Block", #errors == 0 or realPrint(table.concat(errors, " | ")))
    UnitClass, UnitInRaid, GetRaidRosterInfo, MAX_RAID_MEMBERS = nil, nil, nil, nil
    raidMode, subgroupMembers = false, nil
    print = realPrint
  end
end
-- 1.9 (owner: "show which enemy teammates have targeted or attack"): dots before the enemy name.
-- API mocks bound to Blizzard's Forever 1.60.1 sources (wow-ui-source e52e9b1,
-- Blizzard_APIDocumentationGenerated/...):
-- * UnitIsUnit(unit1, unit2) -> result bool: RequiresComparableUnitTokens,
--   SecretWhenUnitComparisonRestricted (UnitDocumentation.lua 2410-2425). Comparisons with a
--   compound token ("party1target") are always secret on an addon-restricted map
--   (SecretPredicatesDocumentation.lua 120-123): W.cmp = "secret". Open world: W.cmp = "readable".
--   Default (W.cmp nil): the older mock above, nothing for enemy targets (observed on Forever).
--   W.cmpError: the call fails (RequiresComparableUnitTokens).
-- * C_Secrets.CanCompareUnitTokens(unit1, unit2) -> bool (SecretPredicateAPIDocumentation.lua 12-27):
--   W.cmpBlocked = true makes it false. ShouldUnitComparisonBeSecret (272-287), ShouldUnitIdentityBeSecret (305-319).
-- * UnitGUID: SecretWhenUnitIdentityRestricted (UnitDocumentation.lua 1241-1254); W.guidSecret.
-- * UnitExists, UnitCanAttack, UnitIsConnected, UnitIsDeadOrGhost: no secret flag (1192, 763, 1855, 1931).
-- * UNIT_TARGET payload unitTarget (UnitDocumentation.lua 4869-4876), RegisterUnitEvent per member.
-- * Frame:SetAlphaFromBoolean(value, alphaIfTrue, alphaIfFalse), AllowedWhenTainted
--   (SimpleFrameAPIDocumentation.lua 1145-1156).
if T.targets then
  local function check(name, ok)
    if not ok then fails = fails + 1 end
    io.write(string.format("%-4s %s\n", ok and "ok" or "FAIL", name))
  end
  local Lt = ns.L
  local realPrint = print
  local errors = {}
  print = function(s) s = tostring(s); if s:find(Lt.ERROR, 1, true) then errors[#errors + 1] = s end end
  local oldUnitIsUnit, oldSecrets = UnitIsUnit, C_Secrets
  local cmpCalls = 0
  local function compound(t) return t:find("target$") ~= nil end
  local function memberTarget(t) return t:find("^party%d+target$") or t:find("^raid%d+target$") end
  UnitIsUnit = function(a, b)
    if memberTarget(a) then
      cmpCalls = cmpCalls + 1
      if W.cmpError then error("UnitIsUnit: tokens not comparable") end
    end
    if W.cmp == "secret" and (compound(a) or compound(b)) then return secretOf(resolve(a) == resolve(b)) end
    if W.cmp == "readable" then return resolve(a) == resolve(b) end
    return oldUnitIsUnit(a, b)
  end
  C_Secrets = setmetatable({
    CanCompareUnitTokens = function(a, b) assert(type(a) == "string" and type(b) == "string"); return not W.cmpBlocked end,
    ShouldUnitComparisonBeSecret = function() return W.cmp == "secret" end,
    ShouldUnitIdentityBeSecret = function() return W.guidSecret == true end,
  }, {__index = oldSecrets})
  UnitClass = function(u) local m = W.units[resolve(u) or ""]; if m and m.class then return m.class, m.class, 1 end end
  UnitInRaid = function(u) local m = W.units[u]; return m and m.raidIndex end
  GetRaidRosterInfo = function(i) for _, m in pairs(W.units) do if m.raidIndex == i then return m.name, 0, m.subgroup end end end
  MAX_RAID_MEMBERS = 8
  local window = T.window
  local function event(ev, a) window:GetScript("OnEvent")(window, ev, a) end
  function frameMethods:SetColorTexture(r, g, b, a) self.colorTexture = {r, g, b, a} end
  local d
  -- Party: Bert (priest), Anna (warrior); three enemies fighting the player, rows 1-3 in order.
  local function world(setup)
    W = base()
    W.units.party1.class, W.units.party2.class = "PRIEST", "WARRIOR"
    for i = 2, 3 do
      W.units["nameplate" .. i] = {guid = "Creature-0-" .. i, name = "Defias " .. i, enemy = true, combat = true}
    end
    for i = 1, 3 do W.tgt["nameplate" .. i] = "player"; W.threat["player>nameplate" .. i] = {true, 3, 100} end
    W.units.farmob = {guid = "Creature-0-99", name = "Weit weg", enemy = true, combat = true} -- no nameplate
    raidMode, subgroupMembers, combat = false, nil, false
    if setup then setup(W) end
    d = {mode = "tank", all = false}
    T.setdb(d)
    event("GROUP_ROSTER_UPDATE")
    T.draw()
  end
  local rows = T.allRows
  local function dot(row, k) local dt = rows[row].dots[k]; return dt.visible == true end
  local function state(row, k) return rows[row].dotState[k] end
  local function aim(member, unit) W.tgt[member] = unit; fire("UNIT_TARGET", member); T.draw() end
  local function noDots() for _, r in ipairs(rows) do for k = 1, 4 do if r.dots[k].visible then return false end end end return true end

  world()
  local members = T.targets()
  local ev1 = T.targetEvents[1].units
  check("Ziele: Mitglieder party1, party2 (nicht ich), UNIT_TARGET je Mitglied registriert",
    #members == 2 and members[1].unit == "party1" and members[2].unit == "party2"
    and ev1.UNIT_TARGET.party1 and not ev1.UNIT_TARGET.party2 and T.targetEvents[2].units.UNIT_TARGET.party2
    and not next(T.targetEvents[3].units))
  local r2 = rows[2]
  local size = r2.dots[1].width
  local c1, c2 = rawget(r2.dots[1].dot, "colorTexture") or {}, rawget(r2.dots[2].dot, "colorTexture") or {}
  check("Ziele: Punkte vor dem Namen, Platz reserviert, Klassenfarbe (Priester weiß, Krieger braun)",
    T.layoutInfo.dots > 0 and r2.dots[1].point[4] + 2 * (size + 1) <= r2.nameColumn.point[2] + 0.001
    and r2.dots[1].point[4] >= r2.dotX and r2.dots[1].point[2] == r2.bar
    and c1[1] == 1 and c1[2] == 1 and c1[3] == 1 and c2[1] == 0.78 and c2[2] == 0.61 and c2[3] == 0.43)
  check("Ziele: kein Mitglied hat ein Ziel: keine Punkte", noDots() and state(1, 1) == "none")

  -- Readable (default mock: UnitIsUnit gives nothing, GUIDs readable).
  W.tgt.party1 = "nameplate2"; T.draw()
  check("Ziele: ohne Event keine Neuberechnung (nur bei Änderung)", noDots())
  fire("UNIT_TARGET", "party1"); T.draw()
  check("Ziele: Bert zielt auf Zeile 2 (GUID lesbar): Punkt 1 nur dort", dot(2, 1) and not dot(1, 1) and not dot(3, 1)
    and not dot(2, 2) and rows[2].dots[1].alpha == 1 and state(2, 1) == "yes" and state(1, 1) == "no")
  aim("party2", "nameplate2")
  check("Ziele: zwei Mitglieder auf demselben Gegner: zwei Punkte in einer Zeile", dot(2, 1) and dot(2, 2) and not dot(1, 2))
  cmpCalls = 0
  T.draw(); T.draw()
  check("Ziele: weiteres Zeichnen ohne Event vergleicht nichts", cmpCalls == 0)
  GameTooltip.lines = {}
  T.rowTip(rows[2])
  local tip = table.concat(GameTooltip.lines, "\n")
  check("Ziele: Tooltip nennt Bert und Anna in Klassenfarbe", tip:find(Lt.TIP_TARGETED:format(""), 1, true)
    and tip:find("|cffffffffBert|r", 1, true) and tip:find("Anna|r", 1, true))
  aim("party1", "nameplate3")
  check("Ziele: Zielwechsel per UNIT_TARGET: Punkt wandert", dot(3, 1) and not dot(2, 1) and dot(2, 2))

  -- Edge cases.
  aim("party1", nil)
  check("Ziele: kein Ziel: kein Punkt", not dot(3, 1) and T.targets() and select(3, T.targets())[1] == "notarget")
  aim("party1", "party2")
  check("Ziele: Ziel freundlich: kein Punkt", not dot(1, 1) and not dot(2, 1) and select(3, T.targets())[1] == "friendly")
  aim("party1", "farmob")
  check("Ziele: Ziel nicht in der Liste: kein Punkt, Zustand ok", dot(2, 2) and not dot(1, 1) and not dot(2, 1)
    and not dot(3, 1) and select(3, T.targets())[1] == "ok")
  aim("party1", "nameplate1")
  W.units.party1.dead = true
  fire("UNIT_HEALTH", "party1"); T.draw()
  check("Ziele: Mitglied tot: Punkt weg", not dot(1, 1) and select(3, T.targets())[1] == "dead")
  local _, stamp = T.targets()
  fire("UNIT_HEALTH", "party1")
  check("Ziele: UNIT_HEALTH ohne Änderung von tot/lebendig löst nichts aus", select(2, T.targets()) == stamp)
  W.units.party1.dead = false
  fire("UNIT_HEALTH", "party1"); T.draw()
  check("Ziele: wieder lebendig: Punkt zurück", dot(1, 1))
  W.units.party1.offline = true
  fire("UNIT_CONNECTION", "party1"); T.draw()
  check("Ziele: Mitglied offline: Punkt weg", not dot(1, 1) and select(3, T.targets())[1] == "offline")
  W.units.party1.offline = false
  fire("UNIT_CONNECTION", "party1"); T.draw()
  W.units.nameplate1 = nil
  event("NAME_PLATE_UNIT_REMOVED", "nameplate1"); T.draw()
  check("Ziele: Gegner verschwindet (Namensplakette weg): kein Punkt mehr", not dot(1, 1) and not dot(2, 1)
    and not dot(3, 1))

  -- Secret: dungeon or raid, comparison and GUIDs secret. The client decides through the setter.
  world(function(w) w.cmp, w.guidSecret, w.instance = "secret", true, "party"; w.tgt.party1 = "nameplate2" end)
  fire("UNIT_TARGET", "party1"); T.draw()
  local a1, a2 = rawget(rows[1].dots[1], "alphaFrom"), rawget(rows[2].dots[1], "alphaFrom")
  check("Ziele geheim: Wert unverändert an SetAlphaFromBoolean, Client zeigt nur Zeile 2",
    a1 and a2 and issecretvalue(a2[1]) and clientValue[a2[1]] == true and clientValue[a1[1]] == false
    and a2[2] == 1 and a2[3] == 0 and dot(2, 1) and state(2, 1) == "secret" and #errors == 0)
  GameTooltip.lines = {}
  T.rowTip(rows[2])
  tip = table.concat(GameTooltip.lines, "\n")
  check("Ziele geheim: Tooltip nennt die Reihenfolge der Punkte, keinen Namen als Treffer",
    tip:find(Lt.TIP_TARGET_DOTS:sub(1, 8), 1, true) and not tip:find(Lt.TIP_TARGETED:format(""), 1, true))
  world(function(w) w.cmpBlocked = true; w.tgt.party1 = "nameplate2" end)
  fire("UNIT_TARGET", "party1"); T.draw()
  check("Ziele: Vergleich nicht erlaubt (CanCompareUnitTokens false): kein Punkt, kein Fehler",
    noDots() and state(2, 1) == "blocked" and #errors == 0)
  world(function(w) w.cmpError = true; w.tgt.party1 = "nameplate2" end)
  fire("UNIT_TARGET", "party1"); T.draw()
  check("Ziele: UnitIsUnit schlägt fehl: kein Punkt, keine Fehlermeldung", noDots() and state(2, 1) == "blocked" and #errors == 0)
  world(function(w) w.cmp = "readable"; w.guidSecret = true; w.tgt.party1 = "nameplate2" end)
  fire("UNIT_TARGET", "party1"); T.draw()
  check("Ziele: offene Welt, UnitIsUnit lesbar (GUID geheim): Punkt", dot(2, 1) and state(2, 1) == "yes")
  world(function(w) w.guidSecret = true; w.tgt.party1 = "nameplate2" end)
  fire("UNIT_TARGET", "party1"); T.draw()
  check("Ziele: keine Antwort und GUID geheim: kein Punkt (unbekannt)", noDots() and state(2, 1) == "unknown")

  -- Modes, solo, raid, combat.
  world(function(w) w.tgt.party1 = "nameplate2" end)
  d.mode = "dd"; fire("UNIT_TARGET", "party1"); T.draw()
  check("Ziele: auch im Modus DD/Heiler", dot(2, 1))
  GameTooltip.lines = {}
  T.showLegend(T.window)
  check("Ziele: Legende erklärt die Punkte", table.concat(GameTooltip.lines, "\n"):find(Lt.TARGETS_LEGEND, 1, true) ~= nil)
  world(function(w) w.solo = true end)
  check("Ziele: solo: keine Mitglieder, kein Platz vor dem Namen", #T.targets() == 0 and T.layoutInfo.dots == 0 and noDots())
  world(function(w)
    raidMode = true
    w.units.player.raidIndex, w.units.player.subgroup = 1, 1
    w.units.raid1 = w.units.player
    w.units.raid2 = {guid = "Player-6941-20", name = "Gruppe", player = true, class = "DRUID", raidIndex = 2, subgroup = 1}
    w.units.raid3 = {guid = "Player-6941-30", name = "Fremd", player = true, class = "PALADIN", raidIndex = 3, subgroup = 2}
    w.tgt.raid2, w.tgt.raid3 = "nameplate2", "nameplate1"
  end)
  fire("UNIT_TARGET", "raid2"); T.draw()
  members = T.targets()
  check("Ziele im Schlachtzug: nur die eigene Untergruppe (höchstens vier Punkte)",
    #members == 1 and members[1].unit == "raid2" and dot(2, 1) and not dot(1, 1))
  world(function(w) w.tgt.party1 = "nameplate2" end)
  combat = true
  local okCombat = pcall(function() aim("party1", "nameplate3"); event("GROUP_ROSTER_UPDATE"); T.draw() end)
  check("Ziele: im Kampf ohne geschützte Aufrufe", okCombat and dot(3, 1) and #errors == 0)
  combat = false
  world(function(w) w.solo = true end)
  combat = true
  W.solo = false
  okCombat = pcall(function() event("GROUP_ROSTER_UPDATE"); W.tgt.party1 = "nameplate2"; fire("UNIT_TARGET", "party1"); T.draw() end)
  check("Ziele: Gruppe im Kampf gebildet: erst nach dem Kampf Platz und Punkte", okCombat and T.layoutInfo.dots == 0 and noDots())
  combat = false
  event("PLAYER_REGEN_ENABLED"); T.draw()
  check("Ziele: nach dem Kampf: Platz vor dem Namen und Punkt", T.layoutInfo.dots > 0 and dot(2, 1))

  -- Narrow window: dots, name (also while casting) and target never overlap.
  world()
  T.grip:GetScript("OnMouseDown")(T.grip, "LeftButton"); T.window:SetSize(160, 200)
  T.window:GetScript("OnSizeChanged")(T.window, 160, 200); T.grip:GetScript("OnMouseUp")(T.grip, "LeftButton")
  local r = rows[1]
  local font = T.layoutInfo.font
  local dotsRight = r.dots[2].point[4] + r.dots[2].width
  check(("Ziele: Breite 160 (Schrift %d): Punkte vor dem Namen, Name beim Zaubern noch zwei Schriftbreiten"):format(font),
    dotsRight <= r.nameColumn.point[2] + 0.001 and r.nameColumn.point[2] + r.shortNameWidth <= r.whoX + 0.001
    and r.shortNameWidth - r.castInset >= 2 * font and r.dots[3].point[5] < r.dots[1].point[5])
  T.grip:GetScript("OnMouseDown")(T.grip, "LeftButton"); T.window:SetSize(340, 200)
  T.window:GetScript("OnSizeChanged")(T.window, 340, 200); T.grip:GetScript("OnMouseUp")(T.grip, "LeftButton")

  -- /tl debug: member -> row, "notlisted", "secret", reasons; secrecy as the client reports it.
  world()
  T.slash("debug")
  aim("party1", "nameplate2")
  local logText = table.concat(d.debugLog.entries, "\n")
  check("Debug: Zuordnung Mitglied -> Zeile", logText:find("targets party1->row2/nameplate2 party2->notarget", 1, true) ~= nil)
  aim("party1", "farmob"); aim("party2", "party1")
  logText = table.concat(d.debugLog.entries, "\n")
  check("Debug: nicht in Liste, freundlich", logText:find("targets party1->notlisted party2->friendly", 1, true) ~= nil)
  W.cmp, W.guidSecret = "secret", true
  aim("party1", "nameplate3")
  T.slash("debug")
  logText = table.concat(d.debugLog.entries, "\n")
  check("Debug: geheim nur als „secret“ mit den Zeilen, Geheimhaltung des Clients",
    logText:find("targets party1->secret rows=1,2,3 party2->friendly", 1, true)
    and logText:find("target secrecy party1 identity=true compare[nameplate1]=true/true", 1, true)
    and logText:find("snapshot .* targets=2") and not logText:find("table: ", 1, true))
  T.slash("debug off")
  check("Ziele: keine Fehlermeldungen im ganzen Block", #errors == 0 or realPrint(table.concat(errors, " | ")))

  UnitIsUnit, C_Secrets = oldUnitIsUnit, oldSecrets
  UnitClass, UnitInRaid, GetRaidRosterInfo, MAX_RAID_MEMBERS = nil, nil, nil, nil
  raidMode, subgroupMembers, combat = false, nil, false
  print = realPrint
end
-- 1.10 (owner: "in DPS/healer mode show: does my tank have aggro?"): edge per row and header phrase.
-- API mocks bound to Blizzard's Forever 1.60.1 sources (wow-ui-source e52e9b1,
-- Blizzard_APIDocumentationGenerated/...):
-- * UnitThreatSituation(unit, mobGUID) -> result number Nilable: SecretWhenUnitThreatStateRestricted
--   (UnitDocumentation.lua 3278-3293; SecretPredicatesDocumentation.lua 160-163: ally vs nameplate
--   "generally not secret"). W.tankSecret: the client makes it secret anyway (worst case).
-- * UnitDetailedThreatSituation(unit, mobGUID) -> isTanking, status, scaledPercentage, rawPercentage,
--   rawThreat; MayReturnNothing, SecretWhenUnitThreatValuesRestricted (UnitDocumentation.lua 1085-1106,
--   SecretPredicatesDocumentation.lua 164-168). W.tankSecret makes all returns secret; W.statusOnlySecret
--   keeps this call readable while UnitThreatSituation is secret.
-- * UnitGroupRolesAssigned(unit) -> cstring: SecretWhenUnitIdentityRestricted (1318-1332), readable for
--   party and raid members. UnitIsConnected, UnitIsDeadOrGhost: no secret flag (1855, 1931).
-- * Events UNIT_THREAT_LIST_UPDATE, UNIT_THREAT_SITUATION_UPDATE (4888-4909), UNIT_TARGET (4869-4876):
--   payload unitTarget. C_Secrets.ShouldUnitThreatStateBeSecret / ShouldUnitThreatValuesBeSecret
--   (SecretPredicateAPIDocumentation.lua 398-430).
-- * Texture:SetAlphaFromBoolean(value, alphaIfTrue, alphaIfFalse), AllowedWhenTainted
--   (SimpleRegionAPIDocumentation.lua 134-145).
if T.aggro then
  local function check(name, ok)
    if not ok then fails = fails + 1 end
    io.write(string.format("%-4s %s\n", ok and "ok" or "FAIL", name))
  end
  local La = ns.L
  local realPrint = print
  local errors = {}
  print = function(s) s = tostring(s); if s:find(La.ERROR, 1, true) then errors[#errors + 1] = s end end
  local oldUTS, oldUDTS, oldSecrets = UnitThreatSituation, UnitDetailedThreatSituation, C_Secrets
  local tankCalls = 0
  local function isTankPair(g) return W.units[g] and W.units[g].role == "TANK" end
  UnitThreatSituation = function(g, t)
    if isTankPair(g) then tankCalls = tankCalls + 1 end
    local r = th(g, t)
    if isTankPair(g) and (W.tankSecret or W.statusOnlySecret) then return secretOf(r and r[2]) end
    return oldUTS(g, t)
  end
  UnitDetailedThreatSituation = function(g, t)
    local r = th(g, t)
    if isTankPair(g) and W.tankSecret then
      return secretOf(r and r[1] or false), secretOf(r and r[2] or 0), secretOf(r and r[3] or 0)
    end
    return oldUDTS(g, t)
  end
  C_Secrets = setmetatable({
    ShouldUnitThreatStateBeSecret = function() return W.tankSecret == true end,
    ShouldUnitThreatValuesBeSecret = function() return W.tankSecret == true end,
  }, {__index = oldSecrets})
  function frameMethods:SetColorTexture(r, g, b, a) self.colorTexture = {r, g, b, a} end
  UnitInRaid = function(u) local m = W.units[u]; return m and m.raidIndex end
  GetRaidRosterInfo = function(i) for _, m in pairs(W.units) do if m.raidIndex == i then return m.name, 0, m.subgroup end end end
  local window = T.window
  local rows = T.allRows
  local function event(ev, a) window:GetScript("OnEvent")(window, ev, a) end
  local d
  -- Party: Bert (healer), Anna (tank), me (DD). Three enemies, Anna holds all; my threat 30 %.
  local function hold(mob, holder)
    W.tgt[mob] = holder
    for _, g in ipairs{"player", "party1", "party2", "party3"} do
      if W.units[g] then W.threat[g .. ">" .. mob] = {g == holder, g == holder and 3 or 0, g == holder and 100 or 30} end
    end
  end
  local function world(setup)
    W = base()
    for i = 2, 3 do W.units["nameplate" .. i] = {guid = "Creature-0-" .. i, name = "Defias " .. i, enemy = true, combat = true} end
    for i = 1, 3 do hold("nameplate" .. i, "party2") end
    raidMode, subgroupMembers, combat = false, nil, false
    if setup then setup(W) end
    d = {mode = "dd", all = W.all == true}
    T.setdb(d)
    event("GROUP_ROSTER_UPDATE")
    T.draw()
  end
  -- Row of an enemy (the list sorts by colour out of combat): by the token TankList painted.
  local function rowOf(i) for _, r in ipairs(rows) do if r.enemy and r.aggroUnit == "nameplate" .. i then return r end end end
  local function edge(i) local r = rowOf(i); return r and r.edge.visible == true and r.edge.colorTexture end
  local function green(i) local c = edge(i); return c and c[1] == T.C.tankok[1] and c[2] == T.C.tankok[2] end
  local function orange(i) local c = edge(i); return c and c[1] == T.C.warn[1] and c[2] == T.C.warn[2] end
  local function noEdges() for _, r in ipairs(rows) do if r.edge.visible then return false end end return true end
  local function threatEvent(ev, unit) fire(ev, unit); T.draw() end
  local function titleIs(text, colour)
    local c = T.title.textColor
    return T.title.text == text and (not colour or (c and c[1] == colour[1] and c[2] == colour[2] and c[3] == colour[3]))
  end

  world()
  local A = T.aggro
  check("Aggro: Tank Anna (party2) per Gruppenrolle erkannt, Bedrohungs-Events registriert",
    #A.tanks == 1 and A.tanks[1].unit == "party2" and A.tanks[1].state == "alive"
    and A.watch.events.UNIT_THREAT_LIST_UPDATE and A.watch.events.UNIT_THREAT_SITUATION_UPDATE and A.watch.events.UNIT_TARGET
    and A.events[1].units.UNIT_HEALTH.party2 and A.events[1].units.UNIT_CONNECTION.party2)
  check("Aggro: Tank hält alle: drei grüne Kanten, Kopfzeile „Tank hält alle“ in Grün",
    green(1) and green(2) and green(3) and not rows[4].edge.visible and titleIs(La.AGGRO_ALL, T.aggro.TEXT.all))
  check("Aggro: Kante am linken Rand der Zeile, 3 breit bei Standardschrift",
    rows[1].edge.point[2] == rows[1].bar and rows[1].edge.width == 3)

  -- Only events trigger new questions; the 150 ms draw alone asks nothing (in combat: rows frozen).
  combat = true
  tankCalls = 0
  hold("nameplate2", "party1")
  T.draw(); T.draw()
  check("Aggro: ohne Event keine neue Abfrage (Zeichnen nicht teurer)", tankCalls == 0 and green(2))
  threatEvent("UNIT_THREAT_LIST_UPDATE", "nameplate2")
  check("Aggro: UNIT_THREAT_LIST_UPDATE fragt nur die eine Zeile neu", tankCalls == 1)
  check("Aggro: Gegner auf dem Heiler: orange Kante, Heiler-Rahmen, Kopfzeile „1 auf Heiler!“",
    orange(2) and green(1) and green(3) and rowOf(2).heal.visible and titleIs(La.AGGRO_ON_HEALER:format(1), T.aggro.TEXT.healer))
  tankCalls = 0
  threatEvent("UNIT_TARGET", "party1")
  check("Aggro: UNIT_TARGET eines Mitglieds ändert nichts", tankCalls == 0)
  threatEvent("UNIT_THREAT_SITUATION_UPDATE", "party1")
  check("Aggro: UNIT_THREAT_SITUATION_UPDATE (Mitglied) fragt alle Zeilen neu", tankCalls == 3)
  combat = false

  -- On me: red row, red header, beats the healer.
  hold("nameplate3", "player")
  threatEvent("UNIT_THREAT_LIST_UPDATE", "nameplate3")
  check("Aggro: Gegner auf mir: orange Kante, Kopfzeile „1 auf dir!“ in Rot (vor dem Heiler)",
    orange(3) and titleIs(La.AGGRO_ON_ME:format(1), T.aggro.TEXT.danger))
  hold("nameplate2", "party2"); hold("nameplate3", "party2")
  threatEvent("UNIT_THREAT_LIST_UPDATE", "nameplate2"); threatEvent("UNIT_THREAT_LIST_UPDATE", "nameplate3")
  check("Aggro: Tank holt alle zurück: wieder grün", green(2) and green(3) and titleIs(La.AGGRO_ALL))

  -- Another DD has it: orange, header counts it.
  world(function(w)
    subgroupMembers = 3
    w.units.party3 = {guid = "Player-6941-04", name = "Kurt", surname = "Klinge", player = true, combat = true, role = "DAMAGER"}
    for i = 1, 3 do hold("nameplate" .. i, "party2") end
    hold("nameplate1", "party3"); hold("nameplate3", "party3")
  end)
  check("Aggro: zwei Gegner auf anderem DD: orange, Kopfzeile „2 nicht am Tank“ in Orange",
    orange(1) and green(2) and orange(3) and titleIs(La.AGGRO_LOOSE:format(2), T.aggro.TEXT.loose))
  GameTooltip.lines = {}
  T.rowTip(rowOf(1)); local tip1 = table.concat(GameTooltip.lines, "\n")
  GameTooltip.lines = {}
  T.rowTip(rowOf(2)); local tip2 = table.concat(GameTooltip.lines, "\n")
  check("Aggro: Tooltip „nicht beim Tank“ bzw. „Tank Anna“", tip1:find(La.TIP_AGGRO_LOOSE, 1, true)
    and tip2:find(La.TIP_AGGRO_TANK:format("Anna"), 1, true))

  -- Secret (worst case): the client decides the green layer; TankList never reads the value.
  world(function(w)
    w.tankSecret = true
    hold("nameplate2", "party1")
  end)
  local function layer(i) return rowOf(i).edgeTank[1] end
  local function clientGreen(i)
    local l = layer(i)
    return l.visible == true and l.alphaFrom and issecretvalue(l.alphaFrom[1]) and clientValue[l.alphaFrom[1]] == true
  end
  check("Aggro geheim: orange Kante, grüne Ebene per SetAlphaFromBoolean, der Client zeigt Grün nur beim Tank",
    orange(1) and orange(2) and orange(3) and clientGreen(1) and not clientGreen(2) and clientGreen(3)
    and layer(2).visible and rowOf(1).aggro == "secret")
  check("Aggro geheim: Kopfzeile ohne Zahl, nur Lesbares (Heiler)", titleIs(La.AGGRO_ON_HEALER:format(1)) )
  hold("nameplate2", "party2")
  threatEvent("UNIT_THREAT_LIST_UPDATE", "nameplate2")
  check("Aggro geheim: ohne lesbaren Fakt bleibt der Titel („Gegner (3)“), keine Summe", titleIs(La.TITLE_N:format(3), {1, 0.82, 0}))
  GameTooltip.lines = {}
  T.rowTip(rowOf(1))
  check("Aggro geheim: Tooltip sagt, dass WoW es geheim hält", table.concat(GameTooltip.lines, "\n"):find(La.TIP_AGGRO_SECRET, 1, true))
  world(function(w) w.statusOnlySecret = true; hold("nameplate2", "party1") end)
  check("Aggro: Status geheim, isTanking lesbar: lesbare Entscheidung", green(1) and orange(2) and green(3)
    and not layer(1).visible and titleIs(La.AGGRO_ON_HEALER:format(1)))

  -- Two tanks, both secret: one green layer each, the client ORs them by drawing both.
  world(function(w)
    w.tankSecret = true
    subgroupMembers = 3
    w.units.party3 = {guid = "Player-6941-04", name = "Tom", surname = "Turm", player = true, combat = true, role = "TANK"}
    hold("nameplate1", "party2"); hold("nameplate2", "party3"); hold("nameplate3", "party1")
  end)
  local function shown(i, k) local l = rowOf(i).edgeTank[k]; return l.visible and clientValue[l.alphaFrom[1]] == true end
  check("Aggro: zwei Tanks geheim: je Tank eine Ebene, Grün bei Anna oder Tom, Orange beim Heiler",
    #T.aggro.tanks == 2 and shown(1, 1) and not shown(1, 2) and not shown(2, 1) and shown(2, 2)
    and not shown(3, 1) and not shown(3, 2) and orange(3))
  world(function(w)
    subgroupMembers = 3
    w.units.party3 = {guid = "Player-6941-04", name = "Tom", surname = "Turm", player = true, combat = true, role = "TANK"}
    hold("nameplate2", "party3")
  end)
  check("Aggro: zwei Tanks lesbar: jeder Tank zählt als Tank", green(1) and green(2) and green(3) and titleIs(La.AGGRO_ALL))

  -- Tank dead or offline.
  world()
  W.units.party2.dead = true
  tankCalls = 0
  threatEvent("UNIT_HEALTH", "party2")
  check("Aggro: Tank tot: alle orange, Kopfzeile „Tank tot“ in Rot, Tank nicht befragt",
    orange(1) and orange(2) and orange(3) and titleIs(La.AGGRO_TANK_DEAD, T.aggro.TEXT.danger) and tankCalls == 0)
  local stamp = T.aggro.stamp
  fire("UNIT_HEALTH", "party2")
  check("Aggro: UNIT_HEALTH ohne Wechsel tot/lebendig löst nichts aus", T.aggro.stamp == stamp)
  W.units.party2.dead = false
  threatEvent("UNIT_HEALTH", "party2")
  check("Aggro: Tank wieder lebendig: grün", green(1) and titleIs(La.AGGRO_ALL))
  W.units.party2.offline = true
  threatEvent("UNIT_CONNECTION", "party2")
  check("Aggro: Tank offline: Kopfzeile „Tank offline“", orange(1) and titleIs(La.AGGRO_TANK_OFFLINE, T.aggro.TEXT.danger))

  -- No tank, solo, raid.
  world(function(w) w.units.party2.role = "DAMAGER" end)
  check("Aggro: kein Tank in der Gruppe: keine Kanten, Titel wie bisher, keine Bedrohungs-Events",
    noEdges() and titleIs(La.TITLE_N:format(3)) and #T.aggro.tanks == 0 and not next(T.aggro.watch.events))
  world(function(w) w.units.party2.role = "SECRET" end)
  check("Aggro: Rolle geheim: kein Tank (nie geraten)", noEdges() and #T.aggro.tanks == 0)
  world(function(w) w.solo = true; for i = 1, 3 do hold("nameplate" .. i, "player") end end)
  check("Aggro: solo: keine Kanten, Titel wie bisher", noEdges() and #T.aggro.tanks == 0 and titleIs(La.TITLE_N:format(3)))
  world(function(w)
    raidMode = true
    w.units.player.raidIndex, w.units.player.subgroup = 1, 1
    w.units.raid1 = w.units.player
    w.units.raid2 = {guid = "Player-6941-05", name = "Uwe", player = true, combat = true, role = "HEALER", raidIndex = 2, subgroup = 1}
    w.units.raid3 = {guid = "Player-6941-06", name = "Ida", player = true, combat = true, role = "TANK", raidIndex = 3, subgroup = 2}
    w.units.raid4 = {guid = "Player-6941-07", name = "Max", player = true, combat = true, role = "TANK", raidIndex = 4, subgroup = 3}
    for i = 1, 3 do
      local mob = "nameplate" .. i
      W.tgt[mob] = "raid3"; w.threat["raid3>" .. mob] = {true, 3, 100}; w.threat["raid4>" .. mob] = {false, 0, 60}
      w.threat["player>" .. mob] = {false, 0, 30}
    end
    w.threat["raid3>nameplate3"] = {false, 0, 60}; w.threat["raid4>nameplate3"] = {true, 3, 100}; W.tgt.nameplate3 = "raid4"
  end)
  check("Schlachtzug: Tanks aus dem ganzen Schlachtzug (andere Untergruppen), Haupt- und Nebentank grün",
    #T.aggro.tanks == 2 and T.aggro.tanks[1].unit == "raid3" and T.aggro.tanks[2].unit == "raid4"
    and green(1) and green(2) and green(3) and titleIs(La.AGGRO_ALL))
  MAX_RAID_MEMBERS = 8

  -- Idle rows (/tl all) get no edge; tank mode stays as it was.
  world(function(w) w.all = true; w.units.nameplate4 = {guid = "Creature-0-4", name = "Wolf", enemy = true, combat = false} end)
  local idleRow
  for _, r in ipairs(rows) do if r.enemy and r.aggroUnit == false and r.ddKey == "idle" then idleRow = r end end
  check("Aggro: graue Zeile (/tl all) ohne Kante", idleRow and not idleRow.edge.visible)
  world(function(w) hold("nameplate2", "party1") end)
  d.mode = "tank"
  tankCalls = 0
  T.draw(); T.draw()
  check("Tank-Modus unverändert: keine Kanten, Titel „Gegner (3)“, keine Tank-Abfragen", noEdges()
    and titleIs(La.TITLE_N:format(3), {1, 0.82, 0}) and tankCalls == 0)
  GameTooltip.lines = {}
  T.showLegend(T.window)
  local legTank = table.concat(GameTooltip.lines, "\n")
  d.mode = "dd"; T.draw()
  GameTooltip.lines = {}
  T.showLegend(T.window)
  local legDD = table.concat(GameTooltip.lines, "\n")
  check("Aggro: Legende erklärt die Kante nur im Modus DD/Heiler mit Tank",
    legDD:find(La.AGGRO_LEGEND, 1, true) and not legTank:find(La.AGGRO_LEGEND, 1, true) and orange(2))

  -- Combat: nothing protected, nothing blocked.
  world()
  combat = true
  hold("nameplate1", "player")
  threatEvent("UNIT_THREAT_LIST_UPDATE", "nameplate1")
  event("PLAYER_REGEN_DISABLED"); T.draw()
  combat = false
  check("Aggro: im Kampf ohne geschützte Aufrufe", orange(1) and #errors == 0 or realPrint(table.concat(errors, " | ")))

  -- /tl debug: decision per row (readable or secret), header line, tanks and secrecy.
  world()
  T.slash("debug")
  T.draw()
  hold("nameplate2", "party1")
  threatEvent("UNIT_THREAT_LIST_UPDATE", "nameplate2")
  local logText = table.concat(d.debugLog.entries, "\n")
  check("Debug: Tanks im Snapshot, Entscheidung je Zeile lesbar, Kopfzeilen-Grund",
    logText:find("snapshot .* tanks=1%(party2:alive%)") and logText:find("aggro row1 nameplate1 party2:status=3 -> tank", 1, true)
    and logText:find("aggro row%d nameplate2 party2:status=0 %-> loose")
    and logText:find("aggro summary healer rows=3 tank=2 loose=1 secret=0 me=0 healer=1", 1, true)
    and logText:find("aggro secrecy party2 nameplate1 state=false values=false", 1, true))
  W.tankSecret = true
  threatEvent("UNIT_THREAT_SITUATION_UPDATE", "party2")
  logText = table.concat(d.debugLog.entries, "\n")
  check("Debug: geheim nur als Wort „secret“, nie der Wert", logText:find("aggro row%d nameplate1 party2:status=secret detail=secret %-> secret")
    and logText:find("aggro summary healer rows=3 tank=0 loose=0 secret=3", 1, true) and not logText:find("table: ", 1, true))
  T.slash("debug off")
  check("Aggro: keine Fehlermeldungen im ganzen Block", #errors == 0 or realPrint(table.concat(errors, " | ")))

  UnitThreatSituation, UnitDetailedThreatSituation, C_Secrets = oldUTS, oldUDTS, oldSecrets
  UnitInRaid, GetRaidRosterInfo, MAX_RAID_MEMBERS = nil, nil, nil
  raidMode, subgroupMembers, combat = false, nil, false
  print = realPrint
end
print(label .. ": " .. (fails == 0 and "ALLE OK" or (fails .. " Fehler")))
if fails > 0 then os.exit(1) end
