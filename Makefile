# Gateworks Catalina BSP Makefile
#
# Common targets:
#   arm32-toolchain
#   arm64-toolchain
#   boot-firmware: boot firmware
#   jtag-image: JTAG binary image for for boot firmware
#   kernel-image: linux tarball
#   ubuntu-image: Ubuntu compressed disk image
#   arm64-toolchain-menuconfig: configure options for ARM64 toolchain
#   uboot-menuconfig: configure options for uboot
#   linux-menuconfig: configure options for Linux kernel
#   rootfs-image-menuconfig: configure options for Ubuntu rootfs generation image
#   clean-toolchain - clean arm32/arm64 toolchains
#   clean-kernel - clean kernel
#   clean-boot - clean boot firmware
#   clean-rootfs - clean rootfs
#   clean - clean all but downloads
#   distclean - clean all including downloads
#
SHELL := /bin/bash
.SHELLFLAGS := -euo pipefail -c

# The U-Boot/Linux source lists below name tracked .c files that sit beside a
# .y/.l of the same stem (eg. linux/tools/perf/util/expr.{c,y}), and make's
# built-in rules would happily regenerate - ie. overwrite - them. Cancel just
# those rules (an empty pattern rule cancels a built-in one); 'MAKEFLAGS += -r'
# would do it too, but MAKEFLAGS is passed down and would strip the built-in
# rules from the imx-oei/imx-sm/imx-atf/buildroot sub-makes as well.
%.c: %.y
%.c: %.l
%.c: %.w
%.c: %.w %.ch
# ...and the RCS/SCCS rules, which match any target at all.
%: %,v
%: RCS/%,v
%: RCS/%
%: s.%
%: SCCS/s.%

BUILD_DIR	:= $(PWD)/build
DL_DIR		:= $(PWD)/dl
ARM64_TOOLCHAIN_DIR := $(BUILD_DIR)/aarch64-buildroot-linux-gnu_sdk-buildroot
PATH		:= $(ARM64_TOOLCHAIN_DIR)/bin:$(ARM64_TOOLCHAIN_DIR)/sbin:$(PATH)
export PATH

RED	:= $(shell printf "\033[0;31m")
GREEN	:= $(shell printf "\033[0;32m")
YELLOW	:= $(shell printf "\033[0;33m")
RESET	:= $(shell printf "\033[0m")

REQUIRED_BINS = truncate xz tar wget gzip dd du sfdisk stat cpio rsync file bc bison flex python3 swig depmod lzop
K := $(foreach bin,$(REQUIRED_BINS),\
	$(if $(shell command -v $(bin) 2> /dev/null),,$(error "$(RED)No $(bin) in PATH$(RESET)")))

.PHONY: all \
	arm32-toolchain arm64-toolchain \
	arm64-toolchain-menuconfig uboot-menuconfig linux-menuconfig rootfs-image-menuconfig \
	boot-firmware jtag-image kernel-image ubuntu-image \
	clean clean-toolchain clean-kernel clean-boot clean-rootfs \
	distclean

all: boot-firmware kernel-image ubuntu-image

#
# Downloaded ARM32 toolchain (for M33 boot firmware content)
#
ARM32_TOOLCHAIN ?= 14.2.rel1
ARM32_GCC := $(BUILD_DIR)/arm-gnu-toolchain-$(ARM32_TOOLCHAIN)-x86_64-arm-none-eabi/bin/arm-none-eabi-gcc
arm32-toolchain: $(ARM32_GCC)
$(DL_DIR)/arm-gnu-toolchain-$(ARM32_TOOLCHAIN)-x86_64-arm-none-eabi.tar.xz:
	mkdir -p $(DL_DIR)
	wget https://developer.arm.com/-/media/Files/downloads/gnu/$(ARM32_TOOLCHAIN)/binrel/arm-gnu-toolchain-$(ARM32_TOOLCHAIN)-x86_64-arm-none-eabi.tar.xz \
	  -O $(DL_DIR)/arm-gnu-toolchain-$(ARM32_TOOLCHAIN)-x86_64-arm-none-eabi.tar.xz
$(ARM32_GCC): $(DL_DIR)/arm-gnu-toolchain-$(ARM32_TOOLCHAIN)-x86_64-arm-none-eabi.tar.xz
	mkdir -p $(BUILD_DIR)
	( cd $(BUILD_DIR); tar xvf $(DL_DIR)/arm-gnu-toolchain-$(ARM32_TOOLCHAIN)-x86_64-arm-none-eabi.tar.xz; )
	touch $@

#
# buildroot ARM64 toolchain (used for U-Boot/Linux)
#
ARM64_TOOLCHAIN_STAMP := $(BUILD_DIR)/aarch64-buildroot-linux-gnu_sdk-buildroot/.toolchain_ready
ARM64_TOOLCHAIN       := aarch64-linux-
arm64-toolchain: $(ARM64_TOOLCHAIN_STAMP)
$(ARM64_TOOLCHAIN_STAMP): configs/buildroot_arm64_toolchain_defconfig
	@echo -e "$(GREEN)Building arm64 buildroot toolchain...$(RESET)"
	mkdir -p $(BUILD_DIR)
	mkdir -p $(DL_DIR)
	$(MAKE) -C buildroot O=$(BUILD_DIR)/br-toolchain defconfig BR2_DEFCONFIG=$(PWD)/configs/buildroot_arm64_toolchain_defconfig
	$(MAKE) -C buildroot O=$(BUILD_DIR)/br-toolchain BR2_DL_DIR=$(DL_DIR) sdk
	cp $(BUILD_DIR)/br-toolchain/images/aarch64-buildroot-linux-gnu_sdk-buildroot.tar.gz build
	tar -C $(BUILD_DIR) -xf $(BUILD_DIR)/br-toolchain/images/aarch64-buildroot-linux-gnu_sdk-buildroot.tar.gz
	( cd $(ARM64_TOOLCHAIN_DIR)/; ./relocate-sdk.sh )
	touch $@
arm64-toolchain-menuconfig:
	$(MAKE) -C buildroot O=$(BUILD_DIR)/br-toolchain defconfig BR2_DEFCONFIG=$(PWD)/configs/buildroot_arm64_toolchain_defconfig
	$(MAKE) -C buildroot O=$(BUILD_DIR)/br-toolchain BR2_DL_DIR=$(DL_DIR) menuconfig
	$(MAKE) -C buildroot O=$(BUILD_DIR)/br-toolchain BR2_DL_DIR=$(DL_DIR) update-defconfig

#
# boot firmware
#

# container
ELE_FIRMWARE=firmware-ele-imx-2.0.6-c0b284c
$(DL_DIR)/$(ELE_FIRMWARE).bin:
	wget https://www.nxp.com/lgfiles/NMG/MAD/YOCTO/$(ELE_FIRMWARE).bin -O $@
ELE_FIRMWARE_STAMP=$(BUILD_DIR)/.ele_firmware-$(ELE_FIRMWARE)
$(ELE_FIRMWARE_STAMP): $(DL_DIR)/$(ELE_FIRMWARE).bin
	rm -rf $(BUILD_DIR)/firmware-ele-imx-* $(BUILD_DIR)/.ele_firmware-*
	cp $< $(BUILD_DIR)/
	(cd $(BUILD_DIR); sh $(ELE_FIRMWARE).bin --auto-accept)
	touch $@
uboot/mx95b0-ahab-container.img: $(ELE_FIRMWARE_STAMP)
	cp $(BUILD_DIR)/$(ELE_FIRMWARE)/mx95b0-ahab-container.img $@

# ddr firmware (linked into U-Boot flash.bin but used elsewhere in boot)
DDR_FIRMWARE=firmware-imx-8.28-994fa14
$(DL_DIR)/$(DDR_FIRMWARE).bin:
	wget https://www.nxp.com/lgfiles/NMG/MAD/YOCTO/$(DDR_FIRMWARE).bin -O $(DL_DIR)/$(DDR_FIRMWARE).bin
DDR_FIRMWARE_STAMP=uboot/.ddr_firmware_ready
$(DDR_FIRMWARE_STAMP): $(DL_DIR)/$(DDR_FIRMWARE).bin
	rm -rf $(BUILD_DIR)/$(DDR_FIRMWARE)*
	cp $(DL_DIR)/$(DDR_FIRMWARE).bin $(BUILD_DIR)/
	(cd $(BUILD_DIR); sh $(DDR_FIRMWARE).bin --auto-accept)
	cp $(BUILD_DIR)/$(DDR_FIRMWARE)/firmware/ddr/synopsys/lpddr5*v202409.bin uboot
	touch $@

# Source lists for the M33/ATF components: without these the binaries below
# only depend on the toolchain and are never rebuilt after a source edit.
OEI_SRC := $(shell find imx-oei -name '*.c' -o -name '*.h' -o -name '*.S')
SM_SRC  := $(shell find imx-sm -name '*.c' -o -name '*.h' -o -name '*.S')
ATF_SRC := $(shell find imx-atf -name '*.c' -o -name '*.h' -o -name '*.S')

# U-Boot and Linux build in-tree, so they scatter generated sources among the
# real ones (include/generated/, but also lib/oid_registry_data.c,
# scripts/dtc/dtc-lexer.lex.c, spl/include/generated/asm-offsets.h,
# security/selinux/flask.h, ...). Listing those as prerequisites of the image
# that generates them makes the target never settle, and the locations are too
# scattered to prune by directory - so ask git for the tracked files instead.
# Falling back to find keeps a .git-less tree (eg. a source tarball) building:
# it over-lists rather than silently under-lists, since a missed rebuild means
# flashing a stale image.
SRC_PATTERN := '\.(c|h|S|dts|dtsi)$$|(^|/)(Makefile|Kconfig)$$'
tree_src = $(shell cd $(1) 2>/dev/null && { git ls-files 2>/dev/null || find . -type f; } \
	| grep -E $(SRC_PATTERN) | sed -e 's|^\./||' -e 's|^|$(1)/|')
UBOOT_SRC := $(call tree_src,uboot)
LINUX_SRC := $(call tree_src,linux)

# DDR OEI (first point of execution on M33 after BOOT_ROM; configures DRAM)
# list of configs
DDR_CONFIG_LIST ?= 4GB_1Gbx16_1R 8GB_1Gbx16_2R 16GB_2Gbx8_2R
# Template
define GENERATE_DDR_RULE
uboot/oei-m33-ddr-$(1).bin: $$(ARM32_GCC) $$(OEI_SRC)
	@echo -e "$$(GREEN)Building ddr-oei for $(1)...$$(RESET)"
	rm -rf $$(BUILD_DIR)/imx-oei/ddr-$(1)
	TOOLS=$$(BUILD_DIR) $$(MAKE) -C imx-oei BUILD=$$(BUILD_DIR)/imx-oei/ddr-$(1) board=mx95catalina oei=ddr DEBUG=1 r=B0 DDR_CONFIG=lpddr5_timing_$(1) all
	cp $$(BUILD_DIR)/imx-oei/ddr-$(1)/mx95catalina/ddr/oei-m33-ddr.bin uboot/oei-m33-ddr-$(1).bin
endef
# Expand Template for every DDR configuration
$(foreach config,$(DDR_CONFIG_LIST),$(eval $(call GENERATE_DDR_RULE,$(config))))

# TCM OEI (second point of execution on M33; configures tightly coupled mem)
uboot/oei-m33-tcm.bin: $(ARM32_GCC) $(OEI_SRC)
	@echo -e "$(GREEN)Building tcm-oei...$(RESET)"
	rm -rf $(BUILD_DIR)/imx-oei/tcm
	TOOLS=$(BUILD_DIR) $(MAKE) -C imx-oei BUILD=$(BUILD_DIR)/imx-oei/tcm board=mx95catalina oei=tcm DEBUG=1 r=B0 all
	cp $(BUILD_DIR)/imx-oei/tcm/mx95catalina/tcm/oei-m33-tcm.bin uboot

# system manager (third point of execution on M33; stays resident)
imx-sm/configs/mx95catalina/config_trdc.h: imx-sm/configs/mx95catalina.cfg
	@echo -e "$(GREEN)configuring imx-sm...$(RESET)"
	TOOLS=$(BUILD_DIR) $(MAKE) -C imx-sm config=mx95catalina cfg
uboot/m33_image.bin: $(ARM32_GCC) imx-sm/configs/mx95catalina/config_trdc.h $(SM_SRC)
	@echo -e "$(GREEN)Building imx-sm...$(RESET)"
	rm -rf $(BUILD_DIR)/imx-sm
	# imx-sm BUILD must be a relative path not absolute
	$(eval REL_BUILD := $(shell realpath --relative-to=$(PWD)/imx-sm $(BUILD_DIR)/imx-sm))
	# M=1 drops straight into monitor; M=2 drops into monitor on UART char reception
	# (both require using a different UART than U-Boot/Linux)
	# M=3 outputs SM input debug but then exits SM interactive shell
	TOOLS=$(BUILD_DIR) $(MAKE) -C imx-sm BUILD=$(REL_BUILD) config=mx95catalina M=3 all
	cp $(BUILD_DIR)/imx-sm/mx95catalina/m33_image.bin uboot

# ATF (A55; executed after SPL)
uboot/bl31.bin: $(ARM64_TOOLCHAIN_STAMP) $(ATF_SRC)
	@echo -e "$(GREEN)Building imx-atf...$(RESET)"
	rm -rf $(BUILD_DIR)/imx-atf
	CROSS_COMPILE=$(ARM64_TOOLCHAIN) $(MAKE) -C imx-atf BUILD_BASE=$(BUILD_DIR)/imx-atf PLAT=imx95 bl31
	cp $(BUILD_DIR)/imx-atf/imx95/release/bl31.bin uboot

# U-Boot
UBOOT_DEFCONFIG ?= imx95_catalina_defconfig
# Template for U-Boot image per DDR configuration
define GENERATE_UBOOT_RULE
$(BUILD_DIR)/flash-$(1).bin: $$(ARM64_TOOLCHAIN_STAMP) uboot/mx95b0-ahab-container.img $$(DDR_FIRMWARE_STAMP) uboot/oei-m33-ddr-$(1).bin uboot/oei-m33-tcm.bin uboot/m33_image.bin uboot/bl31.bin uboot/board/gateworks/catalina/catalina.env uboot/configs/$$(UBOOT_DEFCONFIG) $$(UBOOT_SRC)
	@echo -e "$$(GREEN)Preparing and building uboot for $(1)...$$(RESET)"
	@# Copy the specific DDR config binary to the generic name expected by U-Boot
	cp uboot/oei-m33-ddr-$(1).bin uboot/oei-m33-ddr.bin
	$$(MAKE) -C uboot $$(UBOOT_DEFCONFIG)
	ARCH=arm64 CROSS_COMPILE=$$(ARM64_TOOLCHAIN) $$(MAKE) -C uboot PYTHON=python3
	cp uboot/flash.bin $(BUILD_DIR)/flash-$(1).bin
# uboot specific target targets cannot run simultaneously
.NOTPARALLEL: $(BUILD_DIR)/flash-$(1).bin
endef
# Expand Template for every DDR configuration
$(foreach config,$(DDR_CONFIG_LIST),$(eval $(call GENERATE_UBOOT_RULE,$(config))))
# U-Boot menuconfig
uboot-menuconfig:
	$(MAKE) -C uboot $(UBOOT_DEFCONFIG)
	ARCH=arm64 $(MAKE) -C uboot menuconfig
	ARCH=arm64 $(MAKE) -C uboot savedefconfig
	cp uboot/defconfig uboot/configs/$(UBOOT_DEFCONFIG)

# Combined boot firmware FIT image
boot-firmware: firmware-catalina.bin
firmware-catalina.bin: $(foreach config,$(DDR_CONFIG_LIST),$(BUILD_DIR)/flash-$(config).bin) boot/boot-firmware.its boot/update-firmware.scr
	cp boot/boot-firmware.its boot/update-firmware.scr $(BUILD_DIR)
	mkimage -D "-I dts -O dtb -i $(BUILD_DIR)" -f "boot-firmware.its" firmware-catalina.bin

# JTAG images
EMMC_BOOT_PARTITION ?= boot0
$(BUILD_DIR)/mkimage_jtag:
	wget https://dev.gateworks.com/jtag/mkimage_jtag -O $(BUILD_DIR)/mkimage_jtag
	chmod +x $(BUILD_DIR)/mkimage_jtag
jtag-image: $(BUILD_DIR)/mkimage_jtag firmware-catalina-$(EMMC_BOOT_PARTITION)-jtag.bin firmware-catalina.bin
firmware-catalina-$(EMMC_BOOT_PARTITION)-jtag.bin: firmware-catalina.bin
	$(BUILD_DIR)/mkimage_jtag --soc imx95 --emmc  -e --partconf=$(EMMC_BOOT_PARTITION) \
	firmware-catalina.bin@$(EMMC_BOOT_PARTITION):erase_all:0 \
	> firmware-catalina-$(EMMC_BOOT_PARTITION)-jtag.bin

# Linux
#
LINUX_DEFCONFIG ?= $(PWD)/configs/imx95_catalina_linux-6.18_defconfig
linux/arch/arm64/boot/Image: $(ARM64_TOOLCHAIN_STAMP) $(LINUX_DEFCONFIG) $(LINUX_SRC)
	@echo -e "$(GREEN)Building Linux kernel...$(RESET)"
	$(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C linux KCONFIG_ALLCONFIG=$(LINUX_DEFCONFIG) alldefconfig
	$(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C linux Image dtbs modules
	touch $@
linux-menuconfig:
	[ -f linux/.config ] || $(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C linux KCONFIG_ALLCONFIG=$(LINUX_DEFCONFIG) alldefconfig
	$(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C linux menuconfig
	$(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C linux savedefconfig
	cp linux/defconfig $(LINUX_DEFCONFIG)

# Linux kernel tarball containing kernel Image, dtbs, modules, and boot.scr
kernel-image: linux-catalina.tar.xz
linux-catalina.tar.xz: $(ARM64_TOOLCHAIN_STAMP) linux/arch/arm64/boot/Image ubuntu/boot.scr configure_kernel_headers.sh
	@echo -e "$(GREEN)Building Linux kernel tarball linux-catalina.tar.xz...$(RESET)"
	# install dir
	rm -rf $(BUILD_DIR)/linux
	mkdir -p $(BUILD_DIR)/linux/boot
	# install uncompressed kernel (for booti)
	cp linux/arch/arm64/boot/Image $(BUILD_DIR)/linux/boot
	# install dtbs
	cp linux/arch/arm64/boot/dts/freescale/imx95*-catalina-*.dtb* $(BUILD_DIR)/linux/boot
	# install bootscript
	@echo -e "$(GREEN)Creating bootscript...$(RESET)"
	mkimage -A arm64 -T script -C none -d ubuntu/boot.scr $(BUILD_DIR)/linux/boot/boot.scr
	# install kernel modules
	@echo -e "$(GREEN)Installing modules...$(RESET)"
	$(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C linux INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH=$(BUILD_DIR)/linux modules_install
	find $(BUILD_DIR)/linux/lib/modules/ -name build -exec rm {} \; # remove the bogus symlink
	# install user space linux headers
	@echo -e "$(GREEN)Installing userspace headers...$(RESET)"
	$(MAKE) -C linux INSTALL_HDR_PATH=$(BUILD_DIR)/linux/usr headers_install
	@echo -e "$(GREEN)Building External modules...$(RESET)"
	# cryptodev-linux build/install
	$(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C cryptodev-linux KERNEL_DIR=../linux
	$(MAKE) ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) -C cryptodev-linux KERNEL_DIR=../linux DESTDIR=$(BUILD_DIR)/linux \
	  INSTALL_MOD_PATH=$(BUILD_DIR)/linux install
	rm cryptodev-linux/cryptodev.mod
	@echo -e "$(GREEN)Installing kernel headers for on-target kernel development...$(RESET)"
	# install kernel headers needed for building external modules (aka linux-devel)
	CROSS_COMPILE=$(ARM64_TOOLCHAIN) ./configure_kernel_headers.sh $(PWD)/linux $(BUILD_DIR)/linux
	@echo -e "$(GREEN)Executing kernel customization scripts...$(RESET)"
	# execute any user kernel customization scripts (passing them kernel biuld dir and install dir) before tarball
	@for file in ./custom_kernel*; do \
	  if [ -f $${file} ] && [ -x $${file} ]; then \
	    echo "Executing: $${file} \"$(PWD)/linux\" \"$(BUILD_DIR)/linux\""; \
	    ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) $${file} "$(PWD)/linux" "$(BUILD_DIR)/linux" || { echo "$${file} failed"; exit 1; } \
	  fi; \
	done
	# tarball
	@echo -e "$(GREEN)Creating tarball...$(RESET)"
	tar -cJf linux-catalina.tar.xz --numeric-owner --owner=0 --group=0 \
	  -C $(BUILD_DIR)/linux .

# Ubuntu based root filesystem
BR2_ROOTFS_BUILDER_DEFCONFIG ?= $(PWD)/configs/buildroot_arm64_ubuntu_rootfs_builder_defconfig
ROOTFS_BUILD_DIR=$(BUILD_DIR)/br-rootfs-builder
ROOTFS_IMAGE_KERNEL_STAMP=$(ROOTFS_BUILD_DIR)/.builder_ready
$(ROOTFS_IMAGE_KERNEL_STAMP): $(ARM64_TOOLCHAIN_STAMP) $(BR2_ROOTFS_BUILDER_DEFCONFIG) ubuntu/first_stage ubuntu/second_stage
	@echo -e "$(GREEN)Building arm64_rootfs_builder buildroot ramdisk/Image for building Ubuntu rootfs...$(RESET)"
	mkdir -p $(ROOTFS_BUILD_DIR)/overlay/etc/init.d/
	# Install the first stage (bootstrap) as an init script with execute permissions
	install -m 755 ubuntu/first_stage $(ROOTFS_BUILD_DIR)/overlay/etc/init.d/S99-first-stage
	# Install the second stage to the root of the overlay
	install -m 755 ubuntu/second_stage $(ROOTFS_BUILD_DIR)/overlay/
	$(MAKE) -C buildroot O=$(ROOTFS_BUILD_DIR) \
	  BR2_DEFCONFIG=$(BR2_ROOTFS_BUILDER_DEFCONFIG) \
	  BR2_TOOLCHAIN_EXTERNAL_PATH=$(BUILD_DIR)/aarch64-buildroot-linux-gnu_sdk-buildroot \
	  defconfig
	$(MAKE) -C buildroot O=$(ROOTFS_BUILD_DIR) BR2_DL_DIR=$(DL_DIR)
	touch $@
rootfs-image-menuconfig:
	$(MAKE) -C buildroot O=$(ROOTFS_BUILD_DIR) \
	  BR2_DEFCONFIG=$(BR2_ROOTFS_BUILDER_DEFCONFIG) \
	  BR2_TOOLCHAIN_EXTERNAL_PATH=$(BUILD_DIR)/aarch64-buildroot-linux-gnu_sdk-buildroot \
	  defconfig
	$(MAKE) -C buildroot O=$(ROOTFS_BUILD_DIR) menuconfig
	$(MAKE) -C buildroot O=$(ROOTFS_BUILD_DIR) savedefconfig

UBUNTU_REL ?= resolute
ROOTFS_IMAGE ?= $(BUILD_DIR)/$(UBUNTU_REL)-ubuntu.ext4
ROOTFS_SIZE=2048M
ROOTFS_OVERLAY_DIR:=$(PWD)/ubuntu/overlay
ROOTFS_METADATA_DIR := $(ROOTFS_BUILD_DIR)/metadata
$(ROOTFS_IMAGE): $(ARM64_TOOLCHAIN_STAMP) $(ROOTFS_IMAGE_KERNEL_STAMP) $(shell find $(ROOTFS_OVERLAY_DIR) -type f)
	@echo -e "$(GREEN)Building $(ROOTFS_IMAGE)...$(RESET)"
	# Create metadata used by first_stage/second_stage script
	rm -rf $(ROOTFS_METADATA_DIR)
	mkdir -p $(ROOTFS_METADATA_DIR)
	@echo "export ARCH=arm64" > $(ROOTFS_METADATA_DIR)/metadata.sh
	@echo "export UBUNTU_REL=$(UBUNTU_REL)" >> $(ROOTFS_METADATA_DIR)/metadata.sh
	@echo "export BSP_REVISION=\"Gateworks Ubuntu (g$(shell git describe --always --dirty) $(shell date -u))\"" >> \
	  $(ROOTFS_METADATA_DIR)/metadata.sh
	# create an image for QEMU's rootfs
	rm -rf $(ROOTFS_IMAGE).tmp $(ROOTFS_IMAGE)
	truncate -s $(ROOTFS_SIZE) $(ROOTFS_IMAGE).tmp
	# launch QEMU for aarm64; the rootfs has an init script that will install
	( \
	  qemu-system-aarch64 \
	    -m 2G -M virt -cpu cortex-a72 -smp 1 \
	    -kernel $(ROOTFS_BUILD_DIR)/images/Image \
	    -initrd $(ROOTFS_BUILD_DIR)/images/rootfs.cpio \
	    -append "console=ttyAMA0 panic=-1" \
	    -netdev user,id=eth0 -device virtio-net-device,netdev=eth0 \
	    -virtfs local,path=$(ROOTFS_OVERLAY_DIR),mount_tag=host_overlay,security_model=mapped-xattr,id=host_overlay \
	    -virtfs local,path=$(ROOTFS_METADATA_DIR),mount_tag=metadata,security_model=none,id=metadata \
	    -drive file=$(ROOTFS_IMAGE).tmp,if=none,format=raw,id=hd0 \
	    -device virtio-blk-device,drive=hd0 \
	    -display none \
	    -chardev stdio,id=char0,logfile=$(ROOTFS_BUILD_DIR)/status,signal=off \
	    -serial chardev:char0 \
	    -no-reboot \
	    -pidfile $(BUILD_DIR)/qemu.pid & \
	  QEMU_PID=$$!; \
	  trap "kill $$QEMU_PID 2>/dev/null" INT TERM; \
	  wait $$QEMU_PID; \
	  trap - INT TERM; \
	)
	# check failure status
	@if ! grep -q "GUEST_BUILD_SUCCESS" $(ROOTFS_BUILD_DIR)/status; then \
	  echo -e "$(RED)Build failed inside guest!$(RESET)"; \
	  exit 1; \
	fi
	# package manifest
	e2cp $(ROOTFS_IMAGE).tmp:package.manifest ./$(UBUNTU_REL)-catalina.manifest
	e2rm $(ROOTFS_IMAGE).tmp:package.manifest
	# move completed image
	mv $(ROOTFS_IMAGE).tmp $(ROOTFS_IMAGE)

# ubuntu compressed disk image
PART_OFFSETMB ?= 1
UBUNTU_FS ?= $(BUILD_DIR)/$(UBUNTU_REL)-catalina.ext4
UBUNTU_IMG ?= $(UBUNTU_REL)-catalina.img
ubuntu-image: $(ARM64_TOOLCHAIN_STAMP) linux-catalina.tar.xz $(ROOTFS_IMAGE)
	@echo -e "$(GREEN)Building Ubuntu compressed disk image $(UBUNTU_IMG).gz...$(RESET)"
	cp $(ROOTFS_IMAGE) $(UBUNTU_FS)
	# resize ext filesystem if needed in order to fit files in linux/install
	# we use du -bc to determine size needed and bump it by 10% (*11/10)
	@( \
	  set -e; \
	  blocksize=$$(e2freefrag $(UBUNTU_FS) | grep "Blocksize:" | cut -d" " -f2); \
	  blockstotal=$$(e2freefrag $(UBUNTU_FS) | grep "Total blocks:" | cut -d" " -f3); \
	  blocksavail=$$(e2freefrag $(UBUNTU_FS) | grep "Free blocks:" | cut -d" " -f3); \
	  bytesneeded=$$(du -bc $(BUILD_DIR)/linux/ | tail -1 | cut -f1); \
	  mbytesneeded=$$(expr $$bytesneeded / 1024 / 1024 \* 11 / 10); \
	  mbytesavail=$$(expr $$blocksize \* $$blocksavail / 1024 / 1024); \
	  mbytestotal=$$(expr $$blocksize \* $$blockstotal / 1024 / 1024); \
	  resizeto=$$(expr $$mbytestotal + $$mbytesneeded); \
	  echo "$(UBUNTU_FS): avail:$${mbytesavail}M/$${mbytestotal}M needed:$${mbytesneeded}M";\
	  if [ $$mbytesneeded -ge $$mbytesavail ]; then \
	    echo "resizing $${mbytestotal}M to $${resizeto}M..."; \
	    e2fsck -fp $(UBUNTU_FS); \
	    resize2fs $(UBUNTU_FS) $${resizeto}M; \
	  fi; \
	)
	# iterate over kernel install dir creating dirs and copying files
	# Pass 1: Create directories and copy regular files
	@( \
	  set -e; \
	  cd $(BUILD_DIR)/linux; \
	  find . -mindepth 1 -not -type l | while read -r i; do \
	    target_path="$${i#./}"; \
	    if [ -d "$$i" ]; then \
	      e2mkdir -G 0 -O 0 "$(UBUNTU_FS):/$$target_path" || { echo -e "$(RED)Failed to create dir: $$target_path$(RESET)"; exit 1; }; \
	    elif [ -f "$$i" ]; then \
	      e2cp -G 0 -O 0 $$( [ -x "$$i" ] && echo "-P 755" ) "$$i" "$(UBUNTU_FS):/$$(dirname "$$target_path")" || { echo -e "$(RED)Failed to create dir: $$target_path$(RESET)"; exit 1; }; \
	    fi; \
	  done; \
	)
	# Pass 2: Create symlinks
	@( \
	  set -e; \
	  cd $(BUILD_DIR)/linux; \
	  find . -mindepth 1 -type l | while read -r i; do \
	    target_path="$${i#./}"; \
	    rel_target=$$(readlink "$$i"); \
	    if [ "$$rel_target" = "./$$(basename "$$target_path")" ] || [ "$$rel_target" = "$$(basename "$$target_path")" ]; then \
	      echo "Skipping circular symlink: /$$target_path -> $$rel_target"; \
	      continue; \
	    fi; \
	    link_dir=$$(dirname "$$target_path"); \
	    abs_src=$$(echo "$$link_dir/$$rel_target" | sed 's#/\./#/#g; s#//#/#g; s#/\.$$##'); \
	    echo e2ln "$(UBUNTU_FS):/$$abs_src" "/$$target_path"; \
	    e2ln "$(UBUNTU_FS):/$$abs_src" "/$$target_path" || { echo -e "$(RED)Failed to create link: $$target_path$(RESET)"; exit 1; }; \
	  done; \
	)
	@echo -e "$(GREEN)Executing rootf customization scripts...$(RESET)"
	# execute any user rootfs customization scripts (passing them the fs image) before copying to image
	# note you can use e2cp, e2mkdir, etc from the e2tools directly on the image without mounting
	@for file in ./custom_rootfs*; do \
	  if [ -f $${file} ] && [ -x $${file} ]; then \
	    echo "Executing: $${file} \"$(UBUNTU_FS)\""; \
	    ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) $${file} "$(UBUNTU_FS)" || { echo "$${file} failed"; exit 1; } \
	  fi; \
	done
	# disk image
	@( \
	  set -e; \
	  sizebytes=$$(stat --format=%s $(UBUNTU_FS)); \
	  sizemb=$$(expr $$sizebytes / 1024 / 1024); \
	  truncate -s $$(expr $$sizemb + $(PART_OFFSETMB))M $(UBUNTU_IMG); \
	)
	ls -l $(UBUNTU_IMG)
	dd if=$(UBUNTU_FS) of=$(UBUNTU_IMG) bs=1M seek=$(PART_OFFSETMB)
	# simple MBR partition table with a single partition
	printf "$$(($(PART_OFFSETMB)*2*1024)),,L,*" | sfdisk -quS $(UBUNTU_IMG)
	@echo -e "$(GREEN)Executing image customization scripts...$(RESET)"
	# execute any user image customization scripts (passing disk image) before compressing
	@for file in ./custom_image*; do \
	  if [ -f $${file} ] && [ -x $${file} ]; then \
	    echo "Executing: $${file} \"$(PWD)/$(UBUNTU_IMG)\""; \
	    ARCH=arm64 CROSS_COMPILE=$(ARM64_TOOLCHAIN) $${file} "$(PWD)/$(UBUNTU_IMG)" || { echo "$${file}} failed"; exit 1; } \
	  fi; \
	done
	# compress
	gzip -f $(UBUNTU_IMG)

clean-toolchain:
	rm -rf $(BUILD_DIR)/arm-gnu-toolchain-$(ARM32_TOOLCHAIN)-x86_64-arm-none-eabi*
	rm -rf $(BUILD_DIR)/aarch64-buildroot-linux-gnu_sdk-buildroot
	rm -rf $(BUILD_DIR)/br-toolchain

clean-boot:
	rm -rf imx-oei/build $(BUILD_DIR)/imx-oei uboot/oei-m33-*.bin
	rm -rf imx-sm/build $(BUILD_DIR)/imx-sm uboot/m33_image.bin
	rm -rf imx-atf/build $(BUILD_DIR)/imx-atf uboot/bl31.bin
	ARCH=arm64 $(MAKE) -C uboot clean
	rm -rf uboot/*.img uboot/*.bin uboot/.ddr_firmware_ready uboot/mx95b0-ahab-container.img
	rm -rf $(BUILD_DIR)/flash-*
	rm -f flash-*.bin firmware-catalina.bin firmware-catalina-$(EMMC_BOOT_PARTITION)-jtag.bin

clean-kernel:
	ARCH=arm64 $(MAKE) -C linux clean
	rm -rf $(BUILD_DIR)/linux linux-catalina.tar.xz
	rm -rf $(BUILD_DIR)/linux

clean-rootfs:
	rm -rf $(BUILD_DIR)/*.ext4*
	rm -rf $(ROOTFS_BUILD_DIR)

clean: clean-rootfs clean-boot clean-kernel
	rm -rf $(BUILD_DIR)
	rm -f linux-catalina.tar.xz
	rm -f $(UBUNTU_REL)-catalina.img.gz

distclean: clean clean-toolchain
	rm -rf $(DL_DIR)
