#!/bin/bash
set -euo pipefail

# BR-SRV — Ansible, пять узлов и проверка ping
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
echo "Устанавливаю ansible sshpass..."
apt install -y ansible sshpass

CHECK='ls -la /etc/ansible'
mkdir -p /etc/ansible
cd /etc/ansible
cat > ansible.cfg <<'EOF'
[defaults]
host_key_checking=False
EOF

# Пароли стенда из инвентаря на с. 46. Доступ к файлу только у root.
umask 077
touch hosts
chmod 600 hosts
cat > hosts <<'EOF'
[all]
hq-rtr ansible_host=192.168.100.1 ansible_user=net_admin ansible_password=P@ssw0rd
hq-srv ansible_host=192.168.100.2 ansible_user=sshuser   ansible_password=P@ssw0rd ansible_port=2027
hq-cli ansible_host=192.168.200.5 ansible_user=sshuser   ansible_password=P@ssw0rd
br-rtr ansible_host=172.16.10.1   ansible_user=net_admin ansible_password=P@ssw0rd
br-fw  ansible_host=172.16.10.2   ansible_user=sshuser   ansible_password=P@ssw0rd

[all:vars]
ansible_python_interpreter=/usr/bin/python3.13
ansible_become_password=P@ssw0rd
EOF

CHECK='cd /etc/ansible && ansible all --list-hosts'
NODES=$(ansible all --list-hosts)
echo "$NODES"
for node in hq-rtr hq-srv hq-cli br-rtr br-fw; do
  grep -Eq "^[[:space:]]*${node}[[:space:]]*$" <<< "$NODES"
done

CHECK='cd /etc/ansible && ansible all -m ping -v'
echo "Проверяю подключение ко всем пяти узлам..."
ansible all -m ping
echo "OK — Ansible на BR-SRV"

# Вручную на BR-SRV — cd /etc/ansible && ansible all -m ping
# Скрин — пять SUCCESS с pong без предупреждений или ошибок.
# Если узел недоступен, проверь его адрес, ssh и маршруты FRR.
# Изменены /etc/ansible/ansible.cfg и /etc/ansible/hosts.
