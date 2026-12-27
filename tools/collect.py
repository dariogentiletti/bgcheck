"""Builds BGCheck_Data: lifetime battleground statistics of WoW Forever players, from the Blizzard API.

usage: collect.py REGION OUT_DIR [--limit N] [--hours H]
OUT_DIR keeps names-REGION.tsv (slug, name, last check, battlegrounds) and BGCheck_Data/. Statistics that could
not be read again for 28 days are dropped, as Blizzard's API terms ask for a refresh within 30 days.
"""
import argparse, base64, collections, concurrent.futures as cf, datetime, json, os, re, sys, threading, time
import urllib.error, urllib.parse, urllib.request

MIN_BG = 5
RATE = 9.0            # requests a second; the API allows 36,000 an hour
KEEP_DAYS = 28
IDS = [
    # wsg: played won kb hk deaths caps returns
    52, 105, 1497, 1115, 56, 395, 586,
    # ab: played won kb hk deaths assaulted defended
    55, 51, 1496, 1114, 59, 64348, 64349,
    # av: played won kb hk deaths towers captured, defended
    53, 49, 1495, 1113, 57, 394, 393,
    # di: played won kb hk deaths flags captured, assaulted, defended
    64179, 64176, 64181, 64180, 64182, 64352, 64350, 64351,
    # all: played won, duels won lost, honorable kills, health potions, healthstones, bandages
    839, 840, 319, 320, 588, 345, 812, 344,
]
CLASSES = {1: "WARRIOR", 2: "PALADIN", 3: "HUNTER", 4: "ROGUE", 5: "PRIEST", 7: "SHAMAN", 8: "MAGE", 9: "WARLOCK", 11: "DRUID"}

ap = argparse.ArgumentParser()
ap.add_argument("region"); ap.add_argument("out")
ap.add_argument("--limit", type=int, default=0); ap.add_argument("--hours", type=float, default=5)
args = ap.parse_args()
REGION, START = args.region, time.time()
DEADLINE = START + args.hours * 3600
TODAY = datetime.date.today()

cid, sec = os.environ["BLIZZARD_CLIENT_ID"].strip(), os.environ["BLIZZARD_CLIENT_SECRET"].strip()
r = urllib.request.Request("https://oauth.battle.net/token", b"grant_type=client_credentials",
    {"Authorization": "Basic " + base64.b64encode(f"{cid}:{sec}".encode()).decode()})
TOKEN = json.load(urllib.request.urlopen(r, timeout=30))["access_token"]

lock, next_at, codes = threading.Lock(), [0.0], collections.Counter()

def get(path):
    url = f"https://{REGION}.api.blizzard.com{urllib.parse.quote(path)}?namespace=profile-forever-{REGION}&locale=en_US"
    for attempt in range(4):
        with lock:
            at = max(time.time(), next_at[0]); next_at[0] = at + 1 / RATE
        time.sleep(max(0, at - time.time()))
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"Authorization": "Bearer " + TOKEN}), timeout=30) as f:
                codes[200] += 1
                return json.load(f)
        except urllib.error.HTTPError as e:
            codes[e.code] += 1
            if e.code in (403, 404): return None
            time.sleep(10 if e.code == 429 else 2 + attempt * 3)
        except Exception as e:
            codes[type(e).__name__] += 1
            time.sleep(2 + attempt * 3)
    raise IOError("no answer")

def slug(name): return name.strip().replace(" ", "-").lower()

def statistics(node, out):
    for s in node.get("statistics", []): out[s["id"]] = int(s.get("quantity") or 0)
    for k in ("categories", "sub_categories"):
        for x in node.get(k, []): statistics(x, out)
    return out

def main_spec(j):
    best, points = "", 0
    for group in (j or {}).get("specialization_groups", []) or [j or {}]:
        if group.get("is_active") is False: continue
        for s in group.get("specializations", []):
            if (s.get("spent_points") or 0) > points: best, points = s.get("specialization_name") or "", s["spent_points"]
    return best

guilds = set()

def read(sl, name):
    """(slug, name, battlegrounds, faction, line); battlegrounds None when the character is gone."""
    base = "/profile/wow/character/" + sl
    st = get(base + "/achievements/statistics")
    if not st: return sl, name, None, None, None
    v = statistics(st, {})
    bgs = max(v.get(839, 0), v.get(52, 0) + v.get(55, 0) + v.get(53, 0) + v.get(64179, 0))
    if bgs < MIN_BG: return sl, name, bgs, None, None
    p = get(base)
    if not p: return sl, name, None, None, None
    if p.get("surname"): name = p["name"] + " " + p["surname"]
    if p.get("guild", {}).get("slug"): guilds.add(p["guild"]["slug"])
    pvp = get(base + "/pvp-summary") or {}
    if not v.get(588): v[588] = pvp.get("honorable_kills") or 0      # missing for a few characters
    spec = main_spec(get(base + "/specializations"))
    cls = CLASSES.get(p["character_class"]["id"])
    if not cls or not name or re.search(r"[|\]\n]", name): return sl, name, bgs, None, None
    nums = ",".join(str(v.get(i) or "") for i in IDS)
    return sl, name, bgs, p["faction"]["type"].title(), f"{name}|{cls}|{p.get('level', '')}|{pvp.get('pvp_rank') or ''}|{spec}|{nums}"

# what is known already
os.makedirs(args.out + "/BGCheck_Data", exist_ok=True)
NAMES = f"{args.out}/names-{REGION}.tsv"
known, lines = {}, {}      # slug -> [name, day, bgs]; slug -> (faction, line)
if os.path.exists(NAMES):
    for row in open(NAMES, encoding="utf-8"):
        a = row.rstrip("\n").split("\t")
        if len(a) == 4: known[a[0]] = [a[1], a[2], int(a[3] or -1)]
for faction in ("Horde", "Alliance"):
    f = f"{args.out}/BGCheck_Data/{REGION.upper()}_{faction}.lua"
    if os.path.exists(f):
        for m in re.finditer(r"^([^|\n]+)\|[A-Z]+\|.*$", open(f, encoding="utf-8").read(), re.M):
            lines[slug(m[1])] = (faction, m[0])

week = (TODAY - datetime.timedelta(days=5)).isoformat()
def turn(s):
    """Players in the lists come first when their numbers are a few days old, then new names, then the rest."""
    day = known[s][1]
    return (0 if s in lines and day < week else 1 if not day else 2, day)
queue = sorted((s for s in known if known[s][1] < week), key=turn)
if args.limit: queue = queue[:args.limit]
print(f"{len(known)} names, {len(lines)} with statistics, reading {len(queue)}", flush=True)

def work(batch):
    done = 0
    with cf.ThreadPoolExecutor(12) as pool:
        for i in range(0, len(batch), 240):
            if time.time() > DEADLINE: break
            jobs = [pool.submit(read, s, known[s][0]) for s in batch[i:i + 240]]
            for j in jobs:
                try: sl, name, bgs, faction, line = j.result()
                except Exception as e: codes["failed"] += 1; continue
                done += 1
                known[sl] = [name, TODAY.isoformat(), -1 if bgs is None else bgs]
                if line: lines[sl] = (faction, line)
                else: lines.pop(sl, None)
            if i % 2400 == 0: print(f"{done}/{len(batch)}  {time.time() - START:.0f}s  {dict(codes)}", flush=True)
    return done

done = work(queue)

# guild mates of everyone we know, for new names
new = []
def roster(g):
    out = []
    for m in (get(f"/data/wow/guild/{g}/roster") or {}).get("members", []):
        c = m.get("character", {})
        n = c.get("name", "") + (" " + c["surname"] if c.get("surname") else "")
        s = c.get("slug") or slug(n)
        if c.get("level", 0) >= 50 and s and s not in known: out.append((s, n))
    return out
with cf.ThreadPoolExecutor(12) as pool:
    todo = sorted(guilds)
    for i in range(0, len(todo), 240):
        if time.time() > DEADLINE: break
        for j in [pool.submit(roster, g) for g in todo[i:i + 240]]:
            try: new += j.result()
            except Exception: codes["failed"] += 1
for s, n in new: known.setdefault(s, [n, "", -1])
fresh = [s for s in known if not known[s][1]]
print(f"{len(guilds)} guilds, {len(fresh)} new names, e.g. {fresh[:3]}", flush=True)
done += work(fresh[:args.limit] if args.limit else fresh)

# too old: gone from the lists until they can be read again
old = (TODAY - datetime.timedelta(days=KEEP_DAYS)).isoformat()
for s in [s for s in lines if s not in known or known[s][1] < old]: del lines[s]

with open(NAMES, "w", encoding="utf-8") as f:
    for s in sorted(known): f.write("\t".join([s, known[s][0], known[s][1], str(known[s][2])]) + "\n")
counts = collections.Counter()
for faction in ("Horde", "Alliance"):
    chunks = collections.defaultdict(list)
    for s in sorted(lines):
        if lines[s][0] == faction:
            c = lines[s][1][0]
            chunks[c.lower() if re.match("[A-Za-z]", c) else "_"].append(lines[s][1]); counts[faction] += 1
    with open(f"{args.out}/BGCheck_Data/{REGION.upper()}_{faction}.lua", "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Data source: Blizzard Entertainment, World of Warcraft API. Built by tools/collect.py.\n")
        f.write("BGCheckPublicStats = BGCheckPublicStats or {}\n")
        f.write(f'BGCheckPublicStats["{REGION}{faction}"] = {{\n\tdate = "{TODAY.isoformat()}",\n\tfaction = "{faction}",\n\tdata = {{\n')
        for k in sorted(chunks): f.write(f'\t\t["{k}"] = [[\n\n' + "\n".join(chunks[k]) + "\n]],\n")
        f.write("\t},\n}\n")
print(f"read {done}; {dict(counts)}; {len(known)} names; {time.time() - START:.0f}s; {dict(codes)}")
if done and codes["failed"] > done: sys.exit("too many failures")
