#!/bin/bash
# Router kurulumu (root): ağ adresleri, IP iletimi, nftables güvenlik duvarı (DROP), tc netem aracı.
# /opt/a11 altındaki depo kopyasından çalışır; tekrar çalıştırmak güvenlidir.
set -euo pipefail
SRC=/opt/a11/configs/router

install -m 600 "$SRC/01-lab.yaml" /etc/netplan/01-lab.yaml
[ -f /etc/netplan/00-installer-config.yaml ] && mv /etc/netplan/00-installer-config.yaml /root/ || true
netplan generate && netplan apply

install -m 644 "$SRC/90-router.conf" /etc/sysctl.d/90-router.conf
sysctl --system >/dev/null

nft -c -f "$SRC/nftables.conf"                 # sözdizimi hatalıysa dur
install -m 755 "$SRC/nftables.conf" /etc/nftables.conf
systemctl enable nftables >/dev/null 2>&1
systemctl restart nftables

install -m 755 -o root -g root "$SRC/a11-netem.sh" /usr/local/bin/a11-netem

echo "[router] ip_forward=$(sysctl -n net.ipv4.ip_forward) nftables=$(systemctl is-active nftables) forward-politikası: $(nft list chain inet filter forward | grep -o 'policy [a-z]*')"
