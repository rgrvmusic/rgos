# Vendored Raspberry Pi firmware blobs

These replace the copies from Debian trixie's `raspi-firmware` package
(1.20240424), which cannot boot this image's GPT disk.

The firmware refuses a protective MBR entry (type `0xEE`), which is the first
entry of every GPT disk. The board stops at the rainbow screen and the ACT
LED blinks "kernel not found": the boot files are present, the partition
table is valid, and nothing on the card is broken. See Debian bug #1130560.

* 1.20240424 (trixie's package) - fails
* 1.20241126 - fails
* **1.20250305 - first release that boots this layout** (used here)

Two matched pairs, both from 1.20250305:

* `start4.elf` + `fixup4.dat` - the start4 path (Pi 4 / CM4 / Pi 5 / CM5)
* `start.elf` + `fixup.dat` - the start path (BCM283x / BCM2710, Pi Zero 2 W
  and CM0)

Each pair must come from the same release. `bootcode.bin` is used by the
Zero 2 W and CM0 boot chains (and the older Pis), not by the Pi 4/5
bootloader, but the whole set is kept in step so it does not drift.

This release already knows the CM0: `start.elf` and `start4.elf` contain the
`Compute Module 0` model string and the `cm0` config.txt filter, so the
firmware identifies the board and selects `bcm2710-rpi-cm0.dtb` from the
kernel tree. Boot on CM0 hardware is still unverified.

Source: <https://github.com/raspberrypi/firmware/tree/1.20250305/boot>

| file | sha256 |
| --- | --- |
| `start4.elf` | `d0934327a519a0ac7f6ad1914195e3c6186c77e9f5c2576e6a07527a92694d36` |
| `fixup4.dat` | `1ce9388a0f577f3de037f9453c18ee5af308cc242f404bed3f44a96a74aec4a6` |
| `start.elf` | `d51377206f8a1d9ea5b69591a9986c0f6299f3fd1db233616384ba434207298a` |
| `fixup.dat` | `faa9ad6a7435140556e917584d8aa1aa2fb9cd254ab8fc96172b4d9492fb3fff` |
| `bootcode.bin` | `b7f7faf1a1c6957e2abb79b5a5171eea7e75de60745481ab9c3890801619cef9` |

`mkosi.finalize` installs these over the package's copies. Do not delete them
to "get back to the distro version": the image will build cleanly and hang at
the rainbow screen on real hardware.
