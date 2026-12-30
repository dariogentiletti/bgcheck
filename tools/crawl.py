"""Keeps the working file of players up to date from the Blizzard API.

usage: crawl.py REGION STATE [--hours H] [--calls N] [--inbox FILE]

Where players come from
  1. the inbox: names (and guild names) that BG Check users saw in the game;
  2. the rosters of every guild those players are in, read again every 3 days; who left is followed to the new guild;
  3. guild names that are likely to exist: about half of the guild names of the retail game are also in Forever,
     and so are many names from the game, words that other guilds use and common words. Blizzard has no list of
     guilds, but answers when a name is right. Each source is used as much as it brings; every name is tried once;
  4. names that characters are likely to have: first and last names that many others use, in pairs. A character found
     this way leads to its guild, whatever that is called. This also shows how many players are still missing.
Every player with battlegrounds is read again within 3 days; this gets as many questions as it needs. The rest goes to
new players, to those whose numbers move a lot and to the search for guilds. Nothing is kept longer than 28 days without
a fresh reading.
"""
import argparse, array, base64, collections, concurrent.futures as cf, itertools, json, os, random, re, subprocess, sys, threading, time, zlib
import urllib.error, urllib.parse, urllib.request
from bg import *
from leave_out import mark, marks

MIN_LEVEL = 10          # the API knows characters from level 10
RATE = float(os.environ.get("RATE") or 9.6)      # requests a second; the API allows 36,000 an hour
KEEP = 28               # days
MAX_DAYS = 3            # the longest a player with battlegrounds waits for the next reading
ROSTER_DAYS = 3
DETAIL_DAYS = 12        # rank and spec
IDLE_DAYS = 24          # characters without battlegrounds
TRIED_DAYS = 45         # then a guild name may be tried again
HEALER_CLASSES = {c for c, _ in HEALERS}
LEVELS = {6: 1, 5: 0.35, 4: 0.35, 3: 0.2, 2: 0.08, 1: 0.04}      # how often a level 10-19, 20-29... plays battlegrounds, next to a level 60

# Lists of the retail game with names that guilds like
RAIDS = """highmaul blackrock-foundry hellfire-citadel the-emerald-nightmare trial-of-valor the-nighthold tomb-of-sargeras antorus-the-burning-throne
    uldir battle-of-dazaralor crucible-of-storms the-eternal-palace nyalotha-the-waking-city castle-nathria sanctum-of-domination
    sepulcher-of-the-first-ones vault-of-the-incarnates aberrus-the-shadowed-crucible amirdrassil-the-dreams-hope nerubar-palace
    liberation-of-undermine manaforge-omega the-voidspire the-dreamrift march-on-queldanas""".split()
INDEXES = """achievement title reputation-faction journal-instance journal-encounter journal-expansion item-set mount pet toy heirloom quest/area
    quest/category talent pvp-talent creature-family creature-type profession playable-race playable-class playable-specialization covenant
    covenant/soulbind covenant/conduit tech-talent region""".split()
LISTS = [("hall", "dynamic", f"/data/wow/leaderboard/hall-of-fame/{r}/{f}") for r in RAIDS for f in ("alliance", "horde")] + \
        [("game", "static", f"/data/wow/{i}/index") for i in INDEXES] + [("game", "dynamic", "/data/wow/realm/index")]
LADDERS = [("arena", ""), ("classic", "-classic"), ("classic", "-classicann"), ("classic", "-classic1x")]      # PvP ladders of the other versions of the game
SOURCES = ("hall", "names", "retail", "arena", "classic", "echo", "game", "word")
LOCALES = {"eu": ("en_GB", "de_DE", "fr_FR", "es_ES", "it_IT", "ru_RU", "pt_BR"), "us": ("en_US", "es_MX", "pt_BR")}

def squeeze(numbers):
    """Many different numbers as a short text: the gaps between them, their bytes grouped by size."""
    numbers = sorted(numbers)
    gaps = array.array("I", (b - a for a, b in zip([0] + numbers, numbers))).tobytes()
    return base64.b64encode(zlib.compress(b"".join(gaps[i::4] for i in range(4)), 6)).decode()

def unsqueeze(text):
    flat = zlib.decompress(base64.b64decode(text))
    n, gaps = len(flat) // 4, bytearray(len(flat))
    for i in range(4): gaps[i::4] = flat[i * n:(i + 1) * n]
    return set(itertools.accumulate(array.array("I", bytes(gaps))))

def guild_like(name):
    """The address a guild of this name would have; None when no guild can be called so."""
    name = " ".join(name.replace("\u2019", "'").split())
    return guild_slug(name) if 2 <= len(name) <= 24 and re.fullmatch(r"[^\W\d_]+(?:[ '][^\W\d_]+)*", name) else None


class Api:
    def __init__(self, region):
        self.region, self.lock, self.next_at, self.rate = region, threading.Lock(), 0.0, RATE
        self.codes, self.calls = collections.Counter(), 0
        cid, sec = os.environ["BLIZZARD_CLIENT_ID"].strip(), os.environ["BLIZZARD_CLIENT_SECRET"].strip()
        r = urllib.request.Request("https://oauth.battle.net/token", b"grant_type=client_credentials",
            {"Authorization": "Basic " + base64.b64encode(f"{cid}:{sec}".encode()).decode()})
        self.token = json.load(urllib.request.urlopen(r, timeout=30))["access_token"]

    def get(self, path, namespace="profile-forever", locale="&locale=en_US"):
        """The answer, or None when Blizzard does not know it. Raises IOError when there is no answer."""
        url = f"https://{self.region}.api.blizzard.com{urllib.parse.quote(path)}?namespace={namespace}-{self.region}{locale}"
        for attempt in range(4):
            with self.lock:
                now = time.time()
                at = max(now, self.next_at)
                self.next_at = at + 1 / self.rate
                self.calls += 1
            if at > now: time.sleep(at - now)
            try:
                with urllib.request.urlopen(urllib.request.Request(url, headers={"Authorization": "Bearer " + self.token}), timeout=25) as f:
                    self.codes[200] += 1
                    return json.load(f)
            except urllib.error.HTTPError as e:
                self.codes[e.code] += 1
                if e.code in (400, 403, 404): return None
                if e.code == 429:
                    with self.lock:     # everyone waits, then goes on a little slower
                        self.next_at = max(self.next_at, time.time() + 30)
                        self.rate = max(5.0, self.rate * 0.95)
                else: time.sleep(2 + attempt * 3)
            except Exception as e:
                self.codes[type(e).__name__] += 1
                time.sleep(1 + attempt * 3)
        raise IOError("no answer")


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


class Crawl:
    def __init__(self, api, players, guilds, meta, today, region="eu", out=()):
        self.api, self.p, self.g, self.meta, self.today = api, players, guilds, meta, today
        self.region, self.out = region, set(out)        # players who asked to be left out
        for s in [s for s in players if self.left_out(s)]: del players[s]
        self.count = collections.Counter()
        self.hits = collections.defaultdict(lambda: [0, 0, 0])      # group: first readings, with battlegrounds, with 5+
        self.yields = collections.defaultdict(lambda: [0, 0])     # guild: characters read, of them with battlegrounds
        for s, p in players.items(): self.note(p)
        # guild names to try, and where more of them come from
        self.words, self.pool = iter(()), {k: collections.deque() for k in SOURCES if k != "word"}
        self.boards, self.people = None, {k: [] for k in ("retail", "arena", "classic")}
        self.tried = set()
        if today - int(meta.get("tried since", "0")) > TRIED_DAYS: meta["tried since"] = str(today)
        elif meta.get("tried names"): self.tried = unsqueeze(meta["tried names"])
        elif meta.get("tried"): self.tried.update(array.array("I", base64.b64decode(meta["tried"])))      # as stored until 28 December
        meta.pop("tried", None)
        self.score = {k: list(map(int, v)) for k, v in json.loads(meta.get("score") or "{}").items()}     # source: calls, names tried, found
        for k in SOURCES: self.score.setdefault(k, [0, 0, 0])
        self.rate = {k: [min(400, v[0]), v[2] * min(400, v[0]) / max(1, v[0])] for k, v in self.score.items()}     # calls and finds of late
        self.source = {}                # guild name being tried: where it comes from
        self.before, self.sample = set(), (set(), set())      # who was known when the search began; names that a character has: known then, new
        self.discover_calls = 0
        self.noted = set()          # everyone in the inbox
        self.members = None         # guild: its players when this run began

    def left_out(self, s): return bool(self.out) and mark(self.region, s) in self.out

    def group(self, p):
        """What was known about a player before the first reading, to see how well the order of reading works."""
        if not p[CLS]: return "no class"
        if p[LVL] < 60: return f"{p[LVL] // 10 * 10}s"
        y = self.yields.get(p[GUILD], (0, 0))
        return "60 " + ("no guild" if not p[GUILD] else "new guild" if y[0] < 5 else f"guild {y[1] * 5 // y[0] * 20}%+")

    def note(self, p):
        if p[GUILD] not in ("", "?") and p[CHECK] and p[LVL] >= 50:
            y = self.yields[p[GUILD]]
            y[0] += 1
            y[1] += p[BGS] >= 5

    # -- reading (runs in the pool, returns a change to apply)

    def read_stats(self, s):
        j = self.api.get(f"/profile/wow/character/{s}/achievements/statistics")
        if not j: return "gone", s, None
        v = statistics(j, {})
        return "stats", s, [v.get(i, 0) for i in IDS]

    def read_profile(self, s):
        j = self.api.get(f"/profile/wow/character/{s}")
        if not j: return "gone", s, None
        g = j.get("guild") or {}
        return "profile", s, dict(name=" ".join(x for x in (j.get("name"), j.get("surname")) if x), cls=CLASSES.get(j["character_class"]["id"], ""),
            fac=j["faction"]["type"][0], lvl=j.get("level") or 0, guild=g.get("slug") or (guild_slug(g["name"]) if g.get("name") else ""), gname=g.get("name", ""))

    def read_guess(self, s): return ("guess", *self.read_profile(s)[1:])

    def read_detail(self, s):
        pvp = self.api.get(f"/profile/wow/character/{s}/pvp-summary") or {}
        return "detail", s, (pvp.get("pvp_rank") or 0, pvp.get("honorable_kills") or 0, main_spec(self.api.get(f"/profile/wow/character/{s}/specializations")))

    def read_roster(self, g):
        j = self.api.get(f"/data/wow/guild/{g}/roster")
        if not j: return "noguild", g, None
        out = []
        for m in j.get("members", []):
            c = m.get("character", {})
            n = " ".join(x for x in (c.get("name"), c.get("surname")) if x)
            if n: out.append((c.get("slug") or slug(n), n, c.get("level") or 0, CLASSES.get((c.get("playable_class") or {}).get("id"), "")))
        return "roster", g, (j["guild"].get("name", ""), j["guild"]["faction"]["type"][0], out)

    # Guild names of the retail game: Mythic+ boards list characters, characters have a guild.

    def read_boards(self, _):
        """One board per dungeon and realm, as paths."""
        out = []
        for x in (self.api.get("/data/wow/connected-realm/index", "dynamic") or {}).get("connected_realms", []):
            cr = x["href"].split("/connected-realm/")[1].split("?")[0]
            for b in (self.api.get(f"/data/wow/connected-realm/{cr}/mythic-leaderboard/index", "dynamic") or {}).get("current_leaderboards", []):
                out.append(b["key"]["href"].split("?")[0].split("blizzard.com")[1])
        return "boards", None, out

    def read_board(self, path):
        j = self.api.get(path, "dynamic") or {}
        return "people", "retail", {(m["profile"]["realm"]["slug"], m["profile"]["name"].lower(), "profile") for g in j.get("leading_groups", []) for m in g.get("members", [])
                                    if m.get("profile", {}).get("name") and m["profile"].get("realm")}

    def read_ladder(self, what):
        """Characters on the PvP ladders of another version of the game, following the links from its list of seasons."""
        source, version = what
        todo, seen, out = ["/data/wow/pvp-season/index", "/data/wow/pvp-region/index"], set(), set()
        def walk(x):
            if isinstance(x, list): x = {i: v for i, v in enumerate(x)}
            if not isinstance(x, dict): return
            if isinstance(x.get("name"), str) and isinstance(x.get("realm"), dict) and x["realm"].get("slug"): out.add((x["realm"]["slug"], x["name"].lower(), "profile" + version))
            for k, v in x.items():
                if k == "href" and "/pvp-" in v: todo.append(v.split("?")[0].split("blizzard.com")[1])
                elif k not in ("_links", "seasons"): walk(v)        # the current season only
        while todo and len(seen) < 25:
            path = todo.pop()
            if path in seen or "reward" in path: continue
            seen.add(path)
            walk(self.api.get(path, "dynamic" + version))
        return "people", source, out

    def read_person(self, what):
        source, (realm, name, namespace) = what
        j = self.api.get(f"/profile/wow/character/{realm}/{name}", namespace)
        return "person", source, ((j or {}).get("guild") or {}).get("name")

    def read_list(self, what):
        """Names out of one list of the retail game: a hall of fame, or everything that has a name in an index."""
        source, namespace, path = what
        j, names = self.api.get(path, namespace, "") or {}, []
        def walk(x):
            if isinstance(x, list): x = {i: v for i, v in enumerate(x)}
            if not isinstance(x, dict): return
            for k, v in x.items():
                if k == "name": names.extend([v] if isinstance(v, str) else [v[l] for l in LOCALES[self.region] if v.get(l)] if isinstance(v, dict) else [])
                else: walk(v)
        walk([e["guild"]["name"] and {"name": e["guild"]["name"]} for e in j.get("entries", []) if (e.get("guild") or {}).get("name")] if source == "hall" else j)
        return "list", source, {g for g in map(guild_like, names) if g}

    def read_probe(self, g):
        kind, key, x = self.read_roster(g)
        return ("noprobe", key, None) if kind == "noguild" else (kind, key, x)

    # -- applying

    def apply(self, kind, key, x):
        self.count[kind] += 1
        if kind == "stats":
            p = self.p.get(key)
            if not p: return
            bgs = max(x[ALL], sum(x[i] for i in PLAYED))
            old, first = p[BGS], not p[CHECK] or p[BGS] < 0
            if first:
                h = self.hits[self.group(p)]
                h[0] += 1; h[1] += bgs > 0; h[2] += bgs >= 5
                self.count["new with battlegrounds" if bgs else "new without"] += 1
                p[EVERY] = MAX_DAYS if bgs else IDLE_DAYS
            elif bgs == 0: p[EVERY] = IDLE_DAYS
            else:
                grew = (bgs - old) / max(old, 5)
                p[EVERY] = 1 if grew > 0.10 or old == 0 else min(MAX_DAYS, p[EVERY] + (0 if grew > 0.03 else 1))
            p[BGS], p[CHECK] = bgs, self.today
            p[NUMS] = ",".join(str(n or "") for n in x) if bgs else ""
            if first: self.note(p)
        elif kind == "profile":
            p = self.p.get(key)
            if not p: return
            if x["name"]: p[NAME] = x["name"]
            p[CLS], p[FAC], p[LVL], p[GUILD] = x["cls"] or p[CLS], x["fac"], x["lvl"], x["guild"]    # "" is no guild, "?" not known
            if x["guild"] and x["guild"] not in self.g: self.g[x["guild"]] = [x["gname"], x["fac"], 0, 0, 0]
        elif kind == "guess":
            if x and x["lvl"] >= MIN_LEVEL:
                self.count["characters found by name"] += 1
                self.sample[1].add(key)
                if x["guild"] and x["guild"] not in self.g: self.found("names")
                self.p.setdefault(key, list(NEW))
                self.apply("profile", key, x)
        elif kind == "detail":
            p = self.p.get(key)
            if not p: return
            rank, hk, spec = x
            p[RANK], p[SPEC], p[FULL] = rank, spec_name(p[CLS], spec), self.today
            v = numbers(p)
            if v and not v[ALL + 4] and hk:      # a few characters come without their honorable kills
                v[ALL + 4] = hk
                p[NUMS] = ",".join(str(n or "") for n in v)
        elif kind == "roster":
            name, fac, members = x
            g = self.g.setdefault(key, [name, fac, 0, 0, 0])
            g[GNAME], g[GFAC], g[GDAY], g[GTRY] = name, fac, self.today, 0
            g[G50] = sum(m[2] >= 50 for m in members)
            # who is no longer there probably has a new guild, maybe one that is not known yet
            if self.members is None:
                self.members = collections.defaultdict(list)
                for s, p in self.p.items():
                    if p[GUILD] in self.g: self.members[p[GUILD]].append(s)
            here = {m[0] for m in members}
            for s in self.members.pop(key, ()):
                p = self.p.get(s)
                if p and p[GUILD] == key and s not in here:
                    p[GUILD] = "?"
                    self.count["left a guild"] += 1
            for s, n, lvl, cls in members:
                if lvl < MIN_LEVEL: continue
                if slug(n) != s and slug(n) in self.p:      # known under an address made from the name
                    twin = self.p.pop(slug(n))
                    if s not in self.p or self.p[s][BGS] < twin[BGS]: self.p[s] = twin
                p = self.p.get(s)
                if not p:
                    if self.left_out(s): continue
                    p = self.p[s] = list(NEW)
                    self.count["names from guilds"] += 1
                if p[CHECK] and lvl > p[LVL] > 0: p[EVERY] = min(p[EVERY], 4)       # a new level: this one plays
                p[NAME], p[FAC], p[LVL], p[GUILD] = n, fac, lvl, key
                if cls: p[CLS] = cls
        elif kind == "noguild":
            g = self.g.get(key)
            if g:
                g[GDAY], g[GTRY] = self.today, g[GTRY] + 1
                if g[GTRY] >= 3: del self.g[key]
        elif kind == "boards":
            self.boards = x
            random.shuffle(self.boards)
        elif kind == "people":
            new = sorted(x)
            random.shuffle(new)
            self.people[key] += new[:400 if key == "retail" else 5000]
            random.shuffle(self.people[key])
        elif kind == "person":
            if x: self.pool[key].append(guild_slug(x))
        elif kind == "list":        # one word first, then two, ...
            self.pool[key] = collections.deque(sorted(x.union(self.pool[key]), key=lambda n: (n.count("-") if key == "game" else 0, random.random())))
        elif kind == "gone":
            p = self.p.get(key)
            if p:
                # Deleted, renamed, hidden by its player, or not logged out yet: asked again ever more rarely.
                p[EVERY] = min(60, p[EVERY] * 2) if p[BGS] == -2 else 7
                p[BGS], p[CHECK], p[NUMS] = -2, self.today, ""

    # -- what to read next

    def queues(self):
        t, q = self.today, collections.defaultdict(list)
        for s, p in self.p.items():
            # who they are: first for names seen in the game, then for players whose guild may be new; a name without
            # class from an old list is only asked about once it turns out to play battlegrounds
            if not p[CLS] or not p[FAC]:
                if p[BGS] == -2:
                    if p[CHECK] + p[EVERY] <= t: q["profile"].append((2, 0, s))
                    continue
                if p[SEEN] or p[BGS] > 0:
                    q["profile"].append((0, -(p[SEEN] or 0), s))
                    continue
            elif p[GUILD] == "?" and p[BGS] >= 5: q["profile"].append((1, -p[BGS], s))
            if not p[CHECK]:
                if not p[CLS]: hope = 0.8 if p[GUILD] == "?" else 0.35      # names without a class come from the old lists
                else:
                    y = self.yields.get(p[GUILD], (0, 0))
                    hope = (0.28 + 0.4 * (y[1] + 1) / (y[0] + 3)) * LEVELS.get(p[LVL] // 10, 0.35)      # as measured on 95,000 first readings
                q["unread" if p[SEEN] or hope >= 0.2 else "later"].append((-(p[SEEN] or 0), -hope, s))
                continue
            due = p[CHECK] + (min(p[EVERY], MAX_DAYS) if p[BGS] > 0 else p[EVERY]) - t
            if p[BGS] > 0:
                if p[CHECK] + MAX_DAYS <= t: q["refresh"].append((p[CHECK], -p[BGS], s))      # today is the last day
                elif due <= 0: q["again"].append((due, -p[BGS], s))
                if p[BGS] >= 5 and p[FULL] + DETAIL_DAYS <= t:      # the spec matters most for those who may be healers
                    q["detail" if p[CLS] in HEALER_CLASSES else "extra"].append((p[FULL], -p[BGS], s))
            elif due <= 0: q["idle"].append((due, s))
        for s, g in self.g.items():
            if not g[GDAY]: q["newguild"].append((s,))
            elif g[GDAY] + ROSTER_DAYS <= t: q["roster"].append((g[GDAY], s))
        for k in q: q[k].sort(reverse=True)       # taken from the end
        return q

    READ = dict(profile="read_profile", unread="read_stats", later="read_stats", refresh="read_stats", again="read_stats", idle="read_stats", detail="read_detail", extra="read_detail",
                newguild="read_roster", roster="read_roster", probe="read_probe", boards="read_boards", board="read_board", ladder="read_ladder", person="read_person", list="read_list", guess="read_guess")
    # Share of each kind while there is work of that kind; what is not used goes to the others. Before that come the
    # players whose last day it is, see batch().
    SHARE = dict(refresh=10, again=10, profile=14, newguild=8, unread=24, detail=4, extra=2, roster=4, later=12, idle=1, discover=12)

    def discover(self, n):
        """The next n steps towards unknown guilds."""
        out = []
        if self.boards is None:
            self.boards = []
            self.echo()
            self.before = set(self.p)
            self.pool["names"] = self.guesses(120000 + 2 * len(self.tried))
            return [("boards", None)] + [("list", l) for l in LISTS] + [("ladder", l) for l in LADDERS]
        while len(out) < n:
            source = next((k for k in ("hall", "retail", "arena", "classic") if self.pool[k]), None)
            if not source:      # mostly the source that brings most guilds per question of late
                able = self.able()
                if not able: break
                source = random.choice(able) if random.random() < 0.05 else max(able, key=self.worth)
            if source in self.people and not self.pool[source]:      # boards and ladders list characters, characters have a guild
                self.asked(source)
                if source == "retail" and self.boards and len(self.people[source]) < 200: out.append(("board", self.boards.pop()))
                else: out.append(("person", (source, self.people[source].pop())))
                continue
            name = self.untried(source)
            if not name: continue       # this source is used up
            self.asked(source)
            self.score[source][1] += 1
            if source == "names": out.append(("guess", name))
            else:
                self.source[name] = source
                out.append(("probe", name))
        self.discover_calls += len(out)
        return out

    def able(self):
        """The sources that still have something to try."""
        return [k for k in SOURCES if (self.words if k == "word" else self.pool[k] or self.people.get(k) or k == "retail" and self.boards)]

    def untried(self, source):
        """The next name from a source that was never tried; None when the source is used up."""
        while True:
            try: name = next(self.words) if source == "word" else self.pool[source].popleft()
            except StopIteration: self.words = None; return None
            except IndexError: return None
            if not name: continue
            mark = zlib.crc32((("@" if source == "names" else "") + name).encode())
            if mark in self.tried: continue
            self.tried.add(mark)
            if source == "names":
                if name not in self.p:
                    if not self.left_out(name): return name
                elif self.p[name][BGS] != -2: self.sample[name not in self.before].add(name)
            elif name not in self.g: return name

    def asked(self, source):
        self.score[source][0] += 1
        r = self.rate[source]
        r[0] += 1
        if r[0] > 1500: r[0], r[1] = r[0] / 2, r[1] / 2      # forgets how it was before

    def found(self, source):
        self.score[source][2] += 1
        self.rate[source][1] += 1

    def worth(self, source):
        """New guilds per question of late; a source that was never tried looks good."""
        calls, found = self.rate[source]
        return (found + 1.5) / (calls + 15)

    def discover_share(self):
        """Less for the search when it brings little: reading known names finds players too. A new guild has about seven
        active players of level 60, which nothing else finds."""
        best = max(map(self.worth, self.able()), default=0)
        return 40 if best > 0.04 else 24 if best > 0.025 else 10 if best > 0.012 else 2

    def guesses(self, n):
        """The n likeliest names: first and last names that many characters use, in pairs. What counts is how often a name
        stands beside other common ones: "Forever" is the most used last name, but mostly after rare first names."""
        known = [s.split("-") for s in self.p if s.count("-") == 1]
        first, last = (collections.Counter(n[i] for n in known) for i in (0, 1))
        f, l = ({n for n, _ in c.most_common(6000)} for c in (first, last))
        f, l = collections.Counter(a for a, b in known if b in l), collections.Counter(b for a, b in known if a in f)
        f, l = f.most_common(6000), l.most_common(6000)
        def pairs(t):       # how many pairs are used t times or more, taken as x * y
            j, total = len(l), 0
            for _, x in f:
                while j and x * l[j - 1][1] < t: j -= 1
                total += j
            return total
        lo, hi = 1, (f[0][1] * l[0][1] if f and l else 1) + 1
        while lo < hi:
            mid = (lo + hi) // 2
            if pairs(mid) > n: lo = mid + 1
            else: hi = mid
        out = []
        for a, x in f:
            for b, y in l:
                if x * y < lo: break
                out.append((-x * y, f"{a}-{b}"))
        out.sort()
        return collections.deque(s for _, s in out)

    def echo(self):
        """Words that guilds use in their names are often the whole name of another guild. Some write them l i k e  t h i s."""
        words = collections.Counter(w for g in self.g for w in g.split("-") if len(w) > 2)
        names = [w for w, _ in words.most_common()] + ["the-" + g for g in self.g if "-" not in g] + [g[4:] for g in self.g if g.startswith("the-")]
        names += ["-".join(g) for g in self.g if g.isalpha() and 3 <= len(g) <= 12]
        self.pool["echo"] = collections.deque(dict.fromkeys(names))

    def remember(self):
        """What must outlive this run besides players and guilds."""
        self.meta["tried names"] = squeeze(self.tried)
        self.meta["score"] = json.dumps(self.score)

    def luck(self):
        """Pairs of common names hit listed and missing characters alike, so they tell how much is still missing."""
        def active(names):      # level 60 with 5+ battlegrounds; those not read yet count like the others
            level60 = [self.p[s] for s in names if s in self.p and self.p[s][LVL] >= 60]
            read = [p for p in level60 if p[CHECK] and p[BGS] != -1]
            return sum(p[BGS] >= 5 for p in read) * len(level60) / max(1, len(read))
        a, b = active(self.sample[0]), active(self.sample[1])
        sources = ", ".join(f"{k} {v[2]:,} of {v[1]:,} ({v[0]:,} calls, now {100 * self.worth(k):.1f}%)" for k, v in self.score.items() if v[0])
        return (f"of {a + b:,.0f} active level 60 characters with a common name {100 * a / max(1, a + b):.0f}% were in the lists before this run; "
                f"new guilds found by {sources}")

    def batch(self, q, size, discover, ahead=0):
        """What to ask next; ahead: how many questions there is time for before the day ends."""
        must = q.get("refresh", ())
        part = min(0.85, 1.25 * len(must) / ahead) if ahead > 0 else 0.85
        first = [("refresh", must.pop()[-1]) for _ in range(min(len(must), round(size * part)))]
        size, out = size - len(first), []
        live = {k: self.SHARE[k] for k in self.SHARE if q.get(k) or (k == "discover" and discover)}
        if "discover" in live:
            live["discover"] = self.discover_share()
            out += self.discover(size * live["discover"] // sum(live.values()) if len(live) > 1 else size)
            del live["discover"]
        while len(out) < size:
            live = {k: n for k, n in live.items() if q.get(k)}
            if not live: break
            room = size - len(out)
            for k, n in live.items():
                for _ in range(max(1, room * n // sum(live.values()))):
                    if q[k]: out.append((k, q[k].pop()[-1]))
        return first + out

    def run(self, deadline, max_calls=0, max_discover=0, keep=None, every=2400):
        start, last, round_, kept, q = time.time(), 0, 0, time.time(), {}
        jobs, busy = collections.deque(), set()         # asked for and not answered yet

        def ahead():
            """How many questions there is still time for today. The other region takes half of the time after this run."""
            if max_calls: return max_calls - self.api.calls
            now = time.time()
            here, today = deadline - now, 86400 - now % 86400 if self.today == day() else 0
            return RATE * 0.8 * (min(here, today) + (today - here) / 2 if today > here else max(today, 0) or here)

        def ask():
            """300 more questions; False when there is nothing left to ask."""
            nonlocal q, round_
            for fresh in (round_ % 12 == 0, True):
                if fresh: q = self.queues()
                work = [(k, s) for k, s in self.batch(q, 300, self.discover_calls < max_discover, ahead()) if (self.READ[k], s) not in busy]
                if work or fresh and jobs: break
            round_ += 1
            for k, s in work:
                busy.add((self.READ[k], s))
                jobs.append((k, s, pool.submit(getattr(self, self.READ[k]), s)))
            return bool(work)

        with cf.ThreadPoolExecutor(20) as pool:
            dry = False         # nothing more to ask until the open questions are answered
            while True:
                if len(jobs) < 100 and not (dry and jobs) and time.time() < deadline and not (max_calls and self.api.calls >= max_calls): dry = not ask()
                if not jobs: break
                k, s, j = jobs.popleft()
                try: kind, key, x = j.result()
                except Exception as e:
                    self.count["failed"] += 1
                    if self.count["failed"] <= 3: print("failed:", k, s, repr(e)[:200], flush=True)
                    continue
                finally: busy.discard((self.READ[k], s))
                if k == "probe":
                    self.count["guild names tried"] += 1
                    if kind == "roster":
                        self.found(self.source.pop(s, "word"))
                        self.count["guilds found by name"] += 1
                        self.count["level 50+ in them"] += sum(m[2] >= 50 for m in x[2])
                self.apply(kind, key, x)
                if keep and time.time() - kept > every:      # a long run must not lose hours of reading
                    keep()
                    kept = time.time()
                if time.time() - last > 300:
                    last = time.time()
                    print(f"{last - start:6.0f}s  calls {self.api.calls}  left {({k: len(v) for k, v in q.items()})}  {dict(self.count)}  {dict(self.api.codes)}", flush=True)

    def expire(self):
        """Nothing older than 28 days stays: such players go back to being only a name in a guild."""
        for s in list(self.p):
            p = self.p[s]
            if p[CHECK] and p[CHECK] + KEEP < self.today:
                if p[BGS] == -2 and p[SEEN]: continue           # holds no data, only that the name was not found
                if p[GUILD] in self.g: p[BGS], p[CHECK], p[EVERY], p[FULL], p[RANK], p[SPEC], p[NUMS] = -1, 0, 3, 0, 0, "", ""
                else: del self.p[s]

    def inbox(self, path):
        """Lines 'b First Last' (seen in a battleground), 'w First Last' (seen in the world), 'g Guild Name'."""
        if not path or not os.path.exists(path): return
        seen = known = 0
        self.noted = set()
        for row in open(path, encoding="utf-8"):
            kind, _, name = row.strip().partition(" ")
            name = name.strip()
            if not name or len(name) > 60 or re.search(r"[\t|\]\[/\\?#%&]", name): continue
            if kind == "g":
                self.g.setdefault(guild_slug(name), [name, "", 0, 0, 0])
                continue
            s = slug(name)
            if self.left_out(s): continue
            self.noted.add(s)
            p = self.p.get(s)
            if kind == "b" and not (p and p[SEEN]):
                seen += 1
                known += bool(p and p[BGS] > 0)
            if not p: p = self.p[s] = [name] + NEW[1:]
            if kind == "b": p[SEEN] = self.today
            elif not p[SEEN] and not p[CHECK]: p[SEEN] = 1
        if seen:
            print(f"inbox: {seen} new names from battlegrounds, {known} already in the lists ({100 * known // seen}%)")
            self.meta["coverage"] = (self.meta.get("coverage", "") + f" {self.today}:{known}/{seen}").strip()[-400:]


def summary(players, guilds):
    c = collections.Counter()
    for p in players.values():
        c["names"] += 1
        if not p[CHECK]: c["unread"] += 1
        if p[BGS] > 0:
            c["with battlegrounds"] += 1
            c[{"H": "Horde", "A": "Alliance"}.get(p[FAC], "?")] += 1
            if p[BGS] >= 5: c["5+"] += 1
            if p[LVL] >= 60: c["level 60"] += 1
    c["guilds"] = len(guilds)
    return dict(c)


def coverage(players, noted):
    """What is known about the players that BG Check users met in the game."""
    met = [players[s] for s in noted if s in players]
    n = [sum(1 for p in met if p[BGS] > 0 and p[CLS]), sum(p[BGS] == 0 for p in met), sum(p[BGS] == -2 for p in met)]
    return f"of {len(noted):,} players met in the game {n[0]:,} with statistics ({100 * n[0] // max(1, len(noted))}%), {n[1]:,} without battlegrounds, {n[2]:,} not found, {len(noted) - sum(n):,} not read yet"


def report(region, players, guilds, noted, luck=""):
    """A few totals for the page of the working data."""
    s = summary(players, guilds)
    games, t = collections.Counter(), day()
    for p in players.values():
        v = numbers(p) if p[BGS] > 0 else None
        if v: games[p[FAC]] += max(v[ALL], sum(v[i] for i in PLAYED))
        if p[BGS] > 0: games["fresh"] += p[CHECK] + MAX_DAYS >= t
    with open(f"report-{region}.txt", "w") as f:
        f.write(f"{region}: {s.get('with battlegrounds', 0):,} players with battlegrounds (Horde {s.get('Horde', 0):,}, Alliance {s.get('Alliance', 0):,}), "
                f"{100 * games['fresh'] // max(1, s.get('with battlegrounds', 0))}% read in the last {MAX_DAYS} days, "
                f"{s.get('names', 0):,} names of which {s.get('unread', 0):,} not read yet, {s.get('guilds', 0):,} guilds; games Horde {games['H']:,}, Alliance {games['A']:,}; "
                f"{coverage(players, noted)}; {luck}; "
                f"{time.strftime('%Y-%m-%d %H:%M', time.gmtime())} UTC\n")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("region"); ap.add_argument("state")
    ap.add_argument("--hours", type=float, default=5); ap.add_argument("--calls", type=int, default=0)
    ap.add_argument("--keep", default="", help="command that stores the working file, run every 40 minutes")
    ap.add_argument("--inbox", default=""); ap.add_argument("--words", default=""); ap.add_argument("--discover", type=int, default=0, help="steps spent on finding guilds")
    a = ap.parse_args()
    t0 = time.time()
    players, guilds, meta = load(a.state)
    print("start:", summary(players, guilds), flush=True)
    api = Api(a.region)
    c = Crawl(api, players, guilds, meta, day(), a.region, marks())
    c.expire()
    c.inbox(a.inbox)
    if a.words and os.path.exists(a.words):
        words = [guild_slug(l) for l in open(a.words, encoding="utf-8") if l.strip()]
        at = int(meta.get("word", "0") or 0) % max(1, len(words))
        def walk():         # goes on where the last run stopped
            for i, w in enumerate(words[at:] + words[:at]):
                meta["word"] = str((at + i + 1) % len(words))
                yield w
        c.words = walk()
    def keep():
        c.remember()
        save(a.state, players, guilds, meta)
        report(a.region, players, guilds, c.noted, c.luck())
        if subprocess.run(a.keep, shell=True).returncode: print("::warning::could not store the working file", flush=True)
    try: c.run(t0 + a.hours * 3600, a.calls, a.discover, keep if a.keep else None)
    finally:
        c.remember()
        save(a.state, players, guilds, meta)
        report(a.region, players, guilds, c.noted, c.luck())
    print(coverage(players, c.noted))
    print(c.luck())
    print("first readings, with battlegrounds, with 5 or more:", {k: v for k, v in sorted(c.hits.items())})
    print("end:", summary(players, guilds), dict(c.count), dict(api.codes), f"{time.time() - t0:.0f}s, {api.calls} calls")
    if api.calls > 200 and api.codes[200] + api.codes[404] < api.calls * 0.7: sys.exit("too many failed requests")
