#!/usr/bin/env bash
# Undo install-boot.sh. Run: sudo ./uninstall-boot.sh
set -uo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run with sudo"; exit 1; }
systemctl disable --now sp7-camera.service 2>/dev/null
rm -f /etc/systemd/system/sp7-camera.service /usr/local/sbin/sp7-camera-load \
      /etc/modprobe.d/sp7-camera.conf /etc/dkms/framework.conf.d/sp7-camera.conf
systemctl daemon-reload
for v in $(dkms status -m sp7-camera 2>/dev/null | sed -E 's#^sp7-camera/([^,:]+).*#\1#' | sort -u); do
	dkms remove -m sp7-camera -v "$v" --all
	rm -rf "/usr/src/sp7-camera-$v"
done
update-initramfs -u -k "$(uname -r)"
echo "removed; the in-kernel sensor drivers are used again after reboot"
