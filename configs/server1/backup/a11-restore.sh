#!/bin/bash
# /usr/local/bin/a11-restore [görüntü]  — Server2'deki bir yedekten Redis verisini geri yükler.
# Görüntü verilmezse en sonuncusu kullanılır. Servis tanımları ve kod da görüntüde durur;
# gerekirse aynı yoldan elle geri alınabilir (bkz. PLAN.md).
set -euo pipefail
DEST=a11backup@192.168.101.6
SSH="ssh -i /etc/a11/backup/id_ed25519 -o UserKnownHostsFile=/etc/a11/backup/known_hosts -o StrictHostKeyChecking=yes -o BatchMode=yes"

SNAP=${1:-$(rsync -e "$SSH" --list-only "$DEST:snapshots/" | awk '$NF ~ /^[0-9]{8}-[0-9]{6}$/ {print $NF}' | sort | tail -1)}
[ -n "$SNAP" ] || { echo "Server2'de yedek yok" >&2; exit 1; }
echo "Geri yüklenen görüntü: $SNAP"

systemctl stop api.service cache.service
rsync -e "$SSH" -a --numeric-ids --delete "$DEST:snapshots/$SNAP/var/lib/a11/cache/" /var/lib/a11/cache/
systemctl start cache.service api.service
sleep 2
echo "Redis 'hits' sayacı: $(podman exec cache redis-cli GET hits)"
