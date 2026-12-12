#!/bin/bash
# Server2 kurulumu (root): yedek hedefi. Server1'in yedek anahtarı yalnız rrsync ile
# /srv/a11-backup içinde rsync yapabilir (kabuk açamaz).
#   sudo bash setup-server2.sh "<Server1'in /etc/a11/backup/id_ed25519.pub içeriği>"
set -euo pipefail
PUB=${1:?Server1 yedek açık anahtarı gerekli}

command -v rsync >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq rsync >/dev/null
RR=$(command -v rrsync)
# Kabuk /bin/sh olmalı: sshd zorunlu komutu (command=) da kullanıcının kabuğuyla çalıştırır
id a11backup >/dev/null 2>&1 || useradd --system --home-dir /srv/a11-backup --create-home --shell /bin/sh a11backup
usermod --shell /bin/sh a11backup
mkdir -p /srv/a11-backup/snapshots /srv/a11-backup/.ssh
echo "command=\"$RR /srv/a11-backup\",restrict $PUB" > /srv/a11-backup/.ssh/authorized_keys
chown -R a11backup:a11backup /srv/a11-backup
chmod 750 /srv/a11-backup; chmod 700 /srv/a11-backup/.ssh; chmod 600 /srv/a11-backup/.ssh/authorized_keys

echo "[server2] a11backup hazır, görüntü sayısı: $(ls /srv/a11-backup/snapshots | wc -l)"
