#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

debconf-set-selections <<'EOF'
krb5-config krb5-config/default_realm string AU-TEAM.IRPO
krb5-config krb5-config/kerberos_servers string br-srv.au-team.irpo
krb5-config krb5-config/admin_server string br-srv.au-team.irpo
EOF
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install realmd sssd sssd-tools libnss-sss libpam-sss adcli packagekit krb5-user samba-common sudo

if ! realm list --name-only | grep -Fxi 'au-team.irpo'; then
    printf '%s\n' 'P@ssw0rd' | setsid --wait realm join -U administrator au-team.irpo
fi
pam-auth-update --enable mkhomedir
realm permit --all
echo '%hq@au-team.irpo ALL=(ALL) /usr/bin/cat, /usr/bin/grep, /usr/bin/id' > /etc/sudoers.d/hq-users
chmod 0440 /etc/sudoers.d/hq-users
visudo -c
