# Regroove OS


A purpose-built OS for rehosting instrument firmwares on Raspberry Pi hardware.

Targets: **Raspberry Pi 3 (including 3A+), Raspberry Pi 4, Raspberry Pi 5,
Compute Module 4, Compute Module 5, and Pi Zero 2 W**. The same image and the
same `kernel8.img` boot all of them: the boot partition carries every device tree
and overlay, `config.txt` scopes the per-board settings, and the firmware picks
by board. The original Pi Zero and Zero W are ARMv6 and cannot run this arm64
image at all.


## Layout

```
mkosi.conf                       shared configuration (Debian trixie, arm64)
mkosi.profiles/dev.conf          on-device tooling, plus a login path
mkosi.profiles/userspace.conf    userspace-only OCI image, no kernel
mkosi.profiles/developer.conf    the dev profile as an OCI image
mkosi.repart/
    00-boot.conf                 vfat boot partition - firmware + kernel
    10-root.conf                 ext4 root
mkosi.extra/                     files copied verbatim into the image root
    boot/firmware/config.txt     Pi firmware config, one file for every board
    boot/firmware/cmdline.txt    kernel command line (single line)
    etc/systemd/system/          regroove-firmware@.service, boot-firmware.mount
    etc/{issue,motd}             console branding
    etc/{security,sysctl.d}/     realtime limits and latency tuning
    usr/lib/os-release           the branding itself - see "Branding" below
    usr/lib/systemd/system-preset/50-regrooveos.preset
                                 enables the serial console getty
mkosi.finalize                   stages the built kernel and modules into the image
mkosi.userspace.finalize         root-filesystem changes shared by both outputs
firmware/                        vendored Pi boot firmware (1.20250305)
kernel/
    rt.fragment                  CONFIG_PREEMPT_RT + no-initramfs requirements
    build.sh                     Raspberry Pi kernel build; fetches source, then stages
    overlays/zero2w-uart.dts     PL011 on the header for the Pi Zero 2 W
    download/                    fetched tarball (gitignored)
tools/
    check-image.sh               static inspection of a built image (needs root)
    qemu-test.sh                 boots it under QEMU
    qemu-dtb-fixture.py          makes the PL011 usable under QEMU - test only
docs/os-base-decision.md         the ADR: why Debian + mkosi
.github/workflows/               image CI, and the userspace container push
```

mkosi names its output `<ImageId>_<ImageVersion>.raw`, so the disk artifacts
are `build/regrooveos_1.raw` and `build/regrooveos-dev_1.raw`. The `_1` comes
from `ImageVersion=1` in `mkosi.conf` and is easy to miss. The userspace
outputs change format, so they are directories: `build/rgos-userspace_1/` and
`build/rgos-developer_1/`.


## Prerequisites

`mkosi` 24.3 is packaged for Fedora 41:

```sh
sudo dnf install mkosi
```

mkosi must be able to execute `aarch64` binaries on your x86_64 host while
building. Confirm the binfmt handler is registered - if this file is missing,
the build will fail partway through with an unhelpful `Exec format error`:

```sh
ls /proc/sys/fs/binfmt_misc/qemu-aarch64
```

Kernel builds need an aarch64 cross toolchain:

```sh
sudo dnf install gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu
```

`make kernel` fetches the Raspberry Pi tree from GitHub. If GitHub is only
reachable through a proxy on your network (Debian and Fedora mirrors usually
are not), export `http_proxy` and `https_proxy` first - the fetch uses `curl`,
which honours both.


## Building

```sh
make summary     # cheapest sanity check: prints the resolved configuration
make kernel      # Raspberry Pi tree + PREEMPT_RT; slow, first run fetches the tree
make build       # produces build/regrooveos_1.raw
make userspace   # produces build/rgos-userspace_1/; no kernel needed
make developer   # the dev userspace: build/rgos-developer_1/; no kernel needed
```

`make build` will refuse to run if the kernel has not been staged - an image
without `kernel8.img` is unbootable, and the failure is worth catching at build
time rather than at boot time.

For a development image with ssh, podman and debug tools:

```sh
make dev         # produces build/regrooveos-dev_1.raw
```

> The dev profile sets the root password to `regroove` and enables autologin.
> It is a bench image. Do not put it on a network you do not control.


## Testing without hardware

Two layers. Neither is a substitute for the third, which is real hardware.

```sh
make check-image           # static: mount both partitions and read the filesystem
make qemu-test             # boot it under QEMU's raspi4b machine
make dev-run               # the same boot, interactively, on the dev image
```

`check-image` is the only layer that can say anything about the boot
partition's FAT32 / 512-byte-sector properties. It also catches the class of
defect that no build exit code reflects: modules that do not match the kernel's
own version string, a unit systemd refuses to parse, a mount unit whose
`WantedBy=` symlink dangles, a getty the image claims to enable but does not, a
boot partition built with 4096-byte sectors.

`qemu-test` boots the real kernel and the real root filesystem, and it is worth
being precise about what that does **not** cover. **QEMU emulates no
VideoCore.** It does not read `config.txt`, does not execute `start4.elf`, and
never loads `kernel8.img` from the FAT partition;
`strings qemu-system-aarch64 | grep -c kernel8.img` returns 0. The kernel is
injected with `-kernel` instead, so the entire Pi boot chain is skipped.
Firmware, HDMI and realtime behaviour stay hardware-only questions. The
firmware's resolution of `console=serial0` is part of that skipped chain: with
no VideoCore to rewrite the alias, the harness injects the concrete tty name
its Pi 4 device tree produces.


## Userspace containers

`make userspace` builds the same Debian root filesystem as the disk image,
with `Format=oci` instead of a partitioned disk: no kernel, device trees,
modules or boot partition. mkosi writes an OCI image layout to
`build/rgos-userspace_1/`, and the generated image config runs `/sbin/init`,
so a container brings up the same systemd userspace.

`make developer` builds the dev userspace the same way, from
`mkosi.profiles/developer.conf`: `apt`, ssh, podman and the debug tools, plus
the dev root password and console autologin. mkosi 24.3 has a single
`Profile=` setting, so that profile includes `dev.conf` rather than passing
two profiles on the command line. Its output is `build/rgos-developer_1/`.

Neither needs `make kernel`. `mkosi.finalize` hands over to
`mkosi.userspace.finalize` before the kernel staging, recognising the
profiles by their `ImageId` (`rgos-userspace` or `rgos-developer`, exported
as `IMAGE_ID`). That finalize is also sourced at the end of the disk build,
so the root-filesystem settings do not diverge between the outputs. For the
containers it additionally masks `boot-firmware.mount`, whose partition does
not exist outside the disk image.

mkosi 24.3 leaves the layout directories owned by its sandbox uid, not by the
invoking user: it only chowns outputs that are not directories. The files are
world-readable, so skopeo and podman can use them, and `make clean` removes
them through `mkosi clean`, which runs with the privileges to delete them.

CI builds both layouts on every push to `main` and on `v*` tags
(`.github/workflows/build-userspace-container.yml`) and pushes
`ghcr.io/<owner>/rgos-userspace` and `ghcr.io/<owner>/rgos-developer`, tagged
`sha-<commit>`, `latest`, and on a release tag the version without its leading
`v`. Both builds run in one container, so the second reuses the package cache
the first populated.

Both images are arm64. The base userspace leaves root locked, so the console
getty is not a login path; use `docker exec` for a shell, as with any
container whose init is systemd. The developer image is the bench exception:
it sets the root password to `regroove` and enables console autologin, as the
dev disk image does. Do not expose it beyond a network you control.

```sh
skopeo inspect docker://ghcr.io/rgrvmusic/rgos-userspace:latest
skopeo inspect docker://ghcr.io/rgrvmusic/rgos-developer:latest
```


## Flashing

```sh
sudo dd if=build/regrooveos_1.raw of=/dev/sdX bs=4M status=progress conv=fsync
```

The microSD slot is only usable on a **Lite** module, one without eMMC. On a
module with eMMC the eMMC is wired to the SD/MMC interface itself, so the
carrier's slot sees no card: the firmware reports "SD CARD NOT DETECTED" and
no `/dev/mmcblk1` appears. This is a hardware property of the module, not the
carrier board or the image, and no config setting changes it. `CM4004008`, for
example, is 4GB RAM with 8GB eMMC; the Lite equivalent is `CM4004000`.

To use an eMMC module, put it in USB boot mode and flash the eMMC instead. Set
the carrier's USB boot / nRPIBOOT jumper or switch before applying power,
connect its USB device port to the host, and run:

```sh
sudo rpiboot -d /usr/share/rpiboot/mass-storage-gadget64
# rpiboot now exposes the eMMC as a USB mass-storage disk, e.g. /dev/sdX
sudo tools/flash-image.sh -y /dev/sdX          # add --dev for the dev image
```

Use the 64-bit `mass-storage-gadget64`; the 32-bit `mass-storage-gadget` is
deprecated and not supported on CM4. When rpiboot is built from the usbboot
tree rather than installed from a package, pass the path to its
`mass-storage-gadget64` directory.

Verify the boot partition is FAT32 before first boot. This is the single most
likely reason for a silent no-boot:

```sh
file -s /dev/sdX1        # expect "FAT (32 bit)"
```

### Growing the root filesystem

The image is sized to its contents, so a freshly flashed card leaves most of
its capacity unused. Grow it once after flashing:

```sh
sudo growpart /dev/sdX 2
sudo resize2fs /dev/sdX2
```

Automatic grow-on-first-boot is not implemented. The root partition does carry
the Discoverable Partitions `GrowFileSystem` flag, but that flag is only acted
on by `systemd-gpt-auto-generator` and `--image=`, neither of which is in play
here, so it currently does nothing.


## Pi Zero 2 W

The Zero 2 W is BCM2710A: four Cortex-A53 cores, ARMv8-A, 512MB, WiFi and
Bluetooth only. It runs the same arm64 kernel and Debian userland as the
other boards; the differences are all in the boot configuration.

`config.txt`'s `[pi02]` section handles the board:

* `vc4-kms-v3d,cma-64` selects KMS. BCM2710 is BCM2835-class, so the generic
  overlay is the correct flavour; the per-SoC names are a BCM2711/BCM2712
  requirement. The overlay's default CMA is 256MB, half of this board's RAM,
  so it is pinned to 64MB. The firmware refuses the overlay below 512MB.
* `dwc2,dr_mode=host` makes the single OTG port a host port.
* `zero2w-uart` disables Bluetooth and moves the PL011 to GPIO 14/15. The
  stock device tree puts the PL011 on GPIO 30-33, wired to the Bluetooth
  module (as ttyAMA1), and leaves the header on the mini UART (ttyS0), which
  is the port the firmware would resolve `serial0` to. The overlay makes the
  header PL011 the user-accessible UART again; it keeps the serial1 alias, so
  the port is still ttyAMA1. See `kernel/overlays/zero2w-uart.dts`.
* `firmware/` vendors both boot firmware pairs. The Zero 2 W chain uses
  `start.elf`/`fixup.dat` and `bootcode.bin`, all from 1.20250305; Debian's
  1.20240424 refuses this GPT disk.

The dev image adds `firmware-brcm80211`, `wpasupplicant` (Debian's spelling)
and `iw`, because the board has no Ethernet and the bench needs a way in. The
production image stays without them. `20-wireless.network` puts `wlan0` on
DHCP once the supplicant has associated; no credentials are shipped, so
`/etc/wpa_supplicant/wpa_supplicant.conf` is the bench's own business.

These settings are checked in the built image (`make check-image`), but the
firmware and UART changes have not yet been booted on Zero 2 W hardware.


## Pi 3

Pi 3 boards, including the Model A+, are BCM2837: ARMv8, so they boot this
arm64 kernel and userland unchanged. The device tree already ships, because
`mkosi.finalize` installs every `.dtb` the kernel build stages and
`bcm2837-rpi-3-a-plus.dtb` is among them.

`config.txt`'s `[pi3]` section carries the board-specific display setting:

* `vc4-kms-v3d,cma-64` selects KMS. BCM2837 is BCM2835-class, so the generic
  overlay is the correct flavour, and CMA is pinned to 64MB for the same
  reason as the Zero 2 W: the default is half of a 512MB board's RAM.

The Model A+ has no Ethernet. The dev image's `firmware-brcm80211`,
`wpasupplicant` and `iw` are the way in; the production image stays without
them, as on the Zero 2 W.

No `dwc2` overlay is needed. The Pi 3 device tree already sets its OTG
controller to host mode, so the single USB port is a host port without help
from `config.txt`.

The serial console needs no board-specific command line. `cmdline.txt` asks
for `console=serial0`, the firmware resolves that alias to ttyAMA0 on a Pi 3
and to ttyAMA1 on a Pi 4 or Zero 2 W, and `console-getty.service` follows
`/dev/console`. This is the same mechanism Raspberry Pi OS uses, and it is why
one `cmdline.txt` covers every board. It has not been booted on Pi 3 hardware
yet.


## Running a rehosted firmware

Stage a userspace outside the OS image, so it survives image updates:

```sh
install -d /var/lib/regroove/move
```

then start the template unit:

```sh
systemctl enable --now regroove-firmware@move.service
```

The unit expects `/var/lib/regroove/<name>/launch` to be executable. Realtime
scheduling is configured on the unit rather than through `limits.d`, so it
applies however the service is started.

