#!/bin/sh
set -eu
# Parameters reported by this K800's AIC board support driver.
dmesg | grep -q 'bt uart baud: 1500000, flowctrl: 1' || exit 1
node() {
    [ ! -c "/dev/$1" ] || return 0
    dev=$(cat "$2/dev")
    mknod -m600 "/dev/$1" c "${dev%:*}" "${dev#*:}"
}
node ttyAS1 /sys/class/tty/ttyAS1
node uhid /sys/class/misc/uhid
node rfkill /sys/class/misc/rfkill
[ -d /sys/module/aic8800_btlpm ] || /usr/sbin/insmod /vendor/lib/modules/aic8800_btlpm.ko
for name in sunxi-bt bluetooth; do
    for radio in /sys/class/rfkill/rfkill*; do
        [ "$(cat "$radio/type")" = bluetooth ] && [ "$(cat "$radio/name")" = "$name" ] || continue
        echo 1 >"$radio/state"
    done
done
if [ ! -d /sys/class/bluetooth/hci0 ]; then
    btattach -B /dev/ttyAS1 -P h4 -S 1500000 >/run/k800-btattach.log 2>&1 &
fi
for i in $(seq 1 50); do
    [ ! -d /sys/class/bluetooth/hci0 ] || break
    sleep .2
done
test -d /sys/class/bluetooth/hci0
for kind in keyboard mouse; do
    if [ -s "/var/lib/k800/$kind-address" ]; then
        /usr/bin/python3 -I /opt/k800/keyboard-input.py "$kind" >"/run/k800-$kind.log" 2>&1 &
    fi
done
pgrep -x bluetoothd >/dev/null || exec /usr/sbin/bluetoothd -n
