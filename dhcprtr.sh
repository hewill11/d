#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install isc-dhcp-server
cat > /etc/default/isc-dhcp-server <<'EOF'
INTERFACESv4="vlan200"
INTERFACESv6=""
EOF
cat > /etc/dhcp/dhcpd.conf <<'EOF'
option domain-name "au-team.irpo";
option domain-name-servers 192.168.100.2;
default-lease-time 600;
max-lease-time 7200;
ddns-update-style none;
authoritative;

subnet 192.168.200.0 netmask 255.255.255.240 {
    range 192.168.200.2 192.168.200.14;
    option routers 192.168.200.1;
}

host hq-cli {
    option dhcp-client-identifier "hq-cli";
    fixed-address 192.168.200.5;
}
EOF
dhcpd -t -cf /etc/dhcp/dhcpd.conf
systemctl restart isc-dhcp-server
