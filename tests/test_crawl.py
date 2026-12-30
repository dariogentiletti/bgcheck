"""The collector against an invented world: finds players through guilds, keeps active ones fresh, forgets old data."""
import collections, os, random, re, sys, tempfile, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
import bg, crawl
from bg import *

random.seed(5)
class World:
    """A pretend Blizzard API."""
    def __init__(self):
        self.calls, self.codes, self.chars, self.guilds = 0, collections.Counter(), {}, {}
        for g in range(120):
            name = self.guild(g)
            self.guilds[guild_slug(name)] = [name, "HORDE" if g % 2 else "ALLIANCE", []]
        for i in range(4000):
            n = f"Name{i} Sur{i}"; g = None if i % 14 == 0 else guild_slug(self.guild(int(120 * random.random() ** 2)))
            active = random.random() < 0.4
            c = dict(name=n, cls=random.choice(list(CLASSES)), lvl=60 if random.random() < .7 else random.randint(8, 59), guild=g, fac=self.guilds[g][1] if g else random.choice(["HORDE", "ALLIANCE"]),
                     games=random.randint(1, 300) if active else 0, pace=random.choice([0, 0, 1, 3, 10]) if active else 0)
            self.chars[slug(n)] = c
            if g: self.guilds[g][2].append(slug(n))
    def guild(self, g): return f"Guild {g}" if g < 110 else "Band " + chr(65 + g - 110) * 3
    def step(self):
        for c in self.chars.values(): c["games"] += c["pace"]
    def get(self, path, namespace="profile-forever", locale="x"):
        self.calls += 1; self.codes[200] += 1
        a = path.split("/")
        if "hall-of-fame" in path: return {"entries": [{"guild": {"name": n, "realm": {"name": "Realm"}}} for n in ("Band AAA", "Not There")]} if a[-1] == "horde" and a[-2] == "uldir" else None
        if namespace == "static":
            return {"achievements": [{"id": 1, "name": {"en_GB": "Band BBB", "de_DE": "Kein Haus", "xx_XX": "Band CCC"}}, {"id": 2, "name": {"en_GB": "Level 10"}}]} if "achievement" in path else None
        if "/pvp-season" in path or "/pvp-region" in path:
            link = lambda x: {"href": f"https://eu.api.blizzard.com/data/wow/pvp-season/{x}?namespace=x"}
            if namespace != "dynamic-classic" or "region" in path: return None
            if path.endswith("pvp-season/index"): return {"_links": {"self": link("")}, "seasons": [{"key": link("7")}], "current_season": {"key": link("9"), "id": 9}}
            if path.endswith("/9"): return {"leaderboards": link("9/pvp-leaderboard/index"), "rewards": link("9/pvp-reward/index")}
            if path.endswith("leaderboard/index"): return {"leaderboards": [{"key": link("9/pvp-leaderboard/3v3"), "name": "3v3"}]}
            assert path.endswith("/3v3"), path
            return {"entries": [{"character": {"name": "Old", "realm": {"slug": "vanilla"}}, "rank": 1}]}
        if namespace == "profile-classic": return {"guild": {"name": "Band DDD"}} if a[4:6] == ["vanilla", "old"] else None
        if path == "/data/wow/realm/index": return {"realms": [{"name": {"en_GB": "Realm"}}]}
        if namespace == "dynamic":       # the retail game: 3 realms, 2 boards each, 60 characters on a board
            if path.endswith("connected-realm/index"): return {"connected_realms": [{"href": f"https://eu.api.blizzard.com/data/wow/connected-realm/{i}?namespace=x"} for i in range(3)]}
            if path.endswith("leaderboard/index"): return {"current_leaderboards": [{"key": {"href": f"https://eu.api.blizzard.com/data/wow/connected-realm/{a[4]}/mythic-leaderboard/{d}/period/9?namespace=x"}} for d in range(2)]}
            return {"leading_groups": [{"members": [{"profile": {"name": f"R{a[4]}x{a[6]}x{g}x{m}", "realm": {"slug": "realm"}}} for m in range(5)]} for g in range(12)]}
        if namespace == "profile":
            return {"guild": {"name": f"Guild {(sum(map(ord, a[5])) * 7919) % 240}"}} if a[5][-1] != "3" else {}
        if "guild" in a:
            g = self.guilds.get(a[4])
            if not g: return None
            return {"guild": {"name": g[0], "faction": {"type": g[1]}}, "members": [{"character": {"name": self.chars[s]["name"].split()[0], "surname": self.chars[s]["name"].split()[1], "slug": s,
                    "level": self.chars[s]["lvl"], "playable_class": {"id": self.chars[s]["cls"]}}} for s in g[2] if s in self.chars]}
        c = self.chars.get(a[4])
        if not c or c["lvl"] < 10: return None
        if a[-1] == "statistics":
            n = c["games"]
            return {"categories": [{"statistics": [{"id": 839, "quantity": n}, {"id": 52, "quantity": n}, {"id": 105, "quantity": n // 2}, {"id": 1115, "quantity": n * 30}]}]}
        if a[-1] == "pvp-summary": return {"pvp_rank": 5, "honorable_kills": c["games"] * 40}
        if a[-1] == "specializations": return {"specializations": [{"specialization_name": SPECS[CLASSES[c["cls"]]][2], "spent_points": 31}]}
        first, last = c["name"].split()
        r = {"name": first, "surname": last, "character_class": {"id": c["cls"]}, "faction": {"type": c["fac"]}, "level": c["lvl"]}
        if c["guild"]: r["guild"] = {"name": self.guilds[c["guild"]][0], "slug": c["guild"]}
        return r

w = World(); tmp = tempfile.mkdtemp(); path = tmp + "/s.gz"; box = tmp + "/inbox"
seen = random.sample([c["name"] for c in w.chars.values() if c["games"] and c["lvl"] >= 10], 150)
open(box, "w").write("\n".join("b " + n for n in seen) + "\nb Nobody Here\nw Bad|Name\ng Guild 7\n")
want = {s for s, c in w.chars.items() if c["games"] and c["lvl"] >= 10}
open_guilds = {w.chars[slug(n)]["guild"] for n in seen} | {"guild-7"}
reach = {s for s in want if w.chars[s]["guild"] in open_guilds and w.chars[s]["guild"] or w.chars[s]["name"] in seen}
used = []
private = {slug(seen[5]), next(s for s in reach if w.chars[s]["name"] not in seen)}      # these ask to be left out on day 4
out = {crawl.mark("eu", s) for s in private}
for d in range(1, 46):
    players, guilds, meta = bg.load(path)
    c = crawl.Crawl(w, players, guilds, meta, d, "eu", out if d > 3 else ()); c.expire(); c.inbox(box)
    before = w.calls
    c.run(time.time() + 60, max_calls=before + 2500)
    used.append(w.calls - before)
    bg.save(path, players, guilds, meta)
    if d == 20:      # someone renames, someone quits a guild
        gone = next(s for s in reach if w.chars[s]["guild"] and s != mover); g = w.chars[gone]["guild"]; w.guilds[g][2].remove(gone); del w.chars[gone]; want.discard(gone); reach.discard(gone)
    if d == 10:      # someone joins a guild that nobody knows
        mover = next(s for s in reach if w.chars[s]["guild"] and w.chars[s]["games"] > 20 and s not in private); w.guilds[w.chars[mover]["guild"]][2].remove(mover)
        w.guilds["secret-society"] = ["Secret Society", w.guilds[w.chars[mover]["guild"]][1], [mover, "hidden-one"]]; w.chars[mover]["guild"] = "secret-society"
        w.chars["hidden-one"] = dict(name="Hidden One", cls=1, lvl=60, guild="secret-society", fac="HORDE", games=50, pace=0)
    w.step()
players, guilds, meta = bg.load(path)
assert players[mover][GUILD] == "secret-society" and players["hidden-one"][BGS] == 50, "did not follow a player to a new guild"
got = {s for s, p in players.items() if p[BGS] > 0 and p[CHECK]}
assert not private & set(players), "a player who asked to be left out is still there"
reach -= private
print("reachable", len(reach), "found", len(got & reach), "calls a day", used[:6], "...", used[-6:])
assert len(got & reach) >= 0.99 * len(reach), "players missing"
assert gone not in got, "a deleted character is still listed"
assert max(45 - players[s][CHECK] for s in got) < crawl.KEEP, "old data kept"
fast = [45 - players[s][CHECK] for s in got if w.chars.get(s, {}).get("pace", 0) >= 10 and w.chars[s]["games"] < 700]
slow = [players[s][EVERY] for s in got if w.chars.get(s) and w.chars[s]["pace"] == 0]
err = sorted((w.chars[s]["games"] - w.chars[s]["pace"] - players[s][BGS]) / max(1, w.chars[s]["games"]) for s in got if s in w.chars)
print("days since read, busy players:", sum(fast) / len(fast), " idle interval:", sum(slow) / len(slow), " typical error %.3f, worst 5%% %.3f" % (err[len(err) // 2], err[int(.95 * len(err))]))
assert err[int(.95 * len(err))] < 0.15, "numbers too old"
late = max(45 - players[s][CHECK] for s in got if s in w.chars)
print("longest since a reading:", late, "days")
assert late <= crawl.MAX_DAYS, "someone waited longer than promised"
assert sum(slow) / len(slow) == crawl.MAX_DAYS and sum(used[-10:]) / 10 < 1500, "reads idle players too often"
p = players[slug(seen[0])]; assert p[CLS] and p[SPEC] and p[RANK] == 5 and p[SEEN], p

# finding guilds without any player to start from: words, then retail guild names
w2 = World(); players, guilds, meta = {}, {}, {}
c = crawl.Crawl(w2, players, guilds, meta, 1); c.words = iter(["nothing", "guild-3", "guild-4"])
c.run(time.time() + 60, max_calls=6000, max_discover=1500)
print("guilds found from nothing:", len(guilds), "of", len(w2.guilds), dict(c.count))
assert "guild-3" in guilds and len(guilds) >= 20 and c.count["new with battlegrounds"] > 300, "discovery does not work"
assert c.count["noprobe"] > 0 and not any(g.startswith("nothing") for g in guilds)
assert "band-ddd" in guilds and c.score["classic"] == [2, 1, 1], "guild names from the ladders of Classic"
assert "band-aaa" in guilds and "band-bbb" in guilds and "band-ccc" not in c.source and "level-10" not in c.source, "names from the retail game"
assert guilds["band-aaa"][GNAME] == "Band AAA" and c.score["hall"][1:] == [2, 1] and c.score["word"][1:] == [3, 2], c.score
c.remember(); tried = c.count["guild names tried"]
again = crawl.Crawl(w2, players, guilds, meta, 2); again.words = iter(["nothing", "guild-3", "guild-5"])
again.run(time.time() + 60, max_calls=12000, max_discover=1500)
print(c.score, c.luck(), "| next day:", again.count["guild names tried"], again.luck())
assert again.count["guild names tried"] < tried / 4 and again.score["word"][1] <= 4, "tries the same names again"

# guilds that nobody could guess, found through characters with common names
w3 = World(); w3.chars, w3.guilds = {}, {}
F, L = [f"first{i}" for i in range(150)], [f"last{i}" for i in range(200)]
for g in range(200): w3.guilds[f"q{g * 7919 % 9973}-of-z{g}"] = [f"Q{g * 7919 % 9973} of Z{g}", "HORDE", []]
G = list(w3.guilds)
while len(w3.chars) < 6000:
    n = f"{F[int(150 * random.random() ** 2)]} {L[int(200 * random.random() ** 2)]}"
    if n in w3.chars or slug(n) in w3.chars: continue
    g = random.choice(G) if random.random() < 0.8 else None
    w3.chars[slug(n)] = dict(name=n, cls=1, lvl=60, guild=g, fac="HORDE", games=random.choice([0, 40]), pace=0)
    if g: w3.guilds[g][2].append(slug(n))
players, guilds, meta = {}, {g: [w3.guilds[g][0], "H", 0, 0, 0] for g in G[:20]}, {}      # one guild in ten is known
c = crawl.Crawl(w3, players, guilds, meta, 1); c.run(time.time() + 60, max_calls=5000)
c.words = iter(()); known = len(guilds); listed = sum(p[BGS] >= 5 for p in players.values()) / sum(x["games"] > 0 for x in w3.chars.values())
c = crawl.Crawl(w3, players, guilds, meta, 2); c.words = iter(()); w3.calls = 0
c.run(time.time() + 120, max_calls=16000, max_discover=9000)
have = sum(s in players and players[s][BGS] >= 5 for s in w3.chars) / sum(x["games"] > 0 for x in w3.chars.values())
print("guilds through common names:", known, "->", len(guilds), "of", len(G), "| active players listed %.0f%% -> %.0f%%" % (100 * listed, 100 * have), "|", c.luck())
assert len(guilds) > 0.95 * len(G) and have > 0.9, "common names did not lead to the guilds"
share = int(re.search(r"name (\d+)% were", c.luck())[1]); assert abs(share - 100 * listed) < 6, "wrong estimate of what is missing"
c.remember(); day3 = crawl.Crawl(w3, players, guilds, meta, 3); assert day3.tried == c.tried, "forgot what was tried"

# most common names are known by now: skipping them must not send the search to sources that bring little
players = {f"a{i}-b{i}": list(NEW) for i in range(20000)}
c = crawl.Crawl(w3, players, {}, {}, 1); c.boards, c.words, c.before = [], iter(()), set(players)
c.pool["names"].extend(list(players) + [f"c{i}-d{i}" for i in range(1000)]); c.people["retail"] = [("x", "y")] * 5000
c.rate["names"], c.rate["retail"] = [400, 20], [400, 2]
kinds = collections.Counter(k for k, _ in c.discover(300)); print("next questions with many known names:", dict(kinds))
assert kinds["guess"] > 250, "the search is stuck with poor sources"

# the promise: everyone is read on the last day, even when that takes nearly all questions
class Slow(World):
    def __init__(self): self.calls, self.codes, self.chars, self.guilds = 0, collections.Counter(), {}, {}
w4 = Slow()
for i in range(3000): w4.chars[f"a{i}-b{i}"] = dict(name=f"A{i} B{i}", cls=1, lvl=60, guild=None, fac="HORDE", games=30, pace=0)
players = {s: [x["name"], "WARRIOR", "H", 60, "", 30, 1, 1 + i % 3, 1, 5, "Arms", "", 0] for i, (s, x) in enumerate(w4.chars.items())}
c = crawl.Crawl(w4, players, {}, {}, 4); c.run(time.time() + 60, max_calls=3600, max_discover=3000)
assert all(p[CHECK] == 4 for p in players.values()), "someone was not read on the last day"
print("crawl ok")
