#!/bin/sh
# check-rootfs-mountpoints.sh <rootfs.ext4> [debugfs]
# Fails if the finished rootfs image lacks a directory that init needs before
# any init script runs (mount points of /proc, /sys, devpts, /dev/shm ...).
# Without /proc busybox init cannot mount anything and rcS dies at its first
# "exec > >(...)" (needs /dev/fd -> /proc/self/fd): no S* script runs, no
# ab-boot, no logs (dongle-ml-2, 11.12.2026: the persistent output/ of the
# self-hosted runner had lost all empty directories of target/ during the build;
# the image booted into nothing). Called from post-image.sh, tested by
# tests/rootfs-mountpoints-test.sh.
img=${1:?rootfs image fehlt}
dbg=${2:-${HOST_DIR:+$HOST_DIR/sbin/debugfs}}
dbg=${dbg:-debugfs}
rc=0
for d in proc sys mnt opt media tmp root run dev dev/pts dev/shm etc var; do
  if ! "$dbg" -R "stat /$d" "$img" 2>/dev/null | grep -q "Type: directory"; then
    echo "check-rootfs-mountpoints: /$d fehlt im Rootfs-Image $img" >&2
    rc=1
  fi
done
exit $rc
