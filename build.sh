#!/bin/bash
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
base=${K800_BASE_DIR:-"$here/ubuntu-base"}
base=$(realpath "$base")
archive=ubuntu-base-24.04.5-base-arm64.tar.gz
out="$here/out"
pub=
if [[ $# == 2 && $1 == --ssh-public-key ]]; then
    pub=$(realpath "$2")
    # Only one plain Ed25519 public key. Discard its comment.
    awk 'NR!=1 || $1!="ssh-ed25519" || $2!~/^[A-Za-z0-9+\/=]+$/ {bad=1} END{exit bad || NR!=1}' "$pub"
    ssh-keygen -lf "$pub" >/dev/null
elif [[ $# != 0 ]]; then
    echo 'Usage: sudo bash build.sh [--ssh-public-key /path/to/owner.pub]' >&2; exit 2
fi
test "$(id -u)" = 0
test -z "$(ls -A "$out" 2>/dev/null || true)" || { echo 'Move the previous out directory before rebuilding.' >&2; exit 1; }
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$base"
gpgv --keyring /usr/share/keyrings/ubuntu-archive-keyring.gpg SHA256SUMS.gpg SHA256SUMS
grep -Ex "[0-9a-f]{64} [ *]ubuntu-base-24[.]04[.]5-base-arm64[.]tar[.]gz" SHA256SUMS | sha256sum --strict -c
root="$work/root"
mkdir -p "$root"
tar --numeric-owner --xattrs -xpf "$archive" -C "$root"
unshare -mpf --mount-proc --propagation private bash "$here/build-packages.sh" "$root"
src="$here/dsu/desktop-boot"
for dir in system/bin system_ext vendor product odm oem metadata config apex linkerconfig debug_ramdisk second_stage_resources opt/k800; do
    mkdir -p "$root/$dir"
done
cc=aarch64-linux-gnu-gcc
if [[ $(uname -m) == aarch64 ]]; then cc=gcc; fi
"$cc" -static -Os -s -Wall -o "$root/system/bin/init" "$src/init.c"
"$cc" -static -Os -s -Wall -o "$root/system/bin/reportfb" "$here/dsu/probe4/reportfb.c"
bash "$here/dsu/probe2/report-template.sh" "$root/system/bin"
for file in "$src/"{autostart,battery-panel,bluetooth-start,dsu-status,mount-home,persistent-root,report-storage,usb-report,wifi-dhcp,wifi-start}.sh "$here/dsu/desktop/"{prepare,start-session}.sh; do
    install -m755 "$file" "$root/opt/k800/"
done
install -m644 "$here/dsu/desktop/display.py" "$src/"{request-power,keyboard-input,region}.py "$here/wifi/"{station,wifi-panel}.py "$root/opt/k800/"
install -m644 "$here/dsu/desktop/orientation.py" "$root/opt/k800/"
install -m644 "$here/dsu/desktop/orientation-axes" "$root/opt/k800/"
install -m755 "$src/wifi-lease.py" "$root/opt/k800/"
install -m755 "$src/audio-prepare.sh" "$root/opt/k800/"
install -Dm644 "$src/k800-audio.pa" "$root/etc/pulse/default.pa.d/k800-audio.pa"
install -m644 "$here/screen/screen_device.py" "$root/opt/k800/"
if [[ -n "$pub" ]]; then
    awk '{print $1, $2}' "$pub" >"$root/etc/ssh/k800_authorized_keys"
    install -m644 "$src/sshd_config" "$root/etc/ssh/k800_sshd_config"
    install -m755 "$src/ssh-usb.sh" "$root/opt/k800/"
fi
printf 'tablet ALL=(ALL:ALL) NOPASSWD: ALL\n' >"$root/etc/sudoers.d/70-k800-tablet"
chmod 440 "$root/etc/sudoers.d/70-k800-tablet"
for action in poweroff reboot android; do
    printf '#!/bin/sh\nexec sudo -n /usr/bin/python3 -I /opt/k800/request-power.py %s\n' "$action" >"$root/usr/local/bin/k800-$action"
    chmod 755 "$root/usr/local/bin/k800-$action"
done
install -Dm755 "$src/k800-keyboard" "$root/usr/local/bin/k800-keyboard"
install -d "$root/usr/local/share/applications"
install -m644 "$src/"{k800-keyboard,k800-wifi,k800-region}.desktop "$root/usr/local/share/applications/"
install -m644 "$src/first-run.py" "$root/opt/k800/"
install -m644 "$src/k800-setup.desktop" "$root/usr/local/share/applications/"
install -Dm644 "$src/k800-netsurf.desktop" "$root/usr/share/xfce4/helpers/k800-netsurf.desktop"
install -m644 "$src/"*.gschema.override "$root/usr/share/glib-2.0/schemas/"
glib-compile-schemas "$root/usr/share/glib-2.0/schemas"
install -Dm644 "$src/genmon-6.rc" "$root/etc/skel/.config/xfce4/panel/genmon-6.rc"
install -Dm644 "$src/panel.xml" "$root/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
sh "$src/configure-desktop.sh" "$root"
img="$work/system.img"
truncate -s 2560M "$img"
mke2fs -q -t ext4 -F -b 4096 -O none,extent,filetype,ext_attr    -L k800-ubuntu-dsu -d "$root" "$img"
e2fsck -fn "$img"
for file in /system/bin/init /usr/bin/mc /usr/bin/galculator /usr/games/sol /opt/k800/autostart.sh; do
    debugfs -R "dump $file $work/check" "$img"
    cmp "$work/check" "$root$file"
    rm "$work/check"
done
# This private build key signs only this DSU image.
(umask 077; openssl genrsa -out "$work/dsu.pem" 2048)
openssl pkey -in "$work/dsu.pem" -pubout -out "$work/dsu.pub"
avb=(python3 "$here/dsu/avbtool.py")
"${avb[@]}" add_hashtree_footer --image "$img" --partition_name system --partition_size $((2592*1024*1024)) \
    --algorithm SHA256_RSA2048 --hash_algorithm sha256 --do_not_generate_fec --key "$work/dsu.pem"
"${avb[@]}" verify_image --image "$img" --key "$work/dsu.pub"
cd "$work"
gzip -n -2 -c system.img >k800-ubuntu.img.gz
gzip -dc k800-ubuntu.img.gz | cmp - system.img
sha256sum system.img k800-ubuntu.img.gz >SHA256SUMS
install -m644 k800-ubuntu.img.gz SHA256SUMS "$out/"
install -m644 dsu.pub "$out/dsu-signing-public.pem"
