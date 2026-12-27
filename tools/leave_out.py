"""Leaves a character out of the lists for good, at the wish of its player. usage: leave_out.py eu First Last
The file holds a fingerprint of each name, not the name. The next reading deletes what was stored."""
import hashlib, os, sys
from bg import slug

FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "names", "left-out.txt")
def mark(region, s): return hashlib.sha256(f"bgcheck {region} {s}".encode()).hexdigest()[:24]
def marks(path=FILE): return {l.strip() for l in open(path)} - {""} if os.path.exists(path) else set()

if __name__ == "__main__":
    m = mark(sys.argv[1], slug(" ".join(sys.argv[2:])))
    if m not in marks(): open(FILE, "a").write(m + "\n")
    print("left out from the next reading on")
