#!/bin/sh
# Test for check-rootfs-mountpoints.sh and the overlay mount points:
# a target tree that lost all empty directories (as in the self-hosted build of
# dongle-ml-2) must still give an image with /proc, /sys, ... once the board
# overlay is copied on top, and the check must fail for an image without them.
# Needs: mke2fs, debugfs, rsync.
HERE=$(cd "$(dirname "$0")" && pwd)
B=$HERE/..
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); echo "ok   $1"; }
ko() { fail=$((fail+1)); echo "FAIL $1"; }

mkdir -p "$T/target/etc" "$T/target/usr/bin" "$T/target/dev" "$T/target/var/log"
echo x > "$T/target/etc/hosts"; echo x > "$T/target/usr/bin/x"; ln -s ../x "$T/target/dev/fd"

# 1) tree without the empty directories -> check must fail
mke2fs -q -t ext4 -d "$T/target" "$T/bad.ext4" 4M 2>/dev/null
if "$B/check-rootfs-mountpoints.sh" "$T/bad.ext4" >/dev/null 2>&1; then ko "image ohne Mountpunkte wird abgelehnt"; else ok "image ohne Mountpunkte wird abgelehnt"; fi

# 2) the board overlay copied like Buildroot does (rsync, .empty excluded) -> dirs exist, check passes
mkdir -p "$T/target/tmp" "$T/target/root" "$T/target/run"   # device table / skeleton in the real build
rsync -a --ignore-times --keep-dirlinks --chmod=u=rwX,go=rX --exclude .empty --exclude '*~' "$B/rootfs_overlay/" "$T/target/"
for d in proc sys mnt opt media dev/pts dev/shm; do
  [ -d "$T/target/$d" ] && ok "Overlay legt /$d an" || ko "Overlay legt /$d an"
done
[ ! -e "$T/target/proc/.empty" ] && ok ".empty landet nicht im Image-Baum" || ko ".empty landet nicht im Image-Baum"
mke2fs -q -t ext4 -d "$T/target" "$T/good.ext4" 16M 2>/dev/null
if "$B/check-rootfs-mountpoints.sh" "$T/good.ext4" >/dev/null 2>&1; then ok "Image mit Overlay besteht den Check"; else ko "Image mit Overlay besteht den Check"; fi

# 3) fail message names the missing directory
"$B/check-rootfs-mountpoints.sh" "$T/bad.ext4" 2>&1 | grep -q "/proc fehlt" && ok "Meldung nennt /proc" || ko "Meldung nennt /proc"

echo "$pass ok, $fail fehlgeschlagen"
[ "$fail" -eq 0 ]
