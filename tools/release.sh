#!/usr/bin/env bash
# Builds and uploads a version to CurseForge and GitHub Releases, with fresh player lists and medians.
# usage: release.sh TAG      run it in a checkout of the code to release; the tag is made when it does not exist yet
# needs CF_API_KEY, GITHUB_OAUTH, GH_TOKEN, STATE_KEY. DRY=1 builds the zip without uploading or tagging.
set -euo pipefail
tag=$1
git config user.name "github-actions"
git config user.email "github-actions@users.noreply.github.com"

# the lists and the medians, from the working files
lists=()
for r in eu us; do
  tools/state.sh get $r $r.gz
  [ -e $r.gz ] && lists+=("$r=$r.gz")
done
[ -e eu.gz ] || { echo "::error::no players for Europe"; exit 1; }
python3 tools/bench.py Benchmarks.lua "${lists[@]}"
python3 tools/pack.py eu eu.gz BGCheck_Data
python3 tests/check_data.py 3 BGCheck_Data/Data.lua eu.gz
n=$(grep -o ' n = [0-9]*' BGCheck_Data/Data.lua | tr -dc 0-9)
[ "$n" -ge 25000 ] || { echo "::error::only $n players for Europe, not releasing"; exit 1; }
if [ -e us.gz ] && python3 tools/pack.py us us.gz BGCheck_Data_US && python3 tests/check_data.py 1 BGCheck_Data_US/Data.lua us.gz; then
  us=$(grep -o ' n = [0-9]*' BGCheck_Data_US/Data.lua | tr -dc 0-9)
else
  us=0; git rm -rq --cached BGCheck_Data_US; rm -rf BGCheck_Data_US
fi
rm -f eu.gz us.gz
git add -f Benchmarks.lua BGCheck_Data
[ "$us" = 0 ] || git add -f BGCheck_Data_US

note="Player statistics of $(date -u +%F): $(printf "%'d" "$n") in Europe"
[ "$us" = 0 ] || note="$note, $(printf "%'d" "$us") in America"
[ -z "${DAILY:-}" ] || { printf '%s.\n\n' "$note" | cat - CHANGES.md > /tmp/changes && cp /tmp/changes CHANGES.md; }
echo "$note"

if [ -z "${DRY:-}" ] && ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  git tag -a "$tag" HEAD -m "BG Check $tag"
  git push origin "$tag"
elif [ -n "${DRY:-}" ]; then git tag -f "$tag" HEAD; fi
curl -fsSL https://raw.githubusercontent.com/BigWigsMods/packager/v2/release.sh -o /tmp/packager.sh
GITHUB_REF="refs/tags/$tag" GITHUB_REF_NAME="$tag" GITHUB_REF_TYPE=tag bash /tmp/packager.sh -g "1.60.1" ${DRY:+-d}
