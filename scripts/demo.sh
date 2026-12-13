#!/bin/bash
# Sunumdaki canlı demo (~1,5 dk): disk komşusunu sal, sonra io.max ile dizginle.
# Router, Server1 ve Client1 açık olmalı. Laptopta Git Bash'ten, proje klasöründe:
#     bash scripts/demo.sh            (her adımdan sonra Enter bekler)
#     DEMO_AUTO=1 bash scripts/demo.sh  (beklemeden çalışır; prova için)
# Her adım: Server1'de durumu kur (a11ctl) → Client1'den Router üzerinden 10 sn wrk →
# api'nin p99'u, verimi ve çekirdeğin io.pressure (son 10 sn'de diski bekleme yüzdesi).
set -uo pipefail
SSH="ssh -i $HOME/.ssh/a11_lab -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5"
S1=lab@192.168.56.11; C1=lab@192.168.56.13
G=$'\e[1;32m'; R=$'\e[1;31m'; B=$'\e[1;36m'; D=$'\e[2m'; N=$'\e[0m'

pause() { [ -n "${DEMO_AUTO:-}" ] && return; read -rp "${D}   [Enter] → sonraki adım${N}" _; }

olc() {  # $1 = renk
    local out p99 rps psi
    out=$($SSH $C1 'wrk -t2 -c8 -d10s --latency http://192.168.101.5:8080/' 2>&1)
    p99=$(awk '$1=="99%"{print $2}' <<<"$out"); rps=$(awk '/^Requests\/sec/{printf "%d", $2}' <<<"$out")
    psi=$($SSH $S1 'cat /sys/fs/cgroup/a11.slice/a11-api.slice/io.pressure' | awk '$1=="some"{sub("avg10=","",$2); print $2}')
    printf "   api p99 = %s%-10s%s  verim = %s istek/sn   api diski bekleme (io.pressure avg10) = %%%s\n\n" "$1" "$p99" "$N" "$rps" "$psi"
}

adim() {  # $1 başlık, $2 durum, $3 renk, $4 açıklama
    echo "${B}▶ $1${N}"
    echo "${D}   $4${N}"
    echo "${D}   Server1\$ sudo a11ctl prepare io $2${N}"
    $SSH $S1 "sudo -n a11ctl prepare io $2" >/dev/null || { echo "${R}   a11ctl çalışmadı${N}"; exit 1; }
    echo "${D}   Client1\$ wrk -t2 -c8 -d10s --latency http://192.168.101.5:8080/   (10 sn)${N}"
    olc "$3"
}

echo; echo "${B}A11 · Gürültülü Komşu — canlı demo${N}"
for h in "$S1" "$C1"; do
    $SSH $h true 2>/dev/null || { echo "${R}$h'ye ulaşılamadı: Router, Server1 ve Client1 açık mı?${N}"; exit 1; }
done
$SSH $C1 'curl -sf -m5 http://192.168.101.5:8080/healthz' >/dev/null || { echo "${R}api cevap vermiyor (Router açık mı?)${N}"; exit 1; }
echo "${D}   Client1 → Router → Server1 api: hazır${N}"; echo
pause

adim "1/3  Komşu sessiz"            base     "$G" "batch konteyneri boşta bekliyor"
pause
adim "2/3  Komşu diski boğuyor"     noisy    "$R" "batch: stress-ng --hdd 4 (O_DIRECT yazma); disk 50 MB/s ile sınırlı"
pause
adim "3/3  io.max ile dizginlendi"  isolated "$G" "batch dilimine io.max: okuma/yazma 10 MB/s (systemctl set-property --runtime)"

$SSH $S1 'sudo -n a11ctl prepare none base' >/dev/null
echo "${D}   batch boşa alındı, izolasyon kaldırıldı (sistem demo öncesi hâlinde)${N}"
