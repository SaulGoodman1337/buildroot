#!/bin/sh
# Host test for S38aa-proxy-tune v7 (Wi-Fi band 5 GHz, 11.12.2026): runs the
# script against a temporary config.toml and marker directory.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="$HERE/../rootfs_overlay/etc/init.d/S38aa-proxy-tune"
DEF="$HERE/../rootfs_overlay/usr/share/aa-proxy-rs/cs317-defaults.toml"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() { fail=$((fail + 1)); echo "FAIL $*"; }
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "$*" >> %s/logger.txt\n' "$T" > "$T/bin/logger"; chmod +x "$T/bin/logger"
sed -e "s|/etc/aa-proxy-rs/config.toml|$T/config.toml|" -e "s|/data/|$T/data/|g" \
    -e "s|/usr/share/aa-proxy-rs/cs317-defaults.toml|$DEF|" -e "s|/etc/cs317-kanal|$T/kanal|" "$SRC" > "$T/tune"
run() { mkdir -p "$T/data"; PATH="$T/bin:$PATH" sh "$T/tune" start; }
key() { grep -E "^[[:space:]]*$1[[:space:]]*=" "$T/config.toml" | head -n 1 | sed -E 's/^[^=]*=[[:space:]]*//'; }
markers() { for v in 1 2 3 4 5 6; do touch "$T/data/.cs317-tune-v$v"; done; }

# 1: today's dongle: markers v1-v6, band/channel only commented -> 5 GHz
rm -rf "$T/data"; mkdir -p "$T/data"; markers
printf 'legacy = false\nplain_link = true\n  #band = "2.4"\n  #channel = 6\n' > "$T/config.toml"
run
[ "$(key band)" = '"5"' ] && ok "band 5" || bad "band=$(key band)"
[ "$(key channel)" = 36 ] && ok "channel 36" || bad "channel=$(key channel)"
[ "$(key wifi_version)" = 5 ] && ok "wifi_version 5" || bad "wifi_version=$(key wifi_version)"
[ -f "$T/data/.cs317-tune-v7" ] && ok "marker v7" || bad "no marker v7"
grep -q "v7: band" "$T/logger.txt" && ok "logged" || bad "not logged"

# 2: detection fallback saved by the web UI (band 2.4, channel 6) -> 5 GHz
rm -rf "$T/data"; mkdir -p "$T/data"; markers
printf 'legacy = false\nplain_link = true\nband = "2.4"\nchannel = 6\n' > "$T/config.toml"
run
[ "$(key band)" = '"5"' ] && [ "$(key channel)" = 36 ] && ok "2.4/6 -> 5/36" || bad "band=$(key band) channel=$(key channel)"

# 3: hand-picked 5 GHz channel 149 stays
rm -rf "$T/data"; mkdir -p "$T/data"; markers
printf 'legacy = false\nplain_link = true\nband = "5"\nchannel = 149\n' > "$T/config.toml"
run
[ "$(key channel)" = 149 ] && ok "hand-picked channel 149 kept" || bad "channel=$(key channel)"

# 4: hand-picked 2.4 GHz channel 11 stays
rm -rf "$T/data"; mkdir -p "$T/data"; markers
printf 'legacy = false\nplain_link = true\nband = "2.4"\nchannel = 11\n' > "$T/config.toml"
run
[ "$(key band)" = '"2.4"' ] && [ "$(key channel)" = 11 ] && ok "hand-picked 2.4/11 kept" || bad "band=$(key band) channel=$(key channel)"

# 5: marker v7 set -> later change to 2.4/6 by hand is not touched again
printf 'band = "2.4"\nchannel = 6\nlegacy = false\nplain_link = true\n' > "$T/config.toml"
run
[ "$(key band)" = '"2.4"' ] && ok "after v7 marker no rewrite" || bad "rewritten: $(key band)"

# 6: fresh /data (no markers): v6 brings band/channel from cs317-defaults.toml
rm -rf "$T/data"; mkdir -p "$T/data"
printf 'legacy = true\nplain_link = false\n  #band = "2.4"\n' > "$T/config.toml"
run
[ "$(key band)" = '"5"' ] && [ "$(key channel)" = 36 ] && [ "$(key legacy)" = false ] && ok "fresh: v6 sets band 5 + legacy false" || bad "fresh: band=$(key band) legacy=$(key legacy)"

echo "tune-v7-test: $pass ok, $fail failed"
[ $fail = 0 ]
