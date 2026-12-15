#!/usr/bin/env bash
# Load the out-of-tree IPU4P camera stack on a Surface Pro 7 (8086:8a19)
# running linux-surface 7.3.x. Run as root after `make modules` in ./driver
# and after installing /usr/lib/firmware/ipu4p_cpd.bin.
#
#   sudo ./load-ipu4.sh            # load from ./driver build tree (insmod)
#   sudo ./load-ipu4.sh --unload   # remove the stack again
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
DRV=$HERE/driver
IPU_PCI=0000:00:05.0
FW=/usr/lib/firmware/ipu4p_cpd.bin

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run as root"

if [ "${1:-}" = --unload ]; then
	for m in surfacepro7_acpi ov7251 ov5693 ov8865 intel_ipu4_psys \
		 intel_ipu4_isys intel_ipu4_psys_csslib intel_ipu4_isys_csslib \
		 intel_ipu4; do
		rmmod "$m" 2>/dev/null || true
	done
	exit 0
fi

[ -f "$FW" ] || die "$FW missing (see README.md, step 2)"
[ -e "/sys/bus/pci/devices/$IPU_PCI" ] || die "no IPU at $IPU_PCI"

# 1. VT-d: the IPU4P buttress hands the CSE raw physical addresses during
#    firmware authentication. Put only the IPU's (single-device) IOMMU group
#    into identity mode. This must happen while no driver is bound.
grp=$(basename "$(readlink -f /sys/bus/pci/devices/$IPU_PCI/iommu_group)")
ndev=$(ls /sys/kernel/iommu_groups/"$grp"/devices | wc -l)
[ "$ndev" -eq 1 ] || die "IOMMU group $grp has $ndev devices; refusing to change it"
if [ "$(cat /sys/kernel/iommu_groups/"$grp"/type)" != identity ]; then
	echo identity > /sys/kernel/iommu_groups/"$grp"/type
fi
echo "IOMMU group $grp: $(cat /sys/kernel/iommu_groups/"$grp"/type)"

# 2. In-kernel dependencies.
modprobe -a videodev v4l2-async v4l2-fwnode v4l2-cci videobuf2-v4l2 videobuf2-dma-contig \
	videobuf2-dma-sg ipu-bridge intel_skl_int3472_discrete \
	intel_skl_int3472_tps68470

# 3. Replace the in-kernel sensor drivers with the IPU4-tuned ones.
for m in ov5693 ov8865 ov7251; do rmmod "$m" 2>/dev/null || true; done

# 4. IPU4P core, firmware libs, ISYS, PSYS; then sensors and ACPI glue.
ko() {
	local f
	f=$(find "$DRV" -name "$1.ko" -print -quit)
	[ -n "$f" ] || die "$1.ko not built (run make in $DRV)"
	[ -d "/sys/module/${1//-/_}" ] && { echo "$1 already loaded"; return; }
	# insmod does not resolve dependencies: modprobe the in-kernel ones.
	local d
	for d in $(modinfo -F depends "$f" | tr , ' '); do
		case "$d" in intel-ipu4*) ;; *) modprobe "$d" ;; esac
	done
	insmod "$f"
}
for k in intel-ipu4 intel-ipu4-isys-csslib intel-ipu4-psys-csslib \
	 intel-ipu4-isys intel-ipu4-psys ov8865 ov5693 ov7251 surfacepro7_acpi; do
	ko "$k"
done

sleep 2
dmesg | grep -iE 'ipu|ov5693|ov8865|ov7251' | tail -25
ls -l /dev/media* 2>/dev/null || echo "no /dev/media node yet"
