#!/bin/dash
# Query the active kernel mappings. Temporary device nodes live in /run (tmpfs).
set -eu
scratch=$(mktemp -d /run/k800-storage.XXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
printf '\nDevice-mapper volumes (size in 512-byte sectors)\n'
for path in /sys/block/dm-*; do
    [ -r "$path/dm/name" ] || continue
    name=$(cat "$path/dm/name")
    sectors=$(cat "$path/size")
    dev=$(cat "$path/dev")
    node="$scratch/${path##*/}"
    type=unknown
    if mknod -m 400 "$node" b "${dev%:*}" "${dev#*:}"; then
        type=$(blkid -p -s TYPE -o value "$node") || type=unknown
    fi
    printf '%s name=%s sectors=%s type=%s\n' "${path##*/}" "$name" "$sectors" "$type"
done
