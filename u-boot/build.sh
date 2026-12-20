#!/usr/bin/env bash
# Build mainline U-Boot for the Anbernic RG353V / RG353VS (RK3566).
#
# The RG353V boots from TF1 through the Rockchip boot ROM: the SPL/DDR blob
# and U-Boot proper are loaded from the first sectors of the card, then
# mainline U-Boot detects the board from SARADC, sets $fdtfile and boots the
# kernel through extlinux. No vendor bootloader is involved.
#
# Output lands in u-boot/out/u-boot-rockchip.bin. mkosi.postoutput writes
# that file into the disk image at sector 64 (32 KiB), so the SPL sits in the
# pre-partition gap and u-boot.itb lands at sector 16384 (8 MiB) inside the
# reserved loader partition. The boot partition begins at 16 MiB.

set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

VERSION=${UBOOT_VERSION:-2025.07}
DOWNLOAD=${UBOOT_DOWNLOAD:-$HERE/download}
SRC=${UBOOT_SRC:-$HERE/src/u-boot-$VERSION}
BUILD=${UBOOT_BUILD:-$HERE/build}
OUT=${UBOOT_OUT:-$HERE/out}
JOBS=${JOBS:-$(nproc)}
CROSS=${CROSS_COMPILE:-aarch64-linux-gnu-}

DEFCONFIG=${UBOOT_DEFCONFIG:-anbernic-rgxx3-rk3566_defconfig}
TARBALL=$DOWNLOAD/u-boot-$VERSION.tar.bz2
TARBALL_URL=${UBOOT_TARBALL_URL:-https://source.denx.de/u-boot/u-boot/-/archive/v$VERSION/u-boot-v$VERSION.tar.bz2}

RKBIN=${RKBIN:-$HERE/rkbin}
BL31=${UBOOT_BL31:-$RKBIN/rk3568_bl31_v1.46.elf}
TPL=${UBOOT_TPL:-$RKBIN/rk3568_ddr_1056MHz_v1.26.bin}
BL31_SHA256=c81ac7e8e1fd727cf7f0db62a9aaea760bde2b270e34d98eb264a264b86df749
TPL_SHA256=1af305b6930af4d7afe3af8ddc88d1b353427dae451bfdb4a2e1dbc52488f725

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v "${CROSS}gcc" >/dev/null || {
    echo "error: ${CROSS}gcc not found. Install an aarch64 cross toolchain," >&2
    echo "       or set CROSS_COMPILE= to point at one." >&2
    exit 1
}

[ -f "$BL31" ] || die "missing BL31 blob: $BL31"
[ -f "$TPL" ] || die "missing DDR/TPL blob: $TPL"

if [ -f "$RKBIN/SHA256SUMS" ] && \
   [ "$BL31" = "$RKBIN/rk3568_bl31_v1.46.elf" ] && \
   [ "$TPL" = "$RKBIN/rk3568_ddr_1056MHz_v1.26.bin" ]; then
    echo "==> verifying rkbin checksums"
    (cd "$RKBIN" && sha256sum -c SHA256SUMS)
else
    # Respect explicit overrides, but still check the documented blobs so a
    # truncated download cannot silently produce a bad bootloader.
    actual=$(sha256sum "$BL31" | awk '{print $1}')
    [ "$actual" = "$BL31_SHA256" ] || \
        die "$BL31 has sha256 $actual, expected $BL31_SHA256"
    actual=$(sha256sum "$TPL" | awk '{print $1}')
    [ "$actual" = "$TPL_SHA256" ] || \
        die "$TPL has sha256 $actual, expected $TPL_SHA256"
fi

fetch_tarball() {
    mkdir -p "$DOWNLOAD"
    echo "==> fetching $TARBALL_URL"
    curl --fail --location --retry 5 --retry-delay 3 --retry-all-errors \
         --speed-limit 51200 --speed-time 30 \
         --output "$TARBALL" "$TARBALL_URL"
    bzip2 -t "$TARBALL"

    echo "==> extracting into $SRC"
    local tmp
    tmp=$(mktemp -d "$HERE/.extract.XXXXXX")
    tar -xjf "$TARBALL" -C "$tmp"
    rm -rf "$SRC"
    mkdir -p "$(dirname -- "$SRC")"
    mv "$tmp"/u-boot-* "$SRC"
    rmdir "$tmp"
}

if [ ! -f "$SRC/Makefile" ]; then
    [ -e "$SRC" ] && echo "==> discarding incomplete source tree at $SRC"
    fetch_tarball
fi

rm -rf "$BUILD"
mkdir -p "$BUILD" "$OUT"

echo "==> configuring $DEFCONFIG"
make -C "$SRC" O="$BUILD" ARCH=arm CROSS_COMPILE="$CROSS" \
     BL31="$BL31" ROCKCHIP_TPL="$TPL" \
     "$DEFCONFIG"

echo "==> building U-Boot"
make -C "$SRC" O="$BUILD" ARCH=arm CROSS_COMPILE="$CROSS" \
     BL31="$BL31" ROCKCHIP_TPL="$TPL" \
     -j"$JOBS"

[ -f "$BUILD/u-boot-rockchip.bin" ] || \
    die "build did not produce $BUILD/u-boot-rockchip.bin"

size=$(stat -c %s "$BUILD/u-boot-rockchip.bin")
# The combined image is written at sector 64. Its u-boot.itb begins at
# offset 0x7f8000 in the file (CONFIG_SPL_PAD_TO), which places it at 8 MiB
# on disk. The 15 MiB loader reservation ends at 16 MiB and the boot
# partition starts there, so the whole blob must fit before that boundary.
max=$((16 * 1024 * 1024 - 32 * 1024))
if [ "$size" -gt "$max" ]; then
    die "u-boot-rockchip.bin is $size bytes; exceeds the $max-byte loader region before 16 MiB"
fi

cp "$BUILD/u-boot-rockchip.bin" "$OUT/u-boot-rockchip.bin"

cat <<EOF

Staged:
    $OUT/u-boot-rockchip.bin ($size bytes)

Next: make kernel-rg353v
      make rg353v
EOF
