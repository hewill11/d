#!/bin/bash
# Модуль 2, задание 1. Debian 13, учебный стенд au-team.irpo.
# BUILD: SAMBA-M2-R2
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
pw='P@ssw0rd'
step='подготовка'
tmp=$(mktemp -d)
exec 3>&2 </dev/null >"$tmp/log" 2>&1
finish() {
    local rc=$1
    set +e
    if (( rc )); then
        printf '%s — %s (код %d)\n' "${0##*/}" "$step" "$rc" >&3
        tail -n 16 "$tmp/log" | sed 's/P@ssw0rd/***/g' >&3
        if [[ -n ${saved:-} ]]; then printf 'Отложенные файлы: %s\n' "$saved" >&3; fi
    fi
    rm -rf -- "$tmp"
    exit "$rc"
}
trap 'finish "$?"' EXIT
stage() { step=$1; : > "$tmp/log"; }
fail() { echo "$1" >&2; exit 1; }
exec 9>/run/lock/au-team-samba.lock
flock -n 9 || fail 'Другой экземпляр уже работает.'

stage 'DNS и установка пакетов'
if [[ $(awk '$1=="nameserver"{print $2; exit}' /etc/resolv.conf) != 192.168.100.2 ]]; then
    echo 'nameserver 192.168.100.2' > /etc/resolv.conf
fi
debconf-set-selections <<'EOF'
krb5-config krb5-config/default_realm string AU-TEAM.IRPO
krb5-config krb5-config/kerberos_servers string br-srv.au-team.irpo
krb5-config krb5-config/admin_server string br-srv.au-team.irpo
EOF
packages=(krb5-user bind9-dnsutils realmd sssd sssd-ad sssd-tools libnss-sss libpam-sss adcli packagekit samba-common samba-common-bin sudo)
if ! dpkg-query -W -f='${Status}\n' "${packages[@]}" >"$tmp/packages" ||
        grep -vx 'install ok installed' "$tmp/packages"; then
    apt-get update -qq
    apt-get -o DPkg::Lock::Timeout=90 -o Dpkg::Options::=--force-confold -y install "${packages[@]}"
fi

stage 'поиск BR-SRV через DNS на HQ-SRV'
dnsok() {
    dig +short +time=2 +tries=1 br-srv.au-team.irpo A | grep -Fx '172.16.20.2' &&
    dig +short +time=2 +tries=1 _ldap._tcp.au-team.irpo SRV | grep -Fi '389 br-srv.au-team.irpo.' &&
    dig +short +time=2 +tries=1 _kerberos._tcp.au-team.irpo SRV | grep -Fi '88 br-srv.au-team.irpo.'
}
for ((i=0;i<8;i++)); do
    if dnsok; then break; fi
    sleep 2
done
if (( i == 8 )); then
    dig +short +time=2 +tries=1 @172.16.20.2 _ldap._tcp.au-team.irpo SRV || true
    fail 'Проверь samba-ad-dc на BR-SRV, DNS 192.168.100.2 и пересылку au-team.irpo на 172.16.20.2.'
fi

stage 'проверка членства HQ-CLI в домене'
domains=$(realm list --name-only)
joined=0
if grep -Fxiq 'au-team.irpo' <<<"$domains"; then joined=1; fi
if (( ! joined )) || ! adcli testjoin -D au-team.irpo; then
    stage 'Kerberos, пароль Administrator и время на обеих ВМ'
    export KRB5CCNAME="FILE:$tmp/ticket"
    export KRB5_CCACHE="$KRB5CCNAME"
    printf '%s\n' "$pw" | setsid --wait kinit Administrator@AU-TEAM.IRPO
    stage 'присоединение HQ-CLI к au-team.irpo'
    if (( joined )); then
        adcli join au-team.irpo --login-ccache="$KRB5CCNAME" --domain-controller=br-srv.au-team.irpo
    else
        realm join --verbose --client-software=sssd --membership-software=adcli au-team.irpo
    fi
    unset KRB5CCNAME KRB5_CCACHE
fi
stage 'проверка учётной записи компьютера'
adcli testjoin -D au-team.irpo
realm list --name-only | grep -Fix 'au-team.irpo'
stage 'SSSD и создание домашних каталогов'
pam-auth-update --enable mkhomedir
realm permit --all -R au-team.irpo
systemctl enable sssd
systemctl restart sssd
sss_cache -E || systemctl restart sssd

stage 'проверка пользователя и группы через SSSD'
for ((i=0;i<20;i++)); do
    if id -nG hquser1@au-team.irpo | tr ' ' '\n' | grep -Fxi 'hq@au-team.irpo'; then break; fi
    sleep 2
done
if (( i == 20 )); then
    journalctl -u sssd -n 10 --no-pager
    fail 'SSSD не видит hquser1@au-team.irpo в группе hq@au-team.irpo.'
fi
stage 'права sudo группы hq'
echo '%hq@au-team.irpo ALL=(ALL) /usr/bin/cat, /usr/bin/grep, /usr/bin/id' >"$tmp/hq-users"
chmod 0440 "$tmp/hq-users"
visudo -cf "$tmp/hq-users"
install -m 0440 "$tmp/hq-users" /etc/sudoers.d/hq-users
visudo -c
for cmd in cat grep id; do sudo -n -l -U hquser1@au-team.irpo "/usr/bin/$cmd"; done
if sudo -n -l -U hquser1@au-team.irpo /usr/bin/whoami; then
    fail 'У hquser1 есть лишние права sudo. Проверь другие правила в /etc/sudoers и /etc/sudoers.d.'
fi
