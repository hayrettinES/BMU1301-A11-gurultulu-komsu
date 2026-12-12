#!/bin/bash
# Server1 gece yedeği kurulumu (root).
#   sudo bash setup-backup.sh key      → yedek anahtarını üretir, açık anahtarı yazar (Server2'ye verilir)
#   sudo bash setup-backup.sh install  → Server2'nin host anahtarını sabitler, betikleri ve timer'ı kurar, bir yedek alır
set -euo pipefail
B=/opt/a11/configs/server1/backup
SERVER2=192.168.101.6

case "${1:-}" in
  key)
    mkdir -p /etc/a11/backup && chmod 700 /etc/a11/backup
    [ -f /etc/a11/backup/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C a11-backup@server1 -f /etc/a11/backup/id_ed25519
    cat /etc/a11/backup/id_ed25519.pub ;;
  install)
    ssh-keyscan -t ed25519 "$SERVER2" 2>/dev/null > /etc/a11/backup/known_hosts
    [ -s /etc/a11/backup/known_hosts ] || { echo "Server2'ye ulaşılamadı" >&2; exit 1; }
    install -m 755 "$B/a11-backup.sh" /usr/local/bin/a11-backup
    install -m 755 "$B/a11-restore.sh" /usr/local/bin/a11-restore
    install -m 644 "$B/a11-backup.service" "$B/a11-backup.timer" /etc/systemd/system/
    systemctl daemon-reload
    systemctl enable --now a11-backup.timer >/dev/null 2>&1
    systemctl start a11-backup.service
    echo "[server1] yedek: $(journalctl -u a11-backup.service -n 20 -o cat --no-pager | grep -E '^Yedek tamam' | tail -1)"
    echo "[server1] sonraki: $(systemctl list-timers a11-backup.timer --no-pager | sed -n 2p | cut -c1-30)" ;;
  *) echo "kullanım: setup-backup.sh key|install" >&2; exit 2 ;;
esac
