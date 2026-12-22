#!/bin/bash
# ANSIBLE-LIVE-2 | BR-SRV | Debian 13
set +x
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
step='запуск'
tmp=''
ticker=''
stage() {
    step=$1
    printf '\n[%s] %s\n' "$(date +%T)" "$step" >&2
}
fail() { printf 'Ошибка: %s\n' "$1" >&2; exit 1; }
stop_ticker() {
    if [[ -n $ticker ]]; then
        kill "$ticker" 2>/dev/null || :
        wait "$ticker" 2>/dev/null || :
        ticker=''
    fi
}
finish() {
    local rc=$1
    set +e
    stop_ticker
    if [[ -n $tmp ]]; then
        rm -f -- "$tmp/hosts" "$tmp/ansible.cfg"
        rmdir -- "$tmp"
    fi
    if (( rc != 0 )); then
        printf '\nОстановка на этапе «%s», код %s.\n' "$step" "$rc" >&2
        if (( rc == 124 )); then echo 'Превышено время ожидания ответа.' >&2; fi
    fi
    exit "$rc"
}
trap 'finish "$?"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
exec 9>/run/lock/ansible-br-srv.lock
flock -n 9 || fail 'Другой экземпляр ansible.sh уже работает на BR-SRV.'

# Долгоживущие SSH-соединения не должны удерживать блокировку скрипта.
timed() { timeout -k 5s "$@" 9>&-; }

# Не прерываем dpkg по таймеру. Даже при паузе в выводе виден этап и время.
run_apt() {
    local rc=0
    (
        trap - EXIT INT TERM
        SECONDS=0
        while sleep 15 >/dev/null 2>&1; do
            printf '\n[%s] %s — прошло %s с.\n' "$(date +%T)" "$step" "$SECONDS" >&2
        done
    ) </dev/null 9>&- >&2 &
    ticker=$!
    apt-get -o DPkg::Lock::Timeout=90 -o Acquire::Retries=2 \
        -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 "$@" || rc=$?
    stop_ticker
    if (( rc )); then
        echo 'Смотри сообщение APT выше. Не удаляй файлы блокировки.' >&2
        exit "$rc"
    fi
}

stage '1/6  Проверка Ansible, sshpass и SSH'
if ! command -v ansible || ! command -v sshpass || ! command -v ssh; then
    stage '1/6  Обновление списков APT'
    run_apt update
    stage '1/6  Загрузка и установка ansible, sshpass, openssh-client'
    run_apt -y -o Dpkg::Options::=--force-confold -o Dpkg::Progress-Fancy=1 \
        install ansible sshpass openssh-client
else
    echo 'Все три программы уже установлены.'
fi

stage '2/6  Подключение по SSH к HQ-RTR 192.168.100.1 и поиск HQ-CLI'
# Статус идёт на экран через stderr, данные для выбора IP — через stdout.
matches=$(SSHPASS='P@ssw0rd' timed 45s sshpass -e ssh -T \
    -o StrictHostKeyChecking=accept-new -o ConnectTimeout=6 -o ConnectionAttempts=1 \
    -o ServerAliveInterval=5 -o ServerAliveCountMax=2 -o NumberOfPasswordPrompts=1 \
    net_admin@192.168.100.1 'sh -s' <<'REMOTE'
set -eu
echo 'SSH к HQ-RTR установлен. Проверяю порты VLAN 200 на hq-sw.' >&2
ports=$(sudo -n ovs-vsctl --timeout=5 --data=bare --no-headings --columns=name find Port tag=200)
dev=$(printf '%s\n' "$ports" | awk 'NF && $1!="vlan200" {print $1}')
if [ -z "$dev" ] || [ "$(sudo -n ovs-vsctl --timeout=5 port-to-br "$dev")" != hq-sw ]; then
    echo 'Проверь, что у hq-sw один клиентский порт с tag=200.' >&2
    exit 2
fi
port=$(sudo -n ovs-vsctl --timeout=5 get Interface "$dev" ofport)
[ "$port" -gt 0 ] || { echo 'Порт VLAN 200 недоступен.' >&2; exit 2; }
printf 'Порт клиента — %s. Проверяю адреса через vlan200.\n' "$dev" >&2
for ip in 192.168.200.5 192.168.200.4 192.168.200.3; do
    printf '  %s ... ' "$ip" >&2
    if ping -4 -n -I vlan200 -c 1 -W 2 "$ip" >/dev/null 2>&1; then
        echo 'есть ответ' >&2
        ip -4 neigh show to "$ip" dev vlan200
    else
        echo 'нет ответа' >&2
    fi
done
table=$(sudo -n ovs-appctl -t ovs-vswitchd fdb/show hq-sw)
printf '%s\n' "$table" |
    awk -v port="$port" -v dev="$dev" '($1==port || $1==dev) && $2==200 {print "learned", $3}'
REMOTE
) || {
    rc=$?
    echo 'Проверь SSH к HQ-RTR, sudo у net_admin и порт VLAN 200 на hq-sw.' >&2
    exit "$rc"
}

stage '3/6  Сверка адресов с таблицей MAC и подготовка инвентаря'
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

printf 'Адрес для проверки HQ-CLI — %s\n' "$client"
mkdir -p /etc/ansible
umask 077
tmp=$(mktemp -d /etc/ansible/.hq-XXXXXXXX)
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

stage "4/6  Проверка имени HQ-CLI на $client"
export ANSIBLE_CONFIG="$tmp/ansible.cfg"
timed 40s ansible -i "$tmp/hosts" hq-cli -m shell \
    -a 'hostname -s | grep -Fxiq hq-cli' -T 6 || {
    rc=$?
    echo "Проверь SSH под sshuser и hostname -s на $client. Инвентарь не изменён." >&2
    exit "$rc"
}
stage "5/6  Проверка Ansible на HQ-CLI и запись /etc/ansible/hosts"
timed 40s ansible -i "$tmp/hosts" hq-cli -m ping -T 6
mv -f -- "$tmp/ansible.cfg" /etc/ansible/ansible.cfg
mv -f -- "$tmp/hosts" /etc/ansible/hosts
echo 'Инвентарь и ansible.cfg сохранены в /etc/ansible.'

stage '6/6  ansible all -m ping — проверка пяти узлов'
export ANSIBLE_CONFIG=/etc/ansible/ansible.cfg
timed 60s ansible -i /etc/ansible/hosts all -m ping -T 8 || {
    rc=$?
    echo 'Инвентарь сохранён. После исправления повтори: cd /etc/ansible && ansible all -m ping' >&2
    exit "$rc"
}
echo 'Готово. Все пять узлов ответили pong.'
