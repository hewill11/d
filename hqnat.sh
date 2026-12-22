#!/bin/bash
set -euo pipefail

# HQ-RTR — проброс TCP с ens3 на 192.168.100.2
# Задание 8 • Debian 13 • Демо 2027, Build 4, с. 52–54

if [ "$EUID" -ne 0 ]; then
  echo "Запусти от root в /root" >&2
  exit 1
fi
cd /root

CHECK='ip -br a'
trap 'echo "Ошибка в $0, строка $LINENO. Проверьте командой $CHECK" >&2' ERR

CONF=/etc/nftables.conf
DST=192.168.100.2
HTTP='iifname "ens3" tcp dport 8080 dnat to 192.168.100.2:80'
SSH='iifname "ens3" tcp dport 2027 dnat to 192.168.100.2:2027'
HOOK='type nat hook prerouting priority 0; policy accept;'

ip -4 -o addr show dev ens3 | grep -F ' 172.16.1.2/'
CHECK="ip route get $DST"
ip route get "$DST" | grep -F 'dev vlan100'
CHECK='sysctl net.ipv4.ip_forward'
[ "$(sysctl -n net.ipv4.ip_forward)" = 1 ]

CHECK='nft list table ip nat && cat /etc/nftables.conf'
LIVE=$(nft -n list table ip nat)
grep -E '^[[:space:]]*chain postrouting[[:space:]]*\{' <<< "$LIVE"
grep -E '^[[:space:]]*table ip nat[[:space:]]*\{' "$CONF"
grep -E '^[[:space:]]*chain postrouting[[:space:]]*\{' "$CONF"

# Сохраняем postrouting, исключения GRE/IPIP/OSPF и все цепочки фильтра.
TMP=$(mktemp -d /etc/.dnat.XXXXXXXX)
trap 'rm -f "$TMP/conf" "$TMP/live"; rmdir "$TMP"' EXIT
cp -p "$CONF" "$TMP/conf"
touch "$TMP/live"
CHAIN='^[[:space:]]*chain prerouting[[:space:]]*\{'
NAT=$(sed -n '/^[[:space:]]*table ip nat[[:space:]]*{/,/^[[:space:]]*table /p' "$CONF")
if ! grep -Eq "$CHAIN" <<< "$NAT"; then
  sed -i "/^[[:space:]]*table ip nat[[:space:]]*{/a\\    chain prerouting {\\n        $HOOK\\n    }" "$TMP/conf"
fi
if ! grep -Eq "$CHAIN" <<< "$LIVE"; then
  echo "add chain ip nat prerouting { $HOOK }" >> "$TMP/live"
fi

# На диске и в памяти проверяем правила отдельно на случай обрыва.
RANGE='/^[[:space:]]*chain prerouting[[:space:]]*{/,/^[[:space:]]*}/'
saved=$(sed -n "${RANGE}p" <<< "$NAT")
active=$(sed -n "${RANGE}p" <<< "$LIVE")
for rule in "$HTTP" "$SSH"; do
  port=$(awk '{print $5}' <<< "$rule")
  for chain in "$saved" "$active"; do
    if grep -F "tcp dport $port " <<< "$chain" | grep -Fv "$rule"; then
      echo "Уже есть другое правило для TCP $port. Проверьте $CHECK" >&2
      exit 1
    fi
  done
  if ! grep -Fq "$rule" <<< "$saved"; then
    sed -i "/^[[:space:]]*table ip nat[[:space:]]*{/,/^[[:space:]]*table / {
      $RANGE {
        /^[[:space:]]*}/i\\        $rule
      }
    }" "$TMP/conf"
  fi
  if ! grep -Fq "$rule" <<< "$active"; then
    echo "add rule ip nat prerouting $rule" >> "$TMP/live"
  fi
done

# Проверяем полный конфиг, но в работающую таблицу добавляем только недостающее.
CHECK='nft -c -f /etc/nftables.conf && nft list table ip nat'
grep -F "$HTTP" "$TMP/conf"
grep -F "$SSH" "$TMP/conf"
nft -c -f "$TMP/conf"
if [ -s "$TMP/live" ]; then
  nft -c -f "$TMP/live"
  nft -f "$TMP/live"
fi
if ! cmp -s "$TMP/conf" "$CONF"; then
  mv "$TMP/conf" "$CONF"
fi
CHECK='nft list chain ip nat prerouting'
RESULT=$(nft -n list chain ip nat prerouting)
echo "$RESULT"
grep -Fq "$HTTP" <<< "$RESULT"
grep -Fq "$SSH" <<< "$RESULT"
echo "OK — HQ-RTR, проброс TCP 8080 и 2027"

# На ISP — ssh -p 2027 sshuser@172.16.1.2 и http://172.16.1.2:8080/
# Изменены /etc/nftables.conf и цепочка ip nat prerouting.
# Загрузка при старте сети уже задана в /etc/network/interfaces модуля 1.
