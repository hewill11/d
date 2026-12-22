#!/bin/bash
set -euo pipefail

# HQ-CLI — SSH для Ansible, sshuser на порту 22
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
echo "Устанавливаю openssh-server sudo..."
apt install -y openssh-server sudo

CHECK='getent passwd sshuser && passwd -S sshuser'
if ! getent -s files passwd sshuser; then
  useradd -m -s /bin/bash -U sshuser
fi
# У новой учётной записи или после прерванного useradd пароль ещё не задан.
STATUS=$(LC_ALL=C passwd -S sshuser | awk '{print $2}')
case "$STATUS" in
  L|NP) echo 'sshuser:P@ssw0rd' | chpasswd ;;
  P) ;;
  *) echo "Не удалось определить состояние пароля. Проверьте $CHECK" >&2; exit 1 ;;
esac
usermod -aG sudo sshuser
CHECK='id sshuser && sudo -l -U sshuser'
id sshuser
id -nG sshuser | grep -w sudo
sudo -l -U sshuser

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
echo "OK — HQ-CLI, SSH для sshuser"

# Вручную на HQ-CLI — id sshuser и ss -lntp 'sport = :22'.
# После подготовки всех пяти целей запусти br1.sh на BR-SRV.
# Изменены /etc/passwd, /etc/shadow, /etc/group, /etc/gshadow, /home/sshuser.
# SSH использует штатный /etc/ssh/sshd_config без ручных правок.
