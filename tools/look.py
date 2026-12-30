"""Totals about the working data that help to decide where to search next. Prints numbers only, no names of players.
usage: look.py STATE INBOX"""
import collections, sys, zlib
from bg import *
from crawl import unsqueeze

players, guilds, meta = load(sys.argv[1])
tried = unsqueeze(meta["tried names"]) if meta.get("tried names") else set()
guessed = lambda g: zlib.crc32(g.encode()) in tried
active = collections.Counter(p[GUILD] for p in players.values() if p[BGS] >= 5 and p[LVL] >= 60)
inbox = [l.rstrip("\n") for l in open(sys.argv[2], encoding="utf-8") if l[:2] in ("b ", "w ", "g ")]
seen = {guild_slug(l[2:]) for l in inbox if l[0] == "g"}
exist = [g for g in seen if g in guilds and guilds[g][GDAY]]
pct = lambda a, b: f"{a:,} of {b:,} ({100 * a // max(1, b)}%)"
print("guilds seen in the game:", len(seen), "| exist:", len(exist), "| would have been found by trying names:", pct(sum(map(guessed, exist)), len(exist)))
met = [players[slug(l[2:])] for l in inbox if l[0] in "bw" and slug(l[2:]) in players]
for fac in "HA":
    a = [p for p in met if p[FAC] == fac and p[BGS] >= 5 and p[LVL] >= 60]
    print(f"level 60 met in the game with 5+ battlegrounds, {'Horde' if fac == 'H' else 'Alliance'}:", len(a), "| in a guild that trying names found:", pct(sum(guessed(p[GUILD]) for p in a), len(a)), "| no guild:", sum(p[GUILD] in ("", "?") for p in a))
own = [g for g in guilds if not guessed(g)]
print("guilds:", len(guilds), "| found by trying names:", len(guilds) - len(own), "| only through players:", len(own))
for what, group in (("by trying names", [g for g in guilds if guessed(g)]), ("only through players", own)):
    n = collections.Counter(min(4, g.count("-") + 1) for g in group)
    print(f"{what}: words per name", {k: f"{100 * v // len(group)}%" for k, v in sorted(n.items())}, "| active level 60 players in them", sum(active[g] for g in group), "| none:", sum(not active[g] for g in group))
first, last = collections.Counter(), collections.Counter()
for g in guilds:
    w = g.split("-")
    if len(w) > 1: first[w[0]] += 1; last[w[-1]] += 1
two = [g.split("-") for g in own if g.count("-") == 1]
for n in (50, 100, 200, 400, 800):
    f, l = {w for w, _ in first.most_common(n)}, {w for w, _ in last.most_common(n)}
    print(f"two-word names made of the {n} most common first and last words: {pct(sum(a in f and b in l for a, b in two), len(two))} for {n * n:,} questions")
print("common first words:", " ".join(w for w, _ in first.most_common(60)))
print("common last words:", " ".join(w for w, _ in last.most_common(60)))
lv = collections.Counter((p[LVL] // 10 * 10, "read" if p[CHECK] else "not read") for p in players.values() if p[CLS])
print("levels:", dict(sorted(lv.items())))
