#!/usr/bin/env bash
# Open one camera while the other is streaming, like switching cameras in a
# browser. The second open is expected to be refused ("busy"); the first must
# keep running, PipeWire must survive, and both must open normally afterwards.
# Also prints average colour, to spot a green/magenta cast. No images are kept.
# Run as the desktop user (no sudo): ./test-camera-switch.sh [rounds]
set -uo pipefail
ROUNDS=${1:-3}
OUT=$(mktemp -d); trap 'rm -rf "$OUT"' EXIT
since=$(date "+%Y-%m-%d %H:%M:%S")
pid0=$(systemctl --user show -p MainPID --value pipewire)
fails=0
serial() {
	pw-dump 2>/dev/null | python3 -I -c '
import json, sys
for o in json.load(sys.stdin):
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") == "Video/Source" and sys.argv[1] in p.get("node.description", ""):
        print(p["object.serial"]); break' "$1"
}
grab() { # camera frames file timeout
	timeout "$4" gst-launch-1.0 -q pipewiresrc target-object="$(serial "$1")" num-buffers="$2" \
		! video/x-raw,width=1280,height=720 ! videoconvert ! video/x-raw,format=RGB \
		! filesink location="$3" >/dev/null 2>&1
}
check() { # label file wanted-frames
	python3 -I -c '
import sys, numpy as np
n = 1280 * 720 * 3; a = np.memmap(sys.argv[2], dtype=np.uint8, mode="r") if __import__("os").path.getsize(sys.argv[2]) else np.zeros(0)
f = a.size // n; want = int(sys.argv[3])
rgb = a[(f - 1) * n:f * n].reshape(-1, 3).mean(0).round().astype(int).tolist() if f else None
ok = f >= want and max(rgb) >= 5
print("%-34s %s frames=%d RGB=%s" % (sys.argv[1], "OK  " if ok else "FAIL", f, rgb)); sys.exit(not ok)' "$1" "$2" "$3" || fails=$((fails + 1))
}
for r in $(seq "$ROUNDS"); do
	for pair in "Back Front" "Front Back"; do
		set -- $pair
		: >"$OUT/a"; : >"$OUT/b"; : >"$OUT/c"
		grab "$1" 100 "$OUT/a" 30 & A=$!
		sleep 3; grab "$2" 10 "$OUT/b" 4; wait "$A"
		check "$1 while $2 was opened" "$OUT/a" 100
		sleep 1; grab "$2" 60 "$OUT/c" 20; check "$2 afterwards" "$OUT/c" 60
		sleep 1
	done
done
pid1=$(systemctl --user show -p MainPID --value pipewire)
[ "$pid0" = "$pid1" ] && echo "PipeWire survived" || { echo "PipeWire CRASHED/restarted"; fails=$((fails + 1)); }
warns=$(journalctl -k --no-pager --since "$since" | grep -c "WARNING: ")
[ "$warns" -eq 0 ] && echo "no kernel warnings" || { echo "kernel warnings: $warns (see journalctl -k)"; fails=$((fails + 1)); }
echo "failures: $fails"
