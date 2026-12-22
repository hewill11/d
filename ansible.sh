#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR
fail() { printf 'ansible.sh — %s\n' "$1" >&3; exit 1; }

if ! command -v ansible || ! command -v sshpass || ! command -v ssh; then
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
    apt-get update -qq
    apt-get -y -o Dpkg::Options::=--force-confold install ansible sshpass openssh-client
fi

# HQ-RTR находит порт клиента в VLAN 200, без заданного MAC или номера порта.
matches=$(SSHPASS='P@ssw0rd' sshpass -e ssh -o StrictHostKeyChecking=accept-new \
    -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 net_admin@192.168.100.1 'sh -s' <<'REMOTE'
set -eu
ports=$(sudo -n ovs-vsctl --timeout=5 --data=bare --no-headings --columns=name find Port tag=200)
dev=$(printf '%s\n' "$ports" | awk 'NF && $1!="vlan200" {print $1}')
[ -n "$dev" ] && [ "$(sudo -n ovs-vsctl port-to-br "$dev")" = hq-sw ] || exit 2
port=$(sudo -n ovs-vsctl get Interface "$dev" ofport)
[ "$port" -gt 0 ] || exit 2

# Сопоставляем только ответившие IP с текущей таблицей MAC на этом порту.
for ip in 192.168.200.5 192.168.200.4 192.168.200.3; do
    if ping -4 -n -I vlan200 -c 1 -W 2 "$ip" >/dev/null 2>&1; then
        ip -4 neigh show to "$ip" dev vlan200
    fi
done
table=$(sudo -n ovs-appctl -t ovs-vswitchd fdb/show hq-sw)
printf '%s\n' "$table" |
    awk -v port="$port" -v dev="$dev" '($1==port || $1==dev) && $2==200 {print "learned", $3}'
REMOTE
) || fail 'Проверь SSH к HQ-RTR, sudo у net_admin и порт VLAN 200 на hq-sw.'

# При двух адресах одной машины выбираем .5, затем .4, затем .3.
client=$(awk '
    $1=="learned" {seen[tolower($2)]=1}
    $1 ~ /^192\.168\.200\.[345]$/ {
        for (i=2; i<NF; i++) if ($i=="lladdr") mac[$1]=tolower($(i+1))
    }
    END {
        for (i=5; i>=3; --i) {
            addr="192.168.200." i
            if (mac[addr] in seen) {
                if (found && found!=mac[addr]) exit 2
                if (!found) {found=mac[addr]; selected=addr}
            }
        }
        print selected
    }' <<< "$matches") || fail 'На порту VLAN 200 ответили разные устройства.'
[[ -n $client ]] || fail 'HQ-CLI не найден на .3, .4 или .5. Проверь ens3 и vlan200.'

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

# Сначала сверяем имя узла и проверяем доступ через Ansible.
ANSIBLE_CONFIG="$tmp/ansible.cfg" ansible -i "$tmp/hosts" hq-cli -m shell -a 'hostname -s | grep -Fxiq hq-cli' -T 6 ||
    fail "На $client не удалось подтвердить имя HQ-CLI. Проверь SSH и hostname -s."
ANSIBLE_CONFIG="$tmp/ansible.cfg" ansible -i "$tmp/hosts" hq-cli -m ping -T 6 ||
    fail "HQ-CLI найден на $client, но Ansible не получил pong. Проверь SSH и sshuser."
mv -f -- "$tmp/ansible.cfg" /etc/ansible/ansible.cfg
mv -f -- "$tmp/hosts" /etc/ansible/hosts
