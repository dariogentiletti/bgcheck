"""Runs the collector for some minutes on the real data and stores nothing: shows what a change does before it counts.
Slow, because the reading run goes on at the same time.
usage: try.py REGION STATE INBOX MINUTES"""
import collections, sys, time
import crawl
from bg import *

region, state, inbox, minutes = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4])
players, guilds, meta = load(state)
start = crawl.summary(players, guilds)
api = crawl.Api(region); api.rate = 1.3
c = crawl.Crawl(api, players, guilds, meta, day(), region, crawl.marks())
c.expire(); c.inbox(inbox)
asked, batch = collections.Counter(), c.batch
def count(q, size, discover, ahead):
    if not asked: print("waiting:", {k: len(v) for k, v in q.items()}, "| questions left today:", round(ahead))
    out = batch(q, size, discover, ahead)
    asked.update(k for k, _ in out)
    return out
c.batch = count
t = time.time(); c.run(t + minutes * 60, 0, 50000)
print("before:", start); print("after: ", crawl.summary(players, guilds))
print("questions:", dict(asked.most_common())); print("answers:", dict(c.count), dict(api.codes))
print("names left to guess:", len(c.pool["names"]), "|", c.luck())
