-- Run from the Questbond folder: lua tests/test_core.lua  (or luajit tests/test_core.lua)
local ns = {}
assert(loadfile("Core.lua"))("Questbond", ns)
local C = ns.Core

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function set(list) local s = {} for _, v in ipairs(list) do s[v] = true end return s end
local function eqSet(a, b)
  for k in pairs(a) do if not b[k] then return false end end
  for k in pairs(b) do if not a[k] then return false end end
  return true
end
local function eqList(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

test("base36 roundtrip", function()
  for _, n in ipairs({0, 1, 35, 36, 1295, 99999, 4294967295}) do assert(C.unb36(C.b36(n)) == n, n) end
end)

test("encode example", function()
  assert(C.Encode(set({1, 2, 3, 10})) == "0:2.6", C.Encode(set({1, 2, 3, 10})))
  assert(C.Encode({}) == "")
end)

test("encode/decode roundtrip random", function()
  math.randomseed(42)
  for _ = 1, 50 do
    local s = {}
    for _ = 1, math.random(0, 800) do s[math.random(1, 90000)] = true end
    for i = 100, 100 + math.random(0, 50) do s[i] = true end
    assert(eqSet(C.Decode(C.Encode(s)), s))
  end
end)

test("decode garbage returns nil", function()
  assert(C.Decode("1.zz:!") == nil)
end)

test("encoding is compact for runs", function()
  local s = {}
  for i = 1, 500 do s[i] = true end
  assert(#C.Encode(s) < 10)
end)

test("delta and apply", function()
  local old, new = set({1, 2, 3, 7}), set({2, 3, 4, 8, 9})
  local a, r = C.Delta(old, new)
  assert(eqSet(a, set({4, 8, 9})) and eqSet(r, set({1, 7})))
  assert(eqSet(C.Apply(old, a, r), new))
end)

test("compose delta", function()
  local s0, s1, s2 = set({1, 2}), set({2, 3}), set({1, 3, 4})
  local a1, r1 = C.Delta(s0, s1)
  local a2, r2 = C.Delta(s1, s2)
  local a, r = C.ComposeDelta(a1, r1, a2, r2)
  assert(eqSet(C.Apply(s0, a, r), s2))
end)

local function fresh(q, lvl, map)
  return {quests = set(q), log = set({}), lvl = lvl or 10, map = map or 1429, race = 1, class = 1, fac = "A", t = 1000}
end

test("own updates bump version only on change", function()
  local st = {}
  assert(C.UpdateOwn(st, fresh({1, 2})) == true and st.v == 1)
  assert(C.UpdateOwn(st, fresh({1, 2})) == false and st.v == 1)
  assert(C.UpdateOwn(st, fresh({1, 2}, 11)) == true and st.v == 2)
  assert(C.UpdateOwn(st, fresh({1, 2, 5}, 11)) == true and st.v == 3)
end)

test("full snapshot over the wire", function()
  local owner = {}
  C.UpdateOwn(owner, fresh({1, 2, 3, 500, 501}, 12, 1433))
  local msg = C.EncodeFull("Anna-Realm", owner)
  local char, snap = C.DecodeFull(C.SplitFields(msg))
  assert(char == "Anna-Realm")
  local rec = {}
  assert(C.ApplyFull(rec, snap))
  assert(rec.v == owner.v and rec.h == owner.h and rec.q == owner.q and rec.lvl == 12 and rec.map == 1433)
  assert(not C.ApplyFull(rec, snap), "same version not applied twice")
end)

test("tampered snapshot rejected by hash", function()
  local owner = {}
  C.UpdateOwn(owner, fresh({1, 2, 3}))
  local char, snap = C.DecodeFull(C.SplitFields(C.EncodeFull("A-R", owner)))
  snap.q = C.Encode(set({1, 2}))
  assert(not C.ApplyFull({}, snap))
end)

test("delta chain via history, relay through third node", function()
  local owner, b, a = {}, {}, {}
  C.UpdateOwn(owner, fresh({1, 2}))
  -- B and A both get v1
  local _, s1 = C.DecodeFull(C.SplitFields(C.EncodeFull("O-R", owner)))
  assert(C.ApplyFull(b, s1)); assert(C.ApplyFull(a, s1))
  -- owner advances twice; B gets deltas from owner
  C.UpdateOwn(owner, fresh({1, 2, 3}))
  local d = C.BuildDelta(owner, 1)
  local _, dd = C.DecodeDeltaMsg(C.SplitFields(C.EncodeDeltaMsg("O-R", owner, d)))
  assert(C.ApplyDelta(b, dd) == "ok")
  C.UpdateOwn(owner, fresh({2, 3, 9}, 14))
  d = C.BuildDelta(owner, 2)
  _, dd = C.DecodeDeltaMsg(C.SplitFields(C.EncodeDeltaMsg("O-R", owner, d)))
  assert(C.ApplyDelta(b, dd) == "ok")
  assert(b.v == 3 and b.q == owner.q and b.lvl == 14)
  -- A (still v1) meets only B: B relays a composed delta 1 -> 3
  local rd = C.BuildDelta(b, 1)
  assert(rd, "B can build delta from its history")
  _, dd = C.DecodeDeltaMsg(C.SplitFields(C.EncodeDeltaMsg("O-R", b, rd)))
  assert(C.ApplyDelta(a, dd) == "ok")
  assert(a.v == 3 and a.h == owner.h and eqSet(C.Decode(a.q), set({2, 3, 9})))
end)

test("delta with wrong base asks for full", function()
  local owner, rec = {}, {}
  C.UpdateOwn(owner, fresh({1}))
  C.UpdateOwn(owner, fresh({1, 2}))
  C.UpdateOwn(owner, fresh({1, 2, 3}))
  local d = C.BuildDelta(owner, 2)
  local _, dd = C.DecodeDeltaMsg(C.SplitFields(C.EncodeDeltaMsg("O-R", owner, d)))
  assert(C.ApplyDelta(rec, dd) == "need_full")
  assert(C.BuildDelta(owner, 0) == nil, "no history before v1 -> full")
end)

test("history is trimmed", function()
  local owner = {}
  for i = 1, C.HIST_MAX + 10 do C.UpdateOwn(owner, fresh({i})) end
  assert(#owner.hist == C.HIST_MAX)
  assert(C.BuildDelta(owner, 1) == nil)
  assert(C.BuildDelta(owner, owner.v - 5))
end)

test("digest compare: want, give, ignore strangers, bump self", function()
  local members = {["Me-R"] = true, ["B-R"] = true, ["C-R"] = true, ["D-R"] = true}
  local mine = {["Me-R"] = {v = 5, h = "x"}, ["B-R"] = {v = 3, h = "b"}, ["C-R"] = {v = 9, h = "c"},
    ["D-R"] = {v = 2, h = "d"}}
  local digest = C.DecodeDigest(C.EncodeDigest({["Me-R"] = {v = 7, h = "y"}, ["B-R"] = {v = 4, h = "b2"},
    ["C-R"] = {v = 1, h = "c1"}, ["Stranger-R"] = {v = 99, h = "s"}},
    {["Me-R"] = true, ["B-R"] = true, ["C-R"] = true, ["D-R"] = true, ["Stranger-R"] = true}))
  assert(digest["D-R"].v == 0, "member without data listed as v0")
  local want, give, bump = C.CompareDigest(mine, members, digest, "Me-R")
  assert(want["B-R"] == 3 and not want["Stranger-R"])
  assert(give["C-R"] == 1 and give["D-R"] == 0)
  assert(bump == 7)
  -- peer without D on its list: D is not pushed
  local d2 = C.DecodeDigest(C.EncodeDigest({}, {["B-R"] = true}))
  local _, give2 = C.CompareDigest(mine, members, d2, "Me-R")
  assert(give2["B-R"] == 0 and not give2["D-R"] and not give2["C-R"])
  local st = {v = 5}
  C.BumpPast(st, 7); assert(st.v == 8)
end)

test("split and join chunks, out of order, two senders", function()
  local msg = string.rep("abcdefghij", 70) .. "END"
  local parts = C.Split(msg, 12)
  assert(#parts == 4)
  for _, p in ipairs(parts) do assert(#p <= 255) end
  local buf = {}
  assert(C.Join(buf, "X", parts[3]) == nil)
  assert(C.Join(buf, "Y", C.Split("short", 1)[1]) == "short")
  assert(C.Join(buf, "X", parts[1]) == nil)
  assert(C.Join(buf, "X", parts[4]) == nil)
  assert(C.Join(buf, "X", parts[2]) == msg)
end)

-- Catch-up logic with a fake Questie database.
local DB = {
  [10] = {id = 10, zone = 12, req = 1, races = 0, classes = 0},
  [11] = {id = 11, zone = 12, req = 5, pre = {10}},
  [12] = {id = 12, zone = 12, req = 5, classes = 2 ^ (2 - 1)},       -- paladin only
  [13] = {id = 13, zone = 40, req = 10, excl = {14}},                -- either 13 ...
  [14] = {id = 14, zone = 40, req = 10, excl = {13}},                -- ... or 14
  [15] = {id = 15, zone = 40, req = 30},                             -- too high
  [16] = {id = 16, zone = 40, req = 8, preAny = {13, 14}},
  [17] = {id = 17, zone = 12, req = 1, races = 2 ^ (2 - 1)},         -- orc only
}
local function info(id) return DB[id] end

test("missing list hides class/race and either-or quests", function()
  local me = {quests = set({10, 14}), lvl = 12, race = 1, class = 1}
  local other = {quests = set({10, 11, 12, 13, 17}), lvl = 12, race = 1, class = 2}
  local list, dropped = C.MissingFor(me, other, info)
  assert(eqList(list, {11}), table.concat(list, ","))
  assert(dropped == 3)
end)

test("unknown quests (no Questie) are kept", function()
  local me = {quests = set({}), race = 1, class = 1}
  local list = C.MissingFor(me, {quests = set({999})}, function() return nil end)
  assert(eqList(list, {999}))
end)

test("together: both can do it now", function()
  local a = {quests = set({10, 13}), lvl = 12, race = 1, class = 1}
  local b = {quests = set({10, 14}), lvl = 9, race = 1, class = 1}
  local cand = {10, 11, 12, 13, 14, 15, 16, 17}
  assert(eqList(C.Together(a, b, cand, info, 0), {11, 16}))
  -- b one level too low for 16 without slack
  b.lvl = 7
  assert(eqList(C.Together(a, b, cand, info, 0), {11}))
  assert(eqList(C.Together(a, b, cand, info, 1), {11, 16}))
end)

test("group by zone keeps order", function()
  local g, order = C.GroupByZone({10, 13, 11, 999}, info)
  assert(eqList(order, {12, 40, 0}) and eqList(g[12], {10, 11}) and eqList(g[0], {999}))
end)

test("name normalization", function()
  assert(C.NormalizeName("anna", "Realm") == "Anna-Realm")
  assert(C.NormalizeName("Bob-Other Realm", "Realm") == "Bob-OtherRealm")
  assert(C.NormalizeName("", "R") == nil)
end)

-- Companion app data: merged like gossip.
local function ownerState(quests, lvl)
  local st = {}
  C.UpdateOwn(st, {quests = set(quests), log = {}, lvl = lvl, map = 1429, race = 1, class = 1, fac = "Alliance", t = 1000})
  return st
end
local function keyFn(list)
  local low = {}
  for _, k in ipairs(list) do low[k:lower()] = k end
  return function(n) return low[n:lower()] end
end

test("merge companion: new friend state accepted", function()
  local bert = ownerState({1, 2, 3, 50}, 12)
  local chars = {["Anna-Realm"] = ownerState({1}, 5)}
  local data = {t = 5, chars = {["Bert-Realm"] = C.EncodeFull("Bert-Realm", bert)}}
  local changed, bump = C.MergeExternal(chars, keyFn({"Anna-Realm", "Bert-Realm"}), "Anna-Realm", data)
  assert(#changed == 1 and changed[1] == "Bert-Realm" and bump == nil)
  assert(chars["Bert-Realm"].h == bert.h and chars["Bert-Realm"].v == bert.v and chars["Bert-Realm"].lvl == 12)
  assert(eqSet(C.Decode(chars["Bert-Realm"].q), set({1, 2, 3, 50})))
end)

test("merge companion: strangers, old versions and bad hashes are ignored", function()
  local bert = ownerState({1, 2}, 12)
  local chars = {["Anna-Realm"] = ownerState({1}, 5), ["Bert-Realm"] = {}}
  C.ApplyFull(chars["Bert-Realm"], {v = bert.v, h = bert.h, q = bert.q, t = bert.t, lvl = 12, map = 1429, race = 1, class = 1, fac = "Alliance", log = ""})
  local xeno = ownerState({9}, 3)
  local data = {chars = {
    ["Xeno-Realm"] = C.EncodeFull("Xeno-Realm", xeno),           -- not on my list
    ["Bert-Realm"] = C.EncodeFull("Bert-Realm", bert),           -- same version I have
    ["Cora-Realm"] = "S\tCora-Realm\tzz",                         -- garbage
    ["Dora-Realm"] = C.EncodeFull("Cora-Realm", ownerState({4}, 4)), -- name mismatch
  }}
  local changed = C.MergeExternal(chars, keyFn({"Anna-Realm", "Bert-Realm", "Cora-Realm", "Dora-Realm"}), "Anna-Realm", data)
  assert(#changed == 0, #changed)
  assert(chars["Xeno-Realm"] == nil and chars["Cora-Realm"] == nil and chars["Dora-Realm"] == nil)
  assert(not C.MergeExternal(chars, keyFn({}), "x", nil)[1])
end)

test("merge companion: newer me on the server bumps my version", function()
  local server = ownerState({1, 2, 3}, 9)
  server.v = 7
  local mine = ownerState({1}, 5)  -- v = 1, lost SavedVariables
  local chars = {["Anna-Realm"] = mine}
  local _, bump = C.MergeExternal(chars, keyFn({"Anna-Realm"}), "Anna-Realm", {chars = {["Anna-Realm"] = C.EncodeFull("Anna-Realm", server)}})
  assert(bump == 7)
  C.BumpPast(mine, bump)
  assert(mine.v == 8)
  -- same version, same hash: nothing to do
  local _, bump2 = C.MergeExternal(chars, keyFn({"Anna-Realm"}), "Anna-Realm", {chars = {["Anna-Realm"] = C.EncodeFull("Anna-Realm", mine)}})
  assert(bump2 == nil)
end)

test("names: retail", function()
  local P = function(x, r) return C.ParseName(x, r or "Realm", false) end
  assert(P("anna") == "Anna-Realm" and P("Anna-Realm") == "Anna-Realm" and P("ANNA-realm") == "Anna-Realm")
  assert(P("Bob-Other Realm") == "Bob-OtherRealm")
  assert(P("Bert-Azjol-Nerub", "Azjol-Nerub") == "Bert-Azjol-Nerub")   -- realm with hyphen, matched from the end
  assert(P("Bert", "Azjol-Nerub") == "Bert-Azjol-Nerub")
  assert(P("Bert") == "Bert-Realm" and P("  ") == nil and P(nil) == nil)
  assert(C.ParseName("Bert", "", false) == nil)                         -- retail needs a realm
end)

test("names: WoW Forever (no realm)", function()
  local P = function(x) return C.ParseName(x, "", true) end
  for _, v in ipairs({"Luigi Beton", "luigi beton", "Luigi-Beton", "LUIGI-BETON", "  Luigi   Beton "}) do
    assert(P(v) == "Luigi Beton", v .. " -> " .. tostring(P(v)))
  end
  assert(P("Schoten-Oliver") == "Schoten Oliver" and P("Martini Bierpong") == "Martini Bierpong")
  assert(P("Luigi") == nil)                                             -- first name alone: ambiguous
  assert(P("Luigi Beton-93") == "Luigi Beton-93")                       -- explicit other realm kept
  assert(P("Luigi-Beton-93") == "Luigi Beton-93")
end)

test("names: Forever client with a realm", function()
  local P = function(x) return C.ParseName(x, "Beta-Realm", true) end
  assert(P("Luigi Beton") == "Luigi Beton-Beta-Realm")
  assert(P("Luigi-Beton") == "Luigi Beton-Beta-Realm")
  assert(P("Luigi Beton-Beta-Realm") == "Luigi Beton-Beta-Realm")
  assert(P("Luigi-Beton-Beta-Realm") == "Luigi Beton-Beta-Realm")
  assert(P("Luigi Beton-Beta Realm") == "Luigi Beton-Beta-Realm")
  assert(C.ParseName("Luigi Beton-93", "93", true) == "Luigi Beton-93")
  assert(C.ParseName("Luigi-Beton", "93", true) == "Luigi Beton-93")
end)

test("identity", function()
  local k, sur = C.Identity("Luigi Beton", "Luigi", "Beton", "")
  assert(k == "Luigi Beton" and sur)
  k, sur = C.Identity(nil, "Luigi", "Beton", "")                        -- without GetUnitName
  assert(k == "Luigi Beton" and sur)
  k, sur = C.Identity("Anna", "Anna", "Realm", "Realm")                 -- retail: second value is the realm
  assert(k == "Anna-Realm" and not sur)
  k, sur = C.Identity("Bert", "Bert", "AzjolNerub", "Azjol-Nerub")
  assert(k == "Bert-Azjol-Nerub" and not sur)
  k, sur = C.Identity("Bert", "Bert", nil, "Realm")
  assert(k == "Bert-Realm" and not sur)
  k = C.Identity(nil, nil, nil, "")
  assert(k == nil)
end)

test("whisper target and short name", function()
  assert(C.WhisperTarget("Luigi Beton", "") == "Luigi Beton")
  assert(C.WhisperTarget("Bert-Realm", "Realm") == "Bert" and C.WhisperTarget("Bob-Other", "Realm") == "Bob-Other")
  assert(C.WhisperTarget("Luigi Beton-Beta-Realm", "Beta-Realm") == "Luigi Beton")
  assert(C.ShortName("Luigi Beton", "") == "Luigi Beton" and C.ShortName("Bert-Realm", "Realm") == "Bert")
  assert(C.ShortName("Bob-Other", "Realm") == "Bob")
end)

test("repair keys from the old name rule", function()
  local norm = function(k) return C.ParseName(k, "", true) end
  local t = {["Luigi-Beton"] = {v = 2}, ["Luigi Beton"] = {v = 5}, ["Schoten-Oliver"] = {v = 1}, ["Luigi"] = {v = 9}}
  local ch = C.RepairKeys(t, norm, function(a, b) return a.v >= b.v and a or b end)
  assert(t["Luigi Beton"].v == 5 and t["Schoten Oliver"].v == 1 and t["Luigi-Beton"] == nil and t["Luigi"] == nil)
  assert(#ch == 3 and ch[1].old == "Luigi" and ch[1].new == nil and ch[2].new == "Luigi Beton" and ch[3].new == "Schoten Oliver")
  -- with a realm: "Martini-Beta-Realm" is a first name + own realm -> ambiguous, removed;
  -- "Luigi-Beton" (realm "Beton" is no known realm) -> surname.
  local norm2 = function(k) return C.ParseName(k, "Beta-Realm", true) end
  local m = {["Martini-Beta-Realm"] = true, ["Luigi-Beton"] = true, ["Pia Pfeffer-Beta-Realm"] = true}
  C.RepairKeys(m, norm2)
  assert(m["Luigi Beton-Beta-Realm"] and m["Pia Pfeffer-Beta-Realm"] and not m["Martini-Beta-Realm"])
  -- retail keys stay untouched
  local r = {["Bert-Realm"] = true}
  assert(#C.RepairKeys(r, function(k) return C.ParseName(k, "Realm", false) end) == 0 and r["Bert-Realm"])
end)

-- Tracker selection ------------------------------------------------------------------------
local function zinfo(t) return function(id) local q = t[id]; if q then q.id = id end; return q end end
local me = {quests = set({1}), lvl = 10, race = 1, class = 1}   -- human warrior
local others = {
  {char = "Luigi Beton", quests = set({1, 2, 3, 4, 5, 6, 7, 8, 9})},
  {char = "Schoten Oliver", quests = set({2, 3, 5, 6, 7, 8, 9, 10})},
}
local facts = zinfo({
  [2] = {lvl = 8, req = 6},
  [3] = {lvl = 14, req = 12},                 -- level too high for me
  [5] = {lvl = 9, req = 5, races = 2},        -- orc only (other faction / race)
  [6] = {lvl = 9, req = 5, classes = 2},      -- paladin only
  [7] = {lvl = 9, req = 5, pre = {99}},       -- prerequisite missing
  [8] = {lvl = 9, req = 5, excl = {1}},       -- either-or: I did quest 1
  [9] = {lvl = 7, req = 4},
  [10] = {lvl = 5, req = 1},                  -- only Schoten has it
})

test("tracker: everyone has it, I can do it", function()
  local list, dropped = C.ZoneCatchUp(me, others, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}, facts, {mode = "all"})
  local ids = {}
  for _, e in ipairs(list) do ids[#ids + 1] = e.id end
  assert(eqList(ids, {9, 2}), table.concat(ids, ","))           -- sorted by level: 9 (7), 2 (8)
  assert(dropped == 5, dropped)                                  -- 3, 5, 6, 7, 8
  assert(eqList(list[1].holders, {"Luigi Beton", "Schoten Oliver"}))
end)

test("tracker: at least one has it", function()
  local list = C.ZoneCatchUp(me, others, {2, 4, 9, 10}, facts)   -- default since 0.8.0: "any"
  local ids = {}
  for _, e in ipairs(list) do ids[#ids + 1] = e.id .. ":" .. #e.holders end
  assert(eqList(ids, {"4:1", "10:1", "9:2", "2:2"}), table.concat(ids, ","))   -- 4 unknown to Questie: level 0
end)

test("tracker: level slack, keep filter, no others, without Questie", function()
  assert(#C.ZoneCatchUp(me, others, {3}, facts, {slack = 2}) == 1)
  assert(#C.ZoneCatchUp(me, others, {2, 9}, facts, {keep = function(id) return id ~= 2 end}) == 1)
  assert(#C.ZoneCatchUp(me, {}, {2, 9}, facts) == 0)
  local list = C.ZoneCatchUp(me, others, {2, 3, 5}, function() return nil end)
  assert(#list == 3)                                             -- no facts: nothing excluded
end)

test("when a quest was added", function()
  local st = {}
  C.UpdateOwn(st, {quests = set({1, 2}), log = {}, lvl = 5, t = 1000})
  C.UpdateOwn(st, {quests = set({1, 2, 3}), log = {}, lvl = 5, t = 2000})
  local w, exact = C.WhenAdded(st, 3)
  assert(w == 2000 and exact == true)
  w, exact = C.WhenAdded(st, 1)
  assert(w == 1000 and exact == false)
  -- a friend's state learned as one full snapshot, then a delta
  local fr = {}
  C.ApplyFull(fr, {v = st.v, h = st.h, q = st.q, t = 2000, lvl = 5, log = ""})
  assert(select(1, C.WhenAdded(fr, 3)) == 2000 and select(2, C.WhenAdded(fr, 3)) == false)
end)

test("sync hint: only with the app, after 15 min, reminder only for own changes", function()
  local base = {app = true, now = 1000, loaded = 1000, ownChanged = true}
  local function hint(o) local c = {} for k, v in pairs(base) do c[k] = v end for k, v in pairs(o) do c[k] = v end return C.SyncHint(c) end
  local stale, remind = hint({app = false, now = 99999})
  assert(not stale and not remind, "no app, no hint")
  stale, remind = hint({now = 1000 + 899})
  assert(not stale and not remind, "before 15 min")
  stale, remind = hint({now = 1000 + 900})
  assert(stale and remind, "after 15 min with own changes")
  stale, remind = hint({now = 1000 + 900, ownChanged = false})
  assert(stale and not remind, "nothing of mine to upload: only the button")
  stale, remind = hint({now = 1000 + 900, combat = true})
  assert(stale and not remind, "no chat line in combat")
  stale, remind = hint({now = 1000 + 2000, hinted = 1000 + 900})
  assert(stale and not remind, "at most every 30 min")
  stale, remind = hint({now = 1000 + 900 + 1800, hinted = 1000 + 900})
  assert(remind, "again after 30 min")
end)

-- Turn-in place: "Detonation at a Distance" (92750) is listed under Westfall, both NPCs stand
-- in Stormwind (QuestieDB and warcraft.wiki.gg agree).
test("turn-in from QuestieDB only, other zone than listed", function()
  local t = C.TurnIn(nil, {npc = "Jasper Fel", zone = "Stormwind City"}, "Westfall")
  assert(t.npc == "Jasper Fel" and t.zone == "Stormwind City" and t.src == "db")
  assert(t.elsewhere == true and t.conflict == false)
end)

test("turn-in: client confirms, same zone as listed", function()
  local t = C.TurnIn({zone = "Stormwind City"}, {npc = "Jasper Fel", zone = "stormwind  city"}, "Stormwind City")
  assert(t.src == "client" and t.npc == "Jasper Fel" and not t.conflict and not t.elsewhere)
end)

test("turn-in: client and QuestieDB disagree, client wins with warning", function()
  local t = C.TurnIn({zone = "Stormwind City"}, {npc = "Gryan Stoutmantle", zone = "Westfall"}, "Westfall")
  assert(t.zone == "Stormwind City" and t.src == "client" and t.conflict == true and t.elsewhere == true)
  assert(t.npc == nil, "QuestieDB's NPC belongs to the contradicted zone")
  assert(t.dbNpc == "Gryan Stoutmantle" and t.dbZone == "Westfall")
end)

test("turn-in: nothing known", function()
  assert(C.TurnIn(nil, nil, "Westfall") == nil)
  assert(C.TurnIn({}, {}, nil) == nil)
end)

test("turn-in: unknown listed zone gives no hint", function()
  local t = C.TurnIn(nil, {npc = "Jasper Fel", zone = "Stormwind City"}, nil)
  assert(t.elsewhere == false)
end)

test("name in completion text", function()
  assert(C.NameInText("Return to Jasper Fel in Stormwind.", {"Sprite Jumpsprocket", "Jasper Fel"}) == "Jasper Fel")
  assert(C.NameInText("Kehrt zu Jasper Fel zurück.", {"Jasper", "Jasper Fel"}) == "Jasper Fel", "longest match")
  assert(C.NameInText("Return to someone.", {"Jasper Fel"}) == nil)
  assert(C.NameInText(nil, {"Jasper Fel"}) == nil and C.NameInText("x", nil) == nil)
end)

test("is here: area id first, else name", function()
  assert(C.IsHere("Stormwind City", 1519, {area = 1519, name = "x"}))
  assert(not C.IsHere("Stormwind City", 40, {area = 1519, name = "Stormwind City"}))
  assert(C.IsHere("Stormwind City", nil, {area = 1519, name = "Stormwind City"}))
  assert(not C.IsHere("Westfall", nil, {name = "Stormwind City"}) and not C.IsHere("a", 1, nil))
end)

test("turn-in sections: Stormwind and Westfall", function()
  local sw = {npc = "Jasper Fel", zone = "Stormwind City", area = 1519, elsewhere = true}
  local wf = {npc = "Gryan Stoutmantle", zone = "Westfall", area = 40, elsewhere = false}
  local entries = {
    {id = 92751, complete = false, listed = "Westfall", ti = sw},            -- open, turn-in SW
    {id = 92750, complete = true, listed = "Westfall", ti = sw},             -- done, turn-in SW
    {id = 300, complete = false, listed = "Westfall", ti = wf},              -- objective in Westfall
    {id = 301, complete = false, listed = "Stormwind City", objHere = true}, -- no turn-in known
    {id = 302, complete = true, listed = "Westfall", ti = wf},
  }
  local here, away = C.TurnInSections(entries, {area = 1519, name = "Stormwind City"})
  local ids = {}
  for _, e in ipairs(here) do ids[#ids + 1] = e.id .. e.reason:sub(1, 1) end
  assert(table.concat(ids, ",") == "92750t,92751t,301o", table.concat(ids, ","))
  assert(#away == 0)
  entries[3].objHere, entries[4].objHere = true, false   -- objHere is relative to the zone I am in
  here, away = C.TurnInSections(entries, {area = 40, name = "Westfall"})
  ids = {}
  for _, e in ipairs(here) do ids[#ids + 1] = e.id .. e.reason:sub(1, 1) end
  assert(table.concat(ids, ",") == "302t,300t", table.concat(ids, ","))
  assert(#away == 1 and away[1].id == 92750 and away[1].ti.zone == "Stormwind City")
end)

test("turn-in hints: once per finished quest", function()
  local hinted = {}
  local here = {{id = 1, complete = true, reason = "turnin"}, {id = 2, complete = false, reason = "turnin"},
    {id = 3, complete = false, reason = "objective"}}
  assert(eqList(C.TurnInHints(here, hinted), {1}))
  assert(#C.TurnInHints(here, hinted) == 0)
end)

-- Item 124: a friend's quest log counts like a turned-in quest; my own state per quest.
test("zone catch-up: friend's log, my state, my log skips filters", function()
  local facts = function(id) return ({[1] = {id = 1, lvl = 5, req = 1}, [2] = {id = 2, lvl = 5, req = 1},
    [3] = {id = 3, lvl = 5, req = 1}, [4] = {id = 4, lvl = 50, req = 45}, [5] = {id = 5, lvl = 5, req = 1}})[id] end
  local me = {quests = set({5}), log = set({2, 4}), ready = set({3}), lvl = 10}
  local others = {{char = "A", quests = set({1, 3, 5}), log = set({})}, {char = "B", quests = set({}), log = set({2, 4})}}
  local list = C.ZoneCatchUp(me, others, {1, 2, 3, 4, 5, 2, 1}, facts)
  local got = {}
  for _, e in ipairs(list) do got[#got + 1] = e.id .. ":" .. e.state .. ":" .. #e.holders .. ((e.inLog.B and ":B-log") or "") end
  -- 1 not accepted (A did it), 2 in my log (B has it in his log), 3 finished (A did it),
  -- 4 in my log although above my level (I have it already), 5 turned in by me: not listed;
  -- duplicate candidates count once
  -- 2 and 4: B only in his log, I am in mine: B is not further (owner 05.12.), not listed
  assert(eqList(got, {"1:new:1", "3:ready:1"}), table.concat(got, ","))
  local all = C.ZoneCatchUp(me, others, {1, 2, 3, 4}, facts, {mode = "all"})
  assert(#all == 0)
  others[2].quests[1] = true
  all = C.ZoneCatchUp(me, others, {1, 2, 3, 4}, facts, {mode = "all"})
  assert(#all == 1 and all[1].id == 1 and all[1].state == "new")
  -- without "log"/"ready" (old callers) everything is "new"
  local old = C.ZoneCatchUp({quests = set({}), lvl = 10}, {{char = "A", quests = set({1})}}, {1}, facts)
  assert(old[1].state == "new")
end)

-- Owner 05.12.: a quest shows only if at least one friend is further than I am.
-- Stages: not accepted < in the log < finished < turned in. All 4x4 pairs (me x one friend).
local STAGES = {"new", "log", "ready", "done"}
local function meAt(stage, id)
  return {quests = stage == "done" and set({id}) or set({}), log = stage == "log" and set({id}) or set({}),
    ready = stage == "ready" and set({id}) or set({}), lvl = 10}
end
-- A friend's "finished" is not in the protocol: only turned in (q) and log go over the wire, so a
-- finished friend arrives as "in the log".
local function friendAt(stage, id, char)
  return {char = char or "F", quests = stage == "done" and set({id}) or set({}),
    log = (stage == "log" or stage == "ready") and set({id}) or set({})}
end
local stageFacts = function(id) return {id = id, lvl = 5, req = 1} end
-- PROTOKOLL-LUECKE (known gap, owner/Bibi 05.12.): "friend finished, me in the log" should show,
-- but the protocol has no "finished" for friends yet. When the optional protocol field comes,
-- set FRIEND_READY_KNOWN = true and the cell must flip to shown.
local FRIEND_READY_KNOWN = false
test("stages 4x4: shown only if the friend is further", function()
  local bad = {}
  for mi, ms in ipairs(STAGES) do
    for fi, fs in ipairs(STAGES) do
      local want = fi > mi
      if ms == "log" and fs == "ready" and not FRIEND_READY_KNOWN then want = false end   -- PROTOKOLL-LUECKE
      local list = C.ZoneCatchUp(meAt(ms, 1), {friendAt(fs, 1)}, {1}, stageFacts)
      local got = #list == 1
      if got ~= want then bad[#bad + 1] = ("me=%s friend=%s want=%s got=%s"):format(ms, fs, tostring(want), tostring(got)) end
      if got then
        assert(list[1].state == ({new = "new", log = "log", ready = "ready"})[ms])
        assert(#list[1].holders == 1)
      end
    end
  end
  assert(#bad == 0, table.concat(bad, "; "))
end)

test("stages: PROTOKOLL-LUECKE friend finished, me in the log is not shown yet", function()
  local list = C.ZoneCatchUp(meAt("log", 1), {friendAt("ready", 1)}, {1}, stageFacts)
  assert(#list == 0, "the protocol now carries 'finished'? then flip FRIEND_READY_KNOWN")
end)

-- Guard for the owner's photos (05.12.): "... and that note you found" finished by me, both
-- friends only have it in the log; the Deadmines quests are in my log and in both friends' logs.
test("guard: me finished, friends only in the log -> not shown", function()
  local friends = {friendAt("log", 1, "Pater Amadeus"), friendAt("log", 1, "Tanja Tankstelle")}
  assert(#C.ZoneCatchUp(meAt("ready", 1), friends, {1}, stageFacts) == 0)
  assert(#C.ZoneCatchUp(meAt("ready", 1), friends, {1}, stageFacts, {mode = "all"}) == 0)
  assert(#C.ZoneCatchUp(meAt("log", 1), friends, {1}, stageFacts) == 0)
end)

test("stages: 'all others' = every friend with a known state is further", function()
  local A, B = friendAt("done", 1, "A"), friendAt("log", 1, "B")
  local list = C.ZoneCatchUp(meAt("new", 1), {A, B}, {1}, stageFacts)
  local all, some = C.Sections(list, 2)
  assert(#all == 1 and #some == 0)
  -- I am in the log: B (log) is not further, only A counts -> "some"; B still has it (dot)
  list = C.ZoneCatchUp(meAt("log", 1), {A, B}, {1}, stageFacts)
  all, some = C.Sections(list, 2)
  assert(#all == 0 and #some == 1 and #some[1].holders == 1 and some[1].holders[1] == "A")
  assert(some[1].has.A == "done" and some[1].has.B == "log")
  -- mode "all" needs every friend further
  assert(#C.ZoneCatchUp(meAt("log", 1), {A, B}, {1}, stageFacts, {mode = "all"}) == 0)
  -- a friend at my stage or behind me never counts
  assert(#C.ZoneCatchUp(meAt("ready", 1), {friendAt("new", 1), friendAt("log", 1, "G")}, {1}, stageFacts) == 0)
end)

-- Owner 05.12.: sections instead of words; friends without a state never count.
test("sections: all others on top, order turn in > in log > not accepted > level", function()
  local list = {
    {id = 1, lvl = 5, state = "new", holders = {"A", "B"}}, {id = 2, lvl = 9, state = "log", holders = {"A", "B"}},
    {id = 3, lvl = 9, state = "ready", holders = {"A", "B"}}, {id = 4, lvl = 3, state = "new", holders = {"A", "B"}},
    {id = 5, lvl = 1, state = "new", holders = {"A"}}, {id = 6, lvl = 8, state = "ready", holders = {"B"}},
  }
  local all, some = C.Sections(list, 2)   -- 2 friends with a known state (unknown ones not passed)
  local function ids(l) local t = {} for _, e in ipairs(l) do t[#t + 1] = e.id end return table.concat(t, ",") end
  assert(ids(all) == "3,2,4,1", ids(all))
  assert(ids(some) == "6,5", ids(some))
  local a1 = C.Sections(list, 1)           -- one known friend: everything he has is "all others"
  assert(#a1 == 6)
  local a0, s0 = C.Sections(list, 0)       -- nobody known: never "all"
  assert(#a0 == 0 and #s0 == 6)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
