#!/bin/sh
# A/B rollback simulation BSP 4.19 <-> mainline 7.3.8 (10.12.2026).
# Plays whole update/boot sequences against one file-backed U-Boot env:
#  - swupdate: the uboot section of board/aaw1-cs317/sw-description
#    (bootpart=<other slot>, upgrade_available=1, bootlimit=3, ab_try=<other>),
#    target slot from 09-swupdate-args (the slot that is NOT ${bootpart}),
#  - U-Boot: autoboot bootcount logic of cpebit/u-boot c87f1c8
#    (common/autoboot.c bootdelay_process + drivers/bootcount/bootcount_env.c:
#    bootcount is only loaded/stored while upgrade_available=1, +1 per start,
#    bootcount > bootlimit -> altbootcmd from include/configs/evb_rv1126.h:
#    toggle bootpart, upgrade_available=0, bootcount=0, saveenv),
#  - the started slot: the REAL /usr/sbin/ab-boot (and for the mainline slot the
#    REAL /usr/libexec/ab-boot-check with a fake /run and /sys), or a kernel
#    fault that ends in a reset (panic -> panic=5; hang -> dw_wdt armed by the
#    mainline boot.scr in a trial start, see uboot-script-test.sh).
# Needs fw_printenv/fw_setenv (libubootenv-tool). Usage: sh ab-rollback-sim.sh [shell]
set -u
here=$(cd "$(dirname "$0")" && pwd)
BR=$here/../..
AB=$BR/aaw1-cs317/rootfs_overlay/usr/sbin/ab-boot
CHECK=$BR/aaw1-cs317-mainline/rootfs_overlay/usr/libexec/ab-boot-check
SH=${1:-$(command -v busybox >/dev/null 2>&1 && echo "busybox sh" || echo sh)}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

mkdir -p "$T/bin" "$T/slots/p1/etc" "$T/slots/p2/etc"
printf '%s 0x0 0x8000\n%s 0x8000 0x8000\n' "$T/env.bin" "$T/env.bin" > "$T/fw_env.config"
echo "bootpart=1" > "$T/default.env"
REAL_PRINT=$(command -v fw_printenv); REAL_SET=$(command -v fw_setenv)
[ -n "$REAL_PRINT" ] && [ -n "$REAL_SET" ] || { echo "fw_printenv/fw_setenv fehlen (libubootenv-tool)"; exit 1; }
for t in fw_printenv:$REAL_PRINT fw_setenv:$REAL_SET; do
  printf '#!/bin/sh\nexec %s -c %s -f %s "$@"\n' "${t#*:}" "$T/fw_env.config" "$T/default.env" > "$T/bin/${t%%:*}"
done
cat > "$T/bin/pidof" <<'S'
#!/bin/sh
[ -n "${PIDOF_OUT:-}" ] && echo "$PIDOF_OUT" && exit 0
exit 1
S
cat > "$T/bin/wget" <<'S'
#!/bin/sh
[ "${1:-}" = --help ] && { echo "  -T SEC   Network read timeout"; exit 1; }
exit "${WGET_RC:-0}"
S
printf '#!/bin/sh\necho "$*" > "$REBOOTED"\n' > "$T/bin/reboot"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sleep"
# mainline variant: the real check against a fake root
printf '#!/bin/sh\nAB_CHECK_ROOT=%s exec sh %s\n' "$T/root" "$CHECK" > "$T/check"
chmod +x "$T/bin/"* "$T/check"
: > "$T/config.toml"

env_reset() { rm -f "$T/env.bin"; dd if=/dev/zero of="$T/env.bin" bs=1k count=64 2>/dev/null
              printf '%s\n' "$@" > "$T/env.script"; "$T/bin/fw_setenv" -s "$T/env.script" 2>/dev/null; }
getenv() { v=$("$T/bin/fw_printenv" -n "$1" 2>/dev/null); echo "${v:-}"; }
setv()   { "$T/bin/fw_setenv" "$@" 2>/dev/null; }

# slot contents: kernel (bsp|ml) and behaviour (ok|panic|hang|noproxy|nowlan|nousb|nobt|btsetup)
# btsetup = hci0 in sysfs, but the controller setup failed and aa-proxy-rs never opens
# the adapter (what ML-1 did on 10.12.2026: confirmed by the old check, stuck)
put_slot() { echo "$2" > "$T/slots/p$1/kernel"; echo "$3" > "$T/slots/p$1/mode"
             echo "dongle-$2-$3" > "$T/slots/p$1/etc/image-version"; }

# swupdate (app upload): writes the slot that is not ${bootpart}, then the sw-description uboot vars
swupdate() { # $1 kernel $2 mode
  cur=$(getenv bootpart); nxt=$((3 - ${cur:-1}))
  put_slot $nxt "$1" "$2"
  setv bootpart $nxt; setv upgrade_available 1; setv bootlimit 3; setv ab_try $nxt
  LOG="$LOG|flash p$nxt=$1/$2"
}

# one power-on/reset: U-Boot model, then the slot. Sets BOOTED=<slot> and OUT=confirmed|normal|reset|hang
boot_once() {
  ua=$(getenv upgrade_available); ua=${ua:-0}
  bc=0; [ "$ua" != 0 ] && bc=$(getenv bootcount); bc=$(( ${bc:-0} + 1 ))
  [ "$ua" != 0 ] && setv bootcount $bc
  bl=$(getenv bootlimit)
  if [ -n "$bl" ] && [ "$bl" != 0 ] && [ $bc -gt "$bl" ]; then
    p=$(getenv bootpart); [ "$p" = 1 ] && p=2 || p=1
    setv bootpart $p; setv upgrade_available 0; setv bootcount 0
    LOG="$LOG|altbootcmd->p$p"
    ua=0
  fi
  s=$(getenv bootpart); BOOTED=$s
  k=$(cat "$T/slots/p$s/kernel"); m=$(cat "$T/slots/p$s/mode")
  case "$m" in
    panic) OUT=reset; LOG="$LOG|p$s:panic"; return ;;
    hang)  if [ "$k" = ml ] && [ "$ua" != 0 ]; then OUT=reset; LOG="$LOG|p$s:hang->wdt"
           else OUT=hang; LOG="$LOG|p$s:hang"; fi; return ;;
  esac
  # user space: fake /run + /sys of the mainline variant
  rm -rf "$T/root"; mkdir -p "$T/root/run" "$T/root/sys/class/udc/ffd00000.usb" "$T/root/sys/class/bluetooth/hci0" "$T/root/sys/class/net/wlan0"
  touch "$T/root/run/ap-ready"
  mkdir -p "$T/root/var/log"
  printf '%s\n' "aa-proxy-rs 🥏 Opened bluetooth adapter <b>hci0</> with address <b>00:11:22:33:44:55</b>" > "$T/root/var/log/aa-proxy-rs.log"
  case "$m" in
    btsetup) printf '%s\n' "WARN Bluetooth adapter not ready yet (attempt 9): No Bluetooth adapter present; retrying" > "$T/root/var/log/aa-proxy-rs.log" ;;
    nowlan) rm -f "$T/root/run/ap-ready"; touch "$T/root/run/ap-failed" ;;
    nousb)  rm -rf "$T/root/sys/class/udc/"* ;;
    nobt)   rm -rf "$T/root/sys/class/bluetooth/hci0" ;;
  esac
  pid=4242; [ "$m" = noproxy ] && pid=
  extra=$T/no-extra; [ "$k" = ml ] && extra=$T/check
  echo "console=ttyS2 root=/dev/mmcblk0p$s rootwait" > "$T/cmdline"
  rm -f "$T/rebooted"; : > "$T/wd"
  up=$(cut -d. -f1 /proc/uptime)
  dl=30; [ "$m" = ok ] || dl=6   # ab-boot needs 3 polls for "ok"; failing slots only need to time out
  PATH="$T/bin:$PATH" AB_HIST="$T/hist" AB_JSON="$T/ab.json" AB_WD="$T/wd" AB_CMDLINE="$T/cmdline" \
  AB_CONF="$T/config.toml" AB_SLOTDIR="$T/slots" AB_DEADLINE=$((up + dl)) \
  AB_EXTRA="$extra" AB_FAILHOOK="$T/no-hook" AB_EXTRA_WHY="$T/extra.why" \
  REBOOTED="$T/rebooted" PIDOF_OUT="$pid" WGET_RC=0 $SH "$AB" >/dev/null 2>&1
  if [ -e "$T/rebooted" ]; then OUT=reset; LOG="$LOG|p$s:ab-boot-reset"
  elif [ "$ua" != 0 ] && [ "$(getenv upgrade_available)" = 0 ]; then OUT=confirmed; LOG="$LOG|p$s:confirmed"
  elif [ "$ua" != 0 ]; then OUT=unconfirmed; LOG="$LOG|p$s:NICHT-bestaetigt"
  else OUT=normal; LOG="$LOG|p$s:normal"; fi
}

# boot until the system stays up (max 8 starts)
settle() { i=0; while [ $i -lt 8 ]; do i=$((i + 1)); boot_once; [ "$OUT" = reset ] || break; done; STARTS=$i; }

state() { echo "p$(getenv bootpart) ua=$(getenv upgrade_available) bc=$(getenv bootcount) try=$(getenv ab_try)"; }
jstate() { sed -n 's/.*"state":"\([^"]*\)".*/\1/p' "$T/ab.json"; }

scenario() { # $1 name, $2 ml mode; expected: ml ok -> confirmed on ml slot, else fallback to bsp
  LOG=""; : > "$T/hist"
  env_reset bootpart=1 upgrade_available=0 bootcount=0 bootlimit=5
  put_slot 1 bsp ok; put_slot 2 bsp ok
  settle
  [ "$OUT" = normal ] && [ "$BOOTED" = 1 ] || { bad "$1: Ausgangslage 4.19 p1 laeuft nicht ($LOG)"; return; }
  swupdate ml "$2"
  settle
  if [ "$2" = ok ]; then
    [ "$OUT" = confirmed ] && [ "$BOOTED" = 2 ] && [ "$(getenv upgrade_available)" = 0 ] && [ $STARTS = 1 ] \
      && ok "$1: 4.19 -> Mainline per App, bestaetigt im 1. Start ($(state))" || bad "$1: $LOG / $(state)"
    # and back to 4.19 from the running mainline slot
    swupdate bsp ok
    settle
    [ "$OUT" = confirmed ] && [ "$BOOTED" = 1 ] && [ "$(cat "$T/slots/p1/kernel")" = bsp ] \
      && ok "$1: Mainline -> 4.19 per App, bestaetigt ($(state))" || bad "$1 zurueck: $LOG / $(state)"
    settle
    [ "$OUT" = normal ] && [ "$BOOTED" = 1 ] && ok "$1: naechster Start normal auf 4.19" || bad "$1 danach: $LOG"
  else
    [ "$BOOTED" = 1 ] && [ "$OUT" = normal ] && [ "$(getenv upgrade_available)" = 0 ] && [ $STARTS = 4 ] \
      && ok "$1: Rueckfall auf 4.19 p1 nach $STARTS Starts ($(echo "$LOG" | tr '|' ' ' | sed 's/^ //'))" || bad "$1: $LOG / $(state) / starts=$STARTS"
    [ "$(jstate)" = fallback ] && ok "$1: ab-boot meldet fallback (App/ab.json)" || bad "$1: ab.json state=$(jstate)"
    # dongle still reachable: 4.19 normal start with AP -> app can flash again
    swupdate ml ok
    settle
    [ "$OUT" = confirmed ] && [ "$BOOTED" = 2 ] && ok "$1: danach erneut flashbar (Mainline ok bestaetigt)" || bad "$1 erneut: $LOG"
  fi
}

scenario "Mainline ok"                ok
scenario "Kernel-Panic"               panic
scenario "Haenger vor Userspace"      hang
scenario "aa-proxy-rs startet nicht"  noproxy
scenario "WLAN-AP fehlt"              nowlan
scenario "USB-Gadget fehlt"           nousb
scenario "Bluetooth fehlt"            nobt
scenario "BT-Setup scheitert (ML-1)"  btsetup

# power cut in the middle of the trial window: env keeps counting, nothing lost
LOG=""; env_reset bootpart=1 upgrade_available=0 bootcount=0 bootlimit=5
put_slot 1 bsp ok; put_slot 2 bsp ok
swupdate ml panic; boot_once; boot_once   # two failed starts, then the user pulls the dongle
[ "$(getenv bootcount)" = 2 ] && [ "$(getenv bootpart)" = 2 ] && ok "Stromausfall im Probestart: bootcount bleibt 2, weiterzaehlen" || bad "Stromausfall: $(state)"
settle
[ "$BOOTED" = 1 ] && [ "$STARTS" = 2 ] && ok "Stromausfall: Rueckfall nach insgesamt 4 Starts" || bad "Stromausfall: $LOG starts=$STARTS"

echo "---"; [ $fails -eq 0 ] && echo "ab-rollback: all tests passed" || echo "ab-rollback: $fails test(s) FAILED"
exit $fails
