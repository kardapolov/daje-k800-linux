#!/bin/bash
set -euo pipefail
state=/run/k800/state
r=/run/k800/root
mkdir -p "$state" "$r"
if ! /opt/k800/mount-home.sh system >/run/k800-volume-check.log 2>&1; then
    cat /run/k800-volume-check.log >&2
    # A newly allocated DSU file can contain old blocks. Keep it unmounted
    # and provide the normal authenticated USB console for manual restoration.
    grep -Fxq 'userdata_gsi contains nonzero data' /run/k800-volume-check.log
    test "$(blockdev --getsize64 /run/k800/home-device)" = 17179869184
    mkdir -p /run/k800/upper /run/k800/work
    mount -t overlay overlay -o lowerdir=/,upperdir=/run/k800/upper,workdir=/run/k800/work "$r"
    echo 'runtime root=RAM; 16 GiB userdata_gsi awaiting restoration' >/run/k800-home.status
    exit 0
fi
if [ ! -e "$state/ubuntu" ]; then
    next="$state/.first-boot"
    mkdir -p "$next"
    tar --numeric-owner --xattrs --one-file-system \
        --exclude='./dev' --exclude='./proc' --exclude='./sys' --exclude='./run' --exclude='./tmp' \
        -C / -cf - . | tar --numeric-owner --xattrs -C "$next" -xpf -
    mkdir -p "$next"/{dev,proc,sys,run,tmp}
    test -s "$next/var/lib/dpkg/status"
    test -x "$next/usr/bin/sudo"
    sync -f "$next"
    mv -T "$next" "$state/ubuntu"
    sync -f "$state"
fi
mount --bind "$state/ubuntu" "$r"
mount -t tmpfs -o mode=0755 tmpfs "$r/run"
mount -t tmpfs -o mode=1777 tmpfs "$r/tmp"
echo 'runtime root and home=userdata_gsi ext4' >/run/k800-home.status
