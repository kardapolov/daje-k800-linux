#!/bin/sh
# Install desktop defaults into a mounted Ubuntu root, including a running K800.
set -eu
root=${1%/}
layouts=$root/usr/share/onboard/layouts
grep -q 'id="LWIN"/>' "$layouts/Compact.onboard"
sed -e 's/id="Compact"/id="K800"/' \
    -e 's/id="LWIN"\//id="K800Group" svg_id="LWIN" keycode="135" label="EN\/RU"\//' \
    "$layouts/Compact.onboard" >"$layouts/K800.onboard.new"
mv "$layouts/K800.onboard.new" "$layouts/K800.onboard"
helpers=$root/etc/xdg/xfce4/helpers.rc
mkdir -p "$(dirname "$helpers")"
if grep -qx 'WebBrowser=debian-sensible-browser' "$helpers" 2>/dev/null; then
    sed -i 's/^WebBrowser=debian-sensible-browser$/WebBrowser=k800-netsurf/' "$helpers"
elif ! grep -q '^WebBrowser=' "$helpers" 2>/dev/null; then
    printf '\nWebBrowser=k800-netsurf\n' >>"$helpers"
fi
