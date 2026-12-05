-- Harness for the layout test and the mock pictures: complete clients (the real addon files)
-- on a message bus like test_regress.lua, but with the geometry stub tests/wowui.lua instead of
-- no-op frames, so every visible element of the window has a rectangle. Plays real hands
-- (practice against the AI, or a group of 2 to 8 players) without the WoW client.
-- Run from TavernHoldem/: the test and the mock renderer dofile() this file.
local H = {}
local FILES = {"Locales.lua", "Engine.lua", "AI.lua", "Net.lua", "Lobby.lua", "Game.lua", "UI.lua", "Minimap.lua", "Main.lua"}

local clock, bus, clients, online = 0, {}, {}, {}
H.clients = clients

local function sortedPairs(t)   -- LuaJIT shuffles the hash order per process: keep runs reproducible
  local keys = {}
  for k in next, t do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local i = 0
  return function() i = i + 1; local k = keys[i]; if k ~= nil then return k, t[k] end end, t, nil
end

function H.newClient(first, surname, opts)
  opts = opts or {}
  local full = first .. " " .. surname
  local c = {full = full, timers = {}, printed = {}, filters = {}}
  local ui = dofile("tests/wowui.lua")   -- a fresh stub per client (own frames, own globals)
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.pairs = sortedPairs
  env.GetLocale = function() return opts.locale or "enUS" end
  env.TavernHoldemDB = opts.db
  env.QuestbondDB = opts.questbond
  env.issecretvalue = function() return false end
  env.GetTime = function() return clock end
  env.UnitName = function(u) if u == "player" then return first, surname end end
  env.UnitFullName = function(u) if u == "player" then return first, surname end end
  env.GetUnitName = function(u) if u == "player" then return full end end
  env.UnitExists = function() return false end
  env.IsInGroup = function() return false end
  env.IsInRaid = function() return false end
  env.GetNumGroupMembers = function() return 0 end
  env.GetNormalizedRealmName = function() return "" end
  env.GetRealmName = function() return "" end
  env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
  env.tinsert = table.insert
  env.SlashCmdList = {}
  env.print = function(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end
    c.printed[#c.printed + 1] = table.concat(t, " ")
  end
  ui.Install(env, opts.screen and opts.screen[1], opts.screen and opts.screen[2])
  env.InCombatLockdown = function() return c.combat == true end
  c.ui = ui
  env.ChatFrame_AddMessageEventFilter = function(ev, fn) c.filters[ev] = fn end
  env.SOUNDKIT = {}
  env.PlaySound = function() end
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, text, channel, target)
      bus[#bus + 1] = {to = target, from = full, prefix = prefix, text = text, channel = channel}
      return 0
    end,
    InChatMessagingLockdown = function() return false end,
  }
  env.Enum = {SendAddonMessageResult = {AddonMessageThrottle = 3, AddOnMessageLockdown = 11}}
  env.C_Timer = {
    After = function(d, fn) c.timers[#c.timers + 1] = {at = clock + d, fn = fn} end,
    NewTicker = function(d, fn)
      local t = {at = clock + d, every = d, fn = fn}
      t.Cancel = function() t.dead = true end
      c.timers[#c.timers + 1] = t
      return t
    end,
  }
  c.env = env
  local ns = {}
  for _, file in ipairs(FILES) do
    local chunk
    if setfenv then chunk = assert(loadfile(file)); setfenv(chunk, env)
    else chunk = assert(loadfile(file, "t", env)) end
    chunk("TavernHoldem", ns)
  end
  c.ns = ns
  for _, r in ipairs(ui.all) do
    if r.events and r.events.PLAYER_LOGIN and r.scripts.OnEvent then r.scripts.OnEvent(r, "PLAYER_LOGIN"); c.eventFrame = r end
  end
  c.db = env.TavernHoldemDB
  clients[full] = c
  online[full] = true
  return c
end

local function fire(c, ...) c.eventFrame.scripts.OnEvent(c.eventFrame, "CHAT_MSG_ADDON", ...) end

function H.step(dt)
  clock = clock + dt
  local names = {}
  for n in pairs(clients) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do
    local c = clients[n]
    local due = {}
    for _, t in ipairs(c.timers) do if not t.dead and t.at <= clock then due[#due + 1] = t end end
    for _, t in ipairs(due) do if t.every then t.at = t.at + t.every else t.dead = true end; t.fn() end
  end
  local now = bus; bus = {}
  for _, m in ipairs(now) do
    local target = clients[m.to]
    if target and online[m.to] then fire(target, m.prefix, m.text, m.channel, m.from) end
  end
end
function H.run(seconds) for _ = 1, math.floor(seconds * 5 + 0.5) do H.step(0.2) end end

-- Long names on purpose: the seat boxes must hold them.
H.NAMES = {{"Schoten", "Oliver"}, {"Maximiliane", "Oberwaldner"}, {"Bert", "Kiesel"}, {"Cora", "Lehmgrubner"},
  {"Dora", "Ton"}, {"Friedhelmina", "Sandsteiner"}, {"Gus", "Mergel"}, {"Hannelore", "Bimssteinig"}}

function H.reset()
  for k in pairs(clients) do clients[k] = nil end
  for k in pairs(online) do online[k] = nil end
  bus = {}
  clock = clock + 1000
end

-- A group of n friends; the first opens a table, the others join; dealing runs.
function H.world(n, locale)
  H.reset()
  local all, list = {}, {}
  for k = 1, n do all[k] = H.NAMES[k][1] .. " " .. H.NAMES[k][2] end
  for k = 1, n do
    local m = {}
    for _, o in ipairs(all) do if o ~= all[k] then m[o] = true end end
    list[k] = H.newClient(H.NAMES[k][1], H.NAMES[k][2], {questbond = {members = m}, locale = locale})
  end
  H.run(11)
  list[1].ns.Game.Open(10, 20)
  H.run(3)
  for k = 2, n do
    if not list[k].ns.G.tid then list[k].ns.Game.Join() end
  end
  H.run(3)
  for k = 2, n do list[k].ns.UI.Show() end
  return list
end

-- Practice against the AI (the owner's case from the photo).
function H.practice(level, locale, screen, db)
  H.reset()
  local c = H.newClient(H.NAMES[1][1], H.NAMES[1][2], {locale = locale, screen = screen, db = db})
  H.run(11)
  c.ns.Game.Practice(level or "easy")
  return {c}
end

-- One decision for every player whose turn it is (per client and decision only once).
-- rnd: deterministic random numbers. Raises sometimes big, sometimes all-in, sometimes fold.
function H.drive(list, rnd)
  for _, c in ipairs(list) do
    local g = c.ns.G
    local snap = g.snap
    local lg = c.ns.UI.MyLegal()
    if lg and not g.waiting then
      local key = snap.hand .. ":" .. (g.actions or 0) .. ":" .. snap.phase .. ":" .. snap.curBet
      if c.lastKey ~= key then
        c.lastKey = key
        local r = rnd()
        if r < 0.08 and not lg.check then c.ns.Game.Do("fold")
        elseif r < 0.12 and lg.canRaise then c.ns.Game.Do("allin")
        elseif r < 0.32 and lg.canRaise then c.ns.Game.Do("raise", math.min(lg.maxTo, lg.minTo + math.floor(r * 1000)))
        else c.ns.Game.Do(lg.check and "check" or "call") end
      end
    elseif not snap or snap.phase == "idle" then
      local i = c.ns.Game.ViewIndex(c.full)
      if snap and i and snap.seats[i] and snap.seats[i].chips == 0 and rnd() < 0.3 then c.ns.Game.Rebuy() end
    end
  end
end

-------------------------------------------------------------------------------------------
-- Geometry check of one client's window
-------------------------------------------------------------------------------------------
local EPS = 0.5

local function isItem(r)
  if not r.shown then return false end
  if r.kind == "Texture" or r.kind == "Mask" then return false end
  if r.kind == "FontString" then return r.text ~= nil and r.ui.Plain(r.text) ~= "" end
  return true
end

-- Extent of an element: its own rectangle and everything visible inside it (glow, gold frame).
local function extent(ui, r)
  local l, b, rr, t = ui.Rect(r)
  local function add(x)
    for _, ch in ipairs(x.children) do
      if ch.shown and ch.kind ~= "Mask" and (ch.kind ~= "FontString" or (ch.text and ui.Plain(ch.text) ~= "")) then
        local l2, b2, r2, t2 = ui.Rect(ch)
        if r2 - l2 > 0 and t2 - b2 > 0 then
          l, b, rr, t = math.min(l, l2), math.min(b, b2), math.max(rr, r2), math.max(t, t2)
        end
        add(ch)
      end
    end
  end
  if r.kind ~= "FontString" then add(r) end
  return {l = l, b = b, r = rr, t = t}
end

local function overlap(a, b)
  return a.l < b.r - EPS and b.l < a.r - EPS and a.b < b.t - EPS and b.b < a.t - EPS
end

local function inside(a, o)
  return a.l >= o.l - EPS and a.r <= o.r + EPS and a.b >= o.b - EPS and a.t <= o.t + EPS
end

-- Names for the messages: from UI.Regions() (name -> region), else kind and text.
local function namer(c)
  local names = {}
  local reg = c.ns.UI.Regions and c.ns.UI.Regions() or {}
  for k, r in pairs(reg) do names[r] = k end
  return function(r)
    if names[r] then return names[r] end
    local txt = r.text or (r.textFS and r.textFS.text)
    return r.kind .. (txt and ("'" .. r.ui.Plain(txt) .. "'") or ("#" .. r.id))
  end
end

-- All problems of the window as it is now: elements that overlap, elements outside the
-- window, seat lines outside their seat. Returns a list of {text, a, b} (a, b: extents).
function H.Problems(c)
  local ui = c.ui
  for _, r in ipairs(ui.all) do r.ui = ui end
  local frame = ui.globals.TavernHoldemFrame
  local out = {}
  if not frame or not frame:IsVisible() then return out end
  ui.Invalidate()
  local reg = c.ns.UI.Regions and c.ns.UI.Regions() or {}
  local name = namer(c)
  local wl, wb, wr, wt = ui.Rect(frame)
  local win = {l = wl, b = wb, r = wr, t = wt}
  local containers, overlay = {}, {}
  for _, k in ipairs({"canvas", "felt", "lobby"}) do if reg[k] then containers[reg[k]] = true end end
  if reg.menu then overlay[reg.menu] = true end
  local items = {}
  local function collect(parent)
    for _, ch in ipairs(parent.children) do
      if containers[ch] then
        if ch.shown then collect(ch) end
      elseif not overlay[ch] and isItem(ch) then
        items[#items + 1] = {r = ch, e = extent(ui, ch)}
      end
    end
  end
  collect(frame)
  for i = 1, #items do
    local a = items[i]
    -- the frame template's close button sits on the border on purpose (not ours)
    if not inside(a.e, win) and a.r ~= frame.CloseButton then out[#out + 1] = {text = name(a.r) .. " outside the window", a = a.e} end
    for j = i + 1, #items do
      local b = items[j]
      if overlap(a.e, b.e) then out[#out + 1] = {text = name(a.r) .. " overlaps " .. name(b.r), a = a.e, b = b.e} end
    end
  end
  -- inside a seat (and inside the open menu): lines must not overlap and must stay inside
  local boxes = {}
  for _, s in ipairs(reg.seatList or {}) do if s:IsVisible() then boxes[#boxes + 1] = s end end
  if reg.menu and reg.menu:IsVisible() then
    boxes[#boxes + 1] = reg.menu
    local m = extent(ui, reg.menu)
    if not inside(m, win) then out[#out + 1] = {text = "menu outside the window", a = m} end
  end
  for _, box in ipairs(boxes) do
    local bl, bb, br, bt = ui.Rect(box)
    local o = {l = bl, b = bb, r = br, t = bt}
    local lines = {}
    for _, ch in ipairs(box.children) do if isItem(ch) then lines[#lines + 1] = {r = ch, e = extent(ui, ch)} end end
    for i = 1, #lines do
      if not inside(lines[i].e, o) then out[#out + 1] = {text = name(lines[i].r) .. " sticks out of " .. name(box), a = lines[i].e} end
      for j = i + 1, #lines do
        if overlap(lines[i].e, lines[j].e) then
          out[#out + 1] = {text = name(lines[i].r) .. " overlaps " .. name(lines[j].r), a = lines[i].e, b = lines[j].e}
        end
      end
    end
  end
  return out
end

function H.rng(seed)
  local s = seed or 7
  return function() s = s * 16807 % 2147483647; return (s - 1) / 2147483646 end
end

return H
