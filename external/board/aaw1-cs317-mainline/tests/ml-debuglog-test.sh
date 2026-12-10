#!/bin/sh
# Host test for the ML-2 eMMC debug log: S00ml-debuglog (logger, rotation,
# installs S03ml-import) and S03ml-import (copies the boots into /var/log for
# the aa-proxy-rs /download glob). Runs with busybox sh or dash, uses the
# test hooks ML_TEST_ROOT/ML_KMSG/ML_UPTIME/ML_SNAPSHOT, ~15 s.
# Usage: sh tests/ml-debuglog-test.sh
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
O=$H/rootfs_overlay
SH=${SH:-sh}
T=$(mktemp -d); trap 'exec 3>&-; rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
R=$T/root; DD=$T/data/ml-debug
mkdir -p $R/etc/init.d $R/etc/default $R/usr/share/ml-debug $R/run $R/var/log $T/data
cp $O/usr/share/ml-debug/S03ml-import $R/usr/share/ml-debug/
cat > $R/etc/default/ml-debug <<EOD
ML_LOG=1
ML_LOG_DIR=$DD
ML_LOG_KEEP=6
ML_LOG_SECS=900
EOD
echo "syslog 1" > $R/var/log/messages
echo "proxy 1" > $R/var/log/aa-proxy-rs.log
echo "rcS 0.5 -" > $R/run/bootdiag.init
printf '#!/bin/sh\necho "SNAPSHOT"\n' > $T/snap; chmod +x $T/snap
mkfifo $T/kmsg
# hold the FIFO open read-write (never blocks), like /dev/kmsg it then accepts
# writes (S00's own "cs317-ml:" line) and serves reads
exec 3<>$T/kmsg; W=
printf '6,1,100,-;kernel line 1\n6,2,200,-;kernel line 2\n' >&3
echo "5.00 1.00" > $T/up
export ML_LOG_DIR=$DD ML_TEST_ROOT=$R ML_KMSG=$T/kmsg ML_UPTIME=$T/up ML_SNAPSHOT=$T/snap ML_AB_HIST=$T/data/ab-history.log
S00=$O/etc/init.d/S00ml-debuglog

for f in $S00 $O/usr/share/ml-debug/S03ml-import $O/usr/libexec/ml-snapshot $O/usr/libexec/ab-boot-fail $O/etc/init.d/S10brcm_patchram; do
  $SH -n $f && ok "syntax ${f##*/}" || bad "syntax ${f##*/}"
done

# 1) first boot: dir, info, import script installed, boot marker
$SH $S00 start; sleep 1.5
B=$DD/boot-1
[ -d $B ] && [ "$(cat $DD/n)" = 1 ] && ok "boot-1 angelegt, n=1" || bad "boot-1 fehlt"
grep -q "ML-Debuglog Start 1" $B/info.txt && ok "info.txt" || bad "info.txt"
cmp -s $R/etc/init.d/S03ml-import $O/usr/share/ml-debug/S03ml-import && ok "S03ml-import in /etc/init.d installiert" || bad "S03ml-import fehlt"
[ "$(cat $R/run/ml-debug-boot)" = "$B" ] && ok "/run/ml-debug-boot" || bad "/run/ml-debug-boot"
grep -q "kernel line 2" $B/kmsg.log && ok "kmsg laufend mitgeschrieben" || bad "kmsg.log: $(cat $B/kmsg.log 2>&1)"
grep -q "syslog 1" $B/messages && grep -q "proxy 1" $B/aa-proxy-rs.log && [ -f $B/bootdiag.init ] && ok "messages/aa-proxy-rs.log/bootdiag kopiert" || bad "Kopien fehlen"
[ ! -e $B/snap-10.txt ] && ok "vor 10 s kein Snapshot" || bad "snap-10 zu frueh"

# 2) time passes: snapshot at 10 s, changed logs copied again
echo "12.00 1.00" > $T/up; echo "syslog 2" >> $R/var/log/messages
sleep 2
grep -q SNAPSHOT $B/snap-10.txt 2>/dev/null && ok "snap-10.txt" || bad "snap-10.txt fehlt"
[ ! -e $B/snap-20.txt ] && ok "snap-20 noch nicht" || bad "snap-20 zu frueh"
grep -q "syslog 2" $B/messages && ok "geaenderte messages nachkopiert" || bad "messages nicht nachkopiert"

# 3) end of the logging window: last snapshot, end mark, writer stops
echo "1000.00 1.00" > $T/up
sleep 2.5
[ -f $B/snap-last.txt ] && grep -q "Logger Ende" $B/kmsg.log && ok "Ende nach ML_LOG_SECS: snap-last + Endmarke" || bad "kein Ende"
[ -f $B/snap-600.txt ] && ok "alle Snapshot-Punkte bis 600 s" || bad "snap-600 fehlt"
s1=$(wc -c < $B/kmsg.log); sleep 1.2; s2=$(wc -c < $B/kmsg.log)
[ "$s1" = "$s2" ] && ok "nach dem Ende keine Schreibzugriffe mehr" || bad "kmsg.log waechst weiter"

# 4) rotation: 6 more boots -> boot-1 deleted, boot-2..7 kept
for i in 2 3 4 5 6 7; do $SH $S00 start; sleep 0.3; done
sleep 1.5
[ "$(cat $DD/n)" = 7 ] && [ ! -d $DD/boot-1 ] && [ -d $DD/boot-2 ] && [ -d $DD/boot-7 ] \
  && ok "Rotation: ML_LOG_KEEP=6 (boot-2..7)" || bad "Rotation: $(ls $DD)"

# 5) import as the 4.19 image would do it (no /run/ml-debug-boot)
rm -f $R/run/ml-debug-boot
echo "2026-12-10 ab-boot Fehlstart" > $T/data/ab-history.log
$SH $R/etc/init.d/S03ml-import start
ls $R/var/log/aa-proxy-ml-boot7.log $R/var/log/aa-proxy-ml-boot4.log >/dev/null 2>&1 && [ ! -e $R/var/log/aa-proxy-ml-boot3.log ] \
  && ok "Import: die letzten 4 Starts (7..4)" || bad "Import: $(ls $R/var/log)"
grep -q "##### kmsg.log" $R/var/log/aa-proxy-ml-boot7.log && grep -q "##### info.txt" $R/var/log/aa-proxy-ml-boot7.log \
  && ok "Import-Datei enthaelt info.txt + kmsg.log" || bad "Import-Inhalt"
grep -q "Fehlstart" $R/var/log/aa-proxy-ab-history.log && ok "ab-history importiert" || bad "ab-history"
case "aa-proxy-ml-boot7.log" in aa-proxy-*log) ok "Name passt auf /download-Glob aa-proxy-*log" ;; *) bad "Glob" ;; esac

# 6) import on the ML image itself skips the running boot
rm -f $R/var/log/aa-proxy-ml-boot*.log
echo "$DD/boot-7" > $R/run/ml-debug-boot
$SH $R/etc/init.d/S03ml-import start
[ ! -e $R/var/log/aa-proxy-ml-boot7.log ] && [ -e $R/var/log/aa-proxy-ml-boot3.log ] \
  && ok "Import unter ML: laufender Start ausgelassen (6..3)" || bad "Import unter ML: $(ls $R/var/log)"

# 7) ML_LOG=0: nothing written
sed -i 's/^ML_LOG=1/ML_LOG=0/' $R/etc/default/ml-debug
$SH $S00 start; sleep 0.3
[ "$(cat $DD/n)" = 7 ] && ok "ML_LOG=0: kein neuer Start-Ordner" || bad "ML_LOG=0 schreibt trotzdem"

# 8) directory deleted -> import script removes itself
rm -rf $DD
$SH $R/etc/init.d/S03ml-import start
[ ! -e $R/etc/init.d/S03ml-import ] && ok "ohne /data/ml-debug entfernt sich S03ml-import" || bad "S03ml-import bleibt"

echo "---"
[ $fails = 0 ] && echo "ml-debuglog: all tests passed" || { echo "ml-debuglog: $fails test(s) FAILED"; exit 1; }
