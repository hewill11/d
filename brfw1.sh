#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

hostnamectl set-hostname br-fw.au-team.irpo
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
    address 172.16.10.2/30
    gateway 172.16.10.1

auto ens4
iface ens4 inet static
    address 172.16.20.1/28
    post-up nft -f /etc/nftables.conf
EOF

cat > /etc/sysctl.d/sysctl.conf <<'EOF'
net.ipv4.ip_forward=1
EOF
sysctl --system

cat > /etc/nftables.conf <<'EOF'
#!/usr/sbin/nft -f

flush ruleset

table ip nat {
    chain postrouting {
        type nat hook postrouting priority 100; policy accept;
        meta l4proto { gre, ipip, ospf } counter return
        masquerade
    }
}

table inet filter {
    chain input {
        type filter hook input priority filter;
    }

    chain forward {
        type filter hook forward priority filter;
    }

    chain output {
        type filter hook output priority filter;
    }
}
EOF
nft -f /etc/nftables.conf
if nmcli -g GENERAL.STATE device show ens3 | grep '^100 '; then
    nmcli device disconnect ens3
fi
if ip -o -4 addr show dev ens3 | grep -F ' 172.16.10.2/30 '; then
    ip addr del 172.16.10.2/30 dev ens3
fi
systemctl restart networking
echo 'nameserver 8.8.8.8' > /etc/resolv.conf
