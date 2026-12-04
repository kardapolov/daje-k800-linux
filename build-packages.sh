#!/bin/bash
# Called with private mount and PID namespaces by build.sh.
set -euo pipefail
root=$1
here=$(cd "$(dirname "$0")" && pwd)
mount -t proc proc "$root/proc"
mount -t tmpfs -o mode=0755 tmpfs "$root/dev"
for spec in 'null 1 3' 'zero 1 5' 'random 1 8' 'urandom 1 9' 'tty 5 0'; do
    read -r name major minor <<< "$spec"
    mknod -m 666 "$root/dev/$name" c "$major" "$minor"
done
mkdir -p "$root/dev/pts"
mount -t devpts -o newinstance,ptmxmode=0666 devpts "$root/dev/pts"
ln -s pts/ptmx "$root/dev/ptmx"
ln -s /proc/self/fd "$root/dev/fd"
mount -t tmpfs tmpfs "$root/run"
if [[ $(uname -m) != aarch64 ]] && ! chroot "$root" /bin/true 2>/dev/null; then
    emulator=$(command -v qemu-aarch64-static)
    if [[ ! -e /proc/sys/fs/binfmt_misc/register ]]; then
        mount -t binfmt_misc none /proc/sys/fs/binfmt_misc
    fi
    handler=k800-public-$$
    printf ':%s:M::%s:%s:%s:F' "$handler" \
      '\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7\x00' \
      '\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff' \
      "$emulator" >/proc/sys/fs/binfmt_misc/register
    trap 'echo -1 >"/proc/sys/fs/binfmt_misc/$handler"' EXIT
fi
chroot "$root" /bin/true
printf '#!/bin/sh\nexit 101\n' >"$root/usr/sbin/policy-rc.d"
chmod 755 "$root/usr/sbin/policy-rc.d"
rm -f -- "$root/etc/resolv.conf"
install -m644 /etc/resolv.conf "$root/etc/resolv.conf"
install -Dm644 /etc/ssl/certs/ca-certificates.crt "$root/run/build-ca.crt"
sed -i 's|http://ports.ubuntu.com|https://ports.ubuntu.com|g' "$root/etc/apt/sources.list.d/ubuntu.sources"
printf '%s\n' 'path-include=/usr/share/locale/ru/LC_MESSAGES/*.mo' 'path-include=/usr/share/locale/zh_CN/LC_MESSAGES/*.mo' >"$root/etc/dpkg/dpkg.cfg.d/zz-k800-locales"
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
mapfile -t packages <"$here/packages.list"
apt=(chroot "$root" apt-get -o Acquire::https::CaInfo=/run/build-ca.crt -o Acquire::Retries=2)
"${apt[@]}" -o APT::Update::Error-Mode=any update
"${apt[@]}" -y --no-install-recommends install "${packages[@]}"
chroot "$root" python3 -c 'from gi.repository import Gio; assert Gio.SettingsSchemaSource.get_default().lookup("org.gnome.desktop.screensaver", True), "Onboard needs the GNOME screensaver schema"'
chroot "$root" locale-gen en_US.UTF-8 ru_RU.UTF-8 zh_CN.UTF-8
test -z "$(chroot "$root" dpkg --audit)"
for executable in /usr/bin/galculator /usr/bin/mc /usr/games/sol /usr/sbin/insmod /usr/libexec/bluetooth/bluetoothd; do
    test -x "$root$executable"
done
# Different Ubuntu packages install bluetoothd under /usr/libexec.
if [[ ! -x "$root/usr/sbin/bluetoothd" ]]; then ln -s /usr/libexec/bluetooth/bluetoothd "$root/usr/sbin/bluetoothd"; fi
chroot "$root" apt-get clean
rm -f -- "$root/usr/sbin/policy-rc.d" "$root"/etc/ssh/ssh_host_*_key{,.pub}
find "$root/var/lib/apt/lists" -type f -delete
truncate -s 0 "$root/etc/machine-id" "$root/etc/resolv.conf"
printf 'Etc/UTC\n' >"$root/etc/timezone"
