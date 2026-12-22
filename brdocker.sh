#!/bin/bash
set -euo pipefail

# BR-SRV — testapp и MariaDB из выданных материалов
# Задание 6 • Debian 13 • Демо 2027, Build 4, с. 47–49

if [ "$EUID" -ne 0 ]; then
  echo "Запусти от root в /root" >&2
  exit 1
fi
cd /root
export DEBIAN_FRONTEND=noninteractive

CHECK='ls -la /root/Additional'
trap 'echo "Ошибка в $0, строка $LINENO. Проверьте командой $CHECK" >&2' ERR

SRC=/root/Additional
APP=/root/testapp
for file in "$SRC/compose.yaml" "$SRC/docker/site_latest.tar" "$SRC/docker/mariadb_latest.tar"; do
  if [ ! -s "$file" ]; then
    echo "Нет файла или он пуст — $file. Проверьте ls -l /root/Additional /root/Additional/docker" >&2
    exit 1
  fi
done

CHECK='dpkg --audit'
echo "Обновляю список пакетов..."
apt update
echo "Устанавливаю docker.io docker-compose..."
apt install -y docker.io docker-compose

CHECK='journalctl -u docker -n 40 --no-pager'
systemctl enable --now docker
systemctl is-active docker
docker compose version

CHECK='docker images'
echo "Загружаю образ сайта из site_latest.tar..."
docker image load -i "$SRC/docker/site_latest.tar"
echo "Загружаю MariaDB из mariadb_latest.tar..."
docker image load -i "$SRC/docker/mariadb_latest.tar"
docker images

mkdir -p "$APP"
cd "$APP"
cp "$SRC/compose.yaml" "$APP/compose.yaml"
CHECK='cd /root/testapp && docker compose -f compose.yaml config --images'
docker compose -f compose.yaml config -q
docker compose -f compose.yaml config --images

CHECK='cd /root/testapp && docker compose -f compose.yaml logs --tail 40'
echo "Запускаю контейнеры из выданного compose.yaml..."
docker compose -f compose.yaml up -d --pull never
echo "Жду ответа testapp на порту 8080..."
for attempt in {1..30}; do
  if wget -nv --timeout=3 --tries=1 -O /dev/null http://172.16.20.2:8080/; then
    break
  fi
  if [ "$attempt" -eq 30 ]; then
    echo "testapp не отвечает на 8080. Проверьте $CHECK" >&2
    exit 1
  fi
  sleep 2
done
docker ps
RUNNING=$(docker compose -f compose.yaml ps --services --status running)
grep -Fx testapp <<< "$RUNNING"
grep -Fx db <<< "$RUNNING"
echo "OK — BR-SRV, контейнеры запущены и HTTP отвечает"

# До запуска распакуй Additional.iso через Xarchiver в /root.
# На BR-SRV — docker images и docker ps. На HQ-CLI — http://172.16.20.2:8080/
# Создан /root/testapp/compose.yaml, загружены образы и запущен проект testapp.
# Существующие тома не удаляются.
