#!/bin/sh
# Runs the boot script of the mainline slot and U-Boot's altbootcmd (copied
# verbatim from cpebit/u-boot c87f1c8 include/configs/evb_rv1126.h) in a real
# U-Boot (sandbox build, old hush parser like the 2017 Rockchip U-Boot).
# Hardware commands (mw.l, load, fdt, bootz) are replaced by echo, the rest
# (if/test/setenv/variable expansion) runs unchanged.
#   UBOOT=/path/to/u-boot-sandbox MKIMAGE=mkimage sh uboot-script-test.sh
# Sandbox build used on 10.12.2026: u-boot v2025.01, make sandbox_defconfig,
# EFI_CAPSULE_AUTHENTICATE/ON_DISK off, make NO_SDL=1.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
UBOOT=${UBOOT:?UBOOT=<u-boot sandbox binary>}
MKIMAGE=${MKIMAGE:-mkimage}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }

sed -e 's/^\( *\)mw\.l /\1echo MW /' -e 's/^load /echo LOAD /' -e 's/^fdt /echo FDT /' \
    -e 's/^bootz /echo BOOTZ /' "$D/boot.cmd" > "$T/boot.cmd"
"$MKIMAGE" -A arm -T script -C none -d "$T/boot.cmd" "$T/boot.scr" >/dev/null || { echo "mkimage failed"; exit 1; }

ub() { "$UBOOT" -c "$1" 2>&1; }
BOOT="setenv devtype mmc; setenv devnum 1; setenv prefix /boot/; setenv kernel_addr_r 0x2000000; setenv fdt_addr_r 0x3000000; host load hostfs - 0x1000000 $T/boot.scr; source 0x1000000; echo BOOTARGS=\${bootargs}"

# 1) trial start: watchdog armed, open_timeout in bootargs, slot 2 as root
o=$(ub "setenv bootpart 2; setenv upgrade_available 1; $BOOT")
echo "$o" | grep -q "MW 0xff680004 0x000000ff" && echo "$o" | grep -q "MW 0xff68000c 0x00000076" \
  && echo "$o" | grep -q "MW 0xff680000 0x00000001" && ok "trial: dw_wdt TORR/CRR/CR written" || bad "trial: watchdog writes missing"
echo "$o" | grep "^BOOTARGS=" | grep -q "root=/dev/mmcblk0p2 .*rootwait=15 panic=5 .*loglevel=8 initcall_debug log_buf_len=1M watchdog.open_timeout=120" \
  && ok "trial: bootargs root p2, rootwait=15, panic=5, debug args, open_timeout" || bad "trial: $(echo "$o" | grep ^BOOTARGS=)"
echo "$o" | grep -q "BOOTZ 0x2000000 - 0x3000000" && ok "trial: bootz reached" || bad "trial: no bootz"

# 2) confirmed start: no watchdog, no open_timeout
o=$(ub "setenv bootpart 1; setenv upgrade_available 0; $BOOT")
echo "$o" | grep -q "^MW" && bad "confirmed: watchdog armed" || ok "confirmed: watchdog not armed"
echo "$o" | grep "^BOOTARGS=" | grep -q "root=/dev/mmcblk0p1 " && ! echo "$o" | grep "^BOOTARGS=" | grep -q open_timeout \
  && ok "confirmed: root p1, no open_timeout" || bad "confirmed: $(echo "$o" | grep ^BOOTARGS=)"

# 3) unset upgrade_available (fresh env) counts as confirmed
o=$(ub "setenv bootpart 1; setenv upgrade_available; $BOOT")
echo "$o" | grep -q "^MW" && bad "unset: watchdog armed" || ok "unset upgrade_available: watchdog not armed"

# 4) altbootcmd (verbatim from evb_rv1126.h), bootcmd stubbed
ALT="setenv altbootcmd 'if test \${bootpart} -eq 1; then setenv bootpart 2; else setenv bootpart 1; fi; setenv upgrade_available 0; setenv bootcount 0; saveenv; run bootcmd;'; setenv bootcmd 'echo BOOTCMD bootpart=\${bootpart} upgrade_available=\${upgrade_available} bootcount=\${bootcount}'"
o=$(ub "$ALT; setenv bootpart 2; setenv upgrade_available 1; setenv bootcount 4; run altbootcmd")
echo "$o" | grep -q "BOOTCMD bootpart=1 upgrade_available=0 bootcount=0" && ok "altbootcmd: slot 2 -> 1, counters reset" || bad "altbootcmd 2->1: $(echo "$o" | grep BOOTCMD)"
o=$(ub "$ALT; setenv bootpart 1; setenv upgrade_available 1; setenv bootcount 4; run altbootcmd")
echo "$o" | grep -q "BOOTCMD bootpart=2 upgrade_available=0 bootcount=0" && ok "altbootcmd: slot 1 -> 2, counters reset" || bad "altbootcmd 1->2: $(echo "$o" | grep BOOTCMD)"

echo "---"; [ $fails -eq 0 ] && echo "uboot-script: all tests passed" || echo "uboot-script: $fails test(s) FAILED"
exit $fails
