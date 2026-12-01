#!/bin/bash
# Checks the rc feed channel/latest-rc.json on main (what devices with the rc switch read besides releases/latest):
# release.sh rewrites it right after publishing, so it must name this release (or a higher one) and, when it names
# this one, be exactly the release's latest.json (which check-release.sh verifies: URLs, signatures, version).
# Usage: tests/check-feed.sh <tag> <dir with the release assets>   (needs gh, jq)
# rc tags: the feed must catch up within ~5 min (finals: 1 min), else FAIL. Final tags: a missing or lower feed is only a warning
# (finals are tested again later, and the feed may be older than the first rc).
set -uo pipefail
TAG=$1; DIR=$2; VERSION=${TAG#v}
REPO=${GITHUB_REPOSITORY:-stemiwe/easyprax-releases}
FEED=channel/latest-rc.json
rc=0; [[ $VERSION == *-rc.* ]] && rc=1

# x.y.z[-rc.N] -> sortable key; rc < final
key() { [[ $1 =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)(-rc\.([0-9]+))?$ ]] || { echo ""; return; }
  printf '%06d%06d%06d%d%06d\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" $([ -n "${BASH_REMATCH[4]}" ] && echo 0 || echo 1) "${BASH_REMATCH[5]:-0}"; }

want=$(key "$VERSION")
[ -n "$want" ] || { echo "FAIL: tag $TAG is not vX.Y.Z or vX.Y.Z-rc.N"; exit 1; }
feed_version=""; tries=3; [ $rc = 0 ] || tries=10
for i in $(seq $tries); do
  # contents API, not raw.githubusercontent.com: no CDN cache, so the check sees the commit at once
  if body=$(gh api "repos/$REPO/contents/$FEED" -q .content 2>/dev/null | base64 -d 2>/dev/null) && [ -n "$body" ]; then
    feed_version=$(jq -r .version <<<"$body" 2>/dev/null)
    have=$(key "$feed_version")
    [ -n "$have" ] && [[ ! $have < $want ]] && break
  fi
  [ $i = $tries ] || { echo "rc feed: ${feed_version:-missing}, waiting for $VERSION ($i/$tries)"; sleep 30; }
done

miss() { if [ $rc = 1 ]; then echo "FAIL: $*"; exit 1; else echo "warning: $*"; exit 0; fi; }
[ -n "$feed_version" ] || miss "no rc feed $FEED on main"
have=$(key "$feed_version")
[ -n "$have" ] || { echo "FAIL: rc feed names an odd version: $feed_version"; exit 1; }
[[ $have < $want ]] && miss "rc feed names $feed_version, older than $VERSION"
if [ "$feed_version" = "$VERSION" ]; then
  if [ "$(jq -S . <<<"$body")" = "$(jq -S . "$DIR/latest.json")" ]; then echo "ok:   rc feed is this release's latest.json ($VERSION)"
  else echo "FAIL: rc feed names $VERSION but differs from the release's latest.json"; exit 1; fi
else
  echo "ok:   rc feed names $feed_version, newer than $VERSION"
fi
