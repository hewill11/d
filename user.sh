#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install sudo
if ! id -u sshuser; then
    adduser --disabled-password --comment '' --uid 2027 sshuser
fi
echo 'sshuser:P@ssw0rd' | chpasswd
usermod -aG sudo sshuser
grep -Fxq 'sshuser ALL=(ALL:ALL) NOPASSWD:ALL' /etc/sudoers || echo 'sshuser ALL=(ALL:ALL) NOPASSWD:ALL' >> /etc/sudoers
visudo -c
