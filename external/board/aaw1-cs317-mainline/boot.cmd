setenv load_addr "0x05000000"

# defaults
setenv kernelimg "zImage"
setenv fdtfile "rv1109-cs317.dtb"
setenv console "ttyS2,1500000n8"
setenv verbosity "4"

echo "Running boot script (Linux mainline)"

# Mainline kernel variant of board/aaw1-cs317/boot.cmd. Same slot logic
# (kernel, DTB and this script come from the active rootfs slot), U-Boot and
# its environment are untouched. Differences:
#  - rootwait=15: give up after 15 s without root device and panic (kernel
#    >= 6.5 only, never put it into the 4.19 script). With panic=5 that ends
#    in a reset, so U-Boot counts the failed start and falls back after
#    bootlimit tries. Plain rootwait would wait forever on a wrong DTB.
#  - no bcmdhd.dhd_idletime: brcmfmac is a module here, S10brcm_patchram passes
#    idletime=0 when loading it.
# No init= here on purpose (CONFIG_CMDLINE_EXTEND, see the BSP boot.cmd).
setenv bootargs "console=${console} rw root=/dev/mmcblk0p${bootpart} rootfstype=ext4 rootwait=15 quiet panic=5 systemd.machine_id=${cpuid#}"

load ${devtype} ${devnum}:${bootpart} ${kernel_addr_r} ${prefix}${kernelimg}

load ${devtype} ${devnum}:${bootpart} ${fdt_addr_r} ${prefix}${fdtfile}
fdt addr ${fdt_addr_r}
fdt resize 65536

bootz ${kernel_addr_r} - ${fdt_addr_r}
