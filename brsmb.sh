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
packages=(krb5-user bind9-dnsutils samba smbclient winbind libnss-winbind net-tools samba-ad-provision samba-ad-dc)
if ! dpkg-query -W -f='${Status}\n' "${packages[@]}" >"$tmp/packages" ||
        grep -vx 'install ok installed' "$tmp/packages"; then
    apt-get update -qq
    apt-get -o DPkg::Lock::Timeout=90 -o Dpkg::Options::=--force-confold -y install "${packages[@]}"
fi

# --repair применяется только к незавершённой базе учебного домена.
case "$*" in ''|--repair) ;; *) fail 'Запуск: bash brsmb.sh [--repair]' ;; esac
stage 'проверка домена и схемы Active Directory'
base=/var/lib/samba
conf=/etc/samba/smb.conf
sam=$base/private/sam.ldb
probe() {
    samba-tool domain passwordsettings show >"$tmp/probe" 2>&1 || return 1
    samba-tool user show Administrator --attributes=objectSid >>"$tmp/probe" 2>&1 || return 1
    grep -Eiq '^dn: .+,DC=au-team,DC=irpo[[:space:]]*$' "$tmp/probe" &&
        grep -Eiq '^objectSid: S-1-5-21-[0-9-]+-500[[:space:]]*$' "$tmp/probe"
}
new=0
broken=0
if [[ -f $sam ]]; then
    if ! probe; then
        cat "$tmp/probe"
        grep -Fiq 'No such Base DN: CN=Schema,CN=Configuration,DC=au-team,DC=irpo' "$tmp/probe" ||
            fail 'База не прошла проверку. Причина отличается от отсутствующей схемы. Данные не менялись.'
        [[ ${1:-} == --repair ]] ||
            fail 'Схема отсутствует. Только на новом учебном стенде запусти bash brsmb.sh --repair'
        new=1
        broken=1
    fi
elif [[ -e $base/private/sam.ldb.d || -e $base/sysvol/au-team.irpo || -e $base/private/secrets.ldb ]]; then
    fail 'Есть файлы старого контроллера без sam.ldb. Проверь каталог /var/lib/samba перед созданием нового домена.'
else
    new=1
fi

if (( new )); then
    stage 'подготовка контроллера'
    ip -o -4 addr show | grep -F ' 172.16.20.2/' ||
        fail 'Нет адреса BR-SRV 172.16.20.2. Проверь ens3.'
    systemctl stop samba-ad-dc smbd nmbd winbind
    if (( broken )); then
        stage 'сохранение неполной базы'
        saved=$(mktemp -d /var/lib/brsmb-incomplete.XXXXXX)
        mv "$base" "$saved/state"
        if [[ -f $conf ]]; then mv "$conf" "$saved/smb.conf"; fi
    fi
    install -d -m 0755 "$base" /etc/samba
    install -d -m 0700 "$base/private"
    # На чистом стенде штатный smb.conf заменяется конфигурацией AD DC.
    if [[ -f $conf ]]; then mv "$conf" "$tmp/smb.orig"; fi
    stage 'создание домена au-team.irpo'
    if ! samba-tool domain provision --use-rfc2307 --realm=AU-TEAM.IRPO --domain=AU-TEAM \
        --server-role=dc --dns-backend=SAMBA_INTERNAL --host-ip=172.16.20.2 --adminpass="$pw"; then
        if [[ -f $tmp/smb.orig && ! -e $conf ]]; then mv "$tmp/smb.orig" "$conf"; fi
        fail 'Samba не завершила создание домена. См. ошибку выше.'
    fi
    probe || { cat "$tmp/probe"; fail 'После создания не читается домен или SID администратора.'; }
fi

stage 'конфигурация Samba AD DC'
sed -i -E '/^[[:space:]]*dns forwarder[[:space:]]*=/d; /^\[global\]/a\    dns forwarder = 192.168.100.2' "$conf"
testparm -s "$conf"
install -m 0644 "$base/private/krb5.conf" /etc/krb5.conf
systemctl disable --now smbd nmbd winbind
systemctl unmask samba-ad-dc
systemctl enable samba-ad-dc

stage 'политика паролей'
samba-tool domain passwordsettings set --min-pwd-length=8 --account-lockout-threshold=5 \
    --account-lockout-duration=0 --reset-account-lockout-after=30
samba-tool domain passwordsettings show

stage 'группа hq и пользователи'
if ! samba-tool group show hq; then samba-tool group add hq; fi
members=$(samba-tool group listmembers hq)
for u in hquser{1..5}; do
    if ! samba-tool user show "$u"; then samba-tool user create "$u" "$pw"; fi
    if ! grep -Fxiq "$u" <<<"$members"; then samba-tool group addmembers hq "$u"; fi
done
members=$(samba-tool group listmembers hq)
for u in hquser{1..5}; do
    grep -Fxiq "$u" <<<"$members" || fail "$u отсутствует в группе hq."
done

stage 'запуск samba-ad-dc и проверка DNS'
systemctl restart samba-ad-dc || { journalctl -u samba-ad-dc -n 12 --no-pager; exit 1; }
for ((i=0;i<20;i++)); do
    if dig +short +tries=1 +time=1 @127.0.0.1 _ldap._tcp.au-team.irpo SRV |
            grep -Fi '389 br-srv.au-team.irpo.'; then
        systemctl is-active --quiet samba-ad-dc
        exit 0
    fi
    sleep 1
done
journalctl -u samba-ad-dc -n 10 --no-pager
fail 'Нет SRV-записи _ldap._tcp.au-team.irpo на BR-SRV.'
