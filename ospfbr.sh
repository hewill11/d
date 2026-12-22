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
int ens4
ip ospf message-digest-key 1 md5 P@ssw0rd
exit
router ospf
router-id 2.2.2.2
area 0 authentication message-digest
network 10.10.10.0/30 area 0
network 172.16.10.0/30 area 0
exit
exit
wr
exit
EOF
