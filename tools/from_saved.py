"""Takes the names BG Check noted in the game out of its saved file and adds them to the names to look up.

usage: from_saved.py SAVED/BGCheck.lua names/eu.txt
Also says, match by match, how many players were already in the lists. The file is only read as text, never run: some of it
was written by other players' addons.
"""
import datetime, re, sys

TOKEN = re.compile(r'''\s*(?:--[^\n]*\n\s*)*(?:"((?:[^"\\]|\\.|\\\n)*)"|(-?[\d.]+(?:e[-+]?\d+)?)|(true|false|nil)|([\[\]{}=,;])|([A-Za-z_]\w*))''', re.S)

def plain(s):
    """A quoted Lua string as text."""
    return re.sub(rb"\\(\d{1,3}|.)", lambda m: bytes([int(m[1])]) if m[1].isdigit() else m[1], s.encode(), flags=re.S).decode("utf-8", "replace")

def parse(text):
    """The saved tables as dictionaries: {name of the variable: value}."""
    pos, out = 0, {}
    def token():
        nonlocal pos
        m = TOKEN.match(text, pos)
        if not m: return None, None
        pos = m.end()
        for kind, v in zip(("string", "number", "word", "mark", "name"), m.groups()):
            if v is not None: return kind, v
    def value(kind, v):
        if kind == "string": return plain(v)
        if kind == "number": return float(v) if "." in v or "e" in v else int(v)
        if kind == "word": return {"true": True, "false": False}.get(v)
        if v != "{": raise ValueError(f"unexpected {v!r} at {pos}")
        t, n = {}, 1
        while True:
            kind, v = token()
            if v == "}" and kind == "mark": return t
            if kind is None: raise ValueError("the file ends too early")
            if kind == "mark" and v in ",;": continue
            if kind == "mark" and v == "[":
                key = value(*token()); token(); token()      # ] =
                t[key] = value(*token())
            else:
                t[n] = value(kind, v); n += 1
    while True:
        kind, v = token()
        if kind != "name": return out
        token()
        out[v] = value(*token())

def good(name, guild):
    if not 2 <= len(name) <= 60 or re.search(r"[\x00-\x1f|;:\[\]/\\?#%&<>]", name): return False
    return guild or bool(re.fullmatch(r"[^\s\d]+ [^\s\d]+", name))

if __name__ == "__main__":
    db = parse(open(sys.argv[1], encoding="utf-8", errors="replace").read()).get("BGCheckDB") or {}
    out = sys.argv[2]
    lines = [l for l in open(out, encoding="utf-8").read().split("\n") if l.strip()]
    have, new = {l.partition(" ")[2] for l in lines if l[:1] in "bw"}, []
    guilds = {l[2:] for l in lines if l[:1] == "g"}
    battle = set()
    for name, v in (db.get("names") or {}).items():
        if not good(name, False) or not re.fullmatch(r"[bw]\d+", str(v)): continue
        if v[0] == "b": battle.add(name)
        if name not in have: have.add(name); new.append(f"{v[0]} {name}")
        elif v[0] == "b" and f"w {name}" in lines: lines[lines.index(f"w {name}")] = f"b {name}"
    met = set(db.get("met") or {})
    for key, rec in (db.get("players") or {}).items():
        name = key.replace("-", " ", 1)
        if not good(name, False) or name in have: continue
        have.add(name); new.append(("b " if key in met or rec.get("guid") in met else "w ") + name)
    for name in db.get("guilds") or {}:
        if good(name, True) and name not in guilds: guilds.add(name); new.append(f"g {name}")
    lines = (lines + new)[-30000:]
    open(out, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    c = {k: sum(l[0] == k for l in new) for k in "bwg"}
    print(f"new: {c['b']} players from battlegrounds, {c['w']} from the world, {c['g']} guilds")

    total = [0, 0, 0, 0]
    for m in (db.get("matches") or {}).values():
        v = [(m.get("found") or {}).get(i) for i in range(1, 5)]
        if None not in v: total = [a + b for a, b in zip(total, v)]
    if total[1] + total[3]:
        print(f"in the lists: your teams {total[0]} of {total[1]} ({100 * total[0] // max(1, total[1])}%), enemies {total[2]} of {total[3]} ({100 * total[2] // max(1, total[3])}%)")
    else: print("no matches with the new version yet")
