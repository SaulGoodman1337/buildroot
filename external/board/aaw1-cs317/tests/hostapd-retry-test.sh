#!/bin/sh
# Host test for hostapd-start v4 (5 GHz only, 11.12.2026): with stubbed hostapd the AP
# comes up at once / after some failed tries / never, and the script must retry on 5 GHz
# (same hw_mode=a config, never 2.4 GHz) and only then write /run/ap-failed.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="$HERE/../rootfs_overlay/usr/sbin/hostapd-start"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() { fail=$((fail + 1)); echo "FAIL $*"; }
mkdir -p "$T/bin" "$T/run" "$T/data"
# stubs: hostapd succeeds from the Nth call on (FAIL_UNTIL), hostapd_cli reports ENABLED after that
cat > "$T/bin/hostapd" <<EOS
#!/bin/sh
n=\$(cat $T/calls 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n > $T/calls
echo "hw_mode=\$(grep '^hw_mode=' $T/hostapd.conf | cut -d= -f2)" >> $T/modes
if [ \$n -gt \${FAIL_UNTIL:-0} ]; then touch $T/up; fi
exit 0
EOS
cat > "$T/bin/hostapd_cli" <<EOS
#!/bin/sh
[ -f $T/up ] && echo state=ENABLED
exit 0
EOS
cat > "$T/bin/pidof" <<EOS
#!/bin/sh
[ -f $T/up ] && echo 1 && exit 0
exit 1
EOS
for c in killall logger usleep dmesg iw; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done
printf '#!/bin/sh\nrm -f %s/up\nexit 0\n' "$T" > "$T/bin/killall"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sleep"
chmod +x "$T"/bin/*
sed -e "s|/var/run/hostapd.conf|$T/hostapd.conf|" -e "s|/var/log/hostapd|$T/hostapd.log|" \
    -e "s|/data/.cs317-ap-width|$T/data/width|" -e "s|/run/|$T/run/|g" -e "s|/etc/image-version|$T/iv|" "$SRC" > "$T/hs"
run() {
  rm -f "$T/calls" "$T/up" "$T/modes" "$T/data/width"; rm -rf "$T/run"; mkdir -p "$T/run"
  printf 'hw_mode=a\nchannel=36\nht_capab=[HT40+]\nvht_oper_chwidth=1\nvht_oper_centr_freq_seg0_idx=42\n' > "$T/hostapd.conf"
  FAIL_UNTIL=$1 HOSTAPD_RETRIES=${2:-3} PATH="$T/bin:$PATH" sh "$T/hs"; echo $? > "$T/rc"
}

run 0
[ -f "$T/run/ap-ready" ] && [ "$(cat $T/calls)" = 1 ] && ok "comes up at once" || bad "first try: calls=$(cat $T/calls)"

run 3
[ -f "$T/run/ap-ready" ] && [ ! -f "$T/run/ap-failed" ] && ok "comes up after 80/40/20 failed (retry 1)" || bad "after 3 fails: ready=$(ls $T/run)"

run 5 5
[ -f "$T/run/ap-ready" ] && ok "comes up after 2 failed retries" || bad "after 5 fails: $(ls $T/run) calls=$(cat $T/calls)"

run 99 3
[ -f "$T/run/ap-failed" ] && [ ! -f "$T/run/ap-ready" ] && ok "never up: ap-failed after retries" || bad "never up: $(ls $T/run)"
[ "$(cat $T/calls)" = 6 ] && ok "80+40+20 + 3 retries = 6 starts" || bad "calls=$(cat $T/calls)"
[ "$(sort -u $T/modes)" = "hw_mode=a" ] && ok "always hw_mode=a (never 2.4 GHz)" || bad "modes: $(sort -u $T/modes)"

echo "hostapd-retry-test: $pass ok, $fail failed"
[ $fail = 0 ]
