#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR
fail() { printf 'ansible.sh — %s\n' "$1" >&3; exit 1; }

# BR-SRV. MAC интерфейса ens3 на HQ-CLI в этом стенде.
mac=${HQ_CLI_MAC:-50:76:32:00:06:00}
[[ $mac =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ ]] || fail 'Проверь MAC HQ-CLI.'

if ! command -v ansible || ! command -v sshpass || ! command -v ssh; then
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
    apt-get update -qq
    apt-get -y -o Dpkg::Options::=--force-confold install ansible sshpass openssh-client
fi

# Таблица соседей VLAN 200 доступна именно на HQ-RTR.
neighbors=$(SSHPASS='P@ssw0rd' sshpass -e ssh -o StrictHostKeyChecking=accept-new \
    -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 net_admin@192.168.100.1 'sh -s' <<'REMOTE'
for ip in 192.168.200.5 192.168.200.4 192.168.200.3; do
    if ping -4 -n -I vlan200 -c 1 -W 2 "$ip" >/dev/null 2>&1; then
        ip -4 neigh show to "$ip" dev vlan200
    fi
done
REMOTE
) || fail 'Нет доступа по SSH к HQ-RTR (192.168.100.1).'

# Если у клиента два адреса, приоритет у .5 из задания.
client=$(awk -v mac="$mac" '
    $1 ~ /^192\.168\.200\.[345]$/ {
        for (i=2; i<NF; i++)
            if ($i=="lladdr" && tolower($(i+1))==tolower(mac)) {print $1; exit}
    }' <<< "$neighbors")
[[ -n $client ]] || fail "HQ-CLI ($mac) не найден на .3, .4 или .5. Проверь ens3 и vlan200."

mkdir -p /etc/ansible
umask 077
tmp=$(mktemp -d /etc/ansible/.hq-XXXXXXXX)
cleanup() {
    rm -f -- "$tmp/hosts" "$tmp/ansible.cfg"
    rmdir -- "$tmp"
}
trap cleanup EXIT
cat > "$tmp/ansible.cfg" <<'EOF'
[defaults]
host_key_checking = False
EOF
cat > "$tmp/hosts" <<EOF
[all]
hq-rtr ansible_host=192.168.100.1 ansible_user=net_admin ansible_password=P@ssw0rd
hq-srv ansible_host=192.168.100.2 ansible_user=sshuser ansible_password=P@ssw0rd ansible_port=2027
hq-cli ansible_host=${client} ansible_user=sshuser ansible_password=P@ssw0rd
br-rtr ansible_host=172.16.10.1 ansible_user=net_admin ansible_password=P@ssw0rd
br-fw ansible_host=172.16.10.2 ansible_user=sshuser ansible_password=P@ssw0rd

[all:vars]
ansible_python_interpreter=/usr/bin/python3.13
ansible_become_password=P@ssw0rd
EOF

# Заменяем рабочий список только после ответа модуля ping от HQ-CLI.
ANSIBLE_CONFIG="$tmp/ansible.cfg" ansible -i "$tmp/hosts" hq-cli -m ping -T 6 ||
    fail "HQ-CLI найден на $client, но Ansible не получил pong. Проверь SSH и sshuser."
mv -f -- "$tmp/ansible.cfg" /etc/ansible/ansible.cfg
mv -f -- "$tmp/hosts" /etc/ansible/hosts
