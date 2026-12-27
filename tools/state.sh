#!/usr/bin/env bash
# Keeps the working file (every known player of a region) between runs: encrypted, as a file of the release "state".
# The last three are kept, so a broken one never costs the data. The file opens with either of two secrets, so one of
# them can be replaced at any time.
# usage: state.sh get|put REGION FILE      needs GH_TOKEN, KEY1 and KEY2
#        state.sh seal|open IN OUT         only the encryption
set -euo pipefail
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
aes() { openssl enc -aes-256-cbc -pbkdf2 -iter 200000 "$@" 2>/dev/null; }

seal() {      # a random key for the data, and that key locked with each secret
  local key; key=$(openssl rand -hex 32); rm -rf "$work/s"; mkdir "$work/s"
  DATA=$key aes -salt -pass env:DATA -in "$1" -out "$work/s/data"
  [ -z "${KEY1:-}" ] || printf %s "$key" | aes -salt -pass env:KEY1 -out "$work/s/lock1"
  [ -z "${KEY2:-}" ] || printf %s "$key" | aes -salt -pass env:KEY2 -out "$work/s/lock2"
  ls "$work/s"/lock* >/dev/null
  tar -cf "$2" -C "$work/s" .
}
unseal() {
  local lock name key; rm -rf "$work/u"; mkdir "$work/u"
  if ! tar -xf "$1" -C "$work/u" 2>/dev/null; then aes -d -pass env:KEY1 -in "$1" -out "$2" && gzip -t "$2" 2>/dev/null; return; fi     # the first format
  for lock in "$work/u"/lock*; do
    for name in KEY1 KEY2; do
      [ -n "${!name:-}" ] || continue
      key=$(aes -d -pass "env:$name" -in "$lock" | tr -d '\0' || true)
      [[ "$key" =~ ^[0-9a-f]{64}$ ]] || continue
      if DATA=$key aes -d -pass env:DATA -in "$work/u/data" -out "$2" && gzip -t "$2" 2>/dev/null; then return 0; fi
    done
  done
  return 1
}

what=$1
case "$what" in
  seal) seal "$2" "$3"; exit ;;
  open) unseal "$2" "$3"; exit ;;
esac
region=$2 file=$3 repo=${GITHUB_REPOSITORY:?}
list() { gh api "repos/$repo/releases/tags/state" --jq '.assets[] | select(.state == "uploaded") | "\(.name) \(.id)"' 2>/dev/null | grep "^state-$region-" | sort -r || true; }

if [ "$what" = get ]; then
  all=$(list)
  if [ -z "$all" ]; then echo "no working file for $region yet"; exit 0; fi
  while read -r name id; do
    if gh api -H "Accept: application/octet-stream" "repos/$repo/releases/assets/$id" > "$work/got" && unseal "$work/got" "$file"; then
      echo "working file $name, $(stat -c %s "$file") bytes"; exit 0
    fi
    echo "::warning::$name cannot be read, trying the one before"
    rm -f "$file"
  done <<< "$all"
  echo "::error::no working file can be opened: have both keys changed?"; exit 1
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
seal "$file" "$work/$name"
for try in 1 2 3; do gh release upload state "$work/$name" --repo "$repo" && break; sleep 20; done
list | grep -q "^$name " || { echo "::error::upload failed"; exit 1; }
list | tail -n +4 | while read -r _ id; do gh api -X DELETE "repos/$repo/releases/assets/$id"; done
if [ -e "report-$region.txt" ]; then      # totals on the release page
  body=$(gh api "repos/$repo/releases/tags/state" --jq .body | grep -v "^$region: " || true)
  gh release edit state --repo "$repo" --notes "$(printf '%s\n%s' "$body" "$(cat "report-$region.txt")")" >/dev/null || true
fi
echo "kept $name"
