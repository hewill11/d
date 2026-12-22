#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

modprobe ip_gre
if nmcli connection show gre; then
    nmcli connection modify gre connection.interface-name tun1 ip-tunnel.mode gre ip-tunnel.local 172.16.1.2 ip-tunnel.remote 172.16.2.2 ip-tunnel.parent ens3 ipv4.method manual ipv4.addresses 10.10.10.1/30 connection.autoconnect yes
else
    nmcli connection add type ip-tunnel ifname tun1 con-name gre mode gre local 172.16.1.2 remote 172.16.2.2 ip-tunnel.parent ens3 ipv4.method manual ipv4.addresses 10.10.10.1/30 autoconnect yes
fi
grep -Fq 'post-up ip link set gre0 up' /etc/network/interfaces ||
    echo '    post-up ip link set gre0 up' >> /etc/network/interfaces
nmcli connection modify gre ip-tunnel.ttl 64
nmcli connection up gre
systemctl restart networking
