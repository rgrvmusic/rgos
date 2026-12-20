# RegrooveOS
#
#   make kernel          build the PREEMPT_RT Raspberry Pi kernel
#   make build           build the Pi disk image
#   make dev             build the Pi development image
#   make kernel-rg353v   build the PREEMPT_RT RK3566 kernel for RG353V
#   make uboot           build mainline U-Boot for RG353V
#   make rg353v          build the RG353V disk image
#   make rg353v-dev      build the RG353V development image
#   make userspace       build the userspace-only OCI image (no kernel needed)
#   make developer       the same OCI image with the dev tooling and login
#   make summary         print the fully resolved mkosi configuration
#   make check-image     inspect a built image without booting it; catches
#                        a kernel/module version mismatch, a bad fstab, a
#                        unit systemd will not parse
#   make check-image-rg353v  inspect the built RG353V image
#   make qemu-test       boot the image's kernel+rootfs under QEMU
#   make qemu-run        same, with the console handed to you
#   make dev-run         the above, on the dev image (the only login path)
#   make run             the mkosi-native qemu path (see README; it cannot
#                        boot this image, which has no ESP)
#   make clean

MKOSI    ?= mkosi
PROFILE  ?=
# Recursive (=), NOT simply-expanded (:=). With := this is evaluated once at
# parse time, when PROFILE is still empty, so it freezes as "" and the
# target-specific `dev: PROFILE := dev` below has nothing left to influence --
# `make dev` then silently builds the *base* image. The failure is invisible:
# mkosi is not passed a profile at all, so it cannot warn about a missing one,
# and you get a clean exit 0 and a working image with the wrong contents.
# It only ever appeared to work for `make build PROFILE=dev`, because a
# command-line variable is set before the Makefile is read.
PROFILE_ARG = $(if $(PROFILE),--profile $(PROFILE),)
# mkosi names its output <ImageId>_<ImageVersion>.raw, and both settings live
# in mkosi.conf. The version suffix is easy to miss: the file is
# build/regrooveos_1.raw, not build/regrooveos.raw, and the dev profile
# overrides ImageId, giving build/regrooveos-dev_1.raw. The userspace
# profiles change the format, so their outputs are directories:
# build/rgos-userspace_1/ and build/rgos-developer_1/. Keep this in step with
# mkosi.conf's ImageVersion.
# Overridable so the checks can be pointed at a dev image or a downloaded one.
IMAGE    ?= build/regrooveos_1.raw
DEV_IMAGE ?= build/regrooveos-dev_1.raw
RG353V_IMAGE ?= build/regrooveos-rg353v_1.raw
RG353V_DEV_IMAGE ?= build/regrooveos-rg353v-dev_1.raw

.PHONY: build dev userspace developer kernel kernel-rg353v uboot rg353v rg353v-dev summary shell run check-image check-image-rg353v qemu-test qemu-run dev-run clean

build:
	@echo ">> mkosi $(PROFILE_ARG) -f build   [PROFILE='$(PROFILE)']"
	$(MKOSI) $(PROFILE_ARG) -f build

# The dev image is the same tree plus the on-device tooling. No point
# building it if the kernel is missing, so let the error surface early.
dev: PROFILE := dev
dev: build

# The OCI userspace is the same tree without kernel or boot partition, so it
# does not need `make kernel`. It reuses the package cache the disk builds
# populate, which is why it is cheap next to an image build.
userspace: PROFILE := userspace
userspace: build

# The developer OCI image is the dev profile with an OCI output. The profile
# is a directory whose mkosi.conf symlinks to dev.conf (mkosi 24.3 has a
# single Profile= setting), so this is still one --profile argument; its
# mkosi.conf.d drop-in overrides Format and ImageId.
developer: PROFILE := developer
developer: build

kernel:
	./kernel/build.sh

# The RG353V uses the same kernel source and RT config, with the arm64
# defconfig and rk3566.fragment, staged in kernel/out-rk3566.
kernel-rg353v:
	./kernel/build.sh rk3566

# Mainline U-Boot and the Rockchip BL31/TPL blobs in u-boot/rkbin/. The
# output is patched into the disk image at sector 64 by mkosi.postoutput.
uboot:
	./u-boot/build.sh

# Board profiles differ only by ImageId, repart layout and firmware package;
# the userspace and finalize logic are shared with the Pi images.
rg353v: PROFILE := rg353v
rg353v: build

rg353v-dev: PROFILE := rg353v-dev
rg353v-dev: build

# Prints every setting after profile and drop-in merging. The cheapest way
# to catch a config mistake without a full build.
summary:
	$(MKOSI) $(PROFILE_ARG) summary

shell:
	$(MKOSI) $(PROFILE_ARG) shell

# Static inspection of the assembled image. Needs root (loop device) and is
# the only one of these that can say anything about the boot partition's
# FAT32 / 512-byte-sector properties.
check-image:
	./tools/check-image.sh $(IMAGE)

check-image-rg353v:
	./tools/check-image.sh $(RG353V_IMAGE)

# Kernels and root filesystems get booted here, boot partitions do not:
# QEMU has no VideoCore emulation, so it cannot run the Pi firmware. Read
# the header of tools/qemu-test.sh before trusting a green run.
qemu-test:
	./tools/qemu-test.sh $(IMAGE)

# Same boot, but the console is handed to you so the box can be logged into.
# Leave QEMU with Ctrl-A then x.
qemu-run:
	INTERACTIVE=1 ./tools/qemu-test.sh $(IMAGE)

# The dev image is the only one with a login path: it sets RootPassword= and
# Autologin=, so /dev/console lands in a root shell. The base image leaves
# root locked, so its console getty presents a prompt nothing can pass --
# which is the right default for something that ships.
dev-run:
	INTERACTIVE=1 ./tools/qemu-test.sh $(DEV_IMAGE)

# The image is arm64 and built for a Pi, so this only proves that the
# userspace and systemd come up. Boot, firmware and the realtime behaviour
# still have to be checked on hardware.
run:
	$(MKOSI) $(PROFILE_ARG) -f qemu

clean:
	$(MKOSI) $(PROFILE_ARG) clean
	# The OCI outputs are directories, and mkosi leaves them owned by the
	# sandbox uid: finalize_staging chowns only outputs that are not
	# directories. Its own rmtree runs after become_root(), so `mkosi clean`
	# can still remove them, while the plain `rm -rf build` at the end cannot.
	# Without these the userspace layouts survive `make clean` every time.
	$(MKOSI) --profile userspace clean
	$(MKOSI) --profile developer clean
	rm -rf build
