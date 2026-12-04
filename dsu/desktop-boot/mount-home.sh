#!/bin/dash
# Called before any desktop or SSH process has started.
set -eu
target=/run/k800/root/home
node=/run/k800/home-device
label=K800-home
uuid=71241bc4-e30a-40c1-bc70-428854283ec0
sectors=2097152
nbytes=1073741824
if [ "${1:-}" = system ]; then
    target=/run/k800/state
    label=K800-ubuntu
    uuid=c281ce9c-9fb5-47de-a15d-941f36fc0117
fi
fail() { echo "$*" >&2; exit 1; }

matches=0
for path in /sys/block/dm-*; do
    [ -r "$path/dm/name" ] || continue
    [ "$(cat "$path/dm/name")" = userdata_gsi ] || continue
    matches=$((matches + 1))
    mapping=$path
done
[ "$matches" = 1 ] || fail 'Expected exactly one userdata_gsi mapping'
if [ "${1:-}" = system ]; then
    case "$(cat "$mapping/size")" in
        12582912) sectors=12582912; nbytes=6442450944 ;;
        33554432) sectors=33554432; nbytes=17179869184 ;;
        *) fail 'Unexpected managed Ubuntu volume size' ;;
    esac
fi
[ "$(cat "$mapping/size")" = "$sectors" ] || fail 'Unexpected userdata_gsi size'
[ "$(cat "$mapping/ro")" = 0 ] || fail 'userdata_gsi is read-only'
[ -z "$(ls -A "$mapping/holders")" ] || fail 'userdata_gsi has an active holder'
dev=$(cat "$mapping/dev")
awk -v dev="$dev" '$3 == dev { found=1 } END { exit found ? 1 : 0 }' /proc/self/mountinfo ||
    fail 'userdata_gsi already mounted'
mknod -m 600 "$node" b "${dev%:*}" "${dev#*:}"
[ "$(blockdev --getsize64 "$node")" = "$nbytes" ] || fail 'Block size mismatch'

if type=$(blkid -p -s TYPE -o value "$node"); then
    [ "$type" = ext4 ] || fail 'Foreign filesystem on userdata_gsi'
else
    rc=$?
    [ "$rc" = 2 ] || fail "Could not probe userdata_gsi ($rc)"
    # An unrecognized signature alone is insufficient grounds for formatting.
    # The stock first-stage /dev on the K800 has no /dev/zero.
    # Use a private, known zero source on the startup tmpfs.
    zero=$(mktemp -d /run/k800/zero.XXXXXX)
    mknod -m 400 "$zero/source" c 1 5
    if cmp -n "$nbytes" "$node" "$zero/source"; then
        rm "$zero/source"
        rmdir "$zero"
    else
        rc=$?
        if [ "$rc" = 1 ]; then fail 'userdata_gsi contains nonzero data'; fi
        fail "Could not read all of userdata_gsi (cmp exit $rc)"
    fi
    mke2fs -q -t ext4 -b 4096 -m 0 -L "$label" -U "$uuid" \
        -O none,has_journal,extent,filetype,dir_index,sparse_super,large_file,ext_attr \
        -E nodiscard,lazy_itable_init=0,lazy_journal_init=0 "$node"
    sync "$node"
fi
[ "$(blkid -p -s UUID -o value "$node")" = "$uuid" ] || fail 'Unknown userdata_gsi filesystem UUID'
[ "$(blkid -p -s LABEL -o value "$node")" = "$label" ] || fail 'Unknown userdata_gsi label'
opts=nodev,nosuid,noatime,errors=remount-ro
if [ "${1:-}" = system ]; then opts=nodev,noatime,errors=remount-ro; fi
mount -t ext4 -o "$opts" "$node" "$target"
