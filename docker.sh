#!/bin/bash
set -euo pipefail

# Назначение: Развёртывание стека testapp + db (MariaDB) в Docker на BR-SRV
# Билет / задание: Задание 6 — веб-приложение в docker на BR-SRV
# ОС: Debian 13
# Основано на: методичка + скрин docker-compose.yaml

if [ "$EUID" -ne 0 ]; then
  echo "Запусти от root"
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# Единый пароль БД (как на скрине — Passw0rd; для P@ssw0rd поменять только здесь)
DB_PASS="Passw0rd"

IMG_DIR="/root/Additional/docker"
APP_DIR="/root/testapp"

apt install -y docker.io docker-compose

# Загрузка образов из tar (папка Additional уже должна быть в /root)
[ -f "${IMG_DIR}/site_latest.tar" ]    || { echo "Нет ${IMG_DIR}/site_latest.tar"; exit 1; }
[ -f "${IMG_DIR}/mariadb_latest.tar" ] || { echo "Нет ${IMG_DIR}/mariadb_latest.tar"; exit 1; }
docker image load -i "${IMG_DIR}/site_latest.tar"
docker image load -i "${IMG_DIR}/mariadb_latest.tar"

mkdir -p "${APP_DIR}"

cat > "${APP_DIR}/docker-compose.yaml" <<EOF
version: '3.8'

services:
  testapp:
    image: site:latest
    container_name: testapp
    restart: always
    depends_on:
      - db
    ports:
      - "8080:8000"
    environment:
      DB_TYPE: maria
      DB_HOST: db
      DB_NAME: testdb
      DB_PORT: "3306"
      DB_USER: test
      DB_PASS: ${DB_PASS}

  db:
    image: mariadb:10.11
    container_name: db
    restart: always
    environment:
      MARIADB_DATABASE: testdb
      MARIADB_USER: test
      MARIADB_PASSWORD: ${DB_PASS}
      MARIADB_ROOT_PASSWORD: ${DB_PASS}
    volumes:
      - db_data:/var/lib/mysql

volumes:
  db_data:
EOF

cd "${APP_DIR}"
docker-compose -f docker-compose.yaml up -d

echo "OK"
