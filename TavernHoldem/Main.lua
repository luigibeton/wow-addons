-- Tavern Hold'em: Texas Hold'em No-Limit for a group of friends, 2 to 8 players, play chips
-- only (no gold, no money). /poker or /th. See README.md.
local addonName, ns = ...
local Net, Game, L = ns.Net, ns.Game, ns.L

local function msg(text) print("|cffd8b25fTavern Hold'em:|r " .. text) end
ns.Print = msg

local f = CreateFrame("Frame")

local function init()
  TavernHoldemDB = TavernHoldemDB or {}
  local db = TavernHoldemDB
  db.chips = db.chips or {}             -- per character, 1000 for a new player
  db.skip = db.skip or {}               -- group members unticked in the window (not invited)
  ns.db = db
  if ns.Minimap then ns.Minimap.Init(db) end   -- opens the window without a command
  local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or ""
  if not Net.open(realm) or realm == "" then realm = GetRealmName and GetRealmName() or "" end
  if not Net.open(realm) then realm = "" end
  ns.realm = realm:gsub("%s", "")
  local full = GetUnitName and GetUnitName("player", true)
  local first, second = (UnitFullName or UnitName)("player")
  ns.me, ns.surnames = Net.Identity(Net.open(full) and full or nil, first, second, ns.realm)
  if not ns.me then return false end
  Game.MyChips()
  Net.Init()
  Net.OnOffline = Game.OnOffline
  C_Timer.NewTicker(1, Game.Tick)
  C_Timer.After(10, function() ns.Lobby.Probe(true) end)   -- who of my group is online, open tables
  C_Timer.After(3, Game.Rejoin)                             -- back to my table after a reload/disconnect
end

f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(_, ev, ...)
  if ev == "PLAYER_LOGIN" then
    if init() == false then return end
    f:RegisterEvent("CHAT_MSG_ADDON")
    -- Entropy for the shuffle: frame times vary by microseconds.
    f:SetScript("OnUpdate", function(_, elapsed) Game.Stir(elapsed) end)
  elseif ev == "CHAT_MSG_ADDON" then
    Game.OnAddonMessage(...)
  end
end)

-- Settings and help, shared by the slash command and the window's menu (UI.lua).
function ns.SetSound(arg)
  local a = (arg or ""):lower()
  if a == "an" or a == "on" then ns.db.sound = true
  elseif a == "aus" or a == "off" then ns.db.sound = false
  else ns.db.sound = (ns.db.sound == false) end
  msg(ns.db.sound == false and L.SOUND_OFF or L.SOUND_ON)
end

function ns.ToggleLetters()
  ns.db.letters = not ns.db.letters
  if ns.UI then ns.UI.Refresh() end
end

function ns.ToggleDebug() ns.debug = not ns.debug; msg(L.DEBUG:format(tostring(ns.debug))) end

function ns.PrintHelp()
  for part in L.HELP:gmatch("[^|]+") do msg(part:gsub("^%s+", ""):gsub("%s+$", "")) end
end

-- Every word here has a way in the window too: UI.COMMANDS, DESIGN.md section 5,
-- tests/test_commands.lua.
SLASH_TAVERNHOLDEM1 = "/poker"
SLASH_TAVERNHOLDEM2 = "/th"
SlashCmdList.TAVERNHOLDEM = function(input)
  if not ns.me then return end
  local cmd, arg = (input or ""):match("^(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" or cmd == "show" then
    if ns.UI then ns.UI.Toggle() end
  elseif cmd == "open" or cmd == "new" then
    local sb, bb = arg:match("^(%d+)%s*[/ ]?%s*(%d*)$")
    Game.Open(sb, bb ~= "" and bb or nil)
  elseif cmd == "invite" or cmd == "inv" then Game.Invite(arg)
  elseif cmd == "join" or cmd == "accept" then Game.Join()
  elseif cmd == "leave" then Game.Leave()
  elseif cmd == "host" or cmd == "dealer" then Game.Handoff(arg)
  elseif cmd == "ki" or cmd == "ai" then Game.Practice(arg)
  elseif cmd == "rebuy" then Game.Rebuy()
  elseif cmd == "pause" then Game.Pause()
  elseif cmd == "close" then Game.Close()
  elseif cmd == "letters" then ns.ToggleLetters()
  elseif cmd == "status" then Game.PrintStatus()
  elseif cmd == "sound" then ns.SetSound(arg)
  elseif cmd == "minimap" then ns.Minimap.Slash(arg)
  elseif cmd == "debug" then ns.ToggleDebug()
  else ns.PrintHelp() end
end
