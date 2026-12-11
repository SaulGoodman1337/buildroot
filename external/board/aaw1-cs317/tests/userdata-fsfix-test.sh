#!/bin/sh
# Host test for /usr/sbin/userdata-fsfix (11.12.2026): userdata images with
# orphan_file, with orphan_file + ORPHAN_PRESENT (state after a mainline
# kernel lost power) and without the feature. Needs e2fsprogs >= 1.47 on the
# host. Usage: sh tests/userdata-fsfix-test.sh  (SH=dash|"busybox sh")
set -u
H=$(cd "$(dirname "$0")/../../.." && pwd)
S=$H/rootfs_overlay/usr/sbin/userdata-fsfix
SH=${SH:-sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export USERDATA_FSFIX_KMSG=$T/kmsg
fails=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
feat() { dumpe2fs -h "$1" 2>/dev/null | sed -n 's/^Filesystem features:[[:space:]]*//p'; }
mk() { rm -f "$1"; mkfs.ext4 -q -F -L userdata -O "$2" "$1" 32M >/dev/null 2>&1; }

# 1) orphan_file + orphan_present (what Daniel's dongle has, 11.12.)
mk $T/a.img orphan_file
debugfs -w -R "feature orphan_present" $T/a.img >/dev/null 2>&1
case " $(feat $T/a.img) " in *" orphan_present "*) ok "Testbild mit ORPHAN_PRESENT angelegt" ;; *) bad "Testbild ohne orphan_present: $(feat $T/a.img)" ;; esac
$SH $S $T/a.img >/dev/null; rc=$?
f=$(feat $T/a.img)
[ $rc = 0 ] && case " $f " in *" orphan_file "*|*" orphan_present "*) false ;; *) true ;; esac \
  && ok "orphan_file + orphan_present entfernt" || bad "rc=$rc features: $f"
e2fsck -fn $T/a.img >/dev/null 2>&1 && ok "Dateisystem danach sauber (e2fsck -fn)" || bad "e2fsck -fn meldet Fehler"
grep -q "orphan_file entfernt" $T/kmsg && ok "Meldung im Kernel-Log" || bad "keine kmsg-Zeile"

# 2) orphan_file only (fresh image from mke2fs 1.47 defaults)
mk $T/b.img orphan_file
$SH $S $T/b.img >/dev/null; rc=$?
case " $(feat $T/b.img) " in *" orphan_file "*) bad "orphan_file noch da" ;; *) [ $rc = 0 ] && ok "nur orphan_file: entfernt" || bad "rc=$rc" ;; esac

# 3) files survive
mk $T/c.img orphan_file
echo "config" > $T/cfg; debugfs -w -R "write $T/cfg config.toml" $T/c.img >/dev/null 2>&1
$SH $S $T/c.img >/dev/null
debugfs -R "cat config.toml" $T/c.img 2>/dev/null | grep -q config && ok "Dateien bleiben erhalten" || bad "Datei weg"

# 4) without the feature: nothing written (image unchanged)
mk $T/d.img ^orphan_file
s1=$(sha256sum < $T/d.img); : > $T/kmsg
$SH $S $T/d.img; rc=$?
[ $rc = 0 ] && [ "$s1" = "$(sha256sum < $T/d.img)" ] && [ ! -s $T/kmsg ] && ok "ohne orphan_file: keine Aenderung, keine Ausgabe" || bad "ohne Feature veraendert/rc=$rc"

# 5) device missing: no error
$SH $S $T/fehlt.img; [ $? = 0 ] && ok "fehlendes Geraet: rc 0" || bad "fehlendes Geraet: rc != 0"

echo "---"
[ $fails = 0 ] && echo "userdata-fsfix: all tests passed" || { echo "userdata-fsfix: $fails test(s) FAILED"; exit 1; }
