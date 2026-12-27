"""The last gate before a release: the packed lists as the addon itself reads them.

usage: check_data.py REGION_NUMBER DATA.lua [STATE]     (1 = US, 3 = EU)
Every player must be found by name and give a verdict; with STATE the numbers are compared with the working file.
"""
import os, random, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
region, data = int(sys.argv[1]), sys.argv[2]
src = open(os.path.join(HERE, "test_addon.py"), encoding="utf-8").read()
exec(src[:src.index("lua.execute(r'''\nlocal ev")])            # the pretend game and the addon, without the tests
lua.globals().SRC = open(data, encoding="utf-8", newline="").read()
lua.globals().REGION = region
lua.execute(r'''
function GetCurrentRegion() return REGION end
assert(loadstring(SRC, "@Data.lua"))()
UnitFactionGroup = function() return "Horde" end
frames[1]._scripts.OnEvent(nil, "ADDON_LOADED", "BGCheck")
local function find(fn, want, seen, d)
  if type(fn) ~= "function" or seen[fn] or d > 9 then return end
  seen[fn] = true
  local i = 1
  while true do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == want and v then return v end
    local r = find(v, want, seen, d + 1)
    if r then return r end
    i = i + 1
  end
end
local on = frames[1]._scripts.OnEvent
PUB = find(SlashCmdList.BGCHECK, "PublicRecord", {}, 0) or find(on, "PublicRecord", {}, 0)
INS = find(SlashCmdList.BGCHECK, "Insights", {}, 0) or find(on, "Insights", {}, 0) or find(tipHook, "Insights", {}, 0)
assert(PUB and INS, "addon functions not found")
''')
g = lua.globals()
names = lua.eval(r'''function() local t, n = {}, 0
  for _, l in pairs(BGCheckPublicStats) do for _, c in pairs(l.data) do for name in c:gmatch("\n([^|\n]+)|") do n = n + 1; t[n] = name end end end return t, n end''')()
names, total = list(names[0].values()), names[1]
print("players in the lists:", total)
assert total > 0
res = lua.eval(r'''function(list) local miss, bad, cnt, err, sixty = 0, 0, {}, nil, 0
  for _, name in ipairs(list) do
    local r = PUB(name)
    if not r or r.name ~= name then miss = miss + 1 else
      local ok, I = pcall(INS, r)
      if not ok then bad = bad + 1; err = name .. ": " .. tostring(I)
      elseif r.level == 60 and r.s.all.pg >= 20 then sixty = sixty + 1; cnt[I.verdict.text] = (cnt[I.verdict.text] or 0) + 1 end
    end
  end
  return miss, bad, cnt, err, sixty end''')
sample = names if len(names) <= 40000 else random.sample(names, 40000)
miss, bad, cnt, err, sixty = res(lua.table_from(sample))
share = {k: round(100 * v / max(1, sixty), 1) for k, v in dict(cnt).items()}
print("checked", len(sample), "not found", miss, "errors", bad, err or "", "| level 60 with 20+ games:", sixty, share)
assert miss == 0 and bad == 0, "the addon cannot read the lists"
if sixty > 3000: assert 2 <= share.get("Carry", 0) <= 14 and share.get("Weak", 0) <= 40, "verdicts are out of balance"
if len(sys.argv) > 3:
    sys.path.insert(0, os.path.join(HERE, "..", "tools"))
    from bg import *
    players = load(sys.argv[3])[0]
    by = {p[NAME]: p for p in players.values()}
    get = lua.eval('''function(n) local r = PUB(n); local s = r.s
      return r.class, r.faction, r.level, s.wsg.g, s.wsg.w, s.wsg.kb, s.wsg.hk, s.wsg.d, s.ab.g, s.ab.o[1], s.ab.o[2], s.av.hk, s.av.o[2], s.di.g, s.di.o[3], s.all.g, s.all.w, s.dw, s.dl, s.pot, s.band end''')
    for n in random.sample(sample, min(3000, len(sample))):
        p = by[n]; v = numbers(p); a = list(get(n))
        for (_, k), o in zip(MAPS, PLAYED):             # kills without a finished game are not packed
            if not max(v[o], v[o + 1]): v[o:o + k] = [0] * k
        want = [p[CLS], {"H": "Horde", "A": "Alliance"}[p[FAC]], p[LVL], max(v[0], v[1]), v[1], v[2], v[3], v[4], max(v[7], v[8]), v[12], v[13], v[17], v[20], max(v[21], v[22]), v[28], None, v[30], v[31], v[32], v[34], v[36]]
        assert all(x == y for x, y in zip(a, want) if y is not None), (n, a, want)
    print("numbers match the working file")
print("data ok")
