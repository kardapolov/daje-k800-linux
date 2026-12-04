#!/bin/sh
set -eu
umask 022
cd "$HOME"
export DISPLAY=:57 XAUTHORITY="$HOME/.Xauthority" LANG=C.UTF-8 LC_ALL=C.UTF-8
export LANGUAGE=en
case "$(cat "$HOME/.config/k800/language" 2>/dev/null || true)" in
    ru) export LANG=ru_RU.UTF-8 LC_ALL=ru_RU.UTF-8 LANGUAGE=ru ;;
    zh_CN) export LANG=zh_CN.UTF-8 LC_ALL=zh_CN.UTF-8 LANGUAGE=zh_CN ;;
esac
export XDG_RUNTIME_DIR=/run/user/1000
export PATH=/usr/local/bin:/usr/bin:/bin:/usr/games:/usr/local/games:/usr/sbin:/sbin
export GSETTINGS_BACKEND=memory NO_AT_BRIDGE=1
logs=$XDG_RUNTIME_DIR
Xvfb :57 -noreset -nolisten tcp -auth "$XAUTHORITY" -screen 0 1024x600x24 \
    -extension GLX -extension MIT-SHM -fbdir "$logs/frames" >"$logs/xserver.log" 2>&1 &
server=$!
for i in $(seq 1 50); do
    if xdpyinfo >/dev/null 2>&1; then break; fi
    kill -0 "$server" || { cat "$logs/xserver.log"; exit 1; }
    sleep 0.15
done
xdpyinfo >/dev/null
if [ -x /opt/k800/persistent-root.sh ]; then
    if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
        dbus-update-activation-environment LANG LC_ALL LANGUAGE PATH
    fi
    setxkbmap -layout us,ru -option '' -option grp:alt_shift_toggle -option grp:menu_toggle
    xfwm4 --compositor=off >"$logs/wm.log" 2>&1 &
    sleep 0.5
    xfce4-panel >"$logs/panel.log" 2>&1 &
    exec /usr/bin/python3 -u /opt/k800/display.py
else
    matchbox-window-manager -use_titlebar yes >"$logs/wm.log" 2>&1 &
    sleep 0.5
    matchbox-desktop >"$logs/desktop.log" 2>&1 &
fi
sleep 0.4
matchbox-keyboard >"$logs/keyboard.log" 2>&1 &
sleep 0.4
setsid xterm -T 'K800 Terminal' -fa 'DejaVu Sans Mono' -fs 16 -bg '#16232b' -fg '#edf5f5' \
    -cr '#83dbc4' -xrm 'XTerm*scrollBar:false' -e /bin/bash -i >"$logs/terminal.log" 2>&1 &
exec /usr/bin/python3 -u /opt/k800/display.py
