#!/bin/bash
set -euo pipefail

# ISP — сервер времени Chrony, stratum 5
# Задание 4 • Debian 13 • Демо 2027, Build 4, с. 43–44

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
# На с. 44 minstratum 5 даёт 6 у ISP при синхронизации.
# Для уровня 5 по с. 43 учитываем прибавление единицы к уровню источника.
sed -i -E '/^[[:space:]]*server[[:space:]]+ntp1\.vniiftri\.ru([[:space:]]|$)/d
  /^[[:space:]]*local[[:space:]]+stratum[[:space:]]+5[[:space:]]*$/d
  /^[[:space:]]*allow[[:space:]]+0\.0\.0\.0\/0[[:space:]]*$/d' "$CONF"
cat >> "$CONF" <<'EOF'
server ntp1.vniiftri.ru iburst prefer minstratum 4
local stratum 5
allow 0.0.0.0/0
EOF

chronyd -p | grep '^server '
CHECK='journalctl -u chrony -n 30 --no-pager'
systemctl enable chrony
systemctl restart chrony
systemctl is-active chrony

CHECK='chronyc sources -v && chronyc tracking'
echo "Жду выбора источника времени..."
for attempt in {1..30}; do
  SOURCES=$(chronyc -N sources)
  if awk '$1=="^*" && $2=="ntp1.vniiftri.ru" {ok=1} END {exit !ok}' <<< "$SOURCES"; then
    break
  fi
  if [ "$attempt" -eq 30 ]; then
    chronyc sources
    echo "Источник ntp1.vniiftri.ru не выбран. Проверьте $CHECK" >&2
    exit 1
  fi
  sleep 2
done
chronyc sources
TRACKING=$(LC_ALL=C chronyc tracking)
echo "$TRACKING"
if ! awk '$1=="Stratum" && $3==5 {ok=1} END {exit !ok}' <<< "$TRACKING"; then
  echo "ISP не достиг stratum 5. Проверьте $CHECK" >&2
  exit 1
fi
echo "OK — ISP, Chrony"

# Вручную на ISP — chronyc sources и chronyc tracking.
# Скрин для отчёта — ^* у ntp1.vniiftri.ru, Stratum 5 в tracking.
# Изменён /etc/chrony/chrony.conf.
