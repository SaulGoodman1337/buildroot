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
#  - no "quiet" (ML-2, 10.12.2026): the ramoops console only records what
#    passes the console loglevel, with quiet only warnings. Without it the
#    whole kernel log of a failed start survives the warm reset and shows up
#    after the fallback in /var/log/aa-proxy-pstore.log. Costs ~0.3 s of UART
#    output per boot, acceptable for the test variant.
#  - debug image (ML-2, Daniel 10.12.2026 "Log mit allen drum und dran"):
#    loglevel=8 sends debug messages to the console as well, so pstore's
#    console record also holds them; initcall_debug logs every initcall and
#    driver probe with its duration (a hanging probe is the last "calling"
#    line); log_buf_len=1M keeps the whole boot in the kernel buffer until
#    S00ml-debuglog copies it to /data/ml-debug. Together ~1-2 s more UART
#    output per boot.
# No init= here on purpose (CONFIG_CMDLINE_EXTEND, see the BSP boot.cmd).
# Trial start (upgrade_available=1, set by swupdate until ab-boot confirms):
# start the hardware watchdog (dw_wdt @ 0xff680000) already here, so that a
# kernel which hangs WITHOUT a panic (wrong voltage, clock, stuck probe) before
# user space still ends in a reset that U-Boot counts (bootlimit -> old slot).
# Same register sequence as U-Boot's designware_wdt_start(): TORR = max
# timeout range (TOP 15: 2^31 pclk cycles, about 21 s at 100 MHz), restart
# (CRR = 0x76), enable in reset mode (CR = 1). The kernel's dw_wdt sees the
# running watchdog at probe (WDOG_HW_RUNNING) and the watchdog core feeds it
# until user space opens /dev/watchdog, at most watchdog.open_timeout s.
# ab-boot (S01) opens it in a trial start at once and from then on feeds it
# itself (and hands it back to the kernel with the magic close on success).
# A confirmed start (upgrade_available=0) never arms it, as before.
setenv wdtargs ""
if test "${upgrade_available}" = "1"; then
  echo "Probestart: Hardware-Watchdog an"
  mw.l 0xff680004 0x000000ff
  mw.l 0xff68000c 0x00000076
  mw.l 0xff680000 0x00000001
  setenv wdtargs "watchdog.open_timeout=120"
fi

setenv bootargs "console=${console} rw root=/dev/mmcblk0p${bootpart} rootfstype=ext4 rootwait=15 panic=5 systemd.machine_id=${cpuid#} loglevel=8 initcall_debug log_buf_len=1M ${wdtargs}"

load ${devtype} ${devnum}:${bootpart} ${kernel_addr_r} ${prefix}${kernelimg}

load ${devtype} ${devnum}:${bootpart} ${fdt_addr_r} ${prefix}${fdtfile}
fdt addr ${fdt_addr_r}
fdt resize 65536

bootz ${kernel_addr_r} - ${fdt_addr_r}
