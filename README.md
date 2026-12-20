# Regroove OS


A purpose-built OS for rehosting instrument firmwares on Raspberry Pi hardware.

Targets: **Raspberry Pi 4, Raspberry Pi 5, Compute Module 4, Compute Module 5,
Pi Zero 2 W, and Compute Module Zero (CM0)**, plus **Anbernic RG353V and
RG353VS (Rockchip RK3566)** as a separate board profile. The same Raspberry Pi
image and the same `kernel8.img` boot all Pi boards: the boot partition carries
every device tree and overlay, `config.txt` scopes the per-board settings, and
the firmware picks by board. The original Pi Zero and Zero W are ARMv6 and
cannot run this arm64 image at all. Raspberry Pi 3 is no longer a target.

Boards share one repository, one userspace, one kernel source tree and the
same tooling. A board is a mkosi profile with its own repart directory and
build target, not a separate repository or a copied per-board folder tree:
`rg353v` / `rg353v-dev` select `mkosi.repart-rg353v/`, the RK3566 kernel output
and U-Boot.


## Layout

```
mkosi.conf                       shared configuration (Debian trixie, arm64)
mkosi.profiles/dev.conf          on-device tooling, plus a login path
mkosi.profiles/userspace.conf    userspace-only OCI image, no kernel
mkosi.profiles/developer/        the dev profile as an OCI image
    mkosi.conf                   symlink to mkosi.profiles/dev.conf
    mkosi.conf.d/10-oci.conf     Format=oci and the ImageId
mkosi.profiles/rg353v.conf       Anbernic RG353V / RG353VS board profile
mkosi.profiles/rg353v-dev/       RG353V dev profile (directory, like developer)
mkosi.repart/
    00-boot.conf                 vfat boot partition - firmware + kernel
    10-root.conf                 ext4 root
mkosi.repart-rg353v/
    00-loader.conf               reserved raw U-Boot region (1..16 MiB)
    10-boot.conf                 vfat boot partition - kernel + DTBs + extlinux
    20-root.conf                 ext4 root (same pinned PARTUUID as the Pi)
mkosi.postoutput                 patches U-Boot into RG353V images, marks boot partition bootable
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
u-boot/
    rkbin/                       vendored Rockchip BL31 and DDR/TPL blobs
    build.sh                     mainline U-Boot 2025.07 for RG353V
kernel/
    rt.fragment                  CONFIG_PREEMPT_RT + no-initramfs requirements
    rk3566.fragment              RK3566 panel, touch, joystick, Wi-Fi, MMC config
    build.sh                     kernel build; rpi or rk3566; fetches source, then stages
    download/                    fetched tarball (gitignored)
tools/
    check-image.sh               static inspection of a built image (needs root)
    flash-image.sh               write an image to a card and grow root
    qemu-test.sh                 boots it under QEMU (Pi only)
    qemu-dtb-fixture.py          makes the PL011 usable under QEMU - test only
docs/os-base-decision.md         the ADR: why Debian + mkosi
.github/workflows/               image CI, and the userspace container push
```

mkosi names its output `<ImageId>_<ImageVersion>.raw`, so the disk artifacts
are `build/regrooveos_1.raw`, `build/regrooveos-dev_1.raw`,
`build/regrooveos-rg353v_1.raw` and `build/regrooveos-rg353v-dev_1.raw`. The
`_1` comes from `ImageVersion=1` in `mkosi.conf` and is easy to miss. The
userspace outputs change format, so they are directories:
`build/rgos-userspace_1/` and `build/rgos-developer_1/`.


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

U-Boot for the RG353V additionally needs `bison`, `flex`, `swig`, `bc`,
`python3-devel`, `python3-setuptools`, `python3-pyelftools`, `openssl-devel`
and `uuid-devel` (Debian names: `python3-dev`, `libssl-dev`, `uuid-dev`).
The disk tooling (`check-image.sh`, `flash-image.sh` and the RG353V
postoutput bootable-partition step) uses `gdisk` (`sgdisk`), `parted`,
`e2fsprogs` and `dosfstools`.

`make kernel` fetches the Raspberry Pi tree from GitHub. `make uboot` fetches
mainline U-Boot 2025.07 from source.denx.de. If GitHub (or source.denx.de) is
only reachable through a proxy on your network (Debian and Fedora mirrors
usually are not), export `http_proxy` and `https_proxy` first - the fetches use
`curl`, which honours both.


## Building

```sh
make summary     # cheapest sanity check: prints the resolved configuration
make kernel      # Raspberry Pi tree + PREEMPT_RT; slow, first run fetches the tree
make build       # produces build/regrooveos_1.raw
make userspace   # produces build/rgos-userspace_1/; no kernel needed
make developer   # the dev userspace: build/rgos-developer_1/; no kernel needed

make uboot         # mainline U-Boot + Rockchip blobs -> u-boot/out/
make kernel-rg353v # RK3566 + PREEMPT_RT; stages Image, DTBs, modules
make rg353v        # produces build/regrooveos-rg353v_1.raw
make rg353v-dev    # produces build/regrooveos-rg353v-dev_1.raw
make check-image-rg353v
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
`mkosi.profiles/developer/`: `apt`, ssh, podman and the debug tools, plus the
dev root password and console autologin. mkosi 24.3 has a single `Profile=`
setting, so this is a profile directory whose `mkosi.conf` symlinks to
`dev.conf` and whose `mkosi.conf.d/10-oci.conf` overrides the disk output
settings. A directory profile works on both 24.3 and 25.3; `Include=` does
not, because 25.3 moved it to a different section. Its output is
`build/rgos-developer_1/`.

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

A CM0 has the same Lite / eMMC split: the Lite module uses the carrier's SD
slot, while an eMMC module boots from the eMMC and has to be put in USB boot
mode to be flashed. Use the rpiboot payload that matches the module in your
usbboot release; the procedure below is otherwise the same shape.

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

### RG353V / RG353VS flashing (TF1 only)

RG353V images use a three-partition layout: raw U-Boot loader, FAT boot, ext4
root. `flash-image.sh` detects this from the GPT and grows the root partition
(p3) automatically:

```sh
sudo tools/flash-image.sh --rg353v -y /dev/sdX
sudo tools/flash-image.sh --rg353v-dev -y /dev/sdX
```

Write **TF1 only**. On a dual-boot RG353V, the internal eMMC holds Android;
leave it untouched. `file -s /dev/sdX2` should report `FAT (32 bit)` for the
RG353V boot partition (p2 rather than the Pi image's p1).

### Growing the root filesystem

The image is sized to its contents, so a freshly flashed card leaves most of
its capacity unused. `tools/flash-image.sh` grows the root partition to fill
the card automatically. To do it by hand on a Raspberry Pi image:

```sh
sudo growpart /dev/sdX 2
sudo resize2fs /dev/sdX2
```

For an RG353V image the root is partition 3, so use `growpart /dev/sdX 3` and
`resize2fs /dev/sdX3`.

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
* `disable-bt` disables Bluetooth and moves the PL011 to GPIO 14/15. The
  stock device tree puts the PL011 on GPIO 30-33, wired to the Bluetooth
  module, and leaves the header on the mini UART, which is what `serial0`
  would resolve to. `disable-bt` also rewrites the serial0 alias, so the
  firmware resolves `console=serial0` to the header PL011 (ttyAMA0). It is
  the kernel tree's overlay; the image no longer carries a local one.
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


## CM0

The Compute Module Zero (CM0) is an RP3A0: BCM2710A1, four Cortex-A53 cores,
512MB, Wi-Fi and Bluetooth on the wireless variants. It is the Zero 2 W's SoC
in castellated-module form, so it boots the same arm64 kernel, uses the same
`start.elf`/`fixup.dat` and `bootcode.bin` path, and selects
`bcm2710-rpi-cm0.dtb`, which the kernel build stages and `mkosi.finalize`
installs. The firmware picks the tree from the "Raspberry Pi Compute Module 0"
model string; the vendored 1.20250305 already carries that model and the
`[cm0]` filter.

A CM0 matches both `[cm0]` and `[pi02]`, and `config.txt` has no `[cm0]`
section, so the `[pi02]` block above applies unchanged: generic KMS with 64MB
CMA, `dwc2` in host mode, and `disable-bt`. That last one also sets the
console: the rewritten serial0 alias makes `console=serial0` the header PL011
(ttyAMA0) on GPIO 14/15.

There is no Ethernet. The dev image's `firmware-brcm80211`, `wpasupplicant`
and `iw` cover the wireless variants, as on the Zero 2 W. Lite modules boot
from the carrier's SD slot; modules with eMMC boot from the eMMC, which the
firmware enables for that variant. The image has been checked statically, but
not booted on CM0 hardware yet.


## Anbernic RG353V / RG353VS (RK3566)

The RG353V is a Rockchip RK3566 board (4x Cortex-A55, 2GB RAM, 3.5" 640x480
DSI panel, RK817 PMIC/codec, RTL8821CS Wi-Fi/BT). It boots a separate mkosi
profile but shares the same Debian trixie userspace, systemd services, kernel
source tree (6.12 PREEMPT_RT Raspberry Pi tree with the arm64 `defconfig`,
`rt.fragment` and `rk3566.fragment`) and tooling with the Pi images.

* **Boot chain:** mainline U-Boot 2025.07 (`anbernic-rgxx3-rk3566_defconfig`)
  with the vendored rkbin BL31/DDR blobs. `mkosi.postoutput` writes
  `u-boot-rockchip.bin` at sector 64 and marks the boot partition Legacy BIOS
  Bootable (GPT attribute bit 2) so U-Boot's `bootflow scan -lb` finds it; the
  boot partition starts at 16 MiB. U-Boot detects RG353V vs RG353VS from
  SARADC, sets `$fdtfile`, applies the panel fixup (NV3051D vs ST7703), and
  boots `/extlinux/extlinux.conf`.
* **Single image:** both `rockchip/rk3566-anbernic-rg353v.dtb` and
  `rockchip/rk3566-anbernic-rg353vs.dtb` are shipped; `FDTDIR /` lets U-Boot
  pick the right one.
* **Kernel config:** `kernel/rk3566.fragment` adds the panel revisions,
  Hynitron CST340 touchscreen, ADC joystick, RTL8821CS Wi-Fi/BT and keeps the
  Rockchip MMC/ext4 path built in so the root mounts without an initramfs.
* **Firmware:** `firmware-realtek` is installed and `raspi-firmware` removed
  by the board profile; the Pi boot files are deleted by `mkosi.finalize`.
* **Validation:** there is no QEMU RK3566 machine, so this target is checked
  statically with `make check-image-rg353v` and then on hardware. It has not
  been booted on an RG353V yet.
* **Dual-boot:** flash TF1 only (`--rg353v` / `--rg353v-dev`); the internal
  eMMC Android installation is not touched.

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

