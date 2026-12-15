#!/usr/bin/env bash
# Fake stalled camera starts and check that the driver recovers, and that
# PipeWire survives when it cannot. Run as the desktop user; it asks for the
# sudo password to set a driver debug parameter. No images are kept.
set -uo pipefail
P=/sys/module/intel_ipu4_isys/parameters/debug_stall_starts
[ -e "$P" ] || { echo "installed driver lacks patch 0006 (run install-boot.sh, reboot)"; exit 1; }
stall() { echo "$1" | sudo tee "$P" >/dev/null || exit 1; }
OUT=$(mktemp); trap 'rm -f "$OUT"; stall 0' EXIT
since=$(date "+%Y-%m-%d %H:%M:%S")
pid0=$(systemctl --user show -p MainPID --value pipewire)
fails=0
grab() { # camera timeout -> number of frames
	local serial
	serial=$(timeout 10 pw-dump 2>/dev/null | python3 -I -c '
import json, sys
for o in json.load(sys.stdin):
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") == "Video/Source" and sys.argv[1] in p.get("node.description", ""):
        print(p["object.serial"]); break' "$1")
	: >"$OUT"
	timeout -k 5 "$2" gst-launch-1.0 -q pipewiresrc target-object="$serial" num-buffers=40 \
		! video/x-raw,width=1280,height=720 ! videoconvert ! video/x-raw,format=RGB \
		! filesink location="$OUT" >/dev/null 2>&1
	echo $(($(stat -c %s "$OUT") / (1280 * 720 * 3)))
}
expect() { # label frames wanted(all|none)
	local ok=FAIL
	[ "$3" = all ] && [ "$2" -ge 40 ] && ok=OK
	[ "$3" = none ] && [ "$2" -eq 0 ] && ok=OK
	[ $ok = OK ] || fails=$((fails + 1))
	printf '%-44s %-4s frames=%d\n' "$1" $ok "$2"
}
restarts() { # minimum: the driver must really have restarted the stream
	local n
	n=$(journalctl -k --no-pager --since "$mark" | grep -c "stream start stalled; full restart")
	[ "$n" -ge "$1" ] && echo "  driver restarts: $n" || { echo "  FAIL: driver restarts: $n, expected $1"; fails=$((fails + 1)); }
}
mark() { sleep 1.1; mark=$(date "+%Y-%m-%d %H:%M:%S"); }
for cam in Front Back; do
	mark; stall 1;  expect "$cam: one stalled start, recovers" "$(grab $cam 25)" all; restarts 1
	mark; stall 3;  expect "$cam: three stalled starts, recovers" "$(grab $cam 40)" all; restarts 3
	mark; stall 99; expect "$cam: every start stalls, no video" "$(grab $cam 30)" none; restarts 4
	stall 0;  sleep 12; expect "$cam: works again afterwards" "$(grab $cam 25)" all
done
pid1=$(systemctl --user show -p MainPID --value pipewire)
if [ "$pid0" = "$pid1" ] && timeout 5 wpctl status >/dev/null 2>&1; then echo "PipeWire survived"
else echo "PipeWire CRASHED or hangs"; fails=$((fails + 1)); fi
warns=$(journalctl -k --no-pager --since "$since" | grep -cE "WARNING: |BUG: ")
[ "$warns" -eq 0 ] && echo "no kernel warnings" || { echo "kernel warnings: $warns"; fails=$((fails + 1)); }
echo "failures: $fails"
