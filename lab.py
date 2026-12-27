import json, random, collections, concurrent.futures as cf, urllib.request, urllib.parse, urllib.error, time
import api
from api import get, codes, TOKEN
random.seed(3)
p = get("/profile/wow/character/big-stickz"); print("PROFILE", json.dumps(p, ensure_ascii=False)[:2600])
r = get("/data/wow/guild/scripted/roster"); print("ROSTER", json.dumps({k: v for k, v in r.items() if k != "members"}, ensure_ascii=False)[:600]); print(json.dumps(r["members"][0], ensure_ascii=False)[:900])
def raw(url):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"Authorization": "Bearer " + TOKEN}), timeout=30) as f: return f.status, json.load(f)
    except urllib.error.HTTPError as e: return e.code, None
    except Exception as e: return str(e), None
for path in ("/data/wow/search/character?name_search=stickz", "/data/wow/search/profile?name=stickz", "/profile/wow/search/character?name=stickz", "/profile/wow/character/search?name=stickz",
             "/data/wow/search/guild?name=scripted", "/data/wow/search/realm?_page=1", "/data/wow/search/connected-realm?_page=1", "/profile/wow/character?name=stickz", "/data/wow/guild?name=scripted", "/data/wow/guild/", "/profile/wow/character/"):
    for ns in ("profile", "dynamic"):
        sep = "&" if "?" in path else "?"
        c, j = raw(f"https://eu.api.blizzard.com{path}{sep}namespace={ns}-forever-eu&locale=en_US"); print(ns, path, c, json.dumps(j)[:200] if j else ""); time.sleep(.7)
# guild names that top raiding guilds use in retail
hof = {}
c, j = raw("https://eu.api.blizzard.com/data/wow/journal-instance/index?namespace=static-eu&locale=en_US")
raids = ["uldir","battle-of-dazaralor","crucible-of-storms","the-eternal-palace","nyalotha-the-waking-city","castle-nathria","sanctum-of-domination","sepulcher-of-the-first-ones","vault-of-the-incarnates","aberrus-the-shadowed-crucible","amirdrassil-the-dreams-hope","nerubar-palace","liberation-of-undermine","manaforge-omega"]
for raid in raids:
    for f in ("horde","alliance"):
        c, j = raw(f"https://eu.api.blizzard.com/data/wow/leaderboard/hall-of-fame/{raid}/{f}?namespace=dynamic-eu&locale=en_US"); time.sleep(.7)
        for e in (j or {}).get("entries", []): hof.setdefault(e["guild"]["name"], e.get("region"))
print("hall of fame names", len(hof), collections.Counter(hof.values()), flush=True)
def slug(n): return n.lower().replace("'", "").replace(" ", "-")
sample = set(json.load(open("guilds_sample.json"))); hs = {slug(n) for n in hof}
print("recall on the 498 guilds", len(sample & hs), sorted(sample & hs)[:20])
sets = json.load(open("probe_sets.json")); sets["hof"] = random.sample(sorted(hs), min(200, len(hs)))
out = {}
def probe(s):
    j = get(f"/data/wow/guild/{s}/roster")
    if not j: return s, None
    m = j.get("members", []); return s, [j["guild"]["faction"]["type"][0], len(m), sum(x["character"].get("level", 0) >= 50 for x in m), sum(x["character"].get("level", 0) == 60 for x in m)]
for k, v in sets.items():
    with cf.ThreadPoolExecutor(6) as pool: res = dict(pool.map(probe, v))
    h = [x for x in res.values() if x]; out[k] = res
    print(k, "tried", len(v), "hits", len(h), "with 10+ at 50:", sum(x[2] >= 10 for x in h), "lvl50+ members", sum(x[2] for x in h), "lvl60", sum(x[3] for x in h), "H/A", collections.Counter(x[0] for x in h), flush=True)
json.dump({"probe": out, "hof": hof}, open("out.json", "w"), ensure_ascii=False); print(dict(codes))
