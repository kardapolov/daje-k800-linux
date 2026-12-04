#!/bin/sh
capacity=$(cat /sys/class/power_supply/axp2202-battery/capacity 2>/dev/null)
case $capacity in
    ''|*[!0-9]*) printf '<icon>battery-missing</icon><txt>—</txt>\n'; exit 0 ;;
esac
case $capacity in
    100|9[0-9]|8[0-9]) level=full ;;
    [5-7][0-9]|4[0-9]) level=good ;;
    [1-3][0-9]) level=low ;;
    *) level=caution ;;
esac
if [ "$(cat /sys/class/power_supply/axp2202-usb/online 2>/dev/null)" = 1 ]; then
    printf '<icon>battery-%s-charging-symbolic</icon><txt>⚡%s%%</txt>\n' "$level" "$capacity"
else
    printf '<icon>battery-%s-symbolic</icon><txt>%s%%</txt>\n' "$level" "$capacity"
fi
