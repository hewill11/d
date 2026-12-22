#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

hostnamectl set-hostname hq-cli.au-team.irpo
for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list; do
    [[ -f $f ]] || continue
    sed -i -E '/^[[:space:]]*deb(-src)?[[:space:]]+(\[[^]]+\][[:space:]]+)?cdrom:/Is/^/# /' "$f"
done
for f in /etc/apt/sources.list.d/*.sources; do
    [[ -f $f ]] || continue
    if grep -qi '^URIs:[[:space:]]*cdrom:' "$f"; then
        entries=$(awk 'BEGIN {RS=""; ORS="\n\n"}
        /^URIs:[ \t]*cdrom:|\nURIs:[ \t]*cdrom:/ {
            if (!sub(/(^|\n)Enabled:[^\n]*/, "\nEnabled: no")) $0=$0 "\nEnabled: no"
        } {print}' "$f")
        printf '%s\n' "$entries" > "$f"
    fi
done

cat > /etc/network/interfaces <<'EOF'
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto ens3
iface ens3 inet static
    address 192.168.200.2/28
    gateway 192.168.200.1
EOF
if nmcli -g GENERAL.STATE device show ens3 | grep '^100 '; then
    nmcli device disconnect ens3
fi
if ip -o -4 addr show dev ens3 | grep -F ' 192.168.200.2/28 '; then
    ip addr del 192.168.200.2/28 dev ens3
fi
systemctl restart networking
echo 'nameserver 8.8.8.8' > /etc/resolv.conf
