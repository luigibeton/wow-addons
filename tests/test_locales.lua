-- Locale check for all addons (Questbond, TankList, TavernHoldem). Run from the repo root:
--   luajit tests/test_locales.lua      (also lua 5.1+)
-- Reports per addon and language: missing keys (against enUS), keys enUS does not have,
-- different placeholders (%d/%s order), L.KEY used in the code but missing in enUS, and
-- visible text written directly into print/SetText/AddLine/... instead of going through L.
-- Game names (quests, zones, classes, NPCs) come from the client API and are not checked.
local ADDONS = {
  -- required: keys that must exist; friends: owner's wording that must stay (name
  -- "Straggler"/"Nachzügler"; 0.9.1: sections "All others"/"Alle anderen" and "Some"/"Einige",
  -- the words "Only you"/"2 ahead" are gone: dots instead, owner 05.12.)
  {dir = "Questbond", langs = {"deDE"}, required = {"OV_ALL", "OV_SOME", "TR_TITLE", "LEG_UNKNOWN", "HOLDER_UNKNOWN"},
    forbidden = {"MARK_ONLY_YOU", "MARK_FRIENDS"},
    friends = {TR_HAVE_N = {enUS = "friends", deDE = "Freunden"}, TR_TITLE = {enUS = "Straggler", deDE = "Nachzügler"},
      OV_ALL = {enUS = "All others", deDE = "Alle anderen"}, OV_SOME = {enUS = "Some", deDE = "Einige"}}},
  {dir = "TankList", langs = {"deDE"}, required = {"LEAD_TANK", "LEAD_DD", "LEAD_STRONG",
    "LEAD_GOOD", "LEAD_WEAK", "LEAD_LOST", "LEAD_PULLED", "CAST_UNKNOWN"},
    -- 1.6: no "Unknown" word for an unknown threat lead (read as an unknown spell in melee)
    forbidden = {"LEAD_UNKNOWN"}},
  {dir = "TavernHoldem", langs = {"deDE"}},
}
-- Words that may stay as they are inside literal text (proper names, slash commands).
local ALLOWED = {"Questbond", "TankList", "Tavern Hold'em", "TavernHoldem"}
-- Calls whose string arguments the player sees.
local VISIBLE = {"print", "Print", "msg", "say", "SetText", "AddLine", "AddDoubleLine", "CreateTitle",
  "CreateButton", "CreateCheckbox", "CreateRadio", "SetFormattedText"}

local problems, checked = {}, 0
local function report(addon, text) problems[#problems + 1] = addon .. ": " .. text end

local function readFile(path) local f = io.open(path, "r"); if not f then return nil end
  local s = f:read("*a"); f:close(); return s end

local function placeholders(s)
  local t = {}
  for p in s:gmatch("%%[%-%d%.]*([dsifx%%])") do if p ~= "%" then t[#t + 1] = p end end
  return table.concat(t)
end

-- Compare table b (language) against a (enUS), recursively; path for messages.
local function compare(addon, lang, a, b, path)
  for k, v in pairs(a) do
    checked = checked + 1
    local name = path .. tostring(k)
    local w = b[k]
    if w == nil then report(addon, lang .. " missing " .. name)
    elseif type(w) ~= type(v) then report(addon, lang .. " type of " .. name .. ": " .. type(w) .. " instead of " .. type(v))
    elseif type(v) == "table" then compare(addon, lang, v, w, name .. ".")
    elseif type(v) == "string" and placeholders(v) ~= placeholders(w) then
      report(addon, lang .. " placeholders of " .. name .. ": '" .. placeholders(w) .. "' instead of '" .. placeholders(v) .. "'")
    end
  end
  for k in pairs(b) do
    if a[k] == nil then report(addon, lang .. " has " .. path .. tostring(k) .. ", enUS does not") end
  end
end

local function luaFiles(dir)
  local toc = readFile(dir .. "/" .. dir .. ".toc")
  local files = {}
  for line in toc:gmatch("[^\r\n]+") do
    if line:match("%.lua%s*$") and not line:match("^#") then files[#files + 1] = line:gsub("%s+$", "") end
  end
  return files
end

-- Visible text written directly: string literals with letters passed to a VISIBLE call (at the
-- top level of its arguments; literals inside nested calls, indexes or comparisons are keys,
-- not text). Color codes, textures and allowed names are removed first. A line can opt out
-- with "-- locale: ignore" (debug dumps of raw API values).
local function topLiterals(code, from)
  local lits, depth, i, prevOp = {}, 1, from, ""
  while i <= #code and depth > 0 do
    local ch = code:sub(i, i)
    if ch == '"' or ch == "'" then
      local j = i + 1
      while j <= #code and code:sub(j, j) ~= ch do if code:sub(j, j) == "\\" then j = j + 1 end; j = j + 1 end
      local after = code:sub(j + 1):match("^%s*(%S%S?)") or ""
      if depth == 1 and prevOp ~= "==" and prevOp ~= "~=" and after ~= "==" and after ~= "~=" then
        lits[#lits + 1] = code:sub(i + 1, j - 1)
      end
      i = j
    elseif ch == "(" or ch == "[" or ch == "{" then depth = depth + 1
    elseif ch == ")" or ch == "]" or ch == "}" then depth = depth - 1 end
    if ch:match("%S") and ch ~= '"' and ch ~= "'" then
      local two = code:sub(i, i + 1)
      prevOp = (two == "==" or two == "~=") and two or (ch:match("[%w_%)%]]") and "" or prevOp)
    end
    i = i + 1
  end
  return lits
end

local function literalText(addon, file, src)
  local n = 0
  for line in (src .. "\n"):gmatch("(.-)\n") do
    n = n + 1
    local code = line:gsub("%s*%-%-[^\"]*$", "")
    if not line:find("locale: ignore", 1, true) then
      for _, fn in ipairs(VISIBLE) do
        local pos = 1
        while true do
          local s, e = code:find(fn .. "%(", pos)
          if not s then break end
          pos = e + 1
          local before = s > 1 and code:sub(s - 1, s - 1) or ""
          if not before:match("[%w_]") then
            for _, lit in ipairs(topLiterals(code, e + 1)) do
              local t = lit:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")
              for _, w in ipairs(ALLOWED) do t = t:gsub(w:gsub("%p", "%%%0"), "") end
              t = t:gsub("%%[%-%d%.]*[dsifx]", "")
              if t:find("%a%a") then report(addon, ("%s:%d literal text in %s(): \"%s\""):format(file, n, fn, lit)) end
            end
          end
        end
      end
    end
  end
end

for _, a in ipairs(ADDONS) do
  local ns = {}
  GetLocale = function() return "enUS" end
  local chunk = assert(loadfile(a.dir .. "/Locales.lua"))
  chunk(a.dir, ns)
  local loc = ns.Locales
  if type(loc) ~= "table" or type(loc.enUS) ~= "table" then
    report(a.dir, "Locales.lua does not export ns.Locales.enUS")
  else
    for _, lang in ipairs(a.langs) do
      if type(loc[lang]) ~= "table" then report(a.dir, "no table for " .. lang)
      else compare(a.dir, lang, loc.enUS, loc[lang], "") end
    end
    -- the client language picks the table (English fallback for other languages)
    for _, lang in ipairs(a.langs) do
      local ns2 = {}
      GetLocale = function() return lang end
      loadfile(a.dir .. "/Locales.lua")(a.dir, ns2)
      for k, v in pairs(loc[lang] or {}) do
        if type(v) == "string" and ns2.L[k] ~= v then report(a.dir, lang .. " client does not get " .. k) end
      end
    end
    local ns3 = {}
    GetLocale = function() return "frFR" end
    loadfile(a.dir .. "/Locales.lua")(a.dir, ns3)
    for k, v in pairs(loc.enUS) do
      if type(v) == "string" and ns3.L[k] ~= v then report(a.dir, "frFR client does not fall back to English for " .. k) end
    end
    for _, k in ipairs(a.required or {}) do
      if loc.enUS[k] == nil then report(a.dir, "required key " .. k .. " missing in enUS") end
    end
    for _, k in ipairs(a.forbidden or {}) do
      for lang, t in pairs(loc) do if t[k] ~= nil then report(a.dir, lang .. " still has removed key " .. k) end end
    end
    for k, words in pairs(a.friends or {}) do
      for lang, w in pairs(words) do
        local v = loc[lang] and loc[lang][k]
        if type(v) ~= "string" or not v:find(w, 1, true) then report(a.dir, lang .. " " .. k .. " must say '" .. w .. "'") end
      end
    end
    -- keys used in the code
    for _, file in ipairs(luaFiles(a.dir)) do
      if file ~= "Locales.lua" then
        local src = assert(readFile(a.dir .. "/" .. file), a.dir .. "/" .. file)
        -- only files that use the addon's texts (Engine.lua has its own local L = legal moves)
        local usesL = src:find("ns%.L%f[^%w_]") ~= nil
        for key in (usesL and src or ""):gmatch("%f[%w_]ns%.L%.([%a_][%w_]*)") do
          if loc.enUS[key] == nil then report(a.dir, file .. " uses ns.L." .. key .. ", missing in enUS") end
        end
        for key in (usesL and src or ""):gmatch("%f[%w_]L%.([%a_][%w_]*)") do
          if loc.enUS[key] == nil then report(a.dir, file .. " uses L." .. key .. ", missing in enUS") end
        end
        for key in (usesL and src or ""):gmatch('%f[%w_]L%["([%a_][%w_]*)"%]') do
          if loc.enUS[key] == nil then report(a.dir, file .. ' uses L["' .. key .. '"], missing in enUS') end
        end
        literalText(a.dir, file, src)
      end
    end
  end
end

for _, p in ipairs(problems) do print("FAIL " .. p) end
print(("locales: %d keys checked, %s"):format(checked, #problems == 0 and "ALLE OK" or (#problems .. " Fehler")))
if #problems > 0 then os.exit(1) end
