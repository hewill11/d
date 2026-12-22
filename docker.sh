#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

cd /root/Additional
test -s docker/site_latest.tar
test -s docker/mariadb_latest.tar
test -s compose.yaml
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install docker.io docker-compose
systemctl enable --now docker
docker image load -i docker/site_latest.tar
docker image load -i docker/mariadb_latest.tar
mkdir -p /root/testapp
install -m 0600 compose.yaml /root/testapp/compose.yaml
cd /root/testapp
docker compose up -d --pull never --no-build
