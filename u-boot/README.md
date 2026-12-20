# U-Boot for the RG353V / RG353VS

`u-boot/build.sh` builds mainline U-Boot 2025.07 with the
`anbernic-rgxx3-rk3566_defconfig`. It uses the rkbin BL31 and DDR/TPL blobs
vendored in `u-boot/rkbin/` and produces `u-boot/out/u-boot-rockchip.bin`.

Build dependencies on Debian/Fedora: `build-essential`, `bison`, `flex`,
`swig`, `python3-dev`, `python3-setuptools`, `python3-pyelftools`,
`libssl-dev`, `uuid-dev`, `bc` and an `aarch64-linux-gnu-` cross compiler.
The build is run in a Debian trixie container in CI, matching the U-Boot
documentation's test environment.

The combined image is written into the disk image at sector 64 by
`mkosi.postoutput`:

* SPL/idbloader starts at 32 KiB in the pre-partition gap.
* `u-boot.itb` starts at 8 MiB, inside the reserved loader partition.
* The boot partition begins at 16 MiB, after the loader region.

U-Boot detects RG353V vs RG353VS from SARADC, sets `$fdtfile` to
`rockchip/rk3566-anbernic-rg353v.dtb` or
`rockchip/rk3566-anbernic-rg353vs.dtb`, applies the panel fixup for the
installed DSI panel, and boots `/extlinux/extlinux.conf` from the FAT boot
partition. Both device trees are shipped in the single image.
