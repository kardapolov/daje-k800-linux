#!/bin/dash
set -eu
img=/run/k800-report.img
root=/run/k800/root
ssh_ready=
if [ "${1:-}" != failure ] && [ -x "$root/opt/k800/ssh-usb.sh" ]; then
    if chroot "$root" /opt/k800/ssh-usb.sh prepare; then ssh_ready=yes; fi
fi
cp /system/bin/report.fat "$img"
{
    echo K800-AUTODESKTOP-1
    . /etc/os-release
    echo "$PRETTY_NAME"
    uname -a
    printf 'boot_id='; cat /proc/sys/kernel/random/boot_id
    if [ "${1:-}" = failure ]; then
        echo K800-STARTUP-FAILED
        cat /run/k800-failure.txt
    elif [ -x /opt/k800/persistent-root.sh ]; then
        echo 'X11 framebuffer ready; Xfce panel visible'
    else
        echo 'Matchbox framebuffer ready; xterm visible'
    fi
    awk '$5 == "/" { print; exit }' /proc/self/mountinfo
    if [ -f /run/k800-home.status ]; then cat /run/k800-home.status; fi
    if [ "$ssh_ready" = yes ]; then
        printf 'SSH host key: '
        cat "$root/run/k800-ssh/host_ed25519.pub"
    fi
    if [ -x /opt/k800/report-storage.sh ]; then
        /opt/k800/report-storage.sh || echo 'Storage inspection incomplete'
    fi
} > /run/k800-report.txt
test "$(wc -c </run/k800-report.txt)" -lt 4096
dd if=/run/k800-report.txt of="$img" bs=512 seek="$(cat /system/bin/report-sector)" conv=notrunc status=none
controller=5100000.udc-controller
while [ ! -d "/sys/class/udc/$controller" ]; do sleep 2; done
mount -t configfs configfs /config || test -d /config/usb_gadget
g=/config/usb_gadget/k800
mkdir "$g"
cd "$g"
printf '0x1d6b' >idVendor
printf '0x0104' >idProduct
mkdir strings/0x409 configs/c.1 functions/mass_storage.report
if [ -f /opt/k800/screen_device.py ]; then
    printf '0xef' >bDeviceClass
    printf '2' >bDeviceSubClass
    printf '1' >bDeviceProtocol
    printf 'K800-SCREEN1' >strings/0x409/serialnumber
else
    printf 'K800-DESKTOP1' >strings/0x409/serialnumber
fi
printf 'K800 Linux' >strings/0x409/manufacturer
printf 'Ubuntu desktop boot report' >strings/0x409/product
printf '1' >functions/mass_storage.report/lun.0/ro
printf '%s' "$img" >functions/mass_storage.report/lun.0/file
ln -s "$g/functions/mass_storage.report" configs/c.1/report
if [ "${1:-}" != failure ] && [ -f /opt/k800/screen_device.py ] && mkdir functions/acm.screen; then
    ln -s "$g/functions/acm.screen" configs/c.1/screen
fi
if [ "$ssh_ready" = yes ] && mkdir functions/ncm.ssh; then
    printf '02:4b:38:00:00:02' >functions/ncm.ssh/dev_addr
    printf '02:4b:38:00:00:01' >functions/ncm.ssh/host_addr
    ln -s "$g/functions/ncm.ssh" configs/c.1/ssh
fi
if ! printf '%s' "$controller" >UDC; then
    if [ -L configs/c.1/screen ]; then rm configs/c.1/screen; fi
    if ! printf '%s' "$controller" >UDC; then
        test -L configs/c.1/ssh
        rm configs/c.1/ssh
        if [ -d functions/acm.screen ]; then ln -s "$g/functions/acm.screen" configs/c.1/screen; fi
        printf '%s' "$controller" >UDC
    fi
fi
if [ -L configs/c.1/ssh ]; then
    iface=$(cat functions/ncm.ssh/ifname)
    chroot "$root" /opt/k800/ssh-usb.sh start "$iface" >/run/k800-sshd.log 2>&1 &
fi
if [ -L configs/c.1/screen ]; then
    port=$(cat functions/acm.screen/port_num)
    node=/sys/class/tty/ttyGS$port/dev
    while [ ! -r "$node" ]; do sleep 0.2; done
    dev=$(cat "$node")
    root=/run/k800/root
    mknod -m 600 "$root/run/k800-screen" c "${dev%:*}" "${dev#*:}"
    chown 1000 "$root/run/k800-screen"
    cd /
    exec chroot --userspec=tablet:tablet "$root" /usr/bin/python3 -I /opt/k800/screen_device.py
fi
