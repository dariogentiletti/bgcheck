# How many characters the public BG boards know per realm (first page only) and what guild finder style sources exist.
import json, time, urllib.request
def j(u):
    try: return json.load(urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": "BGCheck/1.0"}), timeout=30))
    except Exception as e: return str(e)
for realm in ("eu-pvp","eu-pve","eu-rp-pvp","eu-rp","pvp","pve","rp-pvp","rp"):
    for f in ("Horde","Alliance"):
        r=j(f"https://pvpforeverwow.com/api/board?realm={realm}&board=bg&faction={f}&page=1"); print(realm,f,r.get("total") if isinstance(r,dict) else r, flush=True); time.sleep(1.6)
json.dump({}, open("out.json","w"))
