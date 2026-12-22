#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install frr
sed -i 's/^ospfd=.*/ospfd=yes/' /etc/frr/daemons
systemctl enable frr
systemctl restart frr
vtysh <<'EOF'
conf t
int gre0
ip ospf message-digest-key 1 md5 P@ssw0rd
exit
router ospf
router-id 1.1.1.1
area 0 authentication message-digest
network 10.10.10.0/30 area 0
network 192.168.100.0/27 area 0
network 192.168.200.0/28 area 0
network 192.168.99.0/29 area 0
exit
exit
wr
exit
EOF
