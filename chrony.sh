#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install chrony
sed -i -E '/^[[:space:]]*(server|peer|local|allow)[[:space:]]/d; /^[[:space:]]*pool[[:space:]]/s/^/#/' /etc/chrony/chrony.conf
cat >> /etc/chrony/chrony.conf <<'EOF'
server ntp1.vniiftri.ru iburst prefer minstratum 5
local stratum 5
allow 0.0.0.0/0
EOF
systemctl restart chronyd
