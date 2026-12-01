#!/bin/bash
# Checks a downloaded release: latest.json valid (version = tag, both platforms, URLs resolve, files are assets of
# this release) and every updater signature verifies with the app's public updater key (minisign).
# Usage: tests/check-release.sh <tag> <dir with the release assets>   (needs jq, curl, minisign)
set -uo pipefail
TAG=$1; DIR=$2; VERSION=${TAG#v}
# Public updater key from client/src-tauri/tauri.conf.json (plugins.updater.pubkey), base64 of the minisign .pub file.
PUBKEY_B64=dW50cnVzdGVkIGNvbW1lbnQ6IG1pbmlzaWduIHB1YmxpYyBrZXk6IDkzNTk1NjdCOTg1NjY0QjMKUldTelpGYVllMVpaazZQdkFTeTltWHBWL01tUCs0U0g5TDczZjJvQTFJYlJiQU8ydHd3TTJuR04K
fail=0
bad() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok:   $*"; }

J=$DIR/latest.json
[ -s "$J" ] || { echo "FAIL: no latest.json in the release"; exit 1; }
jq -e . "$J" >/dev/null || { echo "FAIL: latest.json is not valid JSON"; exit 1; }
v=$(jq -r .version "$J"); [ "$v" = "$VERSION" ] && ok "latest.json version $v" || bad "latest.json version $v, tag $TAG"
jq -e '.pub_date | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")' "$J" >/dev/null && ok "pub_date $(jq -r .pub_date "$J")" || bad "pub_date missing or odd"
for p in windows-x86_64 linux-x86_64; do jq -e ".platforms[\"$p\"].url and .platforms[\"$p\"].signature" "$J" >/dev/null && ok "platform $p listed" || bad "platform $p missing"; done

base64 -d <<<"$PUBKEY_B64" > "$RUNNER_TEMP/updater.pub"
for p in $(jq -r '.platforms | keys[]' "$J"); do
  url=$(jq -r ".platforms[\"$p\"].url" "$J"); name=${url##*/}
  [[ $url == "https://github.com/${GITHUB_REPOSITORY:-stemiwe/easyprax-releases}/releases/download/$TAG/"* ]] || bad "$p: url not in this release: $url"
  code=$(curl -sIL --retry 4 --retry-delay 5 --retry-all-errors -o /dev/null -w '%{http_code}' "$url"); [ "$code" = 200 ] && ok "$p: $name resolves" || bad "$p: $url answers $code"
  [ -s "$DIR/$name" ] || { bad "$p: $name is no asset of $TAG"; continue; }
  jq -r ".platforms[\"$p\"].signature" "$J" | base64 -d > "$RUNNER_TEMP/$p.sig" 2>/dev/null || { bad "$p: signature is not base64"; continue; }
  if out=$(minisign -V -p "$RUNNER_TEMP/updater.pub" -m "$DIR/$name" -x "$RUNNER_TEMP/$p.sig" 2>&1); then
    ok "$p: signature of $name verifies ($(grep -o 'version:[^ ]*' <<<"$out" | head -1))"
    grep -q "version:$VERSION" <<<"$out" || bad "$p: signed version is not $VERSION: $out"
  else bad "$p: signature of $name does NOT verify: $out"; fi
done
# .sig files uploaded next to the installers (optional) must verify too
for s in "$DIR"/*.sig; do
  [ -e "$s" ] || continue
  f=${s%.sig}; base64 -d "$s" > "$RUNNER_TEMP/x.sig" 2>/dev/null || cp "$s" "$RUNNER_TEMP/x.sig"
  minisign -V -p "$RUNNER_TEMP/updater.pub" -m "$f" -x "$RUNNER_TEMP/x.sig" >/dev/null 2>&1 && ok "$(basename "$s") verifies" || bad "$(basename "$s") does not verify"
done
for f in "easyPrax_${VERSION}_x64-setup.exe" "easyPrax_${VERSION}_amd64.AppImage" "easyPrax_${VERSION}_amd64.deb"; do
  [ -s "$DIR/$f" ] && ok "asset $f ($(du -h "$DIR/$f" | cut -f1))" || bad "asset $f missing"
done
exit $fail
