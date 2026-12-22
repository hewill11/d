#!/bin/bash
set -euo pipefail

# HQ-CLI — ввод в au-team.irpo, домашние каталоги, вход и sudo
# Задание 1 • Debian 13 • Демо 2027, Build 4, с. 41–43

if [ "$EUID" -ne 0 ]; then
  echo "Запусти от root в /root" >&2
  exit 1
fi
cd /root
export DEBIAN_FRONTEND=noninteractive

CHECK='dpkg --audit'
trap 'echo "Ошибка в $0, строка $LINENO. Проверьте командой $CHECK" >&2' ERR

DNS=192.168.100.2
DC=br-srv.au-team.irpo
IP=172.16.20.2
REALM=AU-TEAM.IRPO
PASS='P@ssw0rd'

if [ "$(awk '$1=="nameserver" {print $2; exit}' /etc/resolv.conf)" != "$DNS" ]; then
  echo "Первым DNS нужен $DNS (с. 36). Проверьте cat /etc/resolv.conf" >&2
  exit 1
fi

CHECK='debconf-show krb5-config'
debconf-set-selections <<EOF
krb5-config krb5-config/default_realm string $REALM
krb5-config krb5-config/kerberos_servers string $DC
krb5-config krb5-config/admin_server string $DC
EOF

CHECK='dpkg --audit'
echo "Обновляю список пакетов..."
apt update
echo "Устанавливаю realmd sssd sssd-tools libnss-sss libpam-sss adcli packagekit krb5-user samba-common sudo bind9-dnsutils..."
apt install -y realmd sssd sssd-tools libnss-sss libpam-sss adcli packagekit krb5-user samba-common sudo bind9-dnsutils

# Статической A-записи dnsmasq недостаточно для проверки пересылки.
check_dns() {
  local ns=$1
  dig +time=2 +tries=1 +short "@$ns" "$DC." A | grep -Fx "$IP" &&
  dig +time=2 +tries=1 +short "@$ns" _ldap._tcp.au-team.irpo. SRV |
    grep -iE ' 389 br-srv\.au-team\.irpo\.$' &&
  dig +time=2 +tries=1 +short "@$ns" _kerberos._tcp.au-team.irpo. SRV |
    grep -iE ' 88 br-srv\.au-team\.irpo\.$'
}

CHECK="dig @$DNS _ldap._tcp.au-team.irpo SRV"
echo "Проверяю пересылку доменных запросов через HQ-SRV..."
if ! check_dns "$DNS"; then
  echo "Нет ожидаемой A или SRV через HQ-SRV. Проверьте $CHECK и пересылку dnsmasq, с. 36" >&2
  exit 1
fi

DOMAIN=au-team.irpo
USER_AD=hquser1@au-team.irpo
CHECK='realm list && journalctl -u realmd -n 30 --no-pager'
JOINED=$(realm list --name-only)
if [ -z "$JOINED" ]; then
  if [ -s /etc/krb5.keytab ]; then
    echo "Есть keytab, но realm не видит членства. Проверьте klist -k и adcli testjoin -D $DOMAIN" >&2
    exit 1
  fi
  echo "Присоединяю HQ-CLI к $DOMAIN..."
  printf '%s\n' "$PASS" | realm join -U administrator "$DOMAIN"
elif ! grep -Fxiq "$DOMAIN" <<< "$JOINED"; then
  echo "HQ-CLI уже состоит в другом домене. Проверьте realm list" >&2
  exit 1
fi

CHECK="adcli testjoin -D $DOMAIN --verbose"
echo "Проверяю доверие HQ-CLI к домену..."
adcli testjoin -D "$DOMAIN"
CHECK='grep pam_mkhomedir /etc/pam.d/common-session'
pam-auth-update --enable mkhomedir
grep -E '^[^#].*pam_mkhomedir\.so' /etc/pam.d/common-session
CHECK='realm list && systemctl status sssd --no-pager'
realm permit --all
systemctl enable --now sssd
systemctl is-active sssd
realm list

CHECK='visudo -c'
RULE=/etc/sudoers.d/hq-users
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
cat > "$TMP" <<'EOF'
%hq@au-team.irpo ALL=(ALL) /usr/bin/cat, /usr/bin/grep, /usr/bin/id
EOF
visudo -cf "$TMP"
install -o root -g root -m 0440 "$TMP" "$RULE"
visudo -c

CHECK="id $USER_AD && journalctl -u sssd -n 30 --no-pager"
echo "Проверяю сеанс hquser1, домашний каталог и права..."
id "$USER_AD"
su - "$USER_AD" -c "id && pwd && test -d \"\$HOME\" && test \"\$PWD\" = \"\$HOME\""
CHECK="sudo -l -U $USER_AD"
sudo -l -U "$USER_AD"
for cmd in cat grep id; do
  sudo -l -U "$USER_AD" "/usr/bin/$cmd"
done
if sudo -l -U "$USER_AD" /usr/bin/whoami; then
  echo "Лишние права на whoami. Проверьте $CHECK" >&2
  exit 1
fi
echo "OK — HQ-CLI в домене. Проверьте sudo с паролем по allguide2.txt"

# Вручную на HQ-CLI — su - hquser1@au-team.irpo
# sudo id, sudo cat /etc/hostname, sudo grep root /etc/passwd
# sudo whoami должен получить отказ. Завершить сеанс командой exit.
# Изменены /etc/krb5.conf, /etc/krb5.keytab, /etc/sssd/sssd.conf,
# /etc/nsswitch.conf, /etc/pam.d/common-*, /etc/sudoers.d/hq-users, /home/.
