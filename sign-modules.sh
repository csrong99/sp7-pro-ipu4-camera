#!/usr/bin/env bash
# Sign the built IPU4P/sensor modules with a Machine Owner Key (MOK) so they
# load under Secure Boot (sig_enforce=Y). Run from a normal terminal:
#   sudo ./sign-modules.sh
# First run: creates the key (root-only, /var/lib/shim-signed/mok) and queues
# it for enrollment; you set a one-time password, reboot, and in the blue
# MokManager screen choose "Enroll MOK" -> Continue -> Yes -> that password.
# Re-run after every rebuild of the modules (signing is per .ko file).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
exec > >(tee "$HERE/sign-modules.log") 2>&1
[ "$(id -u)" -eq 0 ] || { echo "run with sudo"; exit 1; }

KVER=$(uname -r)
SIGN=/lib/modules/$KVER/build/scripts/sign-file
DIR=/var/lib/shim-signed/mok
KEY=$DIR/MOK.priv
CRT=$DIR/MOK.der

if [ ! -s "$KEY" ] || [ ! -s "$CRT" ]; then
	echo "== creating MOK key in $DIR"
	mkdir -p "$DIR"
	( umask 077
	  openssl req -new -x509 -newkey rsa:2048 -nodes -days 36500 \
		-subj "/CN=$(hostname) module signing key/" \
		-addext "extendedKeyUsage=codeSigning,1.3.6.1.4.1.311.10.3.6,1.3.6.1.4.1.2312.16.1.2" \
		-outform DER -keyout "$KEY" -out "$CRT" )
	chmod 600 "$KEY"
fi

echo "== signing modules (sha512)"
find "$HERE/driver" -name '*.ko' -print0 | while IFS= read -r -d '' ko; do
	"$SIGN" sha512 "$KEY" "$CRT" "$ko"
	printf '  %-28s %s\n' "$(basename "$ko")" "$(modinfo -F signer "$ko")"
done

if mokutil --test-key "$CRT" | grep -q 'already enrolled'; then
	echo "== key already enrolled; run: sudo ./load-ipu4.sh"
else
	echo "== queueing key for enrollment: choose a one-time password now"
	mokutil --import "$CRT"
	echo "== now reboot; in MokManager pick Enroll MOK -> Continue -> Yes,"
	echo "   type the password, reboot. Then: sudo ./load-ipu4.sh"
fi
chown "${SUDO_USER:-root}": "$HERE/sign-modules.log" 2>/dev/null || true
