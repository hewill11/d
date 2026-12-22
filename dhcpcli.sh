#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install isc-dhcp-client
old=$(nmcli -t -f UUID,TYPE,DEVICE connection show --active | awk -F: '$2=="802-3-ethernet" && $3=="ens3"{print $1;exit}')
cat > /etc/network/interfaces <<'EOF'
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto ens3
iface ens3 inet dhcp
EOF
sed -i -E '/^[[:space:]]*send[[:space:]]+dhcp-client-identifier/d' /etc/dhcp/dhclient.conf
echo 'send dhcp-client-identifier "hq-cli";' >> /etc/dhcp/dhclient.conf
if ip -o -4 addr show dev ens3 | grep -F ' 192.168.200.2/28 '; then
    ip addr del 192.168.200.2/28 dev ens3
fi
if [[ -n $old ]]; then
    nmcli connection delete uuid "$old"
fi
systemctl restart networking
