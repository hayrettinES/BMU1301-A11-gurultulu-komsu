#!/bin/bash
# /usr/local/bin/a11-backup — proje verisini Server2'ye tarihli anlık görüntü olarak yedekler.
# a11-backup.timer her gece çalıştırır. Değişmeyen dosyalar bir önceki görüntüye hard link
# olur (rsync --link-dest): her görüntü tam görünür ama yalnız değişen veri yer kaplar.
set -euo pipefail
DEST=a11backup@192.168.101.6
KEEP=7
SSH="ssh -i /etc/a11/backup/id_ed25519 -o UserKnownHostsFile=/etc/a11/backup/known_hosts -o StrictHostKeyChecking=yes -o BatchMode=yes"
STAMP=$(date +%Y%m%d-%H%M%S)

# Yedeklenecekler: Redis verisi, servis tanımları, ayarlar, kaynak kod.
# api/blob.dat (1 GB) yedeklenmez: api açılışta kendisi üretir.
SOURCES=(
    /var/lib/a11/cache
    /etc/containers/systemd
    /etc/systemd/system/a11-api.slice
    /etc/systemd/system/a11-cache.slice
    /etc/systemd/system/a11-batch.slice
    /etc/a11/batch.env
    /opt/a11
)

echo "Redis verisi diske yazdırılıyor (SAVE)"
podman exec cache redis-cli SAVE

# En son görüntüyü bul (değişmeyen dosyalar ona hard link olacak)
LAST=$(rsync -e "$SSH" --list-only "$DEST:snapshots/" 2>/dev/null \
       | awk '$NF ~ /^[0-9]{8}-[0-9]{6}$/ {print $NF}' | sort | tail -1 || true)
LINK=()
# rrsync '..' kabul etmez; yol kısıtlı klasörün (/srv/a11-backup) köküne göre yazılır
[ -n "$LAST" ] && LINK=(--link-dest="/snapshots/$LAST")

echo "Görüntü: snapshots/$STAMP (önceki: ${LAST:-yok})"
rsync -e "$SSH" -a --relative --numeric-ids --stats "${LINK[@]}" \
      "${SOURCES[@]}" "$DEST:snapshots/$STAMP/" | grep -E 'Number of (regular )?files transferred|Total transferred file size'

# Eski görüntüleri sil: yalnız son KEEP tanesi kalır
OLD=$(rsync -e "$SSH" --list-only "$DEST:snapshots/" \
      | awk '$NF ~ /^[0-9]{8}-[0-9]{6}$/ {print $NF}' | sort | head -n -"$KEEP")
if [ -n "$OLD" ]; then
    EMPTY=$(mktemp -d)
    INC=(); for d in $OLD; do INC+=(--include="/$d/***"); done
    rsync -e "$SSH" -r --delete "${INC[@]}" --exclude='*' "$EMPTY/" "$DEST:snapshots/"
    rmdir "$EMPTY"
    echo "Silinen eski görüntüler: $OLD"
fi
echo "Yedek tamam: $STAMP"
