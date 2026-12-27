"""Shared by the build tools: the working file with every known player, and what the numbers mean."""
import datetime, gzip, os

EPOCH = datetime.date(2026, 1, 1)
def day(d=None): return ((d or datetime.date.today()) - EPOCH).days
def date_of(n): return EPOCH + datetime.timedelta(days=n)

CLASSES = {1: "WARRIOR", 2: "PALADIN", 3: "HUNTER", 4: "ROGUE", 5: "PRIEST", 7: "SHAMAN", 8: "MAGE", 9: "WARLOCK", 11: "DRUID"}
CLASS_ORDER = ["WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID"]
SPECS = {
    "WARRIOR": ["Arms", "Fury", "Protection"], "PALADIN": ["Holy", "Protection", "Retribution"],
    "HUNTER": ["Beast Mastery", "Marksmanship", "Survival"], "ROGUE": ["Assassination", "Combat", "Subtlety"],
    "PRIEST": ["Discipline", "Holy", "Shadow"], "SHAMAN": ["Elemental", "Enhancement", "Restoration"],
    "MAGE": ["Arcane", "Fire", "Frost"], "WARLOCK": ["Affliction", "Demonology", "Destruction"],
    "DRUID": ["Balance", "Feral", "Restoration"],
}
HEALERS = {("PRIEST", "Discipline"), ("PRIEST", "Holy"), ("PALADIN", "Holy"), ("SHAMAN", "Restoration"), ("DRUID", "Restoration")}

def spec_name(cls, api):
    """'Shadow Magic' and 'Elemental Combat' are the API's names for trees the game calls Shadow and Elemental."""
    for s in SPECS.get(cls, []):
        if api and (api == s or api.startswith(s + " ")): return s
    return ""

# The statistics kept for each player, in this order.
MAPS = [("wsg", 7), ("ab", 7), ("av", 7), ("di", 8)]      # played won kb hk deaths + objectives
IDS = [
    52, 105, 1497, 1115, 56, 395, 586,                    # Warsong Gulch: ... captures, returns
    55, 51, 1496, 1114, 59, 64348, 64349,                 # Arathi Basin: ... assaulted, defended
    53, 49, 1495, 1113, 57, 394, 393,                     # Alterac Valley: ... towers captured, defended
    64179, 64176, 64181, 64180, 64182, 64352, 64350, 64351,   # Darkspear Islands: ... flags, assaulted, defended
    839, 840, 319, 320, 588, 345, 812, 344,               # all played, won, duels won, lost, HK, potions, healthstones, bandages
]
PLAYED = [0, 7, 14, 21]     # where each map's block starts
ALL = 29                    # where the totals start

# A player: one row of the working file.
NAME, CLS, FAC, LVL, GUILD, BGS, CHECK, EVERY, FULL, RANK, SPEC, NUMS, SEEN = range(13)
NEW = ["", "", "", 0, "", -1, 0, 3, 0, 0, "", "", 0]
INTS = (LVL, BGS, CHECK, EVERY, FULL, RANK, SEEN)
# A guild
GNAME, GFAC, GDAY, G50, GTRY = range(5)

def slug(name): return name.strip().replace(" ", "-").lower()
def guild_slug(name): return "-".join(name.lower().replace("'", "").split())

def load(path):
    players, guilds, meta = {}, {}, {}
    if not os.path.exists(path): return players, guilds, meta
    with (gzip.open if path.endswith(".gz") else open)(path, "rt", encoding="utf-8", newline="\n") as f:
        for row in f:
            a = row.rstrip("\n").split("\t")
            if a[0] == "P" and len(a) == 15:
                p = a[2:]
                for i in INTS: p[i] = int(p[i] or 0)
                p[EVERY] = int(p[EVERY] or 3)
                players[a[1]] = p
            elif a[0] == "G" and len(a) == 7:
                guilds[a[1]] = [a[2], a[3], int(a[4] or 0), int(a[5] or 0), int(a[6] or 0)]
            elif a[0] == "M" and len(a) == 3: meta[a[1]] = a[2]
    return players, guilds, meta

def save(path, players, guilds, meta):
    tmp = path + ".tmp"
    with (gzip.open(tmp, "wt", encoding="utf-8", newline="\n", compresslevel=6) if path.endswith(".gz") else open(tmp, "w", encoding="utf-8", newline="\n")) as f:
        for k in sorted(meta): f.write(f"M\t{k}\t{meta[k]}\n")
        for s in sorted(guilds): f.write("G\t" + s + "\t" + "\t".join(map(str, guilds[s])) + "\n")
        for s in sorted(players): f.write("P\t" + s + "\t" + "\t".join(str(x) if x != 0 or i in (BGS, EVERY) else "" for i, x in enumerate(players[s])) + "\n")
    os.replace(tmp, path)

def numbers(p):
    v = [int(x or 0) for x in p[NUMS].split(",")] if p[NUMS] else []
    return v if len(v) == len(IDS) else None
