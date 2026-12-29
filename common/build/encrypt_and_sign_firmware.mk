PACKAGE_FIRMWARE_TOOL :=
TOP ?= ./
FSL_RESTRICTED_CODEC_PATH := $(TOP)/vendor/nxp-private/fsl-restricted-codec/fsl_real_dec

ifeq ($(strip $(PACKAGE_FIRMWARE_TOOL)),)
PACKAGE_FIRMWARE_TOOL := $(TOP)/device/nxp/common/tools/package_tool
endif

# Common key configuration shared by all firmware images.
FIRMWARE_ENCRYPT_KEY_FILE := $(TOP)/device/nxp/common/security/firmware_encrypt_key.bin
FIRMWARE_ENCRYPT_KEY_ID := 0
FIRMWARE_SIGN_KEY_FILE := $(TOP)/device/nxp/common/security/firmware_private_key.der
FIRMWARE_SIGN_KEY_ID := 0

# Accumulators used by the aggregate phony targets and clean.
ALL_FIRMWARE_INITIAL :=
ALL_FIRMWARE_ENCRYPTED :=
ALL_FIRMWARE_SIGNED :=
ALL_FIRMWARE_MANIFEST :=

#
# define_firmware_rules - generate manifest/build/encrypt/sign rules for one firmware.
#
# $(1) firmware binary path (the .bin file)
# $(2) manifest path
#
# Generates the following intermediate files (derived from $(1)):
#   <bin>.initial   - cbor packaged binary
#   <bin>.encrypted - encrypted cbor binary
#   <bin>.signed    - signed encrypted binary
#
# The manifest $(2) is created automatically. Multiple firmwares may share
# the same manifest path; the rule is only emitted once (guarded against
# duplicate-target definitions).
#
define define_firmware_rules
ifeq ($(filter $(2),$(ALL_FIRMWARE_MANIFEST)),)
$(2):
	@touch $$@
	@echo "firmware" > $$@

manifest: $(2)

ALL_FIRMWARE_MANIFEST += $(2)
endif

$(patsubst %.bin,%.bin.initial,$(1)): PACKAGE_FIRMWARE_TOOL := $$(PACKAGE_FIRMWARE_TOOL)
$(patsubst %.bin,%.bin.initial,$(1)): $(1) $(2) $$(PACKAGE_FIRMWARE_TOOL)
	@$$(MKDIR)
	@echo building $$@ from $$<
	@$$(PACKAGE_FIRMWARE_TOOL) -m build $$@ $$< $$(word 2,$$^)

build: $(patsubst %.bin,%.bin.initial,$(1))

$(patsubst %.bin,%.bin.encrypted,$(1)): PACKAGE_FIRMWARE_TOOL := $$(PACKAGE_FIRMWARE_TOOL)
$(patsubst %.bin,%.bin.encrypted,$(1)): FIRMWARE_ENCRYPT_KEY_FILE := $$(FIRMWARE_ENCRYPT_KEY_FILE)
$(patsubst %.bin,%.bin.encrypted,$(1)): FIRMWARE_ENCRYPT_KEY_ID := $$(FIRMWARE_ENCRYPT_KEY_ID)
$(patsubst %.bin,%.bin.encrypted,$(1)): $(patsubst %.bin,%.bin.initial,$(1)) $$(FIRMWARE_ENCRYPT_KEY_FILE) $$(PACKAGE_FIRMWARE_TOOL)
	@$$(MKDIR)
	@echo building $$@ from $$<
	@$$(PACKAGE_FIRMWARE_TOOL) -m encrypt $$@ $$< \
		$$(FIRMWARE_ENCRYPT_KEY_FILE) $$(FIRMWARE_ENCRYPT_KEY_ID)

encrypt: $(patsubst %.bin,%.bin.encrypted,$(1))

$(patsubst %.bin,%.bin.signed,$(1)): PACKAGE_FIRMWARE_TOOL := $$(PACKAGE_FIRMWARE_TOOL)
$(patsubst %.bin,%.bin.signed,$(1)): FIRMWARE_SIGN_KEY_FILE := $$(FIRMWARE_SIGN_KEY_FILE)
$(patsubst %.bin,%.bin.signed,$(1)): FIRMWARE_SIGN_KEY_ID := $$(FIRMWARE_SIGN_KEY_ID)
$(patsubst %.bin,%.bin.signed,$(1)): $(patsubst %.bin,%.bin.encrypted,$(1)) $$(FIRMWARE_SIGN_KEY_FILE) $$(PACKAGE_FIRMWARE_TOOL)
	@$$(MKDIR)
	@echo building $$@ from $$<
	@$$(PACKAGE_FIRMWARE_TOOL) -m sign $$@ $$< \
		$$(FIRMWARE_SIGN_KEY_FILE) $$(FIRMWARE_SIGN_KEY_ID)

sign: $(patsubst %.bin,%.bin.signed,$(1))

ALL_FIRMWARE_INITIAL += $(patsubst %.bin,%.bin.initial,$(1))
ALL_FIRMWARE_ENCRYPTED += $(patsubst %.bin,%.bin.encrypted,$(1))
ALL_FIRMWARE_SIGNED += $(patsubst %.bin,%.bin.signed,$(1))
endef

.PHONY: manifest build encrypt sign clean

#
# VPU firmware (all supported products)
#
ifeq (,$(wildcard $(FSL_RESTRICTED_CODEC_PATH)))
$(info "use linux-imx-firmware")
else
$(info "use restricted-codec firmware")
ifeq ("$(TARGET_PRODUCT)", "mek_8q")
$(shell cp $(FSL_RESTRICTED_CODEC_PATH)/vpu_fw_imx8_dec.bin vendor/nxp/linux-firmware-imx/firmware/vpu/vpu_fw_imx8_dec.bin)
endif
endif

ifeq ("$(TARGET_PRODUCT)", "mek_8q")
FIRMWARE_BINARIES += $(TOP)/vendor/nxp/linux-firmware-imx/firmware/vpu/vpu_fw_imx8_dec.bin
else ifneq (,$(filter evk_95 optima_95,$(TARGET_PRODUCT)))
FIRMWARE_BINARIES += $(TOP)/vendor/nxp/linux-firmware-imx/firmware/vpu/wave633c_codec_fw.bin
else ifeq ("$(TARGET_PRODUCT)", "evk_952")
FIRMWARE_BINARIES += $(TOP)/vendor/nxp/linux-firmware-imx/firmware/vpu/wave511_dec_fw.bin
FIRMWARE_BINARIES += $(TOP)/vendor/nxp/linux-firmware-imx/firmware/ld/imx9xm0p_ld_fw.bin
endif
ifeq ($(strip $(FIRMWARE_BINARIES)),)
$(error FIRMWARE_BINARIES is not defined for TARGET_PRODUCT=$(TARGET_PRODUCT))
endif

# Generate manifest/build/encrypt/sign rules for every firmware in the list.
# Each firmware gets its own manifest, located alongside the binary in its
# directory (e.g. .../firmware/vpu/manifest).
$(foreach fw,$(FIRMWARE_BINARIES),\
	$(eval $(call define_firmware_rules,$(fw),$(dir $(fw))manifest)))

clean:
	@rm -f $(ALL_FIRMWARE_MANIFEST)
	@rm -f $(ALL_FIRMWARE_INITIAL)
	@rm -f $(ALL_FIRMWARE_ENCRYPTED)
