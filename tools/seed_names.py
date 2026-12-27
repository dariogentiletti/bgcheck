"""One-off: starting list of character names (names only) from the public boards of pvpforeverwow.com.
usage: seed_names.py REGION OUT_DIR REALM..."""
import json, os, sys, time, urllib.request
region, out, realms = sys.argv[1], sys.argv[2], sys.argv[3:]
path = f"{out}/names-{region}.tsv"
os.makedirs(out, exist_ok=True)
have = {l.split("\t")[0] for l in open(path, encoding="utf-8")} if os.path.exists(path) else set()
def page(realm, faction, n):
    u = f"https://pvpforeverwow.com/api/board?realm={realm}&board=bg&faction={faction}&page={n}"
    for a in range(5):
        try: return json.load(urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": "BGCheck/1.0"}), timeout=30))
        except Exception as e: print(realm, faction, n, e, flush=True); time.sleep(15 * (a + 1))
    return None
with open(path, "a", encoding="utf-8") as f:
    for realm in realms:
        for faction in ("Horde", "Alliance"):
            n, low, added = 1, 0, 0
            while True:
                j = page(realm, faction, n)
                if j is None: sys.exit(f"stopped at {realm} {faction} {n}")
                rows = j["rows"]
                if n == 1: print(realm, faction, "total", j["total"], flush=True)
                big = 0
                for r in rows:
                    if (r.get("l") or {}).get("bgPlayed", 0) < 5: continue
                    big += 1
                    s = r["name"].strip().replace(" ", "-").lower()
                    if s not in have: have.add(s); added += 1; f.write(f"{s}\t{r['name']}\t\t-1\n")
                low = low + 1 if big < 3 else 0
                if not rows or low >= 3 or n * j["size"] >= j["total"]: break
                n += 1; time.sleep(1.6)
            print(realm, faction, "pages", n, "names", added, flush=True)
