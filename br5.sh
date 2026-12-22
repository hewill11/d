#!/bin/bash
set -euo pipefail

# BR-RTR — SSH для Ansible, net_admin на порту 22
# Задание 5 • Debian 13 • Демо 2027, Build 4, с. 45–47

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
echo "Устанавливаю openssh-server..."
apt install -y openssh-server

# net_admin уже настроен в модуле 1. Его пароль и права сохраняем.
CHECK='getent passwd net_admin'
id net_admin

CHECK='journalctl -u ssh -n 30 --no-pager'
systemctl enable --now ssh
sshd -t
systemctl is-active ssh
CHECK="sshd -T | grep -E '^(port|passwordauthentication|allowusers) '"
SETTINGS=$(sshd -T)
grep -Fx 'port 22' <<< "$SETTINGS"
grep -Fx 'passwordauthentication yes' <<< "$SETTINGS"
CHECK='ss -lntp'
ss -H -lntp 'sport = :22' | grep -F sshd
CHECK='ls -l /usr/bin/python3.13'
test -x /usr/bin/python3.13
echo "OK — BR-RTR, SSH для net_admin"

# Вручную на BR-RTR — id net_admin и ss -lntp 'sport = :22'.
# После подготовки всех пяти целей запусти br1.sh на BR-SRV.
# Установлен openssh-server, включена служба ssh. Учётные записи сохранены.
# SSH использует штатный /etc/ssh/sshd_config без ручных правок.
