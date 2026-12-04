#!/bin/sh
# Android 11 libgsi / gsi_service.cpp uses these existing DSU state files.
set -eu
d=/metadata/gsi/dsu
test "$(findmnt -rn -o TARGET -T "$d")" = /metadata
test "$(cat "$d/active")" = dsu
test "$(cat "$d/booted")" = 1
test -f "$d/install_status" && test ! -L "$d/install_status"
status=$(cat "$d/install_status")
case "$1:$status" in
    success:1)
        test ! -e "$d/one_shot_boot"
        next=ok ;;
    success:disabled|success:ok) exit 0 ;;
    android:ok|android:1) next=disabled ;;
    android:disabled) exit 0 ;;
    *) exit 1 ;;
esac
printf '%s' "$next" >"$d/install_status"
sync -f "$d/install_status"
test "$(cat "$d/install_status")" = "$next"
