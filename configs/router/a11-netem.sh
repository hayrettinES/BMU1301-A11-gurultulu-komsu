#!/bin/bash
# /usr/local/bin/a11-netem — Router'da istemci <-> sunucu yoluna yapay gecikme / kayıp ekler.
#   a11-netem off            netem kaldır (normal ağ)
#   a11-netem delay          her yönde 10 ms ± 2 ms gecikme  (RTT +~20 ms, WAN benzeri)
#   a11-netem loss           delay + her yönde %1 paket kaybı
#   a11-netem show           şu anki kuyruk disiplinleri
# netem çıkış (egress) yönünde çalışır: enp0s8 = Server1'e giden, enp0s9 = Client'a giden paketler.
# Ayar kalıcı değildir (reboot'ta kalkar): ölçüm aracı olduğu için bilerek böyle.
set -euo pipefail
LAN1=enp0s8
LAN2=enp0s9

clear_qdisc() { for d in $LAN1 $LAN2; do tc qdisc del dev $d root 2>/dev/null || true; done; }

case "${1:-show}" in
    off)   clear_qdisc ;;
    delay) clear_qdisc
           for d in $LAN1 $LAN2; do tc qdisc add dev $d root netem delay 10ms 2ms distribution normal; done ;;
    loss)  clear_qdisc
           for d in $LAN1 $LAN2; do tc qdisc add dev $d root netem delay 10ms 2ms distribution normal loss 1%; done ;;
    show)  ;;
    *) echo "kullanım: a11-netem off|delay|loss|show" >&2; exit 2 ;;
esac
for d in $LAN1 $LAN2; do echo "$d: $(tc qdisc show dev $d | head -1)"; done
