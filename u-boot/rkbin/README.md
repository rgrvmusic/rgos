# Rockchip rkbin blobs for U-Boot

These two files are the closed-source pieces that mainline U-Boot needs to
build a bootable image for the RK3566 in the Anbernic RG353V / RG353VS:

* `rk3568_bl31_v1.46.elf` -- ARM Trusted Firmware BL31 (EL3 runtime)
* `rk3568_ddr_1056MHz_v1.26.bin` -- DDR init blob (TPL)

They are build inputs only. The resulting output is
`u-boot/out/u-boot-rockchip.bin`, which `mkosi.postoutput` writes into the
RegrooveOS disk image at sector 64. The blobs themselves are not installed
in the root filesystem.

Fetched from the upstream `rockchip-linux/rkbin` repository at commit
`3e288fe814e059dd06833495f845cab04ac20a5c`:

    bin/rk35/rk3568_bl31_v1.46.elf
    bin/rk35/rk3568_ddr_1056MHz_v1.26.bin

`SHA256SUMS` is verified by `u-boot/build.sh`. To update, replace the files
and regenerate `SHA256SUMS`, then update the versions and checksums in
`u-boot/build.sh` if needed.
