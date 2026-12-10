#!/bin/sh
# Host test for rootfs_overlay/usr/sbin/ab-boot (A/B boot guard, 10.12.2026).
# Needs fw_printenv/fw_setenv from libubootenv (Debian/Ubuntu: libubootenv-tool).
# Runs ab-boot with a file-backed U-Boot env and shims for pidof/wget/reboot.
# Usage: sh ab-boot-test.sh [shell]   (default: busybox sh if present, else sh)
set -u
here=$(cd "$(dirname "$0")" && pwd)
AB=$here/../rootfs_overlay/usr/sbin/ab-boot
SH=${1:-$(command -v busybox >/dev/null 2>&1 && echo "busybox sh" || echo sh)}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

mkdir -p "$T/bin" "$T/slots/p1/etc" "$T/slots/p2/etc"
echo "dongle-3-20261210 dev abc1234" > "$T/slots/p1/etc/image-version"
echo "dongle-4-20261211 dev def5678" > "$T/slots/p2/etc/image-version"
printf '%s 0x0 0x8000\n%s 0x8000 0x8000\n' "$T/env.bin" "$T/env.bin" > "$T/fw_env.config"
echo "bootpart=1" > "$T/default.env"   # empty env file -> libubootenv starts from this
REAL_PRINT=$(command -v fw_printenv); REAL_SET=$(command -v fw_setenv)
cat > "$T/bin/fw_printenv" <<S
#!/bin/sh
exec $REAL_PRINT -c $T/fw_env.config -f $T/default.env "\$@"
S
cat > "$T/bin/fw_setenv" <<S
#!/bin/sh
exec $REAL_SET -c $T/fw_env.config -f $T/default.env "\$@"
S
cat > "$T/bin/pidof" <<'S'
#!/bin/sh
[ -n "${PIDOF_OUT:-}" ] && echo "$PIDOF_OUT" && exit 0
exit 1
S
cat > "$T/bin/wget" <<'S'
#!/bin/sh
[ "${1:-}" = --help ] && { echo "  -T SEC   Network read timeout"; exit 1; }
echo "$*" >> "$WGET_LOG"
exit "${WGET_RC:-0}"
S
cat > "$T/bin/reboot" <<'S'
#!/bin/sh
echo "$*" > "$REBOOTED"
S
cat > "$T/bin/logger" <<'S'
#!/bin/sh
exit 0
S
cat > "$T/bin/sleep" <<'S'
#!/bin/sh
exit 0
S
chmod +x "$T/bin/"*

# env helpers
setenv() { rm -f "$T/env.bin"; dd if=/dev/zero of="$T/env.bin" bs=1k count=64 2>/dev/null
           printf '%s\n' "$@" > "$T/env.script"; "$T/bin/fw_setenv" -s "$T/env.script" 2>/dev/null; }
getenv() { "$T/bin/fw_printenv" -n "$1" 2>/dev/null; }
jget()   { sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p" "$T/ab.json"; }

run() {
    # $1 = slot in cmdline; remaining env from the caller
    echo "console=ttyS2 root=/dev/mmcblk0p$1 rootwait" > "$T/cmdline"
    rm -f "$T/rebooted" "$T/ab.json"; : > "$T/wd"; : > "$T/wget.log"
    up=$(cut -d. -f1 /proc/uptime)
    PATH="$T/bin:$PATH" AB_HIST="$T/hist" AB_JSON="$T/ab.json" AB_WD="$T/wd" AB_CMDLINE="$T/cmdline" \
    AB_CONF="$T/config.toml" AB_SLOTDIR="$T/slots" AB_DEADLINE=$((up + ${DL:-30})) \
    AB_EXTRA="${EXTRA:-$T/no-extra}" AB_FAILHOOK="${FAILHOOK:-$T/no-failhook}" AB_FAILHOOK_MAX="${FHMAX:-10}" AB_EXTRA_WHY="$T/extra.why" \
    REBOOTED="$T/rebooted" WGET_LOG="$T/wget.log" PIDOF_OUT="${PIDOF_OUT:-}" WGET_RC="${WGET_RC:-0}" \
    $SH "$AB"
}

# 1) normal start, nothing pending
: > "$T/config.toml"
setenv bootpart=1 upgrade_available=0 bootcount=0 bootlimit=5
PIDOF_OUT=123 run 1
[ "$(jget state)" = normal ] && ok "normal: state=normal" || bad "normal: state=$(jget state)"
[ "$(jget version)" = "dongle-3-20261210 dev abc1234" ] && [ "$(jget other_version)" = "dongle-4-20261211 dev def5678" ] \
    && ok "normal: versions of both slots" || bad "normal: versions $(cat "$T/ab.json")"
[ ! -s "$T/wd" ] && ok "normal: watchdog not touched" || bad "normal: watchdog written"

# 2) trial start, aa-proxy-rs up and answering -> confirmed
setenv bootpart=2 upgrade_available=1 bootcount=1 bootlimit=3 ab_try=2
PIDOF_OUT=456 WGET_RC=0 run 2
[ "$(getenv upgrade_available)" = 0 ] && [ "$(getenv bootcount)" = 0 ] && [ -z "$(getenv ab_try)" ] \
    && ok "trial ok: env confirmed (upgrade_available=0, bootcount=0, ab_try gone)" || bad "trial ok: env $("$T/bin/fw_printenv")"
[ "$(jget state)" = ok ] && ok "trial ok: state=ok" || bad "trial ok: state=$(jget state)"
grep -q "127.0.0.1:80/version" "$T/wget.log" && ok "trial ok: checked GET :80/version" || bad "trial ok: wget $(cat "$T/wget.log")"
case "$(cat "$T/wd")" in *.*V) ok "trial ok: watchdog fed, then magic close 'V'" ;; *) bad "trial ok: watchdog got '$(cat "$T/wd")'" ;; esac
[ ! -e "$T/rebooted" ] && ok "trial ok: no reboot" || bad "trial ok: rebooted"

# 3) trial start, aa-proxy-rs not running -> reboot, env untouched (U-Boot counts)
setenv bootpart=2 upgrade_available=1 bootcount=2 bootlimit=3 ab_try=2
PIDOF_OUT= DL=5 run 2
[ -e "$T/rebooted" ] && ok "trial no proxy: reboot -f" || bad "trial no proxy: no reboot"
[ "$(getenv upgrade_available)" = 1 ] && [ "$(getenv bootcount)" = 2 ] && ok "trial no proxy: env left for U-Boot" || bad "trial no proxy: env changed"
[ "$(jget state)" = failed ] && grep -q "laeuft nicht" "$T/hist" && ok "trial no proxy: state=failed + reason logged" || bad "trial no proxy: $(jget state)"
case "$(cat "$T/wd")" in *V*) bad "trial no proxy: magic close written" ;; *) ok "trial no proxy: no magic close (watchdog bites if reboot hangs)" ;; esac

# 4) trial start, proxy runs but web server does not answer
setenv bootpart=2 upgrade_available=1 bootcount=1 bootlimit=3 ab_try=2
PIDOF_OUT=789 WGET_RC=1 DL=5 run 2
[ -e "$T/rebooted" ] && grep -q "antwortet nicht" "$T/hist" && ok "trial no answer: reboot + reason" || bad "trial no answer"

# 5) web server switched off in config.toml -> pid check only
echo 'webserver = ""' > "$T/config.toml"
setenv bootpart=2 upgrade_available=1 bootcount=1 bootlimit=3 ab_try=2
PIDOF_OUT=321 WGET_RC=1 run 2
[ "$(getenv upgrade_available)" = 0 ] && [ ! -s "$T/wget.log" ] && ok "web off: confirmed by pid alone" || bad "web off: $(getenv upgrade_available) $(cat "$T/wget.log")"

# 6) other port in config.toml
echo 'webserver = "0.0.0.0:8081"' > "$T/config.toml"
setenv bootpart=2 upgrade_available=1 bootcount=1 bootlimit=3 ab_try=2
PIDOF_OUT=321 WGET_RC=0 run 2
grep -q "127.0.0.1:8081/version" "$T/wget.log" && ok "port from config.toml (8081)" || bad "port: $(cat "$T/wget.log")"
: > "$T/config.toml"

# 7) after a fallback: U-Boot switched back to slot 1, ab_try still says 2
setenv bootpart=1 upgrade_available=0 bootcount=0 bootlimit=3 ab_try=2
PIDOF_OUT=111 run 1
[ "$(jget state)" = fallback ] && ok "fallback: state=fallback" || bad "fallback: state=$(jget state)"
[ -z "$(getenv ab_try)" ] && ok "fallback: ab_try cleared (logged once)" || bad "fallback: ab_try=$(getenv ab_try)"
grep -q "Rueckfall: Slot 2" "$T/hist" && ok "fallback: history line" || bad "fallback: history"
case "$(jget last)" in *Rueckfall*) ok "fallback: last event in ab.json" ;; *) bad "fallback: last=$(jget last)" ;; esac

# 9) variant hook (mainline kernel): extra check fails -> reboot with its reason, fail hook runs
cat > "$T/extra-bad" <<'S'
#!/bin/sh
echo "kein WLAN-AP (/run/ap-ready fehlt)"
exit 1
S
cat > "$T/failhook" <<'S'
#!/bin/sh
echo "$*" > "${0%/*}/failhook.out"
S
chmod +x "$T/extra-bad" "$T/failhook"
setenv bootpart=2 upgrade_available=1 bootcount=1 bootlimit=3 ab_try=2
rm -f "$T/failhook.out"
PIDOF_OUT=555 WGET_RC=0 EXTRA="$T/extra-bad" FAILHOOK="$T/failhook" DL=5 run 2
[ -e "$T/rebooted" ] && [ "$(getenv upgrade_available)" = 1 ] && ok "extra fails: reboot, not confirmed" || bad "extra fails: confirmed or no reboot"
grep -q "Zusatzpruefung: kein WLAN-AP" "$T/hist" && ok "extra fails: reason from hook logged" || bad "extra fails: $(tail -n 1 "$T/hist")"
grep -q "kein WLAN-AP" "$T/failhook.out" 2>/dev/null && ok "extra fails: fail hook got the reason" || bad "extra fails: fail hook not run"

# 10) variant hook: extra check ok -> confirmed as before
printf '#!/bin/sh
exit 0
' > "$T/extra-good"; chmod +x "$T/extra-good"
setenv bootpart=2 upgrade_available=1 bootcount=1 bootlimit=3 ab_try=2
PIDOF_OUT=556 WGET_RC=0 EXTRA="$T/extra-good" run 2
[ "$(getenv upgrade_available)" = 0 ] && [ ! -e "$T/rebooted" ] && ok "extra ok: confirmed" || bad "extra ok: $(getenv upgrade_available)"

# 11) fail hook that hangs is cut off after AB_FAILHOOK_MAX s, reboot still happens
printf '#!/bin/sh
sleep 30
' > "$T/failhook-slow"; chmod +x "$T/failhook-slow"
setenv bootpart=2 upgrade_available=1 bootcount=1 bootlimit=3 ab_try=2
t0=$(date +%s)
PIDOF_OUT=557 WGET_RC=0 EXTRA="$T/extra-bad" FAILHOOK="$T/failhook-slow" FHMAX=1 DL=5 run 2
t1=$(date +%s)
[ -e "$T/rebooted" ] && [ $((t1 - t0)) -lt 20 ] && ok "slow fail hook: cut off, reboot after $((t1 - t0)) s" || bad "slow fail hook: $((t1 - t0)) s, rebooted=$([ -e "$T/rebooted" ] && echo y || echo n)"
pkill -f "$T/failhook-slow" 2>/dev/null || true

# 8) ab.json is valid JSON
if command -v python3 >/dev/null 2>&1; then
    python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$T/ab.json" && ok "ab.json parses" || bad "ab.json invalid"
fi

echo "---"; [ $fails -eq 0 ] && echo "ab-boot: all tests passed" || echo "ab-boot: $fails test(s) FAILED"
exit $fails
