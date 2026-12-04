#!/bin/sh
set -eu
if [ -x /usr/sbin/xdotool ] && [ -f /opt/k800/persistent-root.sh ]; then
    printf '%s\n' "$PPID" >/run/k800-legacy-supervisor
fi
umask 022
if [ -x /opt/k800/persistent-root.sh ]; then
    ip link set lo up
    grep -Eq '^127[.]0[.]1[.]1[[:space:]]+k800([[:space:]]|$)' /etc/hosts || printf '\n127.0.1.1 k800\n' >>/etc/hosts
fi
id tablet >/dev/null 2>&1 || useradd -u 1000 -m -s /bin/bash -l tablet
if [ -f /opt/k800/orientation-axes ] && [ -d /sys/bus/i2c/devices/1-0027 ]; then
    if [ ! -d /sys/module/mir3da ]; then
        insmod /proc/1/root/vendor/lib/modules/mir3da.ko || :
    fi
    for input in /sys/class/input/input*; do
        if [ "$(cat "$input/name")" = mir3da ]; then echo 1 >"$input/enable" || :; fi
    done
fi
test "$(id -u tablet)" = 1000
if [ -x /opt/k800/audio-prepare.sh ]; then
    /opt/k800/audio-prepare.sh >/run/k800-audio.log 2>&1 || echo 'K800 audio setup failed' >&2
fi
if getent group bluetooth >/dev/null; then usermod -aG bluetooth tablet; fi
install -d -o tablet -g "$(id -gn tablet)" -m 700 /run/user/1000 /run/user/1000/frames
install -d -m 1777 /tmp/.X11-unix
test -c /dev/tty || mknod -m 666 /dev/tty c 5 0
test -c /run/k800-gsl
test -c /run/k800-fb
chown tablet /run/k800-gsl /run/k800-fb
chmod 600 /run/k800-gsl /run/k800-fb
mkfontdir /usr/share/fonts/X11/misc
test ! -f /etc/X11/fonts/misc/xfonts-base.alias || cp /etc/X11/fonts/misc/xfonts-base.alias /usr/share/fonts/X11/misc/fonts.alias
if command -v fc-cache >/dev/null; then fc-cache -f; fi
if command -v glib-compile-schemas >/dev/null; then glib-compile-schemas /usr/share/glib-2.0/schemas; fi
update-mime-database /usr/share/mime
for cache in /usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders; do
    test ! -x "$cache" || "$cache" --update-cache
done
python3 - <<'PY'
import os, secrets, struct
path = "/home/tablet/.Xauthority"
if not os.path.exists(path):
    with open(path, "xb", opener=lambda p, f: os.open(p, f, 0o600)) as stream:
        stream.write(b"\xff\xff")
        for field in (b"", b"57", b"MIT-MAGIC-COOKIE-1", secrets.token_bytes(16)):
            stream.write(struct.pack(">H", len(field)) + field)
    os.chown(path, 1000, -1)
PY
