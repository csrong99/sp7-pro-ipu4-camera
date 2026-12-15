#!/usr/bin/env bash
# Open/close each PipeWire camera repeatedly, like an app being started and
# closed, and report per cycle whether frames arrived and whether they are
# complete. A cycle over 8 s is a failure too: the driver can hang ~20 s in a
# failed start and then recover, by which time a real app has given up. Run as the desktop user (no sudo):
#   ./test-pipewire-cycles.sh [cycles]   (default 6)
set -uo pipefail
CYCLES=${1:-6}
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
since=$(date '+%Y-%m-%d %H:%M:%S')

serial() {
	pw-dump 2>/dev/null | python3 -I -c '
import json, sys
for o in json.load(sys.stdin):
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") == "Video/Source" and sys.argv[1] in p.get("node.description", ""):
        print(p["object.serial"]); break' "$1"
}

fails=0
for cam in Front Back; do
	s=$(serial "$cam")
	[ -n "$s" ] || { echo "$cam: no PipeWire node"; fails=$((fails + 1)); continue; }
	for i in $(seq 1 "$CYCLES"); do
		rm -f "$OUT"/*.gray
		t0=$SECONDS
		timeout 35 gst-launch-1.0 -q pipewiresrc target-object="$s" num-buffers=40 \
			! video/x-raw,width=1280,height=720 ! videoconvert \
			! video/x-raw,format=GRAY8 ! multifilesink location="$OUT/f-%02d.gray" \
			>/dev/null 2>&1
		rc=$?; took=$((SECONDS - t0))
		res=$(python3 -I -c '
import glob, sys
import numpy as np
fs = sorted(glob.glob(sys.argv[1] + "/f-*.gray"))
bad = 0; mean = 0
for f in fs[3:]:
    a = np.fromfile(f, dtype=np.uint8)
    if a.size != 1280 * 720: bad += 1; continue
    a = a.reshape(720, 1280).astype(float); mean = a.mean()
    bad += (a.mean(1) < 3).sum() > 0
print(len(fs), bad, round(mean))' "$OUT")
		set -- $res
		ok=OK
		if [ "$rc" -ne 0 ] || [ "$1" -lt 40 ] || [ "$2" -gt 2 ] || [ "$3" -lt 5 ] || [ "$took" -gt 8 ]; then
			ok=FAIL; fails=$((fails + 1))
		fi
		printf '%-5s cycle %d: %-4s rc=%d frames=%s incomplete=%s mean=%s time=%ss\n' "$cam" "$i" "$ok" "$rc" "$1" "$2" "$3" "$took"
		sleep 1
	done
done
echo "--- kernel ($since ..):"
journalctl -k --no-pager --since "$since" | grep -oE "rebuilding ISYS[^(]*|ISYS firmware context rebuilt|ISYS recycle failed.*|can't open stream.*|no frames from [a-z0-9]+|stream stop time out|Frame sync error|FIFO overflow" | sort | uniq -c
echo "failures: $fails"
