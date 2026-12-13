#!/bin/bash
# a11ctl — Server1'de deney durumunu kuran ve cgroup istatistiklerini okuyan araç.
# /usr/local/bin/a11ctl olarak kurulur, root ile çalışır.
#
#   a11ctl prepare <senaryo> <durum>   senaryo: none|cpu|mem|io   durum: base|noisy|isolated
#   a11ctl stats                       anahtar değer satırları (sayaçlar + anlık değerler)
#   a11ctl show                        şu anki izolasyon ayarları
set -euo pipefail
CG=/sys/fs/cgroup/a11.slice
DISK=/dev/sda
WARMUP=${WARMUP:-8}

# Bütün izolasyonu kaldır: batch sınırsız, api varsayılan pay
reset_isolation() {
    systemctl set-property --runtime a11-batch.slice CPUWeight=100 MemoryHigh=infinity \
        IOReadBandwidthMax= IOWriteBandwidthMax=
    systemctl set-property --runtime a11-api.slice CPUWeight=100
}

# Senaryoya karşılık gelen tek bir cgroup denetimini aç
isolate() {
    case "$1" in
        # H5: göreli CPU payı. Çekişmede api 1000'e karşı batch 10 pay alır (100:1)
        cpu) systemctl set-property --runtime a11-api.slice   CPUWeight=1000
             systemctl set-property --runtime a11-batch.slice CPUWeight=10 ;;
        # H11: batch 400 MB'ı aşınca kernel önce batch'in kendi page'lerini geri alır
        mem) systemctl set-property --runtime a11-batch.slice MemoryHigh=400M ;;
        # Disk: batch'in okuma/yazma hızına mutlak sınır
        io)  systemctl set-property --runtime a11-batch.slice \
                 "IOReadBandwidthMax=$DISK 10M" "IOWriteBandwidthMax=$DISK 10M" ;;
    esac
}

set_mode() {
    local mode=$1
    {
        echo "MODE=$mode"
        # Tek işçi (CPU etkisi 1 çekirdekle sınırlı), toplam 2200M: Server1'in 2.6 GB RAM'ini
        # doldurup api'nin page'lerini reclaim/swap'a zorlar. (--vm-bytes bu sürümde toplamdır.)
        echo "VM_WORKERS=${VM_WORKERS:-1}"
        echo "VM_BYTES=${VM_BYTES:-2200M}"
        echo "HDD_WORKERS=${HDD_WORKERS:-4}"
    } > /etc/a11/batch.env
    systemctl restart batch.service
}

prepare() {
    local scn=$1 state=$2
    reset_isolation
    # Ölçümler bağımsız olsun: önceki bellek deneyinin swap'a attığı page'leri
    # (api'ninkiler dahil) komşu susturulduktan sonra RAM'e geri getir (yalnız swap doluysa)
    if [ "$(awk '/SwapTotal/{t=$2} /SwapFree/{f=$2} END{print t-f}' /proc/meminfo)" -gt 0 ]; then
        set_mode idle
        swapoff -a && swapon -a
    fi
    if [ "$state" = isolated ]; then isolate "$scn"; fi
    if [ "$state" = base ] || [ "$scn" = none ]; then set_mode idle; else set_mode "$scn"; fi
    # Komşunun kararlı hâle gelmesini bekle: mem modunda 2.2 GB'ın dolması ve swap'ın
    # başlaması ~15-20 sn sürer; cpu/io birkaç saniyede oturur
    if [ "$state" = base ] || [ "$scn" = none ]; then sleep 2
    elif [ "$scn" = mem ]; then sleep 20
    else sleep "$WARMUP"; fi
    echo "hazır: senaryo=$scn durum=$state batch=$(grep MODE /etc/a11/batch.env)"
}

psi_total() {  # psi_total <dosya> <some|full>
    awk -v k="$2" '$1==k { for (i=2;i<=NF;i++) if ($i ~ /^total=/) { sub("total=","",$i); print $i } }' "$1"
}

stats() {
    for g in api batch; do
        d=$CG/a11-$g.slice
        echo "${g}_cpu_usage_us $(awk '$1=="usage_usec"{print $2}' $d/cpu.stat)"
        echo "${g}_nr_throttled $(awk '$1=="nr_throttled"{print $2}' $d/cpu.stat)"
        echo "${g}_psi_cpu_some_us $(psi_total $d/cpu.pressure some)"
        echo "${g}_psi_mem_some_us $(psi_total $d/memory.pressure some)"
        echo "${g}_psi_io_some_us $(psi_total $d/io.pressure some)"
        echo "${g}_pgmajfault $(awk '$1=="pgmajfault"{print $2}' $d/memory.stat)"
        echo "${g}_mem_high_events $(awk '$1=="high"{print $2}' $d/memory.events)"
        echo "${g}_io_wbytes $(awk '{for(i=2;i<=NF;i++) if($i ~ /^wbytes=/){sub("wbytes=","",$i); s+=$i}} END{print s+0}' $d/io.stat)"
        echo "${g}_io_rbytes $(awk '{for(i=2;i<=NF;i++) if($i ~ /^rbytes=/){sub("rbytes=","",$i); s+=$i}} END{print s+0}' $d/io.stat)"
        # g_ önekli değerler anlıktır (fark alınmaz)
        echo "g_${g}_mem_current $(cat $d/memory.current)"
        echo "g_${g}_mem_swap $(cat $d/memory.swap.current)"
    done
}

show() {
    for g in api batch; do
        d=$CG/a11-$g.slice
        echo "[$g] cpu.weight=$(cat $d/cpu.weight) cpu.max=$(cat $d/cpu.max) memory.high=$(cat $d/memory.high) memory.max=$(cat $d/memory.max) io.max=$(cat $d/io.max | tr '\n' ' ')"
    done
}

# lab kullanıcısı bu aracı şifresiz sudo ile çalıştırabildiği için (bkz. /etc/sudoers.d/90-lab)
# girdiler yalnız izin verilen değerlerden biri olabilir
case "${1:-}" in
    prepare)
        [[ "${2:-}" =~ ^(none|cpu|mem|io)$ ]] || { echo "geçersiz senaryo: ${2:-}" >&2; exit 2; }
        [[ "${3:-}" =~ ^(base|noisy|isolated)$ ]] || { echo "geçersiz durum: ${3:-}" >&2; exit 2; }
        prepare "$2" "$3" ;;
    stats)   stats ;;
    show)    show ;;
    *) echo "kullanım: a11ctl prepare <none|cpu|mem|io> <base|noisy|isolated> | stats | show" >&2; exit 2 ;;
esac
