"""Writes the statistics the addon ships with, from the working file.

usage: pack.py REGION STATE OUT_DIR ADDON_FOLDER
One Lua file per region. Players are grouped by the first two bytes of their name; a player is one line, 'Name|numbers',
with numbers in the short form that BGCheck.lua reads back (see Codec there).
"""
import collections, sys, time
from bg import *

# 90 printable characters without [ ] | and backslash
ALPHABET = "".join(chr(c) for c in range(33, 127) if chr(c) not in "[]|\\")
assert len(ALPHABET) == 90
A = ALPHABET

def enc(n):
    """0-59 in one character, up to 2,489 in two, 18,689 in three, 747,689 in four."""
    n = max(0, int(n))
    if n < 60: return A[n]
    n -= 60
    if n < 27 * 90: return A[60 + n // 90] + A[n % 90]
    n -= 27 * 90
    if n < 2 * 8100: return A[87 + n // 8100] + A[n // 90 % 90] + A[n % 90]
    n = min(n - 2 * 8100, 728999)
    return A[89] + A[n // 8100] + A[n // 90 % 90] + A[n % 90]

def line(p):
    v = numbers(p)
    out = [enc(CLASS_ORDER.index(p[CLS]) * 2 + (p[FAC] == "A")), enc(p[LVL]), enc(p[RANK]), enc(SPECS[p[CLS]].index(p[SPEC]) + 1 if p[SPEC] else 0)]
    played = won = 0
    for (_, n), o in zip(MAPS, PLAYED):
        b = v[o:o + n]
        b[0] = max(b[0], b[1])
        out.append(enc(b[0]))
        played += b[0]; won += b[1]
        if b[0]: out += [enc(x) for x in b[1:]]
    t = v[ALL:]
    out += [enc(max(0, t[0] - played)), enc(max(0, t[1] - won))] + [enc(x) for x in t[2:]]
    while out and out[-1] == A[0]: out.pop()          # zeros at the end are left out
    return p[NAME] + "|" + "".join(out)

def key(name):
    b = name.encode()[:2]
    return bytes(c + 32 if 65 <= c <= 90 else c for c in b)

def lua_key(k): return "".join(chr(c) if 97 <= c <= 122 else "\\%03d" % c for c in k)

def listed(players):
    """The players that go into the lists, by name; one that was stored under two addresses counts once."""
    out = {}
    for p in players.values():
        if p[BGS] <= 0 or not p[CHECK] or not p[CLS] or not p[FAC] or not numbers(p) or any(c in p[NAME] for c in "|]\n"): continue
        if p[NAME] not in out or out[p[NAME]][BGS] < p[BGS]: out[p[NAME]] = p
    return out

def pack(region, players, folder, today):
    chunks, count = collections.defaultdict(list), collections.Counter()
    for p in listed(players).values(): chunks[key(p[NAME])].append(line(p)); count[p[FAC]] += 1
    out = ["-- Data source: Blizzard Entertainment, World of Warcraft API. For use inside BG Check only.",
           "BGCheckPublicStats = BGCheckPublicStats or {}",
           f'BGCheckPublicStats["{region}"] = {{ v = 2, date = "{date_of(today).isoformat()}", time = {int(time.time())}, n = {sum(count.values())}, data = {{']
    for k in sorted(chunks): out.append(f'["{lua_key(k)}"]=[[\n\n' + "\n".join(sorted(chunks[k])) + "\n]],")
    out.append("} }\n")
    with open(folder + "/Data.lua", "w", encoding="utf-8", newline="\n") as f: f.write("\n".join(out))
    return count

if __name__ == "__main__":
    region, state, folder = sys.argv[1:4]
    players, guilds, meta = load(state)
    c = pack(region, players, folder, day())
    print("packed", region, dict(c))
