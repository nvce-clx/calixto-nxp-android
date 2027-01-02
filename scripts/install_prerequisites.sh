#!/bin/bash
# This script installs the Ubuntu packages needed to build the Calixto Android BSP.
# Run it once on each build PC:
#   sudo ./install_prerequisites.sh

. /etc/os-release
if [ "$ID $VERSION_ID" != "ubuntu 22.04" ]; then
    echo "ERROR: Ubuntu 22.04 is required. This PC has $PRETTY_NAME." >&2
    exit 1
fi

if [ "$(id -u)" != 0 ]; then
    echo "ERROR: run this script with sudo: sudo ./install_prerequisites.sh" >&2
    exit 1
fi

packages="
    git-core gnupg flex bison build-essential zip curl wget zlib1g-dev
    libc6-dev-i386 libncurses5 lib32ncurses5-dev x11proto-core-dev libx11-dev lib32z1-dev
    libgl1-mesa-dev libxml2-utils xsltproc unzip fontconfig
    uuid uuid-dev liblz-dev liblzo2-2 liblzo2-dev lzop u-boot-tools mtd-utils
    android-sdk-libsparse-utils device-tree-compiler gdisk m4 make libssl-dev
    gcc-multilib libgnutls28-dev swig liblz4-tool libdw-dev dwarves bc cpio tar lz4
    rsync ninja-build clang libelf-dev xxd efitools
"

if ! apt-get update || ! apt-get install -y $packages; then
    echo "ERROR: the packages were not installed. Check the messages above." >&2
    exit 1
fi

echo "Host packages are installed"
