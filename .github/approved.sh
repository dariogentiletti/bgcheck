#!/usr/bin/env bash
# Is the project public on CurseForge? Ends well only then; not while it waits for its first approval.
# usage: approved.sh [PROJECT]     Asks CFWidget, which shows public projects only: https://cfwidget.com
id=${1:-1907255}
for try in 1 2 3; do
  code=$(curl -sL -m 60 -o /dev/null -w '%{http_code}' "https://api.cfwidget.com/$id") || code=000
  case $code in 202|5??|000) sleep 10 ;; *) break ;; esac      # asked for the first time, or a hiccup
done
echo "CurseForge project $id: $code"
[ "$code" = 200 ]
