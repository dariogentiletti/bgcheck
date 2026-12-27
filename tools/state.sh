#!/usr/bin/env bash
# Keeps the working file (every known player of a region) between runs: encrypted, as a file of the release "state".
# The last three are kept, so a broken one never costs the data.
# usage: state.sh get|put REGION FILE      needs GH_TOKEN and STATE_KEY
set -euo pipefail
what=$1 region=$2 file=$3
: "${STATE_KEY:?}"
repo=${GITHUB_REPOSITORY:?}
crypt() { openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -pass env:STATE_KEY "$@"; }
list() { gh api "repos/$repo/releases/tags/state" --jq '.assets[] | select(.state == "uploaded") | "\(.name) \(.id)"' 2>/dev/null | grep "^state-$region-" | sort -r || true; }

if [ "$what" = get ]; then
  all=$(list)
  if [ -z "$all" ]; then echo "no working file for $region yet"; exit 0; fi
  while read -r name id; do
    if gh api -H "Accept: application/octet-stream" "repos/$repo/releases/assets/$id" > /tmp/state.bin && crypt -d -in /tmp/state.bin -out "$file" && gzip -t "$file"; then
      echo "working file $name, $(stat -c %s "$file") bytes"; exit 0
    fi
    echo "::warning::$name cannot be read, trying the one before"
    rm -f "$file"
  done <<< "$all"
  echo "::error::no working file can be opened: has the key changed?"; exit 1
fi

gzip -t "$file"
old=$(list | head -1)
if [ -n "$old" ]; then      # never replace much by little
  size=$(gh api "repos/$repo/releases/assets/${old##* }" --jq .size)
  if [ "$(stat -c %s "$file")" -lt $((size / 2)) ]; then echo "::error::the new working file is less than half of the last one, not kept"; exit 1; fi
fi
gh release view state --repo "$repo" >/dev/null 2>&1 || gh release create state --repo "$repo" --prerelease --title "Working data (nothing to install)" \
  --notes "Encrypted working data for building the player lists. To install BG Check, take the newest version instead."
name="state-$region-$(date -u +%Y%m%d%H%M%S).bin"
crypt -salt -in "$file" -out "/tmp/$name"
for try in 1 2 3; do gh release upload state "/tmp/$name" --repo "$repo" && break; sleep 20; done
list | grep -q "^$name " || { echo "::error::upload failed"; exit 1; }
list | tail -n +4 | while read -r _ id; do gh api -X DELETE "repos/$repo/releases/assets/$id"; done
if [ -e "report-$region.txt" ]; then      # totals on the release page
  body=$(gh api "repos/$repo/releases/tags/state" --jq .body | grep -v "^$region: " || true)
  gh release edit state --repo "$repo" --notes "$(printf '%s\n%s' "$body" "$(cat "report-$region.txt")")" >/dev/null || true
fi
echo "kept $name"
