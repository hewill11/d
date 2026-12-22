#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install openssh-server
cat > /etc/ssh_banner <<'EOF'
**************************
*                        *
* Authorized access only *
*                        *
**************************
EOF
cat > /etc/ssh/sshd_config.d/00-skm.conf <<'EOF'
Port 2027
AllowUsers sshuser
MaxAuthTries 2
Banner /etc/ssh_banner
EOF
sshd -t
systemctl restart ssh
