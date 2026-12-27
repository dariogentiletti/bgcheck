"""One-off: turns the lists of version 1.1.0 (branch data) into the new working file. usage: import_old.py OLD_DIR REGION STATE"""
import datetime, re, sys
from bg import *
old, region, state = sys.argv[1:4]
players, guilds, meta = load(state)
n = 0
# old order of the numbers was the same, without a change in the statistics
for f, fac in (("Horde", "H"), ("Alliance", "A")):
    text = open(f"{old}/BGCheck_Data/{region.upper()}_{f}.lua", encoding="utf-8").read()
    read = day(datetime.date.fromisoformat(re.search(r'date = "([\d-]+)"', text)[1]))
    for m in re.finditer(r"^([^|\n]+)\|([A-Z]+)\|(\d*)\|(\d*)\|([^|\n]*)\|([\d,]*)$", text, re.M):
        name, cls, lvl, rank, spec, nums = m.groups(); v = [int(x or 0) for x in nums.split(",")]
        if len(v) != len(IDS): continue
        known = players.get(slug(name))
        if known and known[BGS] > 0 and known[CHECK] >= read: continue
        p = players[slug(name)] = known or list(NEW)
        p[GUILD] = p[GUILD] or "?"
        p[NAME], p[CLS], p[FAC], p[LVL], p[BGS], p[CHECK], p[FULL], p[RANK], p[SPEC], p[NUMS] = \
            name, cls, fac, int(lvl or 0), max(v[ALL], sum(v[i] for i in PLAYED)), read, read, int(rank or 0), spec_name(cls, spec), nums
        n += 1
for row in open(f"{old}/names-{region}.tsv", encoding="utf-8"):
    s, name, when, games = row.rstrip("\n").split("\t")
    p = players.get(s)
    if p and (p[CHECK] or not when): continue
    if not p: p = players[s] = list(NEW); p[NAME] = name
    if when and int(games) == 0: p[BGS], p[CHECK], p[EVERY] = 0, day(datetime.date.fromisoformat(when)), 24
    elif when: p[GUILD] = p[GUILD] or "?"       # a few battlegrounds: not in the old lists, worth reading
save(state, players, guilds, meta); print("imported", n, "with statistics,", len(players), "names")
