#!/bin/bash
set -euo pipefail

# BR-SRV — синхронизация времени с ISP через 172.16.2.1
# Задание 4 • Debian 13 • Демо 2027, Build 4, с. 43–45

if [ "$EUID" -ne 0 ]; then
  echo "Запусти от root в /root" >&2
  exit 1
fi
cd /root
export DEBIAN_FRONTEND=noninteractive

CHECK='dpkg --audit'
trap 'echo "Ошибка в $0, строка $LINENO. Проверьте командой $CHECK" >&2' ERR

echo "Обновляю список пакетов..."
apt update
echo "Устанавливаю chrony..."
apt install -y chrony

CONF=/etc/chrony/chrony.conf
CHECK='chronyd -p'
sed -i -E 's/^([[:space:]]*pool[[:space:]]+)/#\1/' "$CONF"
sed -i -E '/^[[:space:]]*server[[:space:]]+172\.16\.2\.1([[:space:]]|$)/d' "$CONF"
echo 'server 172.16.2.1 iburst' >> "$CONF"

chronyd -p | grep '^server '
CHECK='journalctl -u chrony -n 30 --no-pager'
systemctl enable chrony
systemctl restart chrony
systemctl is-active chrony

CHECK='chronyc sources -v && chronyc tracking'
echo "Жду выбора источника времени..."
for attempt in {1..30}; do
  SOURCES=$(chronyc -n sources)
  if awk '$1=="^*" && $2=="172.16.2.1" {ok=1} END {exit !ok}' <<< "$SOURCES"; then
    break
  fi
  if [ "$attempt" -eq 30 ]; then
    chronyc sources
    echo "Источник 172.16.2.1 не выбран. Проверьте $CHECK" >&2
    exit 1
  fi
  sleep 2
done
chronyc sources
echo "$SOURCES"
echo "OK — BR-SRV, Chrony"

# Вручную на BR-SRV — chronyc sources и chronyc tracking.
# Скрин для отчёта — ^* у 172.16.2.1.
# Изменён /etc/chrony/chrony.conf.
