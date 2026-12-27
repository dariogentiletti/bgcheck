#!/usr/bin/env bash
# Builds and uploads a version to CurseForge and GitHub Releases.
# usage: release.sh TAG [BASE]   TAG is made on BASE (default: the current commit) when it does not exist yet.
# The statistics come from the "data" branch. Needs CF_API_KEY and GITHUB_OAUTH.
set -euo pipefail
tag=$1 base=${2:-HEAD}
git config user.name "github-actions"
git config user.email "github-actions@users.noreply.github.com"
git fetch -q origin data
git show FETCH_HEAD:names-eu.tsv > /dev/null
data=$(git rev-parse FETCH_HEAD)
n=$(git show "$data:BGCheck_Data/EU_Horde.lua" "$data:BGCheck_Data/EU_Alliance.lua" | grep -c '|' || true)
echo "players with statistics: $n"
if [ "$n" -lt 5000 ]; then echo "too few players, not releasing"; exit 1; fi
if ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  git tag -a "$tag" "$base" -m "BG Check $tag"
  git push origin "$tag"
fi
git checkout -q "$tag"
git checkout -q "$data" -- BGCheck_Data/EU_Horde.lua BGCheck_Data/EU_Alliance.lua
if [ -n "${NOTE:-}" ]; then printf '%s\n\n' "$NOTE" | cat - CHANGES.md > /tmp/changes && cp /tmp/changes CHANGES.md; fi
curl -fsSL https://raw.githubusercontent.com/BigWigsMods/packager/v2/release.sh -o /tmp/packager.sh
GITHUB_REF="refs/tags/$tag" GITHUB_REF_NAME="$tag" GITHUB_REF_TYPE=tag bash /tmp/packager.sh -g "1.60.1" ${PACKAGER_ARGS:-}
