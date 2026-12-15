# Surface Pro 7 cameras on Linux (IPU4P)

Scripts and driver patches that get the **front and rear cameras of the Microsoft Surface Pro 7** working on
Linux, in normal apps such as GNOME Snapshot and Google Meet.

The camera processor (Intel Ice Lake IPU4P, PCI `8086:8a19`) has no driver in mainline Linux. This project builds
on the community driver [paicheck/surfacepro7-camera-ir](https://github.com/paicheck/surfacepro7-camera-ir) and adds:

- installation through DKMS, with Secure Boot signing and loading at boot
- patches that make the driver work reliably with libcamera and PipeWire
- desktop configuration and test scripts

> **Experimental.** This installs out-of-tree kernel modules and has been tested on one Surface Pro 7 only.

## Status

| Camera | Sensor | State |
|---|---|---|
| Front | OV5693 | Works, 2592x1944 sensor mode. Mirrored left to right by default |
| Rear | OV8865 | Works, 3264x1836 sensor mode. Fixed focus |
| Infrared | OV7251 | **Does not work** (CSI-2 D-PHY sync errors); kept from loading |

Tested on 2026-12-16 with Ubuntu, kernel `7.3.6-1-surface` ([linux-surface](https://github.com/linux-surface/linux-surface)),
libcamera 0.7.0, PipeWire 1.6.2 and Secure Boot on.

| App | State |
|---|---|
| GNOME Snapshot | Works |
| Microsoft Edge 159 | Works in a test page with [an extra option](#browsers) |
| Firefox 162 (snap) | Reaches the system permission prompt with [a setting](#browsers); video not confirmed |
| Apps that only read `/dev/video*` | Do not work; they would need a v4l2loopback bridge |

**Known problem:** a camera start occasionally stalls on a corrupt first frame (the front camera, 2 of 7 starts in
one test run and none in later ones). The cause is unknown. Patch 0006 restarts the stream, so the video should appear
about 2 seconds late instead. This passes with simulated stalls; a real one has not happened since the patch.

## Install

You need a Surface Pro 7 running a linux-surface kernel. The scripts are written for Ubuntu.

**1. Get the code and packages.** The driver is a separate project, pinned to the commit the patches are made for.

```bash
sudo apt install git build-essential dkms openssl mokutil msitools v4l-utils linux-headers-surface
git clone https://github.com/csrong99/sp7-pro-ipu4-camera
cd sp7-pro-ipu4-camera
git clone https://github.com/paicheck/surfacepro7-camera-ir driver
git -C driver checkout 92bfe68f0cfcda016318aab9260d74ad27952d7e
```

**2. Get the firmware.** It belongs to Microsoft and is not included here. This script from the driver project
downloads Microsoft's official Surface Pro 7 driver package (about 680 MB) and extracts the one file needed.

```bash
sudo driver/scripts/fetch-firmware.sh --workdir ~/sp7-fw
```

**3. Create a signing key.** The installer needs one, and Secure Boot only loads modules signed with an enrolled key.

```bash
sudo ./sign-modules.sh
sudo reboot
```

Choose a one-time password when asked. On the blue screen during the reboot, pick *Enroll MOK → Continue → Yes*
and enter it. The private key stays on your computer in `/var/lib/shim-signed/mok`.

**4. Install the driver.**

```bash
sudo ./install-boot.sh
```

**5. Set up your desktop session**, as your normal user. The first file hides about 55 unusable raw devices from
camera lists; the second fixes a race at login that could leave you with no cameras.

```bash
install -Dm644 boot/51-sp7-camera.conf ~/.config/wireplumber/wireplumber.conf.d/51-sp7-camera.conf
install -Dm644 boot/wireplumber-sp7-camera.conf ~/.config/systemd/user/wireplumber.service.d/sp7-camera.conf
sudo reboot
```

DKMS rebuilds the driver for each new kernel whose headers are installed.

## Browsers

Browsers open `/dev/video*` by default, which gives no usable picture on this hardware. They have to use PipeWire.

**Edge**: start it with `--enable-features=WebRtcPipeWireCamera`. To make that permanent:

```bash
mkdir -p ~/.local/share/applications
sed 's#^Exec=/usr/bin/microsoft-edge-stable#& --enable-features=WebRtcPipeWireCamera#' \
  /usr/share/applications/microsoft-edge.desktop > ~/.local/share/applications/microsoft-edge.desktop
```

Then quit Edge completely (`edge://quit`) and open it again.

**Firefox**: in `about:config`, set `media.webrtc.camera.allow-pipewire` to `true` and restart. Allow the camera
in both Firefox's prompt and the system's.

**Switching cameras:** only one camera can run at a time. If an app says the camera is busy, turn the camera off,
choose the other one, then turn it back on.

## Mirroring

The front camera is flipped left to right for every app. Video-call apps often mirror your own preview as well, so
your preview may look unmirrored while other people see the mirrored picture. To turn the flip off:

```bash
echo "options ov5693 mirror=0" | sudo tee /etc/modprobe.d/sp7-mirror.conf
sudo reboot
```

## Driver patches

`install-boot.sh` applies these from `boot/patches/` to a copy of the driver source.

| Patch | Problem it solves |
|---|---|
| 0001 | Binned (small) sensor modes give CSI-2 errors and no frames, so they are hidden. `allow_binned=1` brings them back |
| 0002 | After one failed start, the firmware stayed stuck until reboot while PipeWire held the devices open. It is now reset at the next start |
| 0003 | The camera worked once, then was "in use". The driver started with a single buffer; a corrupt first frame usually stalled it. It now waits for 3 buffers, which makes this much rarer |
| 0004 | Opening one camera while the other was running broke the running one and crashed PipeWire. The second open is now refused as busy |
| 0005 | Mirrors the front camera and reports the matching colour pattern (GBRG instead of BGGR) |
| 0006 | A start could still stall on a corrupt first frame, hang for 20 s and crash PipeWire. The driver now restarts the whole stream after about 1.5 seconds, and no longer reports the failure in the way that makes libcamera abort |

On the driver before patch 0003, starts with 1, 2 and 4 queued buffers succeeded 0 of 4, 2 of 4 and 20 of 20 times.

## Test

Close all camera apps first, and run these as your normal user:

```bash
./test-pipewire-cycles.sh 10   # open and close each camera 10 times
./test-camera-switch.sh        # open one camera while the other is running
./test-start-recovery.sh       # fake stalled starts and check the recovery (asks for sudo)
```

They check the frames and end with `failures: 0` when all is well. The frames are deleted afterwards.

## Troubleshooting

```bash
systemctl status sp7-camera.service      # did the driver load?
journalctl -b -k | grep -i ipu           # driver messages
wpctl status                             # are the cameras listed under Video > Sources?
```

- A few `FIFO overflow` or `Frame sync error` lines when a camera starts are normal.
- Auto exposure can take several seconds to settle.
- Suspend and resume have not been tested.
- GStreamer pipelines that hold on to buffers may need `pipewiresrc always-copy=true`.

## Uninstall

```bash
sudo ./uninstall-boot.sh
rm -f ~/.config/wireplumber/wireplumber.conf.d/51-sp7-camera.conf \
      ~/.config/systemd/user/wireplumber.service.d/sp7-camera.conf
sudo reboot
```

The firmware file, signing key and any browser or mirror settings are left in place.

## How it works

- **IOMMU:** the IPU passes raw physical addresses during firmware authentication, which VT-d blocks. At boot,
  `sp7-camera-load` switches only the IPU's own IOMMU group to identity mode before the driver loads. This means
  the IPU is no longer isolated by the IOMMU.
- **libcamera:** the stock version works without changes. Its "simple" pipeline and software ISP turn the raw
  sensor data into normal video.
- **Development:** `load-ipu4.sh`, `sign-modules.sh` and `setup-root.sh` can load a build straight from `driver/`
  without DKMS. `raw10_png.py` converts raw captures to PNG.

## Credits and licence

The driver is the work of [paicheck/surfacepro7-camera-ir](https://github.com/paicheck/surfacepro7-camera-ir) and the
projects it builds on, including Intel's IPU4 driver, ruslanbay/ipu4-next and georgemihaila/sp7-ipu4-camera.
The patches and scripts here were written with the help of Claude Code.

Licensed under [GPL-2.0](LICENSE), like the driver the patches change. Not affiliated with Microsoft or Intel.
