"""Works out what is normal for each class, faction and region, from the working files.

usage: bench.py OUT.lua REGION=STATE...
Quarters of level 60 players with enough games: {bottom quarter, median, top quarter}. Healers (by spec, unless they kill like
the others) are a group of their own: "PRIEST+". Groups with few players borrow from the class over both factions.
"""
import collections, statistics, sys
from bg import *

MIN_MAP, MIN_ALL, ENOUGH = 10, 20, 80
METRICS = ("win", "kbg", "hkg", "dg", "kd", "objg")
HEAL = {c for c, _ in HEALERS}

def q(v, at=(.25, .5, .75)):
    v = sorted(v); n = len(v) - 1
    out = []
    for a in at:
        i = a * n; lo = int(i); out.append(v[lo] + (v[min(lo + 1, n)] - v[lo]) * (i - lo))
    return out

def metrics(b, objectives):
    g, w, kb, hk, d = b[:5]
    m = dict(win=w / g * 100, kbg=kb / g, hkg=hk / g, dg=d / g, kd=kb / max(d, 1), objg=sum(b[5:]) / g if objectives else 0)
    if hk: m["fin"] = kb / hk * 100
    return m

def region_tables(players):
    """{faction: {kind: {map: {metric: [q1, q2, q3]}}}}, players per cell, and the numbers for roles and duels."""
    rows = []      # faction, class, spec is healing, {map: metrics}
    single = {k: [[] for _ in range(n - 5)] for k, n in MAPS}
    duels = []
    for p in players.values():
        v = numbers(p) if p[BGS] > 0 and p[LVL] >= 60 and p[CLS] and p[FAC] else None
        if not v: continue
        if v[ALL + 2] + v[ALL + 3] >= 20: duels.append(v[ALL + 2] / (v[ALL + 2] + v[ALL + 3]) * 100)
        maps = {}; total = [0] * 5
        for (k, n), o in zip(MAPS, PLAYED):
            b = v[o:o + n]
            total = [x + y for x, y in zip(total, b)]
            if b[0] >= MIN_MAP:
                maps[k] = metrics(b, True)
                for i, x in enumerate(b[5:]): single[k][i].append(x / b[0])
        if total[0] >= MIN_ALL: maps["all"] = metrics(total, False)
        if maps: rows.append((p[FAC], p[CLS], (p[CLS], p[SPEC]) in HEALERS, maps))
    keys = [k for k, _ in MAPS] + ["all"]
    names = {k: [m for m in METRICS if m != "objg"] + ["fin"] if k == "all" else METRICS for k in keys}

    def table(select):
        cells = collections.defaultdict(lambda: collections.defaultdict(list))
        for r in rows:
            for kind in select(r):
                for k, m in r[3].items(): cells[(r[0], kind, k)]["n"].append(1); cells[("*", kind, k)]["n"].append(1); \
                    [(cells[(r[0], kind, k)][x].append(m[x]), cells[("*", kind, k)][x].append(m[x])) for x in names[k] if x in m]
        return {c: dict({x: q(v) for x, v in d.items() if x != "n" and v}, n=len(d["n"])) for c, d in cells.items()}

    # first pass: everyone without a healing spec; second: healers are those with one who kill less than that median
    plain = table(lambda r: () if r[2] else (r[1], "ANY"))
    def kinds(r):
        f, c, heals, maps = r
        if heals:
            m = maps.get("all") or next(iter(maps.values())); k = "all" if "all" in maps else next(iter(maps))
            ref = plain.get((f, c, k)) or plain.get(("*", c, k))
            if not ref or m["kbg"] < ref["kbg"][1]: return (c + "+", "ANY+")
        return (c, "ANY")
    t = table(kinds)
    out, n = {}, {}
    for f in ("H", "A"):
        out[f] = {}
        for c in CLASS_ORDER + ["ANY"] + sorted(x + "+" for x in HEAL) + ["ANY+"]:
            out[f][c] = {}
            for k in keys:
                own, both = t.get((f, c, k)), t.get(("*", c, k))
                any_own, any_both = t.get((f, "ANY" + c[-1:].replace(c[-1:], "+" if c.endswith("+") else ""), k)), t.get(("*", "ANY" + ("+" if c.endswith("+") else ""), k))
                n[(f, c, k)] = own["n"] if own else 0
                if own and (own["n"] >= ENOUGH or c.startswith("ANY")): cell = own
                elif both and any_own and any_both and both["n"] >= 20:
                    cell = {x: [b * (o / a if a else 1) for b, o, a in zip(both[x], any_own[x], any_both[x])] for x in names[k] if x in both}
                    if own:      # as much of the group itself as there is of it
                        w = own["n"] / ENOUGH
                        cell = {x: [a * w + b * (1 - w) for a, b in zip(own[x], v)] for x, v in cell.items() if x in own}
                else: cell = any_own or any_both
                if cell: out[f][c][k] = {x: cell[x] for x in names[k] if x in cell}
    roles = {k: [q(v, (.85,))[0] if len(v) >= 200 else None for v in single[k]] for k in single}
    return out, n, roles, q(duels, (.25, .5, .75, .9)) if len(duels) >= 200 else None, len(rows)

def num(x): return f"{x:.2f}".rstrip("0").rstrip(".") or "0"

def write(path, regions, today):
    out = ["-- What is normal: {bottom quarter, median, top quarter} of level 60 players, per game.",
           f"-- Worked out by tools/bench.py on {date_of(today).isoformat()} from Blizzard Entertainment's World of Warcraft API.",
           '-- "PRIEST+" are the healers of a class. win: win rate, kbg/hkg/dg/objg: killing blows, honorable kills, deaths and',
           "-- objectives per game, kd: killing blows per death, fin: share of kills that are killing blows.", "", "local _, ns = ...", ""]
    out.append("ns.MED = {")
    for region, (tab, n, roles, duel, count) in regions.items():
        for f, long in (("H", "Horde"), ("A", "Alliance")):
            out.append(f"\t{region.upper()}{long} = {{")
            for c, maps in tab[f].items():
                if not maps: continue
                out.append(f'\t\t["{c}"] = {{ ' + ", ".join(f"{k} = {{ " + ", ".join(f"{x} = {{{num(v[0])},{num(v[1])},{num(v[2])}}}" for x, v in m.items()) + " }" for k, m in maps.items()) + " },")
            out.append("\t},")
    out.append("}")
    first = next(iter(regions.values()))
    if first[3]: out.append("-- duel win rate of people with 20 or more duels: bottom quarter, median, top quarter, top tenth")
    if first[3]: out.append("ns.DUEL = { " + ", ".join(num(x) for x in first[3]) + " }")
    out.append("-- objectives per game that make a role: the top 15% for each objective, in the order of the map's objectives")
    out.append("ns.ROLE = { " + ", ".join(f"{k} = {{ " + ", ".join(num(x) if x else "false" for x in v) + " }" for k, v in first[2].items()) + " }")
    open(path, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")

if __name__ == "__main__":
    regions = {}
    for a in sys.argv[2:]:
        region, state = a.split("=")
        r = region_tables(load(state)[0])
        print(region, r[4], "players rated; smallest groups:", sorted((v, k) for k, v in r[1].items() if k[2] != "all")[:6])
        if r[4] >= 3000: regions[region] = r
    if not regions: sys.exit("not enough players")
    write(sys.argv[1], regions, day())
