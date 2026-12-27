# Checks the Blizzard API key and prints what a few characters return.
import base64, json, os, sys, time, urllib.request, urllib.error, urllib.parse
cid, sec = os.environ.get("BLIZZARD_CLIENT_ID", "").strip(), os.environ.get("BLIZZARD_CLIENT_SECRET", "").strip()
print("id set:", bool(cid), "secret set:", bool(sec))
req = urllib.request.Request("https://oauth.battle.net/token", b"grant_type=client_credentials",
    {"Authorization": "Basic " + base64.b64encode(f"{cid}:{sec}".encode()).decode()})
try:
    tok = json.load(urllib.request.urlopen(req, timeout=30))["access_token"]
except urllib.error.HTTPError as e:
    sys.exit(f"token refused: HTTP {e.code}")
print("token ok")
def get(path):
    u = "https://eu.api.blizzard.com" + urllib.parse.quote(path) + "?namespace=profile-forever-eu&locale=en_US"
    t = time.time()
    try:
        r = urllib.request.urlopen(urllib.request.Request(u, headers={"Authorization": "Bearer " + tok}), timeout=30)
        return r.status, json.load(r), time.time() - t
    except urllib.error.HTTPError as e:
        return e.code, None, time.time() - t
for slug in sys.argv[1:]:
    base = "/profile/wow/character/" + slug
    c, j, t = get(base)
    print("\n==", slug, "profile", c, round(t, 2), {k: (v if not isinstance(v, dict) else v.get("name") or v.get("type") or "{}") for k, v in (j or {}).items()} if j else "")
    c, j, t = get(base + "/pvp-summary"); print("pvp", c, json.dumps(j)[:500] if j else "")
    c, j, t = get(base + "/achievements/statistics"); print("stats", c, round(t, 2))
    def walk(n, p=""):
        for s in n.get("statistics", []):
            if "Player vs" in p or "attleground" in p or "PvP" in p or s["id"] in (588, 319, 320) or "healing" in s["name"].lower() or "damage" in s["name"].lower():
                print(p, "|", s["id"], s["name"], s.get("quantity"))
        for k in ("categories", "sub_categories"):
            for x in n.get(k, []): walk(x, p + "/" + x["name"])
    if j: walk(j)
