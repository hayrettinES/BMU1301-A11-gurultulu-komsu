#!/bin/sh
# Gürültülü komşu: MODE ortam değişkenine göre bir kaynağı sömürür.
set -eu
MODE="${MODE:-idle}"
echo "batch: mode=$MODE"
# stress-ng çalıştığı klasöre geçici dosya yazar; konteyner ayrıcalıksız kullanıcıyla
# çalıştığı için yazılabilir tek yer /scratch (host'ta /var/lib/a11/scratch)
cd /scratch
case "$MODE" in
  idle) exec sleep infinity ;;
  # Tüm çekirdeklere sonsuz hesap döngüsü (H5: scheduler'da pay kapma)
  cpu)  exec stress-ng --cpu 0 --cpu-method matrixprod --metrics-brief ;;
  # Belleği doldurup sürekli dokun (H11: reclaim, swap, thrashing)
  mem)  exec stress-ng --vm "${VM_WORKERS:-2}" --vm-bytes "${VM_BYTES:-1200M}" --vm-keep --metrics-brief ;;
  # Diske durmadan O_DIRECT ile yaz: page cache'e değil doğrudan disk kuyruğuna gider
  io)   exec stress-ng --hdd "${HDD_WORKERS:-4}" --hdd-bytes 1G --hdd-opts direct --temp-path /scratch --metrics-brief ;;
  *)    echo "bilinmeyen MODE: $MODE" >&2; exit 2 ;;
esac
