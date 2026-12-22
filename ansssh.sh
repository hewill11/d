#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install openssh-server sudo
if ! id -u sshuser; then
    adduser --disabled-password --comment '' sshuser
fi
echo 'sshuser:P@ssw0rd' | chpasswd
usermod -aG sudo sshuser
systemctl enable --now ssh
