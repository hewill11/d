#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install openvswitch-switch openssh-server
systemctl enable --now openvswitch-switch ssh
ovs-vsctl --may-exist add-br hq-sw
ovs-vsctl --may-exist add-port hq-sw ens4 -- set port ens4 tag=100
ovs-vsctl --may-exist add-port hq-sw vlan100 -- set port vlan100 tag=100 -- set interface vlan100 type=internal
ovs-vsctl --may-exist add-port hq-sw ens5 -- set port ens5 tag=200
ovs-vsctl --may-exist add-port hq-sw vlan200 -- set port vlan200 tag=200 -- set interface vlan200 type=internal
ovs-vsctl --may-exist add-port hq-sw ens6 -- set port ens6 tag=999
ovs-vsctl --may-exist add-port hq-sw vlan999 -- set port vlan999 tag=999 -- set interface vlan999 type=internal

sed -i -E '/^(auto|iface) /{s/\bens4\b/vlan100/g;s/\bens5\b/vlan200/g;s/\bens6\b/vlan999/g;}' /etc/network/interfaces
grep -Fq 'post-up ip link set hq-sw up' /etc/network/interfaces ||
    echo '    post-up ip link set hq-sw up' >> /etc/network/interfaces
ip link set hq-sw up
ip link set ens4 up
ip link set ens5 up
ip link set ens6 up
if ip -o -4 addr show dev ens4 | grep -F ' 192.168.100.1/27 '; then
    ip addr del 192.168.100.1/27 dev ens4
fi
if ip -o -4 addr show dev ens5 | grep -F ' 192.168.200.1/28 '; then
    ip addr del 192.168.200.1/28 dev ens5
fi
if ip -o -4 addr show dev ens6 | grep -F ' 192.168.99.1/29 '; then
    ip addr del 192.168.99.1/29 dev ens6
fi
systemctl restart networking
