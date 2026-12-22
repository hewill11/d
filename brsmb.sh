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
apt-get -y -o Dpkg::Options::=--force-confold install samba smbclient winbind libnss-winbind krb5-user net-tools samba-ad-provision samba-ad-dc

if [[ ! -e /var/lib/samba/private/sam.ldb ]]; then
    systemctl stop smbd nmbd winbind samba-ad-dc
    rm -f /etc/samba/smb.conf
    samba-tool domain provision --use-rfc2307 --realm=AU-TEAM.IRPO --domain=AU-TEAM \
        --server-role=dc --dns-backend=SAMBA_INTERNAL --adminpass='P@ssw0rd'
    sed -i -E '/^[[:space:]]*dns forwarder[[:space:]]*=/d; /^\[global\]/a\    dns forwarder = 192.168.100.2' /etc/samba/smb.conf
fi
samba-tool domain passwordsettings set --min-pwd-length=8 --account-lockout-threshold=5 \
    --account-lockout-duration=0 --reset-account-lockout-after=30
systemctl start smbd nmbd winbind || systemctl start samba-ad-dc
systemctl enable --now samba-ad-dc
install -m 0644 /var/lib/samba/private/krb5.conf /etc/krb5.conf

if ! samba-tool group show hq; then
    samba-tool group add hq
fi
members=$(samba-tool group listmembers hq)
for u in hquser{1..5}; do
    if ! samba-tool user show "$u"; then
        samba-tool user create "$u" 'P@ssw0rd'
    fi
    grep -Fxiq "$u" <<< "$members" || samba-tool group addmembers hq "$u"
done
