import base64, json, os, threading, time, urllib.error, urllib.parse, urllib.request, collections
RATE = float(os.environ.get("RATE", "1.4"))
cid, sec = os.environ["BLIZZARD_CLIENT_ID"].strip(), os.environ["BLIZZARD_CLIENT_SECRET"].strip()
r = urllib.request.Request("https://oauth.battle.net/token", b"grant_type=client_credentials",
    {"Authorization": "Basic " + base64.b64encode(f"{cid}:{sec}".encode()).decode()})
TOKEN = json.load(urllib.request.urlopen(r, timeout=30))["access_token"]
lock, next_at, codes = threading.Lock(), [0.0], collections.Counter()
def get(path, region="eu", ns="profile", raw=False):
    url = f"https://{region}.api.blizzard.com{urllib.parse.quote(path)}?namespace={ns}-forever-{region}&locale=en_US"
    for a in range(4):
        with lock:
            at = max(time.time(), next_at[0]); next_at[0] = at + 1 / RATE
        time.sleep(max(0, at - time.time()))
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"Authorization": "Bearer " + TOKEN}), timeout=30) as f:
                codes[200] += 1; return json.load(f)
        except urllib.error.HTTPError as e:
            codes[e.code] += 1
            if e.code in (400, 403, 404): return None
            time.sleep(15 if e.code == 429 else 2 + a * 3)
        except Exception as e:
            codes[type(e).__name__] += 1; time.sleep(2 + a * 3)
    return None
