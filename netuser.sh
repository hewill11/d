#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install sudo
if ! id -u net_admin; then
    adduser --disabled-password --comment '' net_admin
fi
echo 'net_admin:P@ssw0rd' | chpasswd
usermod -aG sudo net_admin
grep -Fxq 'net_admin ALL=(ALL:ALL) NOPASSWD:ALL' /etc/sudoers || echo 'net_admin ALL=(ALL:ALL) NOPASSWD:ALL' >> /etc/sudoers
visudo -c
