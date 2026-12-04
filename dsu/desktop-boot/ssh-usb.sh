#!/bin/dash
set -eu
case "$1" in
    prepare)
        id sshd >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /run/sshd --shell /usr/sbin/nologin sshd
        # Permit key authentication for this account; '*' cannot match a password.
        usermod -p '*' tablet
        install -d -m 755 /run/sshd
        install -d -m 700 /run/k800-ssh
        ssh-keygen -q -t ed25519 -N '' -f /run/k800-ssh/host_ed25519
        /usr/sbin/sshd -t -f /etc/ssh/k800_sshd_config
        ;;
    start)
        iface=$2
        ip link set dev "$iface" up
        ip addr replace 169.254.80.8/16 dev "$iface"
        set -- -o ListenAddress=169.254.80.8
        if ip -6 addr replace fe80::800/64 dev "$iface" nodad; then
            set -- "$@" -o "ListenAddress=[fe80::800%$iface]:22"
        fi
        exec /usr/sbin/sshd -D -e -f /etc/ssh/k800_sshd_config "$@"
        ;;
    *) exit 2 ;;
esac
