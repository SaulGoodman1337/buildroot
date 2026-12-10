setenv load_addr "0x05000000"

# defaults
setenv kernelimg "zImage"
setenv fdtfile "rv1109-cs317.dtb"
setenv console "ttyS2,1500000n8"
setenv verbosity "4"

echo "Running boot script"

# No init= here on purpose. CONFIG_CMDLINE_EXTEND seeds the command line with
# the built-in string and appends these after it, so an init= here would be the
# last one parsed and would win over the init=/etc/overlay_init that
# board/aaw-common/kernel.config.part sets. overlay_init mounts /data, handles
# factory reset and the pending restore, sets up the /etc and /var overlays and
# then execs /sbin/init itself.
# bcmdhd.dhd_idletime=0 (CS317 latency): the Wi-Fi driver (built in) never
# idles the SDIO bus. With the default of 1 watchdog tick (10 ms) the bus
# clock was released between two video frames (16-33 ms apart), so the first
# packet of every frame and every touch waited for the chip's clock request.
# quiet (fast boot, 10.12.2026): the console is a 1.5 Mbaud UART and printk
# writes to it synchronously, so every boot message held the boot up while it
# was clocked out (~150 KB/s, 0.2-0.4 s for a 30-60 KB boot log). quiet only
# limits the CONSOLE to warnings and worse; dmesg keeps every line (bootdiag
# reads it from there).
# Trial start (upgrade_available=1, set by swupdate until ab-boot confirms),
# taken over from the mainline board (kernel thread, cb1cef6): start the
# hardware watchdog (dw_wdt @ 0xff680000) already here. Same register sequence
# as U-Boot's designware_wdt_start(): TORR max (TOP 15, 2^31 pclk cycles, about
# 21 s at 100 MHz), restart (CRR 0x76), enable in reset mode (CR 1). The 4.19
# dw_wdt sees it running at probe (WDOG_HW_RUNNING). 4.19 has no
# watchdog.open_timeout; watchdog.handle_boot_enabled=0 is its equivalent here:
# the kernel does NOT feed the running watchdog before user space opens it, so
# any hang before S01 (rootwait without eMMC, stuck probe, hang without panic)
# ends in a reset that U-Boot counts. ab-boot (S01) opens /dev/watchdog at once
# in a trial start (boot to S01 takes a few seconds) and feeds it; after the
# magic close on success the kernel feeds it (dw_wdt cannot be stopped here).
# A confirmed start (upgrade_available=0) never arms it. Worst case if this is
# wrong: every trial start resets and U-Boot falls back to the old slot.
setenv wdtargs ""
if test "${upgrade_available}" = "1"; then
  echo "Probestart: Hardware-Watchdog an"
  mw.l 0xff680004 0x000000ff
  mw.l 0xff68000c 0x00000076
  mw.l 0xff680000 0x00000001
  setenv wdtargs "watchdog.handle_boot_enabled=0"
fi

# panic=5 (A/B fallback, 10.12.2026): after a kernel panic (CONFIG_PANIC_ON_OOPS
# is set, so an oops too) the kernel resets the board after 5 s instead of
# hanging forever. Only a start that ends in a reset is counted by U-Boot
# (bootcount/bootlimit), so without it a panicking new slot never fell back.
setenv bootargs "console=${console} rw root=/dev/mmcblk0p${bootpart} rootfstype=ext4 rootwait quiet panic=5 systemd.machine_id=${cpuid#} bcmdhd.dhd_idletime=0 ${wdtargs}"

load ${devtype} ${devnum}:${bootpart} ${kernel_addr_r} ${prefix}${kernelimg}

load ${devtype} ${devnum}:${bootpart} ${fdt_addr_r} ${prefix}${fdtfile}
fdt addr ${fdt_addr_r}
fdt resize 65536

bootz ${kernel_addr_r} - ${fdt_addr_r}