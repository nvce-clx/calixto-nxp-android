#!/bin/bash

# help function, it display the usage of this script.
help() {
cat << EOF
    This script is executed after "source build/envsetup.sh" and "lunch".

    usage:
        `basename $0` <option>

        options:
           -h/--help               display this help info
           -j[<num>]               specify the number of parallel jobs when build the target, the number after -j should be greater than 0
           bootloader              bootloader will be compiled
           kernel                  kernel, include the kernel modules and device tree files will be compiled
           partition_imgs          generate partition table images
           galcore                 galcore.ko in GPU repo will be compiled
           vvcam                   vvcam.ko, the ISP driver will be compiled
           mxmwifi                 mlan.ko moal.ko, the MXMWifi driver will be compiled
           dtboimage               dtbo images will be built out
           bootimage               boot.img will be built out
           vendorbootimage         vendor_boot.img will be built out
           vendor_dlkmimage        vendor_dlkm.img will be built out
           system_dlkmimage        system_dlkm-imx.img will be built out (Bazel only)
           abi_update_symbol_list  update GKI symbol list
           gblimage                android_esp.img would be built out
           sign_enc_fwimage        encrypt and sign firmware (only for mek_8q and evk_95 and evk_952)
           -c                      use clean build for kernel, not incremental build
           --fast                  enable Bazel --config=fast for faster local builds (dev only, not for release)


    an example to build the whole system with maximum parallel jobs as below:
        `basename $0` -j


EOF

exit;
}

# handle special args, now it is used to handle the option for make parallel jobs option(-j).
# the number after "-j" is the jobs in parallel, if no number after -j, use the max jobs in parallel.
# kernel now can't be controlled from this script, so by default use the max jobs in parallel to compile.
handle_special_arg()
{
    # options other than -j are all illegal
    local jobs;
    if [ ${1:0:2} = "-j" ]; then
        jobs=${1:2};
        if [ -z ${jobs} ]; then                                                # just -j option provided
            parallel_option="-j";
        else
            if [[ ${jobs} =~ ^[0-9]+$ ]] && [ ${jobs} -gt 0 ]; then           # integer bigger than 0 after -j
                 parallel_option="-j${jobs}";
            else
                echo invalid -j parameter;
                exit;
            fi
        fi
    else
        echo Unknown option: ${1};
        help;
    fi
}

# check whether the build product and build mode is selected
if [ -z ${OUT} ] || [ -z ${TARGET_PRODUCT} ]; then
    help;
fi

# global variables
build_android_flag=0
build_whole_android_flag=0
build_bootloader=""
build_kernel=""
build_partition_imgs=""
build_kernel_modules=""
build_kernel_dts=""
build_kernel_oot_module_flag=0
build_galcore=""
build_vvcam=""
build_mxmwifi=""
build_bootimage=""
build_vendorbootimage=""
build_dtboimage=""
build_vendordlkmimage=""
build_systemdlkmimage=""
build_abi_update_symbol_list=""
build_gblimage=""
build_sign_enc_fwimage_flag=0
parallel_option=""
clean_build=0
skip_config_or_clean=0
enable_gki=${ENABLE_GKI:-1}
enable_bazel=${ENABLE_BAZEL:-0}
enable_fast_build=${ENABLE_FAST_BUILD:-0}

# process of the arguments
args=( "$@" )
for arg in ${args[*]} ; do
    case ${arg} in
        -h) help;;
        --help) help;;
        -c) clean_build=1;;
        bootloader) build_bootloader="bootloader";;
        kernel) build_kernel="${OUT}/kernel";
                    build_kernel_modules="KERNEL_MODULES";
                    build_kernel_dts="KERNEL_DTB";;
        partition_imgs) build_partition_imgs="partition_imgs";;
        galcore) build_kernel_oot_module_flag=1;
                    build_galcore="galcore";;
        vvcam) build_kernel_oot_module_flag=1
                    build_vvcam="vvcam";;
        mxmwifi) build_kernel_oot_module_flag=1
                    build_mxmwifi="mxmwifi";;
        bootimage) build_android_flag=1;
                    if [ "${enable_bazel}" -ne 1 ]; then
                        build_kernel="${OUT}/kernel";
                    fi
                    build_bootimage="bootimage";;
        vendorbootimage) build_android_flag=1;
                    if [ "${enable_bazel}" -ne 1 ]; then
                        build_kernel_dts="KERNEL_DTB";
                        build_kernel_oot_module_flag=1;
                        build_kernel_modules="KERNEL_MODULES";
                    fi
                    build_vendorbootimage="vendorbootimage";;
        dtboimage) build_android_flag=1;
                    if [ "${enable_bazel}" -ne 1 ]; then
                    build_kernel_dts="KERNEL_DTB";
                    fi
                    build_dtboimage="dtboimage";;
        vendor_dlkmimage) build_android_flag=1;
                    if [ "${enable_bazel}" -ne 1 ]; then
                        build_kernel_oot_module_flag=1;
                        build_kernel_modules="KERNEL_MODULES";
                    fi
                    build_vendordlkmimage="vendor_dlkmimage";;
        system_dlkmimage) build_systemdlkmimage="system_dlkmimage";;
        abi_update_symbol_list) build_abi_update_symbol_list="abi_update_symbol_list";;
        gblimage) build_gblimage="gblimage";;
        sign_enc_fwimage) build_sign_enc_fwimage_flag=1;;
        --fast) enable_fast_build=1;;
        *) handle_special_arg ${arg};;
    esac
done

# if bootloader and kernel not in arguments, all need to be made
if [ "${build_bootloader}" = "" ] && [ "${build_kernel}" = "" ] && \
        [ "${build_partition_imgs}" = "" ] && [ "${build_gblimage}" = "" ] && \
        [ "${build_kernel_modules}" = "" ] && [ "${build_kernel_dts}" = "" ] && \
        [ ${build_kernel_oot_module_flag} -eq 0 ] && [ ${build_android_flag} -eq 0 ] && \
        [ ${build_sign_enc_fwimage_flag} -eq 0 ]; then
    build_bootloader="bootloader";
    build_kernel="${OUT}/kernel";
    build_partition_imgs="partition_imgs"
    build_kernel_modules="KERNEL_MODULES";
    build_kernel_dts="KERNEL_DTB";
    if [ ${SUPPORT_GBL} ]; then
        build_gblimage="gblimage";
    fi
    build_whole_android_flag=1
    # For mek_8q and evk_95, also enable sign_enc_fwimage when building everything
    if [ "${TARGET_PRODUCT}" = "evk_95" ] || [ "${TARGET_PRODUCT}" = "optima_95" ] || [ "${TARGET_PRODUCT}" = "mek_8q" ] || [ "${TARGET_PRODUCT}" = "evk_952" ]; then
        build_sign_enc_fwimage_flag=1
    fi
fi

# =============================================================================
# Bazel/Kleaf Build Integration
# =============================================================================
# Kleaf-based kernel builds for GKI compliance. All Bazel outputs go to
# ${OUT}/obj/BAZEL_PREBUILT/ or ${OUT}/ and are referenced by BoardConfig.mk.
#
# Targets and Outputs:
#   boot.img        -> ${OUT}/boot-imx.img
#   ramdisk.lz4     -> ${OUT}/obj/BAZEL_PREBUILT/  (for vendor_boot.img)
#   vendor_dlkm.img -> ${OUT}/obj/BAZEL_PREBUILT/  (for super.img)
#   system_dlkm.img -> ${OUT}/system_dlkm-imx.img  (for super.img)
#   *.dtb/*.dtbo    -> ${OUT}/obj/KERNEL_OBJ/.../freescale/ (for dtbo-*.img)
# =============================================================================

if [ "${enable_bazel}" -eq 1 ]; then
  if [[ -n "$parallel_option" && "$parallel_option" =~ ^-j([0-9]+)$ ]]; then
    jobs="${BASH_REMATCH[1]}"
  elif [[ "$parallel_option" == "-j" ]]; then
    jobs=$(nproc 2>/dev/null || echo 8)
  else
    cpu_cores=$(nproc 2>/dev/null || echo 4)
    jobs=$(( cpu_cores > 8 ? 8 : cpu_cores ))
  fi

  orig_dir=$(pwd)
  BAZEL_WORKSPACE_DIR="${BAZEL_WORKSPACE_DIR:-$HOME/android17}"

  if [ ! -d "$BAZEL_WORKSPACE_DIR" ]; then
    echo "[ERROR] Bazel workspace not found: $BAZEL_WORKSPACE_DIR"
    echo "Please set BAZEL_WORKSPACE_DIR environment variable"
    exit 1
  fi

  if [ ! -d "$BAZEL_WORKSPACE_DIR/kernel_imx" ]; then
    echo "[ERROR] kernel_imx not found in: $BAZEL_WORKSPACE_DIR"
    exit 1
  fi

  # ---------------------------------------------------------------------------
  # run_bazel_target: Execute a Bazel target and copy outputs
  # ---------------------------------------------------------------------------
  # Arguments:
  #   --target=TARGET      Bazel target (required)
  #   --label=LABEL        Display label (optional)
  #   --copy=SRC:DEST      Copy file, DEST can be file or dir (repeatable)
  #   --copy-glob=DIR:PATTERN:DEST  Copy files matching glob pattern (repeatable)
  # ---------------------------------------------------------------------------
  run_bazel_target() {
    local target=""
    local label=""
    local -a copy_args=()
    local -a copy_glob_args=()

    while [[ $# -gt 0 ]]; do
      case "$1" in
        --target=*)    target="${1#*=}" ;;
        --label=*)     label="${1#*=}" ;;
        --copy=*)      copy_args+=("${1#*=}") ;;
        --copy-glob=*) copy_glob_args+=("${1#*=}") ;;
        *) echo "[ERROR] Unknown option: $1"; return 1 ;;
      esac
      shift
    done

    if [[ -z "$target" ]]; then
      echo "[ERROR] --target is required"
      return 1
    fi

    label="${label:-Bazel Build}"

    local bazel_config=""
    if [[ "$enable_fast_build" -eq 1 ]]; then
      bazel_config="--config=fast"
    fi

    echo ""
    echo "========================================"
    echo "  ${label}"
    echo "========================================"
    echo "  Target:    $target"
    echo "  Workspace: $BAZEL_WORKSPACE_DIR"
    echo "  Jobs:      $jobs"
    [[ -n "$bazel_config" ]] && echo "  Config:    fast"
    echo "========================================"

    cd "$BAZEL_WORKSPACE_DIR" || { echo "[ERROR] Failed to cd into $BAZEL_WORKSPACE_DIR"; return 1; }

    local start_time=$(date +%s)
    if ! tools/bazel run $bazel_config "$target" --local_resources=cpu="${jobs}"; then
      echo "[ERROR] Bazel build failed: ${label}"
      cd "$orig_dir"
      return 1
    fi
    echo "[INFO] Build completed in $(($(date +%s) - start_time))s"

    # Process --copy=SRC:DEST
    for copy_spec in "${copy_args[@]}"; do
      local src="${copy_spec%%:*}"
      local dest="${copy_spec#*:}"
      if [[ ! -f "$src" ]]; then
        echo "[ERROR] File not found: $src"
        cd "$orig_dir"
        return 1
      fi
      mkdir -p "$(dirname "$dest")"
      if [[ -d "$dest" ]]; then
        cp -fv "$src" "$dest/"
      else
        mkdir -p "$(dirname "$dest")"
        cp -fv "$src" "$dest"
      fi
    done

    # Process --copy-glob=DIR:PATTERN:DEST
    for glob_spec in "${copy_glob_args[@]}"; do
      local dir="${glob_spec%%:*}"
      local rest="${glob_spec#*:}"
      local pattern="${rest%%:*}"
      local dest="${rest#*:}"
      if [[ ! -d "$dir" ]]; then
        echo "[ERROR] Directory not found: $dir"
        cd "$orig_dir"
        return 1
      fi
      mkdir -p "$dest"
      local count=$(find "$dir" -maxdepth 1 -name "$pattern" | wc -l)
      if [[ "$count" -eq 0 ]]; then
        echo "[WARN] No files matching $pattern in $dir"
      else
        cp -fv "$dir"/$pattern "$dest/" 2>/dev/null || true
        echo "[INFO] Copied $count files ($pattern) to $dest"
      fi
    done

    cd "$orig_dir"
    return 0
  }

  # ---------------------------------------------------------------------------
  # get_bazel_soc_name: Map product name to SoC name for Bazel targets
  # ---------------------------------------------------------------------------
  get_bazel_soc_name() {
    local product="$1"
    case "$product" in
      evk_8mp)  echo "imx8mp" ;;
      evk_8mm)  echo "imx8mm" ;;
      evk_8mn)  echo "imx8mn" ;;
      evk_8mq)  echo "imx8mq" ;;
      evk_8ulp) echo "imx8ulp" ;;
      mek_8q)   echo "imx8q" ;;
      evk_95|optima_95)   echo "imx95" ;;
      evk_952)  echo "imx952" ;;
      *)        echo "$product" ;;
    esac
  }

  # ---------------------------------------------------------------------------
  # get_bazel_output_dir: Map product name to Bazel output directory
  # ---------------------------------------------------------------------------
  get_bazel_output_dir() {
    local product="$1"
    case "$product" in
      evk_8mp)  echo "imx_evk_8mp_aarch64" ;;
      evk_8mm)  echo "imx_evk_8mm_aarch64" ;;
      evk_8mn)  echo "imx_evk_8mn_aarch64" ;;
      evk_8mq)  echo "imx_evk_8mq_aarch64" ;;
      evk_8ulp) echo "imx_evk_8ulp_aarch64" ;;
      mek_8q)   echo "imx_mek_8q_aarch64" ;;
      evk_95|optima_95)   echo "imx_evk_95_aarch64" ;;
      evk_952)  echo "imx_evk_952_aarch64" ;;
      *)        echo "imx_${product}_aarch64" ;;
    esac
  }

  # ---------------------------------------------------------------------------
  # build_vendor_boot_ramdisk: Build ramdisk.lz4 for vendor_boot.img via Bazel
  # Output: ${OUT}/obj/BAZEL_PREBUILT/ramdisk.lz4
  # Used by: BOARD_VENDOR_RAMDISK_FRAGMENT.dlkm.PREBUILT in BoardConfigCommon.mk
  # ---------------------------------------------------------------------------
  build_vendor_boot_ramdisk() {
    local product="$1"
    local soc_name=$(get_bazel_soc_name "$product")
    local output_dir=$(get_bazel_output_dir "$product")
    local bazel_dist="$BAZEL_WORKSPACE_DIR/out/${output_dir}/dist"
    local dest="${OUT}/obj/BAZEL_PREBUILT"

    run_bazel_target \
      --target="//kernel_imx:${soc_name}_vendor_boot_dist" \
      --label="vendor_boot ramdisk (${soc_name})" \
      --copy="${bazel_dist}/ramdisk.lz4:${dest}/ramdisk.lz4"
  }

  # ---------------------------------------------------------------------------
  # build_vendor_dlkm: Build vendor_dlkm.img via Bazel
  # Output: ${OUT}/obj/BAZEL_PREBUILT/vendor_dlkm.img
  # Used by: BOARD_PREBUILT_VENDOR_DLKMIMAGE in BoardConfigCommon.mk
  # ---------------------------------------------------------------------------
  build_vendor_dlkm() {
    local product="$1"
    local soc_name=$(get_bazel_soc_name "$product")
    local output_dir=$(get_bazel_output_dir "$product")
    local bazel_dist="$BAZEL_WORKSPACE_DIR/out/${output_dir}/dist"
    local dest="${OUT}/obj/BAZEL_PREBUILT"

    run_bazel_target \
      --target="//kernel_imx:${soc_name}_vendor_dlkm_dist" \
      --label="vendor_dlkm (${soc_name})" \
      --copy="${bazel_dist}/vendor_dlkm.img:${dest}/vendor_dlkm.img"
  }

  # ---------------------------------------------------------------------------
  # build_boot_image: Build boot-imx.img via Bazel
  # Output: out/target/product/${product}/boot-imx.img
  # ---------------------------------------------------------------------------
  build_boot_image() {
    local product="$1"
    local soc_name=$(get_bazel_soc_name "$product")
    local output_dir=$(get_bazel_output_dir "$product")
    local bazel_dist="$BAZEL_WORKSPACE_DIR/out/${output_dir}/dist"
    local android_out="$orig_dir/out/target/product/${product}"

    run_bazel_target \
      --target="//kernel_imx:${soc_name}_boot_dist" \
      --label="boot-imx.img (${soc_name})" \
      --copy="${bazel_dist}/boot.img:${android_out}/boot-imx.img"
  }

  # ---------------------------------------------------------------------------
  # build_dtb_files: Build DTB/DTBO files via Bazel
  # Output: ${OUT}/obj/KERNEL_OBJ/arch/arm64/boot/dts/freescale/*.dtb
  # Used by: dtbo.mk -> TARGET_DTB -> mkdtimg -> dtbo-*.img
  # ---------------------------------------------------------------------------
  build_dtb_files() {
    local product="$1"
    local soc_name=$(get_bazel_soc_name "$product")
    local output_dir=$(get_bazel_output_dir "$product")
    local bazel_dist="$BAZEL_WORKSPACE_DIR/out/${output_dir}/dist"
    local kernel_out_dtb="${OUT}/obj/KERNEL_OBJ/arch/arm64/boot/dts/freescale"

    run_bazel_target \
      --target="//kernel_imx:${soc_name}_dtb_dist" \
      --label="DTB/DTBO files (${soc_name})" \
      --copy-glob="${bazel_dist}:*.dtb:${kernel_out_dtb}" \
      --copy-glob="${bazel_dist}:*.dtbo:${kernel_out_dtb}"
  }

  # ---------------------------------------------------------------------------
  # build_system_dlkm: Build system_dlkm-imx.img via Bazel
  # Output: out/target/product/${product}/system_dlkm-imx.img
  # ---------------------------------------------------------------------------
  build_system_dlkm() {
    local product="$1"
    local soc_name=$(get_bazel_soc_name "$product")
    local output_dir=$(get_bazel_output_dir "$product")
    local bazel_dist="$BAZEL_WORKSPACE_DIR/out/${output_dir}/dist"
    local android_out="$orig_dir/out/target/product/${product}"

    run_bazel_target \
      --target="//kernel_imx:${soc_name}_system_dlkm_dist" \
      --label="system_dlkm-imx.img (${soc_name})" \
      --copy="${bazel_dist}/system_dlkm.erofs.img:${android_out}/system_dlkm-imx.img"
    echo "[SUCCESS] system_dlkm-imx.img built: $android_out/system_dlkm-imx.img"
    return 0
  }

  # ---------------------------------------------------------------------------
  # Handle vendorbootimage target
  # Flow: Bazel ramdisk.lz4 -> BAZEL_PREBUILT -> Android vendorbootimage
  # ---------------------------------------------------------------------------
  if [ -n "${build_vendorbootimage}" ]; then
    # Step 1: Build ramdisk.lz4 with Bazel
    build_vendor_boot_ramdisk "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build vendor boot ramdisk.lz4"
      exit 1
    }

    # Step 2: Continue to Android build below (don't exit here)
    # The Android build will pick up ramdisk.lz4 and create vendor_boot.img
  fi

  # ---------------------------------------------------------------------------
  # Handle bootimage target
  # ---------------------------------------------------------------------------
  if [ -n "${build_bootimage}" ]; then
    build_boot_image "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build boot-imx.img"
      exit 1
    }
  fi

  # ---------------------------------------------------------------------------
  # Handle vendor_dlkmimage target
  # ---------------------------------------------------------------------------
  if [ -n "${build_vendordlkmimage}" ]; then
    build_vendor_dlkm "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build vendor_dlkm.img"
      exit 1
    }
  fi

  # ---------------------------------------------------------------------------
  # Handle dtboimage target
  # ---------------------------------------------------------------------------
  if [ -n "${build_dtboimage}" ]; then
    build_dtb_files "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build DTB/DTBO files"
      exit 1
    }
  fi

  # ---------------------------------------------------------------------------
  # Handle system_dlkmimage target
  # ---------------------------------------------------------------------------
  if [ -n "${build_systemdlkmimage}" ]; then
    build_system_dlkm "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build system_dlkm-imx.img"
      exit 1
    }

    echo ""
    echo "[DONE] system_dlkm-imx.img build complete"
    exit 0
  fi

  # ---------------------------------------------------------------------------
  # Handle abi_update_symbol_list target
  # ---------------------------------------------------------------------------
  if [ -n "${build_abi_update_symbol_list}" ]; then
    run_bazel_target \
      --target="//kernel_imx:imx_ddk_modules_abi_update_symbol_list" \
      --label="ABI Symbol List Update"

    exit 0
  fi

  # ---------------------------------------------------------------------------
  # Handle full build (build_whole_android_flag)
  # ---------------------------------------------------------------------------
  if [ ${build_whole_android_flag} -eq 1 ]; then
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║  Full Bazel Build: boot + vendor_boot + vendor_dlkm + system_dlkm + dtb"
    echo "╚══════════════════════════════════════════════════════════════╝"

    build_boot_image "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build boot.img"
      exit 1
    }

    build_vendor_boot_ramdisk "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build vendor boot ramdisk.lz4"
      exit 1
    }

    build_vendor_dlkm "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build vendor_dlkm.img"
      exit 1
    }

    build_system_dlkm "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build system_dlkm-imx.img"
      exit 1
    }

    build_dtb_files "${TARGET_PRODUCT}" || {
      echo "[ERROR] Failed to build DTB/DTBO files"
      exit 1
    }

    echo ""
    echo "[INFO] Bazel kernel builds complete, continuing with Android build..."
  fi
fi

# When Bazel is enabled, skip traditional kernel/modules/dts build for full builds
if [ "${enable_bazel}" -eq 1 ] && [ ${build_whole_android_flag} -eq 1 ]; then
    build_kernel=""
    build_kernel_modules=""
    build_kernel_dts=""
    build_kernel_oot_module_flag=0
fi

# vvcam.ko need build with in-tree modules each time to make sure "insmod vvcam.ko" works
if [ -n "${build_kernel_modules}" ] && [ ${TARGET_PRODUCT} = "evk_8mp" ]; then
    build_vvcam="vvcam";
    build_kernel_oot_module_flag=1;
fi

# mlan.ko and moal.ko need build with in-tree modules each time to make sure "insmod mlan.ko" and "insmod moal.ko" works
if [ -n "${build_kernel_modules}" ]; then
    build_mxmwifi="mxmwifi";
    build_kernel_oot_module_flag=1;
fi

product_makefile=`pwd`/`find device/calixto -maxdepth 4 -name "${TARGET_PRODUCT}.mk"`;
product_path=${product_makefile%/*}
soc_path=`pwd`/device/nxp/imx9
nxp_git_path=`pwd`/device/nxp

# encrypt and sign firmware for mek_8q, evk_95 and evk_952 when sign_enc_fwimage flag is set
if [ ${build_sign_enc_fwimage_flag} -eq 1 ]; then
    if [ "${TARGET_PRODUCT}" = "evk_95" ] || [ "${TARGET_PRODUCT}" = "optima_95" ] || [ "${TARGET_PRODUCT}" = "mek_8q" ] || [ "${TARGET_PRODUCT}" = "evk_952" ]; then
        echo ">>> Encrypting and signing firmware for ${TARGET_PRODUCT} <<<"
        make -f `pwd`/device/calixto/common/build/encrypt_and_sign_firmware.mk manifest build encrypt sign clean< /dev/null || exit
    else
        echo "Warning: sign_enc_fwimage is only supported for mek_8q and evk_95, skipping for ${TARGET_PRODUCT}"
    fi
    # Only exit if sign_enc_fwimage was explicitly specified as a parameter
    # If it was auto-enabled for whole build, continue with other build steps
    if [ ${build_whole_android_flag} -eq 0 ]; then
        exit 0
    fi
fi

# if uboot is to be compiled, remove the UBOOT_COLLECTION directory
if [ -n "${build_bootloader}" ]; then
    rm -rf ${OUT}/obj/UBOOT_COLLECTION
fi

# redirect standard input to /dev/null to avoid manually input in kernel configuration stage
soc_path=${soc_path} product_path=${product_path} nxp_git_path=${nxp_git_path} clean_build=${clean_build} \
    make -C ./ -f ${nxp_git_path}/common/build/Makefile ${parallel_option} \
    ${build_bootloader} ${build_kernel} ${build_partition_imgs} ${build_gblimage} </dev/null || exit
# in the execution of this script, if the kernel build env is cleaned or configured, do not trigger that again
if [ -n "${build_kernel}" ]; then
    skip_config_or_clean=1
fi


if [ -n "${build_kernel_modules}" ]; then
    soc_path=${soc_path} product_path=${product_path} nxp_git_path=${nxp_git_path} clean_build=${clean_build} \
        skip_config_or_clean=${skip_config_or_clean} make -C ./ -f ${nxp_git_path}/common/build/Makefile ${parallel_option} \
        ${build_kernel_modules} </dev/null || exit
    skip_config_or_clean=1
fi

if [ -n "${build_kernel_dts}" ]; then
    soc_path=${soc_path} product_path=${product_path} nxp_git_path=${nxp_git_path} clean_build=${clean_build} \
        skip_config_or_clean=${skip_config_or_clean} make -C ./ -f ${nxp_git_path}/common/build/Makefile ${parallel_option} \
        ${build_kernel_dts} </dev/null || exit
    skip_config_or_clean=1
fi

if [ ${build_kernel_oot_module_flag} -eq 1 ] || [ -n "${build_kernel_modules}" ]; then
    soc_path=${soc_path} product_path=${product_path} nxp_git_path=${nxp_git_path} clean_build=${clean_build} \
        skip_config_or_clean=${skip_config_or_clean} make -C ./ -f ${nxp_git_path}/common/build/Makefile ${parallel_option} \
        ${build_vvcam} ${build_galcore} ${build_mxmwifi} </dev/null || exit
fi

if [ ${build_android_flag} -eq 1 ] || [ ${build_whole_android_flag} -eq 1 ]; then
    # source envsetup.sh before building Android rootfs, the time spent on building uboot/kernel
    # before this does not count in the final result
    source build/envsetup.sh
    if [ -n "${build_bootimage}" ] || [ ${build_whole_android_flag} -eq 1 ]; then
        rm -rf ${OUT}/boot.img
    fi

    if [ "${enable_bazel}" -eq 1 ]; then
        BAZEL_BUILD_DLKM=true make ${parallel_option} ${build_bootimage} ${build_vendorbootimage} ${build_dtboimage} ${build_vendordlkmimage} ${build_systemdlkmimage} || exit
    else
        # Legacy flow: build kernel in-tree
        TARGET_IMX_KERNEL=true make ${parallel_option} ${build_bootimage} ${build_vendorbootimage} ${build_dtboimage} ${build_vendordlkmimage} || exit
        if [ -n "${build_bootimage}" ] || [ ${build_whole_android_flag} -eq 1 ]; then
            if [ ${TARGET_PRODUCT} = "evk_8mp" ] || [ ${TARGET_PRODUCT} = "evk_8mn" ] \
            || [ ${TARGET_PRODUCT} = "evk_8ulp" ] || [ ${TARGET_PRODUCT} = "mek_8q" ] \
            || [ ${TARGET_PRODUCT} = "evk_8mm" ] || [ ${TARGET_PRODUCT} = "evk_8mq" ] \
            || [ ${TARGET_PRODUCT} = "evk_95" ] || [ ${TARGET_PRODUCT} = "optima_95" ] || [ ${TARGET_PRODUCT} = "evk_952" ] ; then
                if [ ${enable_gki} -eq 1 ]; then
                    mv ${OUT}/boot.img ${OUT}/boot-imx.img
                    make bootimage
                fi
            fi
        fi
    fi
fi

# copy the uboot output to ${OUT_DIR}
if [ -n "${build_bootloader}" ]; then
    cp -f ${OUT}/obj/UBOOT_COLLECTION/*\.* ${OUT}
fi
