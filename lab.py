import json, random, collections, concurrent.futures as cf, urllib.request, urllib.parse, urllib.error, time
from api import get, codes, TOKEN
random.seed(11)
def raw(path, ns, region="eu"):
    url = f"https://{region}.api.blizzard.com{urllib.parse.quote(path)}?namespace={ns}-{region}&locale=en_US"
    time.sleep(.65)
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"Authorization": "Bearer " + TOKEN}), timeout=30) as f: return f.status, json.load(f)
    except urllib.error.HTTPError as e: return e.code, None
    except Exception as e: return str(e)[:80], None
def slug(n): return "-".join(n.lower().replace("'", "").split())
def probe(s):
    j = get(f"/data/wow/guild/{s}/roster")
    if not j: return s, None
    m = j.get("members", []); return s, [j["guild"]["faction"]["type"][0], len(m), sum(x["character"].get("level", 0) >= 50 for x in m)]
def test(label, names):
    names = sorted(set(names)); names = random.sample(names, min(120, len(names)))
    with cf.ThreadPoolExecutor(6) as pool: res = dict(pool.map(probe, [slug(n) for n in names]))
    h = [x for x in res.values() if x]
    print("==", label, "tried", len(names), "hits", len(h), "lvl50+", sum(x[2] for x in h), "with 10+:", sum(x[2] >= 10 for x in h), names[:12], flush=True)
def guilds_of(chars, ns):
    out = []
    for realm, name in chars:
        c, j = raw(f"/profile/wow/character/{realm}/{name.lower()}", ns)
        if j and j.get("guild"): out.append(j["guild"]["name"])
    return out
# retail mythic+ boards
c, j = raw("/data/wow/connected-realm/index", "dynamic"); crs = [x["href"].split("/connected-realm/")[1].split("?")[0] for x in (j or {}).get("connected_realms", [])]
print("retail connected realms", c, len(crs), crs[:5], flush=True)
chars = []
for cr in random.sample(crs, min(4, len(crs))):
    c, j = raw(f"/data/wow/connected-realm/{cr}/mythic-leaderboard/index", "dynamic"); lb = (j or {}).get("current_leaderboards", [])
    print("mythic index", cr, c, len(lb), json.dumps(lb[:1])[:200])
    if lb:
        p = lb[0]["key"]["href"].split("?")[0].split("blizzard.com")[1]; c, j = raw(p, "dynamic"); g = (j or {}).get("leading_groups", [])
        m = [(x["profile"]["realm"]["slug"], x["profile"]["name"]) for y in g for x in y["members"]]
        print("board", p, c, "groups", len(g), "members", len(m), "distinct", len(set(m))); chars += random.sample(sorted(set(m)), min(35, len(set(m))))
gr = guilds_of(chars, "profile"); print("retail characters", len(chars), "guilds", len(set(gr)), flush=True); test("retail", gr)
# classic versions
for ns in ("classic", "classic1x", "classicann"):
    c, j = raw("/data/wow/pvp-region/index", "dynamic-" + ns); print(ns, "pvp-region", c, json.dumps(j)[:300] if j else "")
    c2, k = raw("/data/wow/pvp-season/index", "dynamic-" + ns); print(ns, "pvp-season", c2, json.dumps(k)[:300] if k else "")
    c3, k3 = raw("/data/wow/connected-realm/index", "dynamic-" + ns); print(ns, "realms", c3, len((k3 or {}).get("connected_realms", [])))
    chars = []
    for r in (j or {}).get("pvp_regions", [])[:3]:
        rid = r["href"].split("/pvp-region/")[1].split("?")[0]
        c, s = raw(f"/data/wow/pvp-region/{rid}/pvp-season/index", "dynamic-" + ns); ids = [x["id"] for x in (s or {}).get("seasons", [])]
        print(ns, "region", rid, "seasons", ids)
        if not ids: continue
        c, b = raw(f"/data/wow/pvp-region/{rid}/pvp-season/{max(ids)}/pvp-leaderboard/index", "dynamic-" + ns)
        for x in (b or {}).get("leaderboards", [])[:4]:
            nm = x.get("name") or x["key"]["href"].split("/pvp-leaderboard/")[1].split("?")[0]
            c, e = raw(f"/data/wow/pvp-region/{rid}/pvp-season/{max(ids)}/pvp-leaderboard/{nm}", "dynamic-" + ns); en = (e or {}).get("entries", [])
            print(ns, nm, c, len(en), json.dumps(en[:1])[:300]); chars += [(y["character"]["realm"]["slug"], y["character"]["name"]) for y in en if y.get("character", {}).get("name")]
    if chars:
        chars = random.sample(sorted(set(chars)), min(130, len(set(chars)))); g = guilds_of(chars, "profile-" + ns); print(ns, "characters", len(chars), "guilds", len(set(g)), flush=True)
        if g: test(ns, g)
json.dump({}, open("out.json", "w")); print(dict(codes))
