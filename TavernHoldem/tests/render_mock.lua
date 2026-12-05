-- Mock pictures of the table window without the WoW client: plays real hands with the layout
-- harness and draws one player's window from the geometry stub as SVG (frames, textures, texts,
-- buttons), then converts it to PNG with ImageMagick if it is installed. Overlaps found by the
-- layout check are drawn as red boxes (there should be none). Colours and fonts are an
-- approximation of the client, the positions are the ones UI.lua sets.
-- Run from TavernHoldem/: luajit tests/render_mock.lua [outdir=../build/mock]
local H = dofile("tests/layout_harness.lua")
local OUT = arg and arg[1] or "../build/mock"
os.execute("mkdir -p '" .. OUT .. "'")

local LAYER = {BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4}

local function esc(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
local function hex(c, a)
  return ("#%02x%02x%02x"):format(math.floor((c[1] or 1) * 255 + 0.5), math.floor((c[2] or 1) * 255 + 0.5),
    math.floor((c[3] or 1) * 255 + 0.5)), (c[4] or 1) * (a or 1)
end

local function alphaOf(r)
  local a = 1
  while r do a = a * (r.alpha or 1); r = r.parent end
  return a
end

-- "|cffRRGGBBtext|r rest" -> list of {text, colour}
local function segments(text, base)
  local out, pos = {}, 1
  local col = base
  text = tostring(text)
  while pos <= #text do
    local s, e, c = text:find("|c%x%x(%x%x%x%x%x%x)", pos)
    local r1, r2 = text:find("|r", pos, true)
    local nextPos = math.min(s or #text + 1, r1 or #text + 1)
    if nextPos > pos then out[#out + 1] = {text = text:sub(pos, nextPos - 1), col = col} end
    if s and s == nextPos then
      col = {tonumber(c:sub(1, 2), 16) / 255, tonumber(c:sub(3, 4), 16) / 255, tonumber(c:sub(5, 6), 16) / 255}
      pos = e + 1
    elseif r1 and r1 == nextPos then
      col = base; pos = r2 + 1
    else
      break
    end
  end
  return out
end

local function render(c, file, title)
  local ui = c.ui
  ui.Invalidate()
  local frame = ui.globals.TavernHoldemFrame
  local wl, wb, wr, wt = ui.Rect(frame)
  local W, Hh = wr - wl, wt - wb
  local function box(r)
    local l, b, rr, t = ui.Rect(r)
    return l - wl, wt - t, rr - l, t - b
  end
  local items = {}
  for _, r in ipairs(ui.all) do
    if r ~= frame and r:IsVisible() and r.kind ~= "Mask" then
      local p = r.kind == "Texture" and r.parent or r
      local lvl = (r.kind == "Texture" or r.kind == "FontString") and (r.parent.level or 0) or (r.level or 0)
      local layer = (r.kind == "Texture" or r.kind == "FontString") and (LAYER[r.layer] or 3) or 0
      items[#items + 1] = {r = r, key = lvl * 10 + layer, id = r.id}
      local _ = p
    end
  end
  table.sort(items, function(a, b) if a.key ~= b.key then return a.key < b.key end return a.id < b.id end)
  local svg = {}
  local function add(s) svg[#svg + 1] = s end
  add(('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" font-family="Arial">'):format(W, Hh + 24))
  -- window: dark inset, title bar, border
  add(('<rect x="0" y="0" width="%d" height="%d" fill="#0d0d0e" stroke="#6b6b6b" stroke-width="3"/>'):format(W, Hh))
  add(('<rect x="2" y="2" width="%d" height="20" fill="#2a2a2a"/>'):format(W - 4))
  for _, it in ipairs(items) do
    local r = it.r
    local x, y, w, h = box(r)
    local a = alphaOf(r)
    if r.kind == "Texture" then
      local col, al = hex(r.color or {1, 1, 1, 1}, a)
      if r.masked then
        add(('<ellipse cx="%.1f" cy="%.1f" rx="%.1f" ry="%.1f" fill="%s" fill-opacity="%.2f"/>'):format(x + w / 2, y + h / 2, w / 2, h / 2, col, al))
      else
        add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s" fill-opacity="%.2f"/>'):format(x, y, w, h, col, al))
      end
    elseif r.kind == "Button" and not r.close then
      local on = r.enabled ~= false
      add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" rx="3" fill="%s" stroke="#d8a33a" fill-opacity="%.2f"/>'):format(
        x, y, w, h, on and "#8a120c" or "#4a3a38", a))
    elseif r.kind == "Button" and r.close then
      add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" rx="3" fill="#8b1010" stroke="#c33"/>'):format(x + 3, y + 3, w - 6, h - 6))
      add(('<text x="%.1f" y="%.1f" font-size="12" fill="#fff" text-anchor="middle">x</text>'):format(x + w / 2, y + h / 2 + 4))
    elseif r.kind == "EditBox" then
      add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="#000" stroke="#888"/>'):format(x, y, w, h))
      if r.text and r.text ~= "" then
        add(('<text x="%.1f" y="%.1f" font-size="12" fill="#fff">%s</text>'):format(x + 5, y + h / 2 + 4, esc(r.text)))
      end
    elseif r.kind == "Slider" then
      add(('<rect x="%.1f" y="%.1f" width="%.1f" height="4" rx="2" fill="#555"/>'):format(x, y + h / 2 - 2, w))
      local lo, hi = r:GetMinMaxValues()
      local f = hi > lo and ((r.value or lo) - lo) / (hi - lo) or 0
      add(('<circle cx="%.1f" cy="%.1f" r="6" fill="#bbb"/>'):format(x + f * w, y + h / 2))
    elseif r.kind == "StatusBar" then
      local lo, hi = r:GetMinMaxValues()
      local f = hi > lo and ((r.value or hi) - lo) / (hi - lo) or 1
      local col = hex(r.barColor or {0.25, 0.85, 0.3})
      add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s"/>'):format(x, y, w * f, h, col))
    elseif r.kind == "CheckButton" then
      add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="#222" stroke="#aaa"/>'):format(x + 4, y + 4, w - 8, h - 8))
      if r.checked then add(('<text x="%.1f" y="%.1f" font-size="14" fill="#ffd100" text-anchor="middle">✓</text>'):format(x + w / 2, y + h / 2 + 5)) end
    elseif r.kind == "FontString" and r.text and ui.Plain(r.text) ~= "" then
      local size = (r.size or 12) * ui.Scale(r)   -- fonts scale with the canvas (0.5.1)
      local centred = r.fixedW or r.inButton or #r.points >= 2
      local text = r.text
      if (r.fixedW or #r.points >= 2) and ui.TextWidth(text, size) > w + 1 then   -- the client cuts fixed-width lines with "..."
        local plain = ui.Plain(text)
        while #plain > 1 and ui.TextWidth(plain .. "...", size) > w do plain = plain:sub(1, -2) end
        text = plain .. "..."
      end
      local tw = ui.TextWidth(text, size)
      size = math.floor(size * 10 + 0.5) / 10
      local tx = x
      if centred and r.justify ~= "LEFT" then tx = (r.justify == "RIGHT") and (x + w - tw) or (x + (w - tw) / 2) end
      -- one <text> per colour segment, placed by the estimated widths
      for _, sgm in ipairs(segments(text, r.textColor or {1, 1, 1})) do
        add(('<text x="%.1f" y="%.1f" font-size="%d" fill="%s" fill-opacity="%.2f" xml:space="preserve">%s</text>'):format(
          tx, y + h - 3 * ui.Scale(r), size, hex(sgm.col), a, esc(sgm.text)))
        tx = tx + ui.TextWidth(sgm.text, size)
      end
    end
  end
  local problems = H.Problems(c)
  for _, p in ipairs(problems) do
    for _, e in ipairs({p.a, p.b}) do
      add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="none" stroke="#ff0000" stroke-width="2"/>'):format(
        e.l - wl, wt - e.t, e.r - e.l, e.t - e.b))
    end
  end
  add(('<text x="6" y="%d" font-size="12" fill="#bbbbbb">%s (Mock aus UI.lua, ohne WoW-Client; %d Überlappungen)</text>'):format(
    Hh + 17, esc(title), #problems))
  add("</svg>")
  local path = OUT .. "/" .. file
  local f = assert(io.open(path .. ".svg", "w")); f:write(table.concat(svg, "\n")); f:close()
  local ok = os.execute(("magick '%s.svg' '%s.png' 2>/dev/null"):format(path, path))
  print((ok == true or ok == 0) and (path .. ".png") or (path .. ".svg"), #problems .. " overlaps")
  return #problems
end

-- Play until hand >= wantHand is running with bets on the table and actions shown.
local function playUntil(list, wantHand, minActions, seed)
  local rnd = H.rng(seed)
  local c = list[1]
  for _ = 1, 20000 do
    H.drive(list, rnd)
    H.step(0.2)
    local g = c.ns.G
    local snap = g.snap
    if snap and snap.hand >= wantHand and snap.phase ~= "idle" then
      local reg = c.ns.UI.Regions()
      local bets, acts = 0, 0
      for _, s in ipairs(reg.seatList) do
        if s:IsVisible() then
          if s.bet:IsVisible() then bets = bets + 1 end
          if s.action.text and c.ui.Plain(s.action.text) ~= "" then acts = acts + 1 end
        end
      end
      if bets >= 2 and acts >= minActions then return c end
    end
  end
  return c
end

local bad = 0
-- the owner's photo: practice heads-up, hand 2, the AI with the button has called
do
  local list = H.practice("easy")
  local c = list[1]
  local g = c.ns.G
  for _ = 1, 5000 do
    local snap = g.snap
    if snap and snap.hand >= 2 and snap.phase == "preflop" and g.last and g.last.action == "call" and snap.toAct == c.ns.Game.ViewIndex(c.full) then break end
    local lg = c.ns.UI.MyLegal()
    if lg and not g.waiting then c.ns.Game.Do(lg.check and "check" or "call") end
    H.step(0.1)
  end
  bad = bad + render(c, "practice-ai-hand2", "Übungstisch gegen KI (Leicht), Hand " .. g.snap.hand .. ", wie auf dem Foto")
end
for _, n in ipairs({2, 3, 6, 8}) do
  local list = H.world(n)
  local c = playUntil(list, n <= 3 and 2 or 3, math.min(n - 1, 3), 20 + n)
  bad = bad + render(c, ("table-%dp"):format(n), ("%d Spieler, Hand %d"):format(n, c.ns.G.snap.hand))
end
-- 0.5.1: the window at three sizes (smallest 80 %, standard, large 150 %), 6 players, hand 3
for _, size in ipairs({{"min", 0.8}, {"standard", 1}, {"large", 1.5}}) do
  local list = H.world(6)
  for _, c in ipairs(list) do c.ns.UI.SetScale(size[2]) end
  local c = playUntil(list, 3, 3, 26)
  bad = bad + render(c, ("size-%s-6p"):format(size[1]), ("6 Spieler, Größe %s (%d %%), Hand %d"):format(size[1],
    math.floor(c.ns.UI.GetScale() * 100 + 0.5), c.ns.G.snap.hand))
end
do   -- German client, 8 players, menu open
  local list = H.world(8, "deDE")
  local c = playUntil(list, 2, 3, 77)
  c.ns.UI.ToggleMenu()
  bad = bad + render(c, "table-8p-de-menu", ("8 Spieler, deutscher Client, Menü offen, Hand %d"):format(c.ns.G.snap.hand))
end
-- The minimap button: the minimap (stub, 140 px) with the button at its saved angle and the
-- tooltip as the client would show it (lines from the same locale keys as Minimap.lua).
local function renderMinimap(c, file, title)
  local ui, L = c.ui, c.ns.L
  ui.Invalidate()
  local mm = c.env.Minimap
  local ml, mb, mr, mt = ui.Rect(mm)
  local pad, W, Hh = 60, 0, 0
  local ox, oy = ml - pad - 300, mt + pad   -- room for the tooltip on the left
  W, Hh = (mr + pad) - ox, oy - (mb - pad)
  local function X(x) return x - ox end
  local function Y(y) return oy - y end
  local svg = {('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" font-family="Arial">'):format(W, Hh + 24),
    ('<rect width="%d" height="%d" fill="#2b2418"/>'):format(W, Hh + 24)}
  local function add(s) svg[#svg + 1] = s end
  local cx, cy = (ml + mr) / 2, (mb + mt) / 2
  add(('<circle cx="%.1f" cy="%.1f" r="%.1f" fill="#4f6b3a" stroke="#c9b27a" stroke-width="5"/>'):format(X(cx), Y(cy), (mr - ml) / 2))
  add(('<text x="%.1f" y="%.1f" font-size="11" fill="#e8e0c8" text-anchor="middle">Minimap</text>'):format(X(cx), Y(cy) + 4))
  local btn = c.ns.Minimap.Button()
  local bl, bb, br, bt = ui.Rect(btn)
  local bx, by = (bl + br) / 2, (bb + bt) / 2
  add(('<circle cx="%.1f" cy="%.1f" r="13" fill="#111"/>'):format(X(bx), Y(by)))
  add(('<circle cx="%.1f" cy="%.1f" r="8" fill="#e3b341" stroke="#8a6a1a" stroke-width="2"/>'):format(X(bx), Y(by)))
  add(('<circle cx="%.1f" cy="%.1f" r="14" fill="none" stroke="#c9a640" stroke-width="3"/>'):format(X(bx), Y(by)))
  -- tooltip to the left of the button (ANCHOR_LEFT)
  local lines = {{L.TITLE, "#ffd100"}, {c.ns.Game.StatusLine() or "", "#ffffff"}, {L.MM_CLICK, "#808080"},
    {L.MM_RCLICK, "#808080"}, {L.MM_DRAG, "#808080"}}
  local tw = 0
  for _, l in ipairs(lines) do tw = math.max(tw, ui.TextWidth(l[1], 12)) end
  local tx, ty = X(bl) - tw - 24, Y(bt)
  add(('<rect x="%.1f" y="%.1f" width="%.1f" height="%d" rx="4" fill="#0b0b18" fill-opacity="0.95" stroke="#888"/>'):format(tx, ty, tw + 16, #lines * 16 + 10))
  for k, l in ipairs(lines) do
    add(('<text x="%.1f" y="%.1f" font-size="12" fill="%s">%s</text>'):format(tx + 8, ty + 4 + k * 16, l[2], esc(l[1])))
  end
  add(('<text x="6" y="%d" font-size="12" fill="#bbbbbb">%s (Mock, ohne WoW-Client)</text>'):format(Hh + 17, esc(title)))
  add("</svg>")
  local path = OUT .. "/" .. file
  local f = assert(io.open(path .. ".svg", "w")); f:write(table.concat(svg, "\n")); f:close()
  local ok = os.execute(("magick '%s.svg' '%s.png' 2>/dev/null"):format(path, path))
  print((ok == true or ok == 0) and (path .. ".png") or (path .. ".svg"))
end
do
  local list = H.world(2, "deDE")
  local c = playUntil(list, 1, 0, 5)
  renderMinimap(c, "minimap-button", ("Minimap-Knopf von Tavern Hold'em mit Tooltip, Winkel %d°"):format(c.db.minimap.angle))
end
if bad > 0 then os.exit(1) end
