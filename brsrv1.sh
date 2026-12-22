#!/bin/bash
set -euo pipefail

# BR-SRV — создание и проверка Samba AD DC, группы hq и политики паролей
# Задание 1 • Debian 13 • Демо 2027, Build 4, с. 38–41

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

# Отличаем конфигурацию, поставленную сейчас apt, от ранее настроенной.
CONF=/etc/samba/smb.conf
HAD_CONF=no
if [ -e "$CONF" ] || [ -L "$CONF" ]; then
  HAD_CONF=yes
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
echo "Устанавливаю samba smbclient winbind libnss-winbind krb5-user net-tools samba-ad-provision ldb-tools bind9-dnsutils..."
apt install -y samba smbclient winbind libnss-winbind krb5-user net-tools samba-ad-provision ldb-tools bind9-dnsutils

PRIVATE=/var/lib/samba/private
SAM=$PRIVATE/sam.ldb
SCHEMA='CN=Schema,CN=Configuration,DC=au-team,DC=irpo'

CHECK='hostname && ip -br a'
if [ "$(hostname)" != "$DC" ] || ! ip -4 -o addr show | grep -F " $IP/"; then
  echo "Для DC нужны $DC и $IP. Проверьте $CHECK" >&2
  exit 1
fi
CHECK="dig @$DNS $DC A"
dig +short "@$DNS" "$DC." A | grep -Fx "$IP"

# Только чистый стенд. Даже при потере sam.ldb не затираем следы домена.
CHECK='ls -la /var/lib/samba/private && testparm -s'
if [ ! -e "$SAM" ]; then
  if [ -L "$SAM" ] || [ -e "$SAM.d" ] || [ -e "$PRIVATE/secrets.ldb" ] ||
     [ -e "$PRIVATE/krb5.conf" ] || [ -d /var/lib/samba/sysvol/au-team.irpo ]; then
    echo "Есть данные AD без sam.ldb. Создание отменено. Проверьте $CHECK" >&2
    exit 1
  fi
  if [ "$HAD_CONF" = yes ] && ! cmp -s "$CONF" /usr/share/samba/smb.conf; then
    echo "Нет sam.ldb, а smb.conf отличается от стандартного. Проверьте testparm -s и diff /usr/share/samba/smb.conf $CONF" >&2
    exit 1
  fi

  CHECK='systemctl status smbd nmbd winbind samba-ad-dc --no-pager'
  systemctl stop smbd nmbd winbind
  systemctl unmask samba-ad-dc
  systemctl stop samba-ad-dc
  rm -f "$CONF"

  CHECK='ls -la /var/lib/samba/private && testparm -s'
  echo "Создаю домен au-team.irpo на BR-SRV..."
  samba-tool domain provision --use-rfc2307 \
    --realm="$REALM" --domain=AU-TEAM --server-role=dc \
    --host-name=br-srv --host-ip="$IP" --dns-backend=SAMBA_INTERNAL \
    --adminpass="$PASS"
fi

# Читаем именно схему этого домена. При ошибке не повторяем provision.
CHECK='samba-tool dbcheck --cross-ncs'
echo "Проверяю базу и схему AD..."
if [ ! -s "$SAM" ] || [ ! -s "$CONF" ] || [ ! -s "$PRIVATE/krb5.conf" ] ||
   ! ldbsearch -H "$SAM" -b "$SCHEMA" '(lDAPDisplayName=user)' lDAPDisplayName |
       grep -ix 'lDAPDisplayName: user'; then
  echo "Неполная база AD, нет конфигурации или схема au-team.irpo не читается. Домен не пересоздаю. Проверьте $CHECK" >&2
  exit 1
fi
CHECK='testparm -s'
if [ "$(testparm -s --parameter-name=realm)" != "$REALM" ] ||
   [ "$(testparm -s --parameter-name='server role')" != 'active directory domain controller' ] ||
   [ "$(testparm -s --parameter-name='netbios name')" != 'BR-SRV' ]; then
  echo "Конфигурация Samba не соответствует роли DC BR-SRV в $REALM. Проверьте $CHECK" >&2
  exit 1
fi
CHECK='samba-tool dbcheck --cross-ncs'
samba-tool domain level show
if ! samba-tool dbcheck --cross-ncs; then
  echo "Проверка базы AD завершилась ошибкой. Домен сохранён. Диагностика — $CHECK" >&2
  exit 1
fi

# Неинтерактивный provision может оставить dns forwarder пустым.
CHECK="testparm -s --parameter-name='dns forwarder'"
FORWARDER=$(testparm -s --parameter-name='dns forwarder')
if [ "$FORWARDER" != "$DNS" ]; then
  sed -i -E '/^[[:space:]]*dns forwarder[[:space:]]*=/Id' "$CONF"
  sed -i "/^\[global\]/a\\	dns forwarder = $DNS" "$CONF"
  [ "$(testparm -s --parameter-name='dns forwarder')" = "$DNS" ]
fi

CHECK='samba-tool domain passwordsettings show'
samba-tool domain passwordsettings set --min-pwd-length=8 \
  --account-lockout-threshold=5 --account-lockout-duration=0 \
  --reset-account-lockout-after=30
samba-tool domain passwordsettings show

CHECK='journalctl -u samba-ad-dc -n 40 --no-pager'
echo "Запускаю контроллер домена..."
cp "$PRIVATE/krb5.conf" /etc/krb5.conf
systemctl disable --now smbd nmbd winbind
systemctl unmask samba-ad-dc
systemctl enable --now samba-ad-dc
if [ "$FORWARDER" != "$DNS" ]; then
  systemctl restart samba-ad-dc
fi
systemctl is-active samba-ad-dc

# Статической A-записи dnsmasq недостаточно для проверки пересылки.
check_dns() {
  local ns=$1
  dig +time=2 +tries=1 +short "@$ns" "$DC." A | grep -Fx "$IP" &&
  dig +time=2 +tries=1 +short "@$ns" _ldap._tcp.au-team.irpo. SRV |
    grep -iE ' 389 br-srv\.au-team\.irpo\.$' &&
  dig +time=2 +tries=1 +short "@$ns" _kerberos._tcp.au-team.irpo. SRV |
    grep -iE ' 88 br-srv\.au-team\.irpo\.$'
}

echo "Жду A и SRV на BR-SRV и через dnsmasq HQ-SRV..."
for ns in "$IP" "$DNS"; do
  for attempt in {1..10}; do
    if check_dns "$ns"; then
      break
    fi
    if [ "$attempt" -eq 10 ]; then
      echo "Не все записи A/LDAP/Kerberos доступны через $ns. Проверьте dig @$ns _ldap._tcp.au-team.irpo SRV и dnsmasq на HQ-SRV (с. 36)" >&2
      exit 1
    fi
    sleep 2
  done
done

CHECK='samba-tool group list'
GROUP_LIST=$(samba-tool group list)
if ! grep -Fxiq hq <<< "$GROUP_LIST"; then
  samba-tool group add hq
fi
CHECK='samba-tool user list && samba-tool group listmembers hq'
USERS=$(samba-tool user list)
MEMBERS=$(samba-tool group listmembers hq)
echo "Проверяю hquser1–hquser5 и добавляю недостающих..."
for user in hquser{1..5}; do
  if ! grep -Fxiq "$user" <<< "$USERS"; then
    samba-tool user create "$user" "$PASS"
  fi
  if ! grep -Fxiq "$user" <<< "$MEMBERS"; then
    samba-tool group addmembers hq "$user"
  fi
done
MEMBERS=$(samba-tool group listmembers hq)
for user in hquser{1..5}; do
  grep -Fxi "$user" <<< "$MEMBERS"
done
systemctl is-active samba-ad-dc
echo "OK — BR-SRV, домен au-team.irpo и группа hq"

# Дальше на HQ-CLI запусти hqcli3.sh. DHCP и /etc/hosts не меняй.
# Проверка на BR-SRV — samba-tool group listmembers hq
# samba-tool domain passwordsettings show
# dig @192.168.100.2 _ldap._tcp.au-team.irpo SRV
# Изменены /etc/samba/smb.conf, /etc/krb5.conf, /var/lib/samba/ и службы Samba.
