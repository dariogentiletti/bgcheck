import json, concurrent.futures as cf, time
from api import get, codes
t0 = time.time()
# endpoints that might list players or guilds
for ns, p in (("dynamic", "/data/wow/ruleset/index"), ("dynamic", "/data/wow/ruleset/1"), ("dynamic", "/data/wow/leaderboard/index"),
              ("dynamic", "/data/wow/pvp-region/index"), ("dynamic", "/data/wow/pvp-season/index"), ("dynamic", "/data/wow/pvp-rank/index"),
              ("dynamic", "/data/wow/honor/leaderboard"), ("dynamic", "/data/wow/battleground/index"), ("static", "/data/wow/battleground/index"),
              ("profile", "/data/wow/search/guild"), ("profile", "/data/wow/search/character"), ("dynamic", "/data/wow/search/guild"),
              ("profile", "/data/wow/guild/index"), ("profile", "/data/wow/guild/scripted"), ("profile", "/data/wow/guild/scripted/activity")):
    j = get(p, ns=ns); print(ns, p, json.dumps(j, ensure_ascii=False)[:600] if j else None, flush=True)
names = [l.strip() for l in open("names.txt", encoding="utf-8") if l.strip()]
def prof(n):
    s = n.replace(" ", "-").lower(); p = get("/profile/wow/character/" + s)
    if not p: return n, None
    g = p.get("guild") or {}
    return n, {"f": p["faction"]["type"][0], "l": p.get("level"), "g": g.get("name"), "gs": g.get("slug"), "login": p.get("last_login_timestamp"),
               "keys": sorted(p)}
with cf.ThreadPoolExecutor(6) as pool: res = dict(pool.map(prof, names))
print("profiles", sum(v is not None for v in res.values()), "of", len(names), dict(codes), round(time.time() - t0), flush=True)
k = next(v for v in res.values() if v); print(k)
guilds = {}
for v in res.values():
    if v and v["g"]: guilds.setdefault(v["g"], v["gs"])
print("guilds", len(guilds), list(guilds.items())[:6], flush=True)
def slug(n): return n.lower().replace("'", "").replace(" ", "-")
def ros(g):
    j = get(f"/data/wow/guild/{guilds[g] or slug(g)}/roster"); out = []
    for m in (j or {}).get("members", []):
        c = m["character"]; out.append([c.get("name"), c.get("surname"), c.get("level"), (c.get("playable_class") or {}).get("id"), (c.get("faction") or {}).get("type"), m.get("rank")])
    return g, (j or {}).get("guild", {}).get("faction", {}).get("type"), out, (sorted(j["members"][0]["character"]) if j and j.get("members") else None)
with cf.ThreadPoolExecutor(6) as pool: rs = list(pool.map(ros, list(guilds)))
print("roster keys", next((r[3] for r in rs if r[3]), None), flush=True)
json.dump({"profiles": res, "rosters": {r[0]: [r[1], r[2]] for r in rs}, "slugs": guilds}, open("out.json", "w"), ensure_ascii=False)
print("done", dict(codes), round(time.time() - t0))
