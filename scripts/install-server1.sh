#!/bin/bash
# Server1 kurulumu: Podman, imajlar, slice'lar ve Quadlet servisleri.
# Laptoptan kopyalanan /opt/a11 klasöründen çalışır (/tmp reboot'ta silinir):
#   /opt/a11/services/{api,batch}   /opt/a11/configs/server1/{quadlet,slices}
set -euo pipefail
SRC=/opt/a11

echo "== Paketler"
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq podman strace sysstat jq >/dev/null
podman --version

echo "== Veri klasörleri (konteyner kullanıcılarına ait)"
sudo mkdir -p /var/lib/a11/{api,cache,scratch} /etc/a11
sudo chown 65534:65534 /var/lib/a11/api /var/lib/a11/scratch
sudo chown 999:999 /var/lib/a11/cache
[ -f /etc/a11/batch.env ] || echo "MODE=idle" | sudo tee /etc/a11/batch.env >/dev/null

echo "== İmajlar"
sudo podman build -q -t localhost/a11-api:latest   "$SRC/services/api"
sudo podman build -q -t localhost/a11-batch:latest "$SRC/services/batch"
sudo podman pull -q docker.io/library/redis:7-alpine

echo "== Slice ve Quadlet birimleri"
sudo install -m 644 "$SRC"/configs/server1/slices/*.slice /etc/systemd/system/
sudo mkdir -p /etc/containers/systemd
sudo install -m 644 "$SRC"/configs/server1/quadlet/* /etc/containers/systemd/
sudo systemctl daemon-reload

echo "== Deney aracı"
sudo install -m 755 "$SRC/scripts/a11ctl.sh" /usr/local/bin/a11ctl

echo "== Servisleri başlat"
sudo systemctl start cache.service api.service batch.service
sleep 3
systemctl --no-pager --lines=0 status cache.service api.service batch.service | grep -E '●|Active:'
curl -s http://127.0.0.1:8080/
