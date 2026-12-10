#!/bin/sh
# aaw1-cs317-mainline post-build: firmware layout for brcmfmac/hci_bcm.
# $1 = target dir
set -e
T="$1"
FW="$T/lib/firmware"
mkdir -p "$FW/brcm"

# Wi-Fi: brcmfmac asks for brcm/brcmfmac43455-sdio.{bin,clm_blob,txt}.
# Firmware and CLM blob must be a matching pair, so both come from the
# Cypress set in linux-firmware (BR2_PACKAGE_LINUX_FIRMWARE_CYPRESS_CYW43XXX).
# Without a CLM blob the firmware only knows its built-in world table and
# 5 GHz/80 MHz in AP mode is not available. The NVRAM (.txt, board
# calibration) stays the one the BSP image uses (rkwifibt link to
# /system/etc/firmware/nvram_ap6255.txt).
ln -sf ../cypress/cyfmac43455-sdio.bin "$FW/brcm/brcmfmac43455-sdio.bin"
ln -sf ../cypress/cyfmac43455-sdio.clm_blob "$FW/brcm/brcmfmac43455-sdio.clm_blob"
[ -e "$FW/brcm/brcmfmac43455-sdio.txt" ] || ln -sf /system/etc/firmware/nvram_ap6255.txt "$FW/brcm/brcmfmac43455-sdio.txt"

# Only the 43455 is on this board: drop the other Cypress chips.
for f in "$FW"/cypress/*; do
  case "${f##*/}" in
    cyfmac43455-sdio.bin|cyfmac43455-sdio.clm_blob) ;;
    *) rm -f "$f" ;;
  esac
done

# Bluetooth: hci_bcm/btbcm loads brcm/BCM4345C0.hcd (chip id 0x6119) when
# hci0 comes up; same patchram file the BSP image hands to brcm_patchram_plus.
ln -sf /system/etc/firmware/ap6255.hcd "$FW/brcm/BCM4345C0.hcd"

# bcmdhd/patchram leftovers that do nothing under this kernel
rm -f "$T/usr/bin/brcm_patchram_plus"

# Kernel variant marker for bootdiag/app/support
echo "mainline $(ls "$T/lib/modules" 2>/dev/null | head -n 1)" > "$T/etc/cs317-kernel"
