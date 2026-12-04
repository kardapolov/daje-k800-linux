#!/bin/dash
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C HOME=/root
umask 022
[ -r /proc/self/mounts ] || mount -t proc proc /proc
[ -d /sys/class ] || mount -t sysfs sysfs /sys
mount -t tmpfs -o mode=0755 tmpfs /run
mount -t tmpfs -o mode=1777 tmpfs /tmp
exec 2>/run/k800-startup.log
stage="Preparing Ubuntu"
show() { printf '%s\n' 'Ubuntu | K800' "$1" | /system/bin/reportfb || :; }
failed() {
    rc=$?
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 10 ]; then
        { echo 'K800 desktop startup failed'; echo "$stage"; tail -3 /run/k800-startup.log; } | /system/bin/reportfb || :
        if [ -x /opt/k800/persistent-root.sh ]; then
            { echo "$stage"; tail -c 700 /run/k800-startup.log; tail -c 350 /run/k800-session.log 2>/dev/null || :; } >/run/k800-failure.txt
            timeout 8 /bin/dash /opt/k800/usb-report.sh failure >/run/k800-failure-usb.log 2>&1 || :
        fi
    fi
}
trap failed EXIT
show "$stage"
hostname k800
stage="Starting touchscreen"
for module in 'init_input:init-input' 'gslX680new:gslX680new'; do
    test -d "/sys/module/${module%:*}" || /usr/sbin/insmod "/vendor/lib/modules/${module#*:}.ko"
done
dev=
for i in $(seq 1 50); do
    for d in /sys/class/input/event*; do
        [ "$(cat "$d/device/name" 2>/dev/null)" = gslX680 ] || continue
        case "$(readlink -f "$d/device")" in */0-0040/*) dev=$(cat "$d/dev"); break;; esac
    done
    [ -z "$dev" ] || break
    sleep 0.2
done
test -n "$dev"
stage="Starting Matchbox"
show "$stage"
r=/run/k800/root
if [ -x /opt/k800/persistent-root.sh ]; then
    stage="Preparing persistent Ubuntu"
    show "$stage"
    /opt/k800/persistent-root.sh
    test -e /dev/zero || mknod -m 666 /dev/zero c 1 5
    test -e /dev/urandom || mknod -m 666 /dev/urandom c 1 9
else
    mkdir -p "$r" /run/k800/upper /run/k800/work
    mount -t overlay overlay -o lowerdir=/,upperdir=/run/k800/upper,workdir=/run/k800/work "$r"
fi
mount --rbind /dev "$r/dev"
mount --make-rslave "$r/dev"
if [ -x /opt/k800/persistent-root.sh ]; then
    mount --bind /vendor "$r/vendor"
    mount -o remount,bind,ro "$r/vendor"
fi
mount --bind /sys "$r/sys"
mount --bind /proc "$r/proc"
chmod 1777 "$r/tmp"
mknod -m 600 "$r/run/k800-gsl" c "${dev%:*}" "${dev#*:}"
mknod -m 600 "$r/run/k800-fb" c 29 0
chroot "$r" /sbin/ldconfig
if [ -x /opt/k800/mount-home.sh ] && [ ! -x /opt/k800/persistent-root.sh ]; then
    show 'Preparing persistent home'
    if /opt/k800/mount-home.sh >/run/k800-home.log 2>&1; then
        echo 'home=userdata_gsi ext4' >/run/k800-home.status
    else
        echo 'home=RAM; persistent mount failed' >/run/k800-home.status
        tail -2 /run/k800-home.log >>/run/k800-home.status
    fi
fi
chroot "$r" /bin/sh /opt/k800/prepare.sh
as_tablet() {
    chroot --userspec=tablet:tablet "$r" /usr/bin/env HOME=/home/tablet USER=tablet LOGNAME=tablet \
        DISPLAY=:57 XAUTHORITY=/home/tablet/.Xauthority "$@"
}
if [ -x /opt/k800/persistent-root.sh ]; then
    chroot "$r" /bin/sh -ec 'test -s /etc/machine-id || dbus-uuidgen >/etc/machine-id; mkdir -p /run/dbus; dbus-daemon --system --fork'
    as_tablet dbus-run-session -- /bin/sh /opt/k800/start-session.sh >/run/k800-session.log 2>&1 &
else
    as_tablet /bin/sh /opt/k800/start-session.sh >/run/k800-session.log 2>&1 &
fi
session=$!
ready="$r/run/user/1000/desktop-visible"
ready_class='^XTerm$'
if [ -x /opt/k800/persistent-root.sh ]; then ready_class='^xfce4-panel$'; fi
for i in $(seq 1 240); do
    if [ -f "$ready" ] && as_tablet xdotool search --onlyvisible --class "$ready_class" >/dev/null 2>&1; then break; fi
    kill -0 "$session"
    sleep 0.25
done
test -f "$ready"
as_tablet xdotool search --onlyvisible --class "$ready_class" >/dev/null
stage="Desktop running"
if [ -x /opt/k800/dsu-status.sh ]; then
    /opt/k800/dsu-status.sh success || echo 'Could not mark successful DSU boot' >&2
fi
/bin/dash /opt/k800/usb-report.sh >/run/k800-report.log 2>&1 &
if [ -x /opt/k800/wifi-start.sh ]; then
    ( /opt/k800/wifi-start.sh platform || {
        echo 'Wi-Fi startup failed'
        dmesg | grep -Ei 'aic|rfkill|sdio|firmware' | tail -60
    } ) >"$r/run/k800-wifi.log" 2>&1 &
fi
while kill -0 "$session" 2>/dev/null; do
    test ! -f "$r/run/user/1000/poweroff" || exit 10
    if [ -f "$r/run/user/1000/android" ] && [ -x /opt/k800/dsu-status.sh ]; then
        rm -f "$r/run/user/1000/android"
        if /opt/k800/dsu-status.sh android; then exit 0; fi
        echo 'Android boot selection failed' >&2
    fi
    test ! -f "$r/run/user/1000/reboot" || exit 0
    sleep 1
done
wait "$session"
