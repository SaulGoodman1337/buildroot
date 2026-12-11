#!/bin/bash

set -e

support/scripts/genimage.sh -c "${BR2_EXTERNAL_AA_PROXY_OS_PATH}/board/aaw1-cs317/genimage.cfg"

# A rootfs without /proc, /sys, ... does not boot (dongle-ml-2): refuse to pack it
"${BR2_EXTERNAL_AA_PROXY_OS_PATH}/board/aaw1-cs317/check-rootfs-mountpoints.sh" "${BINARIES_DIR}/rootfs.ext4" "${HOST_DIR}/sbin/debugfs"

swugenerator -o "${BINARIES_DIR}/update_image.swu" -a "${BINARIES_DIR}" -s "${BR2_EXTERNAL_AA_PROXY_OS_PATH}/board/aaw1-cs317/sw-description" -e create
