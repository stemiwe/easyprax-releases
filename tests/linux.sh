#!/bin/bash
# Linux checks of one installer format. Usage: tests/linux.sh <glibc|install|launch> <deb|appimage> <version> <assets dir> <out dir>
# glibc:   no ELF file in the package needs a GLIBC symbol newer than 2.35 (Ubuntu 22.04)
# install: .deb via apt (pulls its dependencies), AppImage chmod +x; writes the binary path to <out>/app-path
# launch:  starts the installed app on $DISPLAY (Xvfb), checks after 20 s: still running, window "easyPrax" mapped,
#          WebKit web process up; screenshot <out>/launch-<format>.png, log <out>/launch-<format>.log
set -uo pipefail
CMD=$1; FMT=$2; VERSION=$3; DIR=$4; OUT=$5
MAX_GLIBC=2.35
mkdir -p "$OUT"
case $FMT in
  deb) PKG=$DIR/easyPrax_${VERSION}_amd64.deb ;;
  appimage) PKG=$DIR/easyPrax_${VERSION}_amd64.AppImage ;;
  *) echo "unknown format $FMT"; exit 2 ;;
esac
[ -s "$PKG" ] || { echo "FAIL: $PKG missing"; exit 1; }
PKG=$(realpath "$PKG")

case $CMD in
glibc)
  X=$RUNNER_TEMP/extract-$FMT; rm -rf "$X"; mkdir -p "$X"
  if [ "$FMT" = deb ]; then dpkg-deb -x "$PKG" "$X"; else
    cp "$PKG" "$X/app.AppImage"; chmod +x "$X/app.AppImage"
    (cd "$X" && ./app.AppImage --appimage-extract >/dev/null) || { echo "FAIL: AppImage does not extract"; exit 1; }
  fi
  worst=0.0; worst_file=""; n=0
  while IFS= read -r f; do
    file -b "$f" | grep -q '^ELF' || continue
    n=$((n + 1))
    v=$(objdump -T "$f" 2>/dev/null | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -V | tail -1)
    [ -n "$v" ] || continue
    if [ "$(printf '%s\n%s\n' "$v" "$worst" | sort -V | tail -1)" = "$v" ] && [ "$v" != "$worst" ]; then worst=$v; worst_file=${f#"$X"/}; fi
  done < <(find "$X" -type f \( -perm -u+x -o -name '*.so*' \))
  echo "ELF files: $n; highest GLIBC symbol: $worst ($worst_file)"
  [ "$(printf '%s\n%s\n' "$worst" "$MAX_GLIBC" | sort -V | tail -1)" = "$MAX_GLIBC" ] || { echo "FAIL: needs GLIBC_$worst > $MAX_GLIBC"; exit 1; }
  echo "ok: GLIBC <= $MAX_GLIBC"
  ;;
install)
  if [ "$FMT" = deb ]; then
    sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 apt-get install -y -q "$PKG" >"$OUT/apt-$FMT.log" 2>&1 || { tail -30 "$OUT/apt-$FMT.log"; echo "FAIL: apt install"; exit 1; }
    BIN=$(dpkg -L easyprax 2>/dev/null | grep -E '^/usr/bin/' | head -1)
    [ -x "$BIN" ] || BIN=$(dpkg -L "$(dpkg-deb -f "$PKG" Package)" | grep -E '^/usr/bin/' | head -1)
    [ -x "$BIN" ] || { echo "FAIL: no binary in /usr/bin after install"; exit 1; }
    dpkg -L "$(dpkg-deb -f "$PKG" Package)" | grep -qE '\.desktop$' && echo "ok: desktop entry installed"
  else
    BIN=$RUNNER_TEMP/easyPrax.AppImage; cp "$PKG" "$BIN"; chmod +x "$BIN"
  fi
  echo "$BIN" > "$OUT/app-path"; echo "ok: installed $FMT -> $BIN"
  ;;
launch)
  BIN=$(cat "$OUT/app-path")
  if [ "$FMT" = appimage ] && ! ldconfig -p | grep -q 'libfuse.so.2'; then export APPIMAGE_EXTRACT_AND_RUN=1; echo "no FUSE 2: APPIMAGE_EXTRACT_AND_RUN=1"; fi
  export EASYPRAX_DATA_DIR=$RUNNER_TEMP/launch-data-$FMT; rm -rf "$EASYPRAX_DATA_DIR"; mkdir -p "$EASYPRAX_DATA_DIR"
  "$BIN" >"$OUT/launch-$FMT.log" 2>&1 & PID=$!
  # the app window (title easyPrax, case-sensitive; the 10x10 "easyprax" one is GTK's leader) and its web process
  win() { xwininfo -root -tree 2>/dev/null | grep -q '"easyPrax"'; }
  web() { ps -eo args | grep -v grep | grep -q WebKitWebProcess; }
  fail=0; t=0
  until { win && web; } || [ $t -ge 90 ] || ! kill -0 $PID 2>/dev/null; do sleep 1; t=$((t + 1)); done
  if win; then echo "ok: window easyPrax after ${t} s"; else echo "FAIL: no window easyPrax after ${t} s"; fail=1; fi
  if web; then echo "ok: WebKit web process running"; else echo "FAIL: no WebKitWebProcess after ${t} s"; fail=1; fi
  sleep 20
  import -window root "$OUT/launch-$FMT.png" 2>/dev/null || echo "note: screenshot failed"
  if kill -0 $PID 2>/dev/null; then echo "ok: still running 20 s later"; else wait $PID; echo "FAIL: exited with code $?"; fail=1; fi
  echo "--- processes"; ps -eo pid,etime,args | grep -iE 'webkit|easyprax' | grep -v grep | cut -c1-160
  echo "--- X windows"; xwininfo -root -tree 2>/dev/null | grep -i '"easyprax"' | head -5
  if grep -iE 'panicked|segmentation|core dumped|error while loading shared' "$OUT/launch-$FMT.log"; then echo "FAIL: crash in log"; fail=1; fi
  kill $PID 2>/dev/null; sleep 2; kill -9 $PID 2>/dev/null; pkill -f WebKitWebProcess 2>/dev/null; pkill -f WebKitNetworkProcess 2>/dev/null
  wait $PID 2>/dev/null
  echo "--- app log (tail)"; tail -20 "$OUT/launch-$FMT.log"
  exit $fail
  ;;
*) echo "unknown command $CMD"; exit 2 ;;
esac
