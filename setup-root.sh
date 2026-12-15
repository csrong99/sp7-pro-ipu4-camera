#!/usr/bin/env bash
# One-shot root setup: tools, IPU4P firmware, load the driver stack.
# Run from a normal terminal:  sudo ./setup-root.sh
# Output is also saved to ./setup-root.log.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
exec > >(tee "$HERE/setup-root.log") 2>&1
[ "$(id -u)" -eq 0 ] || { echo "run with sudo"; exit 1; }
USER_HOME=$(getent passwd "${SUDO_USER:-root}" | cut -d: -f6)

echo "== 1/3 apt install msitools v4l-utils"
apt-get install -y msitools v4l-utils || exit 1

echo "== 2/3 firmware"
"$HERE/driver/scripts/fetch-firmware.sh" --workdir "$USER_HOME/sp7-fw" || exit 1
ls -l /lib/firmware/ipu4p_cpd.bin

echo "== 3/3 load driver"
"$HERE/load-ipu4.sh"
echo "== exit $?"
chown "${SUDO_USER:-root}": "$HERE/setup-root.log" 2>/dev/null || true
