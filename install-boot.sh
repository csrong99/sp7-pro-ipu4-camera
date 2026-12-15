#!/usr/bin/env bash
# Install the SP7 camera stack so it loads at every boot:
#  - DKMS package "sp7-camera" (rebuilt + MOK-signed for each new kernel)
#  - modprobe blacklist, loader script, sp7-camera.service
# Run from a normal terminal:  sudo ./install-boot.sh   (log: install-boot.log)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
exec > >(tee "$HERE/install-boot.log") 2>&1
[ "$(id -u)" -eq 0 ] || { echo "run with sudo"; exit 1; }
OWNER=${SUDO_USER:-root}
KVER=$(uname -r)
MOK=/var/lib/shim-signed/mok
[ -s $MOK/MOK.priv ] && [ -s $MOK/MOK.der ] || { echo "no MOK key; run sign-modules.sh first"; exit 1; }
[ -s /lib/firmware/ipu4p_cpd.bin ] || { echo "firmware missing"; exit 1; }

echo "== 1/5 packages: dkms, libcamera, PipeWire libcamera plugin, Snapshot"
apt-get install -y dkms libcamera0.7 libcamera-ipa libcamera-tools \
	libspa-0.2-libcamera gstreamer1.0-libcamera gnome-snapshot
mkdir -p /etc/dkms/framework.conf.d
cat > /etc/dkms/framework.conf.d/sp7-camera.conf <<EOC
# Sign DKMS modules with the enrolled MOK (installed by sp7-camera install-boot.sh)
mok_signing_key=$MOK/MOK.priv
mok_certificate=$MOK/MOK.der
EOC

echo "== 2/5 source"
VER=$(sudo -u "$OWNER" git -C "$HERE/driver" rev-parse --short=7 HEAD)
shopt -s nullglob
PATCHES=("$HERE"/boot/patches/*.patch)
if [ "${#PATCHES[@]}" -gt 0 ]; then
	VER="$VER.p$(cat "${PATCHES[@]}" | sha1sum | cut -c1-7)"
fi
SRC=/usr/src/sp7-camera-$VER
# Remove every installed version (old builds, or this one being reinstalled).
for v in $(dkms status -m sp7-camera 2>/dev/null | sed -E 's#^sp7-camera/([^,:]+).*#\1#' | sort -u); do
	dkms remove -m sp7-camera -v "$v" --all
	[ "$v" = "$VER" ] || rm -rf "/usr/src/sp7-camera-$v"
done
rm -rf "$SRC"; mkdir -p "$SRC"
sudo -u "$OWNER" git -C "$HERE/driver" archive HEAD | tar -x -C "$SRC"
for p in "${PATCHES[@]}"; do
	echo "applying $(basename "$p")"
	patch -d "$SRC" -p1 --forward --no-backup-if-mismatch < "$p"
done
sed "s/@VERSION@/$VER/" "$HERE/boot/dkms.conf" > "$SRC/dkms.conf"
chown -R root:root "$SRC"

echo "== 3/5 dkms build+install for $KVER"
dkms add -m sp7-camera -v "$VER"
dkms build -m sp7-camera -v "$VER" -k "$KVER"
dkms install -m sp7-camera -v "$VER" -k "$KVER" --force
echo "-- installed modules:"
bad=0
for m in intel_ipu4 intel_ipu4_isys intel_ipu4_psys intel_ipu4_isys_csslib \
	 intel_ipu4_psys_csslib ov5693 ov8865 ov7251 surfacepro7_acpi; do
	f=$(modinfo -k "$KVER" -n "$m")
	s=$(modinfo -k "$KVER" -F signer "$m")
	printf '  %-24s %-50s %s\n' "$m" "${f#/lib/modules/$KVER/}" "${s:-UNSIGNED}"
	case "$f" in */updates/dkms/*) ;; *) bad=1 ;; esac
	[ -n "$s" ] || bad=1
done
[ "$bad" -eq 0 ] || { echo "ERROR: a module is unsigned or not resolved from updates/dkms"; exit 1; }

echo "== 4/5 boot files"
install -m 644 "$HERE/boot/sp7-camera.modprobe.conf" /etc/modprobe.d/sp7-camera.conf
install -m 755 "$HERE/boot/sp7-camera-load" /usr/local/sbin/sp7-camera-load
install -m 644 "$HERE/boot/sp7-camera.service" /etc/systemd/system/sp7-camera.service
systemctl daemon-reload
systemctl enable sp7-camera.service

echo "== 5/5 initramfs (carries the blacklist)"
update-initramfs -u -k "$KVER"

echo "== done. Reboot, then check: systemctl status sp7-camera.service"
chown "$OWNER": "$HERE/install-boot.log" 2>/dev/null || true
