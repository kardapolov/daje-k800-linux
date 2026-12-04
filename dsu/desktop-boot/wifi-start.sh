#!/bin/dash
set -eu
if [ "${1:-}" = platform ]; then
    for driver in sunxi_rfkill aic8800_bsp aic8800_fdrv; do
        if [ ! -d "/sys/module/$driver" ]; then
            echo "Loading $driver"
            /usr/sbin/insmod "/vendor/lib/modules/$driver.ko"
        fi
    done
    for i in $(seq 1 50); do
        [ ! -d /sys/class/net/wlan0 ] || break
        sleep .2
    done
    test -d /sys/class/net/wlan0
    exec chroot /run/k800/root /opt/k800/wifi-start.sh station
fi
test "$1" = station
umask 077
test "$(findmnt -rn -o FSTYPE -T /home/tablet)" = ext4
for radio in /sys/class/rfkill/rfkill*; do
    [ -r "$radio/type" ] || continue
    if [ "$(cat "$radio/type")" = wlan ] && [ "$(cat "$radio/soft")" = 1 ]; then
        echo 0 >"$radio/soft"
    fi
done
ip link set dev wlan0 up
install -d -m 700 /home/.k800-wifi
conf=/home/.k800-wifi/wpa_supplicant.conf
if [ ! -f "$conf" ]; then
    printf '%s\n' 'ctrl_interface=DIR=/run/wpa_supplicant GROUP=tablet' 'update_config=1' >"$conf.new"
    mv "$conf.new" "$conf"
fi
wpa_supplicant -B -i wlan0 -D nl80211 -c "$conf"
echo 'Wi-Fi station ready'
if [ -x /opt/k800/bluetooth-start.sh ]; then
    /opt/k800/bluetooth-start.sh >/run/k800-bluetooth.log 2>&1 </dev/null &
fi
if [ -x /opt/k800/wifi-dhcp.sh ]; then
    wpa_cli -i wlan0 -a /opt/k800/wifi-dhcp.sh -B
    exec /opt/k800/wifi-dhcp.sh wlan0 initial
fi
exec udhcpc -f -i wlan0 -s /opt/k800/wifi-lease.py -t 3 -T 3 -A 5
