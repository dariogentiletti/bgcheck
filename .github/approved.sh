#!/usr/bin/env bash
# Can people get the addon from CurseForge? Ends well only then. Asks CFWidget (https://cfwidget.com): it knows a project
# that waits for its first approval too, but without any file.
# usage: approved.sh [PROJECT]
id=${1:-1907255}
for try in 1 2 3; do
  files=$(curl -sfL -m 60 "https://api.cfwidget.com/$id" |
    python3 -c 'import json, sys; j = json.load(sys.stdin); print(len(j["files"] or []) if j.get("id") else 1 / 0)' 2>/dev/null) && break
  files=; sleep 10       # no answer yet
done
echo "CurseForge project $id: ${files:-no answer about} public files"
[ "${files:-0}" -gt 0 ]
