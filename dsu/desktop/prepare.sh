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
test "$(id -u tablet)" = 1000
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
