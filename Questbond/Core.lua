-- Questbond Core: pure logic without any WoW API (unit-tested in tests/test_core.lua).
-- Quest sets are tables {[questID] = true}. On the wire and in SavedVariables they are
-- compressed into a range string (see Encode). Every character state ("snapshot") has a
-- version counter that only its owner increments, plus a hash of its content.
local _, ns = ...
ns = ns or {}
local Core = {}
ns.Core = Core

local floor, concat, sort, tonumber = math.floor, table.concat, table.sort, tonumber

-------------------------------------------------------------------------------------------
-- Base36 numbers
-------------------------------------------------------------------------------------------
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
function Core.b36(n)
  n = floor(n)
  if n == 0 then return "0" end
  local s = {}
  while n > 0 do
    local d = n % 36
    s[#s + 1] = DIGITS:sub(d + 1, d + 1)
    n = (n - d) / 36
  end
  return string.reverse(concat(s))
end
function Core.unb36(s) return tonumber(s, 36) end

-------------------------------------------------------------------------------------------
-- Quest sets <-> range strings
-- Sorted IDs become runs. Each run is one token "gap" or "gap:extra" in base36, where
-- gap = start - (end of previous run + 1) and extra = run length - 1. Tokens are joined by ".".
-- Example: {1,2,3,10} -> "1:2.6"
-------------------------------------------------------------------------------------------
function Core.SetToSortedList(set)
  local t = {}
  for id in pairs(set) do t[#t + 1] = id end
  sort(t)
  return t
end

function Core.Encode(set)
  local ids = Core.SetToSortedList(set)
  local out, i, prevEnd = {}, 1, 0
  while i <= #ids do
    local start, stop = ids[i], ids[i]
    while ids[i + 1] == stop + 1 do i = i + 1; stop = ids[i] end
    local tok = Core.b36(start - (prevEnd + 1))
    if stop > start then tok = tok .. ":" .. Core.b36(stop - start) end
    out[#out + 1] = tok
    prevEnd = stop
    i = i + 1
  end
  return concat(out, ".")
end

function Core.Decode(str)
  local set = {}
  if not str or str == "" then return set end
  local prevEnd = 0
  for tok in str:gmatch("[^%.]+") do
    local g, e = tok:match("^(%w+):?(%w*)$")
    if not g then return nil end
    local start = prevEnd + 1 + Core.unb36(g)
    local stop = start + (e ~= "" and Core.unb36(e) or 0)
    for id = start, stop do set[id] = true end
    prevEnd = stop
  end
  return set
end

function Core.Count(set)
  local n = 0
  for _ in pairs(set) do n = n + 1 end
  return n
end

-------------------------------------------------------------------------------------------
-- Hash: 32-bit polynomial hash over a string (pure arithmetic, no bit library needed).
-------------------------------------------------------------------------------------------
function Core.Hash(str)
  local h = 5381
  for i = 1, #str do h = (h * 33 + str:byte(i)) % 4294967296 end
  return Core.b36(h)
end

-- The content hash covers everything a friend sees: quests, quest log, level, map, identity.
function Core.StateHash(s)
  return Core.Hash(concat({s.q or "", s.log or "", s.lvl or 0, s.map or 0, s.race or 0,
    s.class or 0, s.fac or ""}, "|"))
end

-------------------------------------------------------------------------------------------
-- Set difference: a \ b
-------------------------------------------------------------------------------------------
function Core.Minus(a, b)
  local d = {}
  for id in pairs(a) do if not b[id] then d[id] = true end end
  return d
end

-- Delta between two sets: added (in new, not old) and removed (in old, not new).
function Core.Delta(old, new)
  return Core.Minus(new, old), Core.Minus(old, new)
end

-- Apply add/remove sets to a set (copy).
function Core.Apply(set, add, rem)
  local r = {}
  for id in pairs(set) do if not rem[id] then r[id] = true end end
  for id in pairs(add) do r[id] = true end
  return r
end

-- Combine two consecutive deltas (a1,r1 then a2,r2) into one.
function Core.ComposeDelta(a1, r1, a2, r2)
  local a, r = {}, {}
  for id in pairs(a1) do a[id] = true end
  for id in pairs(r1) do r[id] = true end
  for id in pairs(a2) do if r[id] then r[id] = nil else a[id] = true end end
  for id in pairs(r2) do if a[id] then a[id] = nil else r[id] = true end end
  return a, r
end

-------------------------------------------------------------------------------------------
-- Snapshots and change history.
-- state = {v=version, h=hash, t=serverTime, lvl, map, race, class, fac, q=encoded quests,
--          log=encoded quest-log IDs, hist={ {f=fromVersion, t=toVersion, a=enc, r=enc}, ... }}
-- hist lets a node answer "I have version 7, send me what changed" with a delta, also for
-- characters it only relays (gossip). If the chain does not reach back far enough, it sends
-- the full snapshot instead.
-------------------------------------------------------------------------------------------
Core.HIST_MAX = 30
local META = {"t", "lvl", "map", "race", "class", "fac", "log"}
Core.META = META

-- w = server time of the newer snapshot: the added quests were done by then (tooltip
-- "when"). first = time of the oldest snapshot we know: quests already in it are older.
local function pushHist(st, from, to, add, rem, w)
  st.hist = st.hist or {}
  if from and from > 0 and from < to then
    st.hist[#st.hist + 1] = {f = from, t = to, a = Core.Encode(add), r = Core.Encode(rem), w = w}
    while #st.hist > Core.HIST_MAX do table.remove(st.hist, 1) end
  else
    st.hist = {}
    st.first = w
  end
end

-- When did this character complete quest id? Returns time, exact: exact = true means "by
-- then, after the snapshot before" (from the history); false means "before then" (the quest
-- was already in the oldest snapshot we know). nil if unknown.
function Core.WhenAdded(st, id)
  if not st or not st.q then return nil end
  local hist = st.hist or {}
  for i = #hist, 1, -1 do
    local e = hist[i]
    if e.a and e.a ~= "" then
      local a = Core.Decode(e.a)
      if a and a[id] then return e.w, true end
    end
  end
  return st.first, false
end

-- Owner side: update own snapshot from fresh game data. Increments the version only when
-- something visible changed. Returns true if the version changed.
-- fresh = {quests=set, log=set, lvl, map, race, class, fac, t}
function Core.UpdateOwn(st, fresh)
  local q = Core.Encode(fresh.quests)
  local candidate = {q = q, log = Core.Encode(fresh.log or {}), lvl = fresh.lvl, map = fresh.map,
    race = fresh.race, class = fresh.class, fac = fresh.fac}
  local h = Core.StateHash(candidate)
  st.t = fresh.t or st.t
  if h == st.h then return false end
  local oldSet = Core.Decode(st.q or "") or {}
  local add, rem = Core.Delta(oldSet, fresh.quests)
  local from = st.v or 0
  local to = from + 1
  pushHist(st, from, to, add, rem, st.t)
  for k, v in pairs(candidate) do st[k] = v end
  st.v, st.h = to, h
  return true
end

-- Owner side: someone holds a newer version of me than I do (e.g. SavedVariables were lost).
-- Jump past it so my next state wins everywhere.
function Core.BumpPast(st, seenVersion)
  if seenVersion and seenVersion >= (st.v or 0) then
    st.v = seenVersion + 1
    st.hist = {}
    return true
  end
  return false
end

-- Build a delta message body for a peer that has version `base`. Returns nil if the history
-- cannot reach `base` (caller then sends a full snapshot).
function Core.BuildDelta(st, base)
  if not st.v or not base or base >= st.v then return nil end
  local hist = st.hist or {}
  local idx
  for i = 1, #hist do if hist[i].f == base then idx = i; break end end
  if not idx then return nil end
  local a, r = {}, {}
  local cur = base
  for i = idx, #hist do
    local e = hist[i]
    if e.f ~= cur then return nil end
    a, r = Core.ComposeDelta(a, r, Core.Decode(e.a), Core.Decode(e.r))
    cur = e.t
  end
  if cur ~= st.v then return nil end
  return {base = base, v = st.v, h = st.h, a = Core.Encode(a), r = Core.Encode(r)}
end

local function copyMeta(dst, src)
  for _, k in ipairs(META) do dst[k] = src[k] end
end

-- Receiver side: apply a full snapshot. Returns true if it was newer and accepted.
-- snap = {v, h, q, t, lvl, map, race, class, fac, log}
function Core.ApplyFull(st, snap)
  if (st.v or 0) >= snap.v then return false end
  local newSet = Core.Decode(snap.q)
  if not newSet then return false end
  local test = {q = snap.q}
  copyMeta(test, snap)
  if Core.StateHash(test) ~= snap.h then return false end
  local oldSet = Core.Decode(st.q or "") or {}
  local add, rem = Core.Delta(oldSet, newSet)
  pushHist(st, st.v, snap.v, add, rem, snap.t)
  st.q, st.v, st.h = snap.q, snap.v, snap.h
  copyMeta(st, snap)
  return true
end

-- Receiver side: apply a delta. Returns "ok", "old" (nothing to do) or "need_full".
-- d = {base, v, h, a, r, t, lvl, map, race, class, fac, log}
function Core.ApplyDelta(st, d)
  if (st.v or 0) >= d.v then return "old" end
  if (st.v or 0) ~= d.base then return "need_full" end
  local add, rem = Core.Decode(d.a), Core.Decode(d.r)
  if not add or not rem then return "need_full" end
  local newSet = Core.Apply(Core.Decode(st.q or "") or {}, add, rem)
  local q = Core.Encode(newSet)
  local test = {q = q}
  copyMeta(test, d)
  if Core.StateHash(test) ~= d.h then return "need_full" end
  pushHist(st, st.v, d.v, add, rem, d.t)
  st.q, st.v, st.h = q, d.v, d.h
  copyMeta(st, d)
  return "ok"
end

-------------------------------------------------------------------------------------------
-- Gossip: compare a peer's digest with what I know.
-- myStates: {[char] = state}; members: {[char] = true} (my group list, incl. me);
-- digest: {[char] = {v=, h=}}.
-- Returns: want = {[char] = myVersion} (peer is newer: ask), give = {[char] = peerVersion}
-- (I am newer: send), bump = version if the peer knows a newer "me" than I do.
-------------------------------------------------------------------------------------------
function Core.CompareDigest(myStates, members, digest, me)
  local want, give, bump = {}, {}, nil
  for char, d in pairs(digest) do
    if members[char] then
      local mine = myStates[char]
      local mv = mine and mine.v or 0
      if char == me then
        if d.v > mv or (d.v == mv and mine and d.h ~= mine.h) then bump = d.v end
      elseif d.v > mv then
        want[char] = mv
      elseif d.v < mv then
        give[char] = d.v
      end
    end
  end
  -- Characters missing from the digest are not on the peer's list: never push them.
  return want, give, bump
end

-------------------------------------------------------------------------------------------
-- Wire format. Fields are separated by "\t" (never in names or base36). Long messages are
-- split into chunks by Split/Join.
-------------------------------------------------------------------------------------------
function Core.EncodeDigest(myStates, members)
  local parts = {}
  local names = {}
  for char in pairs(members) do names[#names + 1] = char end
  sort(names)
  for _, char in ipairs(names) do
    local s = myStates[char]
    -- Members without data are listed as version 0, so the peer knows we want them.
    if s and s.v then parts[#parts + 1] = char .. "," .. Core.b36(s.v) .. "," .. s.h
    else parts[#parts + 1] = char .. ",0,0" end
  end
  return concat(parts, ";")
end

function Core.DecodeDigest(str)
  local d = {}
  for entry in (str or ""):gmatch("[^;]+") do
    local char, v, h = entry:match("^([^,]+),(%w+),(%w+)$")
    if char then d[char] = {v = Core.unb36(v), h = h} end
  end
  return d
end

local function metaFields(s)
  return Core.b36(s.t or 0), Core.b36(s.lvl or 0), Core.b36(s.map or 0), Core.b36(s.race or 0),
    Core.b36(s.class or 0), s.fac or "", s.log or ""
end
local function readMeta(dst, t, lvl, map, race, class, fac, log)
  dst.t, dst.lvl, dst.map = Core.unb36(t), Core.unb36(lvl), Core.unb36(map)
  dst.race, dst.class, dst.fac, dst.log = Core.unb36(race), Core.unb36(class), fac, log
  if dst.map == 0 then dst.map = nil end
end

-- Full snapshot: "S" char v h t lvl map race class fac log q
function Core.EncodeFull(char, s)
  return concat({"S", char, Core.b36(s.v), s.h, metaFields(s)}, "\t") .. "\t" .. (s.q or "")
end
-- Delta: "D" char base v h t lvl map race class fac log a r
function Core.EncodeDeltaMsg(char, s, d)
  return concat({"D", char, Core.b36(d.base), Core.b36(d.v), d.h, metaFields(s)}, "\t") ..
    "\t" .. d.a .. "\t" .. d.r
end

function Core.SplitFields(msg)
  local t = {}
  for f in (msg .. "\t"):gmatch("([^\t]*)\t") do t[#t + 1] = f end
  return t
end

function Core.DecodeFull(f)
  -- f = fields: S char v h t lvl map race class fac log q
  if f[1] ~= "S" or #f < 12 then return nil end
  local snap = {v = Core.unb36(f[3]), h = f[4], q = f[12]}
  readMeta(snap, f[5], f[6], f[7], f[8], f[9], f[10], f[11])
  if not snap.v then return nil end
  return f[2], snap
end

function Core.DecodeDeltaMsg(f)
  -- D char base v h t lvl map race class fac log a r
  if f[1] ~= "D" or #f < 14 then return nil end
  local d = {base = Core.unb36(f[3]), v = Core.unb36(f[4]), h = f[5], a = f[13], r = f[14]}
  readMeta(d, f[6], f[7], f[8], f[9], f[10], f[11], f[12])
  if not d.v or not d.base then return nil end
  return f[2], d
end

-- Chunking: each chunk is "<id>:<i>:<n>|<payload>". Chunks fit into 255 bytes.
Core.CHUNK = 230
function Core.Split(msg, id)
  local n = math.max(1, math.ceil(#msg / Core.CHUNK))
  local out = {}
  for i = 1, n do
    out[i] = Core.b36(id) .. ":" .. Core.b36(i) .. ":" .. Core.b36(n) .. "|" ..
      msg:sub((i - 1) * Core.CHUNK + 1, i * Core.CHUNK)
  end
  return out
end

-- Reassembly buffer per sender: buf[sender][id] = {n=, got=, parts={}}.
-- Returns the full message when complete, else nil.
function Core.Join(buf, sender, chunk)
  local id, i, n, payload = chunk:match("^(%w+):(%w+):(%w+)|(.*)$")
  if not id then return nil end
  i, n = Core.unb36(i), Core.unb36(n)
  if not i or not n or i < 1 or i > n or n > 400 then return nil end
  buf[sender] = buf[sender] or {}
  local b = buf[sender][id]
  if not b or b.n ~= n then b = {n = n, got = 0, parts = {}}; buf[sender][id] = b end
  if not b.parts[i] then b.parts[i] = payload; b.got = b.got + 1 end
  if b.got == n then
    buf[sender][id] = nil
    return concat(b.parts)
  end
  return nil
end

-------------------------------------------------------------------------------------------
-- Catch-up classification. Pure: all game knowledge comes in through `info`, a function
-- (questID) -> nil (unknown, no Questie) or {zone=, req=, lvl=, races=, classes=,
-- pre={...} (all needed), preAny={...} (one needed), excl={...}, breadcrumbFor=}.
-- who = {quests=set, lvl=, race=, class=}
-------------------------------------------------------------------------------------------
local function bitSet(mask, n)
  if not mask or mask == 0 or not n or n < 1 then return true end
  return floor(mask / 2 ^ (n - 1)) % 2 == 1
end
Core.BitSet = bitSet

-- Can `who` take this quest at all (race/class), regardless of level and prerequisites?
function Core.Eligible(qi, who)
  if not qi then return true end
  return bitSet(qi.races, who.race) and bitSet(qi.classes, who.class)
end

-- Is the quest blocked for `who` because an either-or alternative was done?
function Core.Excluded(qi, who)
  if not qi then return false end
  for _, x in ipairs(qi.excl or {}) do if who.quests[x] then return true end end
  if qi.breadcrumbFor and who.quests[qi.breadcrumbFor] then return true end
  return false
end

-- Prerequisites met?
function Core.PrereqsMet(qi, who)
  if not qi then return true end
  for _, p in ipairs(qi.pre or {}) do if not who.quests[p] then return false end end
  local any = qi.preAny
  if any and #any > 0 then
    for _, p in ipairs(any) do if who.quests[p] then return true end end
    return false
  end
  return true
end

-- Doable now (level, race, class, prerequisites, not excluded, not done)?
function Core.Doable(qi, who, slack)
  if who.quests[qi and qi.id or -1] then return false end
  if not qi then return true end
  if qi.req and who.lvl and qi.req > who.lvl + (slack or 0) then return false end
  return Core.Eligible(qi, who) and not Core.Excluded(qi, who) and Core.PrereqsMet(qi, who)
end

-- "The other has it, I do not": quests in other.quests \ me.quests that I could still do.
-- Quests I cannot take (class/race/faction) or whose alternative I did are dropped, so the
-- list shows only real catch-up. Returns list of ids and a count of dropped ones.
function Core.MissingFor(me, other, info)
  local list, dropped = {}, 0
  for id in pairs(other.quests) do
    if not me.quests[id] then
      local qi = info(id)
      if qi and (not Core.Eligible(qi, me) or Core.Excluded(qi, me)) then
        dropped = dropped + 1
      else
        list[#list + 1] = id
      end
    end
  end
  sort(list)
  return list, dropped
end

-- "Catch up together": neither has it, both can do it now (prerequisites and level with
-- `slack` levels tolerance). candidates: list of quest ids (e.g. from Questie by zone).
function Core.Together(a, b, candidates, info, slack)
  local list = {}
  for _, id in ipairs(candidates) do
    if not a.quests[id] and not b.quests[id] then
      local qi = info(id)
      if qi and Core.Doable(qi, a, slack) and Core.Doable(qi, b, slack) then list[#list + 1] = id end
    end
  end
  sort(list)
  return list
end

-- Stages of one quest (owner 05.12., "aufholen"): not accepted 0 < in the log 1 < finished 2 <
-- turned in 3. Friends' "finished" is not in the protocol (only turned in q and log), so a
-- friend in the log counts as 1: "friend finished, me in the log" is not shown yet (known gap).
Core.STAGE = {new = 0, log = 1, ready = 2, done = 3}
function Core.MyStage(me, id)
  if me.quests[id] then return 3 end
  if me.ready and me.ready[id] then return 2 end
  if me.log and me.log[id] then return 1 end
  return 0
end
function Core.FriendStage(o, id)
  if o.quests[id] then return 3 end
  if o.log and o.log[id] then return 1 end
  return 0
end

-- Tracker: quests of one zone where at least one friend is further than I am (Core.STAGE);
-- a friend at my stage or behind me does not count (owner 05.12.).
-- me = {quests=set (turned in), log=set (in my quest log), ready=set (finished, not turned in),
-- lvl=, race=, class=}; others = list of {char=, quests=set, log=set} (only characters whose
-- state is known, also offline ones from the saved snapshot); candidates = quest ids of the zone
-- (duplicates allowed).
-- opts.mode "any" (default since 0.8.0): at least one is further; "all": every other is.
-- With quest facts (Questie) only quests I can do now are kept: level (opts.slack levels of
-- tolerance), race/faction, class, prerequisites, no either-or alternative done.
-- opts.keep(id) can drop more (e.g. not obtainable). A quest in my log skips both filters: I
-- already have it. Returns list of {id=, holders={char,...} (friends further than me),
-- inLog={[char]=true} (holders who only have it in the log), has={[char]="done"|"log"} (every
-- friend who has it, also those not further, for dots and tooltip), state="new"|"log"|"ready",
-- lvl=} sorted by quest level, then id,
-- and the number of quests dropped as not doable.
function Core.ZoneCatchUp(me, others, candidates, info, opts)
  opts = opts or {}
  local out, dropped, seen = {}, 0, {}
  if #others == 0 then return out, 0 end
  local need = (opts.mode == "all") and #others or 1
  local myLog, myReady = me.log or {}, me.ready or {}
  for _, id in ipairs(candidates) do
    if not me.quests[id] and not seen[id] then
      seen[id] = true
      local holders, inLog, has = {}, {}, {}
      local mine = Core.MyStage(me, id)
      for _, o in ipairs(others) do
        local st = Core.FriendStage(o, id)
        if st == 3 then has[o.char] = "done" elseif st == 1 then has[o.char] = "log" end
        if st > mine then
          holders[#holders + 1] = o.char
          if st == 1 then inLog[o.char] = true end
        end
      end
      if #holders >= need then
        local qi = info(id)
        local inMyLog = myLog[id] or myReady[id]
        if not inMyLog and ((qi and not Core.Doable(qi, me, opts.slack or 0)) or (opts.keep and not opts.keep(id))) then
          dropped = dropped + 1
        else
          sort(holders)
          out[#out + 1] = {id = id, holders = holders, inLog = inLog, has = has,
            state = myReady[id] and "ready" or inMyLog and "log" or "new",
            lvl = qi and (qi.lvl and qi.lvl > 0 and qi.lvl or qi.req) or 0}
        end
      end
    end
  end
  sort(out, function(x, y) if x.lvl ~= y.lvl then return x.lvl < y.lvl end return x.id < y.id end)
  return out, dropped
end

-- Owner 05.12. (item 124): two sections instead of words. all = every other with a KNOWN state
-- has it (in the log or turned in), some = only some do; friends without a known state never
-- count (`known` = number of friends with a state). Inside a section: turn in first, then in my
-- log, then not accepted; then quest level, then id.
local STATE_RANK = {ready = 1, log = 2, new = 3}
function Core.Sections(list, known)
  local all, some = {}, {}
  for _, e in ipairs(list or {}) do
    local t = (known > 0 and #e.holders >= known) and all or some
    t[#t + 1] = e
  end
  local function less(x, y)
    local a, b = STATE_RANK[x.state] or 3, STATE_RANK[y.state] or 3
    if a ~= b then return a < b end
    if (x.lvl or 0) ~= (y.lvl or 0) then return (x.lvl or 0) < (y.lvl or 0) end
    return x.id < y.id
  end
  sort(all, less); sort(some, less)
  return all, some
end

-- Group a list of quest ids by zone key via info; unknown zone -> 0.
function Core.GroupByZone(ids, info)
  local groups, order = {}, {}
  for _, id in ipairs(ids) do
    local qi = info(id)
    local z = qi and qi.zone or 0
    if not groups[z] then groups[z] = {}; order[#order + 1] = z end
    local g = groups[z]
    g[#g + 1] = id
  end
  return groups, order
end

-------------------------------------------------------------------------------------------
-- Companion app data (QuestbondData addon, written by the desktop app).
-- data = {chars = {["Name-Realm"] = <full snapshot wire string, see EncodeFull>}, t = unix}
-- Merged exactly like gossip: only characters on my list (memberKey maps a name to the list
-- key or nil), the higher version wins, the hash must match. If the app holds a newer "me"
-- (e.g. lost SavedVariables), my version jumps past it (like CompareDigest's bump).
-- Returns: list of changed characters, bump version or nil.
-------------------------------------------------------------------------------------------
function Core.MergeExternal(chars, memberKey, me, data)
  local changed, bump = {}, nil
  if type(data) ~= "table" or type(data.chars) ~= "table" then return changed, nil end
  for name, wire in pairs(data.chars) do
    if type(name) == "string" and type(wire) == "string" then
      local char, snap = Core.DecodeFull(Core.SplitFields(wire))
      local key = char and memberKey(char)
      if key and char:lower() == name:lower() then
        if key == me then
          local mine = chars[me]
          local mv = mine and mine.v or 0
          if snap.v > mv or (snap.v == mv and mine and snap.h ~= mine.h) then
            bump = math.max(bump or 0, snap.v)
          end
        else
          local st = chars[key] or {}
          if Core.ApplyFull(st, snap) then
            chars[key] = st
            changed[#changed + 1] = key
          end
        end
      end
    end
  end
  sort(changed)
  return changed, bump
end

-------------------------------------------------------------------------------------------
-- Names.
-- Retail/Classic: "Name-Realm"; names have neither spaces nor hyphens, the realm comes from
--   GetNormalizedRealmName().
-- WoW Forever: every character has a first name and a surname ("Luigi Beton"). The client
--   returns the surname where other versions return the realm (UnitName/UnitFullName give
--   "Luigi", "Beton"), GetUnitName("player", true) gives "Luigi Beton", the realm APIs give ""
--   on live realms, and addon senders / whisper targets are "Luigi Beton" without realm.
--   The WTF folder spells it "<number>/Luigi-Beton". Forever names contain no hyphens, so a
--   hyphen there is the folder's separator (or a realm suffix, matched from the end).
-- The canonical key is what the sender field looks like: "Name-Realm" on retail,
-- "First Surname" on Forever (plus "-Realm" if a Forever client ever reports a realm).
-------------------------------------------------------------------------------------------
local function squash(x) return ((x or ""):gsub("[%s%-]", ""):lower()) end
local function cap(w) return w:sub(1, 1):upper() .. w:sub(2):lower() end   -- ASCII only
local function trim(x) return (x:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end

-- Parse user input, senders, system messages or stored keys into the canonical key.
-- myRealm: normalized own realm ("" on Forever). surnames: true on a first+surname client.
function Core.ParseName(input, myRealm, surnames)
  if type(input) ~= "string" then return nil end
  local s = trim(input)
  if s == "" then return nil end
  myRealm = myRealm or ""
  local realm
  -- 1. Own realm at the end ("-Realm", realms may contain hyphens or spaces): cut it off.
  if myRealm ~= "" then
    local want = squash(myRealm)
    for j = #s, 1, -1 do
      if s:sub(j, j) == "-" and squash(s:sub(j + 1)) == want then
        realm, s = myRealm, trim(s:sub(1, j - 1))
        break
      end
    end
  end
  local name
  if surnames then
    local full, other = s:match("^([^%-]+ [^%-]+)%-(.+)$")            -- "First Surname-Realm"
    if full then name, realm = full, realm or other:gsub("[%s]", "")
    elseif s:find(" ", 1, true) then name = s                          -- "First Surname"
    else
      local f, l, rest = s:match("^([^%-]+)%-([^%-]+)%-?(.*)$")         -- "First-Surname[-Realm]"
      if not f then return nil end                                     -- first name alone: ambiguous
      name = f .. " " .. l
      if rest ~= "" then realm = realm or rest:gsub("[%s]", "") end
    end
    name = trim(name):gsub("[^ ]+", cap)
  else
    local n, r = s:match("^([^%-]+)%-(.+)$")
    if n then name, realm = n, realm or r else name = s end
    name = cap((name:gsub("%s", "")))
    if realm then realm = realm:gsub("%s", "") end
  end
  if name == "" then return nil end
  realm = realm or myRealm
  if realm ~= "" then return name .. "-" .. realm end
  if not surnames then return nil end   -- retail needs a realm
  return name
end

-- Own identity from the client. full = GetUnitName("player", true), first/second =
-- UnitFullName("player"), realm = normalized realm. Returns key, surnames.
function Core.Identity(full, first, second, realm)
  realm = realm or ""
  local name, surnames
  if type(full) == "string" and full:find(" ", 1, true) then
    name, surnames = full, true
  elseif type(first) == "string" and type(second) == "string" and second ~= "" and squash(second) ~= squash(realm) then
    name, surnames = first .. " " .. second, true
  else
    name, surnames = first or full, false
  end
  if type(name) ~= "string" then return nil, surnames end
  return Core.ParseName(name, realm, surnames), surnames
end

-- Whisper target for a key: the own realm is dropped ("Luigi Beton", "Bert" for Bert-MyRealm),
-- other realms stay ("Bob-OtherRealm").
function Core.WhisperTarget(key, myRealm)
  if myRealm and myRealm ~= "" and key:sub(-#myRealm - 1) == "-" .. myRealm then
    return key:sub(1, -#myRealm - 2)
  end
  return key
end

-- Short display name: retail "Name", Forever "First Surname".
function Core.ShortName(key, myRealm)
  local w = Core.WhisperTarget(key or "?", myRealm)
  return w:match("^(.-)%-[^ ]*$") or w
end

-- Repair the keys of a table after the naming rules changed. Older versions split
-- "Luigi-Beton" into name "Luigi" + realm "Beton" and dropped spaces ("Luigi Beton" ->
-- "Luigibeton"). normalize(key) gives the new key or nil if the key cannot be read
-- unambiguously (e.g. a first name alone); such entries are removed.
-- merge(kept, moved) picks the value on collisions (default: keep the existing one).
-- Returns a sorted list of changes {old = key, new = key or nil}.
function Core.RepairKeys(t, normalize, merge)
  local changes = {}
  if type(t) ~= "table" then return changes end
  for k, v in pairs(t) do
    if type(k) == "string" then
      local nk = normalize(k)
      if nk ~= k then changes[#changes + 1] = {old = k, new = nk, v = v} end
    end
  end
  sort(changes, function(x, y) return x.old < y.old end)
  for _, c in ipairs(changes) do t[c.old] = nil end
  for _, c in ipairs(changes) do
    if c.new then
      if t[c.new] == nil then t[c.new] = c.v elseif merge then t[c.new] = merge(t[c.new], c.v) end
    end
    c.v = nil
  end
  return changes
end

-------------------------------------------------------------------------------------------
-- "Sync now" reminder. WoW reads the QuestbondData addon only at login//reload and writes the
-- SavedVariables only at logout//reload, so the companion app cannot reach a running session.
-- o = {app = QuestbondData present, now = GetTime(), loaded = GetTime() at load,
--      ownChanged = my quests/level changed since load, hinted = GetTime() of the last chat
--      reminder or nil, combat = in combat}
-- Returns stale (button highlighted: the app has had >= 15 min to fetch newer states),
-- remind (print one chat line now: my new quests wait for the upload; at most every 30 min).
-------------------------------------------------------------------------------------------
Core.SYNC_STALE, Core.SYNC_REMIND_EVERY = 15 * 60, 30 * 60
function Core.SyncHint(o)
  if not o.app then return false, false end
  local stale = (o.now - o.loaded) >= Core.SYNC_STALE
  local remind = stale and o.ownChanged and not o.combat
    and (not o.hinted or o.now - o.hinted >= Core.SYNC_REMIND_EVERY) or false
  return stale, remind
end

-------------------------------------------------------------------------------------------
-- Turn-in place of a quest ("Abgabe: <NPC> in <Zone>").
-- The quest log (and Questie's tracker) list a quest under its quest category, e.g.
-- "Detonation at a Distance" under Westfall, although both NPCs stand in Stormwind. This
-- merges what the client says about the turn-in with QuestieDB and flags the case where the
-- turn-in lies in another zone than the one the quest is listed under.
-- client, db = nil or {npc=, zone=} (localized names); listed = zone/category the quest is
-- listed under. The client wins. QuestieDB fills gaps, its NPC only if it does not contradict
-- the client's zone. Returns nil or {npc=, zone=, src="client"|"db", conflict=, elsewhere=,
-- dbNpc=, dbZone=} (dbNpc/dbZone only with conflict, for the warning tooltip).
-------------------------------------------------------------------------------------------
local function sameName(a, b)
  return a ~= nil and b ~= nil and (a:lower():gsub("%s+", " ")) == (b:lower():gsub("%s+", " "))
end
Core.SameName = sameName

function Core.TurnIn(client, db, listed)
  client, db = client or {}, db or {}
  local conflict = (client.zone and db.zone and not sameName(client.zone, db.zone))
    or (client.npc and db.npc and not sameName(client.npc, db.npc)) or false
  local zone = client.zone or db.zone
  local npc = client.npc or (not conflict and db.npc) or nil
  if not zone and not npc then return nil end
  local t = {npc = npc, zone = zone, src = (client.zone or client.npc) and "client" or "db",
    conflict = conflict, elsewhere = (zone and listed and not sameName(zone, listed)) or false}
  if conflict then t.dbNpc, t.dbZone = db.npc, db.zone end
  return t
end

-- Which of `names` occurs in `text` (e.g. "Return to Jasper Fel in Stormwind.")? Plain
-- substring search, longest name first; nil if none. Used to confirm an NPC from the client's
-- completion text without parsing localized sentences.
function Core.NameInText(text, names)
  if type(text) ~= "string" or text == "" or not names then return nil end
  local low, best = text:lower(), nil
  for _, n in ipairs(names) do
    if type(n) == "string" and n ~= "" and low:find(n:lower(), 1, true) and (not best or #n > #best) then best = n end
  end
  return best
end

-- Is a place (zone name and/or Questie area ID) the zone `here` = {area=, name=}?
function Core.IsHere(zone, area, here)
  if not here then return false end
  if area and here.area then return area == here.area end
  return sameName(zone, here.name)
end

-- Tracker sections from my quest log for the zone I am in.
-- entries = list of {id=, complete=, listed=, ti=TurnIn result (+ area=) or nil, objHere=}
--   objHere: an objective of the (open) quest lies in this zone.
-- Returns `here` ("Hier abgeben": turn-in here, or still open with an objective here; finished
-- quests first, then by id; reason "turnin" or "objective") and `away` (finished quests listed
-- under this zone whose turn-in lies elsewhere: "Abgabe in <Zone>").
function Core.TurnInSections(entries, here)
  local hereList, away = {}, {}
  for _, e in ipairs(entries or {}) do
    local ti = e.ti
    local tiHere = ti and ti.zone and Core.IsHere(ti.zone, ti.area, here)
    if tiHere then
      hereList[#hereList + 1] = {id = e.id, complete = e.complete and true or false, ti = ti, reason = "turnin"}
    elseif not e.complete and e.objHere then
      hereList[#hereList + 1] = {id = e.id, complete = false, ti = ti, reason = "objective"}
    elseif e.complete and ti and ti.zone and ti.elsewhere and here and sameName(e.listed, here.name) then
      away[#away + 1] = {id = e.id, complete = true, ti = ti}
    end
  end
  sort(hereList, function(a, b)
    if a.complete ~= b.complete then return a.complete end
    if (a.reason == "turnin") ~= (b.reason == "turnin") then return a.reason == "turnin" end
    return a.id < b.id
  end)
  sort(away, function(a, b) return a.id < b.id end)
  return hereList, away
end

-- One chat hint per finished quest when I am in its turn-in zone. hinted = {[id]=true}
-- (session memory, updated in place). Returns the ids to announce now.
function Core.TurnInHints(hereList, hinted)
  local out = {}
  for _, e in ipairs(hereList or {}) do
    if e.complete and e.reason == "turnin" and not hinted[e.id] then
      hinted[e.id] = true
      out[#out + 1] = e.id
    end
  end
  return out
end

-- Compatibility wrapper (retail rules).
function Core.NormalizeName(name, myRealm) return Core.ParseName(name, myRealm, false) end

return Core
