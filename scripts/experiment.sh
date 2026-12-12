#!/bin/bash
# Gürültülü komşu deneyi — laptoptan (Git Bash) çalışır, VM'lere yönetim ağından bağlanır.
#
#   scripts/experiment.sh <senaryo> <durum> [tekrar=5] [süre_sn=30]
#     senaryo: cpu | mem | io | none        durum: base | noisy | isolated
#
# Her tekrarda:
#   1) Server1: a11ctl ile izolasyonu ve batch modunu kur
#   2) Server1: cgroup sayaçlarını oku (önce)
#   3) Client1: wrk ile api'ye yük ver (Router üzerinden)
#   4) Server1: cgroup sayaçlarını oku (sonra), farkı al
#   5) results/runs.csv'ye bir satır ekle; ham wrk çıktısını results/raw/ altına kaydet
# Sonunda batch idle'a, izolasyon varsayılana döner.
set -euo pipefail
SCN=${1:?senaryo: cpu|mem|io|none}
STATE=${2:?durum: base|noisy|isolated}
REPS=${3:-5}
DUR=${4:-30}
CONNS=${CONNS:-8}             # 8: api'nin CPUQuota frenine takılmadığı en yüksek yük (bkz. PLAN.md)
NETEM=${NETEM:-off}           # Router'da netem açıksa etiket olarak CSV'ye yazılır

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$ROOT/results
mkdir -p "$OUT/raw"
CSV=$OUT/runs.csv
SSH="ssh -i $HOME/.ssh/a11_lab -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10"
S1=lab@192.168.56.11
C1=lab@192.168.56.13
URL=http://192.168.101.5:8080/

[ -f "$CSV" ] || echo "ts,scenario,state,rep,dur_s,conns,netem,rps,p50_ms,p75_ms,p90_ms,p99_ms,max_ms,errors,api_psi_cpu_pct,api_psi_mem_pct,api_psi_io_pct,api_majfault,api_throttled,batch_cpu_pct,batch_mem_high_events,batch_io_w_MBps,batch_mem_MB,batch_swap_MB" > "$CSV"

# wrk gecikmesini ms'ye çevir: 850.00us / 3.80ms / 1.20s
to_ms() { awk -v v="$1" 'BEGIN{ if (v ~ /us$/) {sub("us","",v); print v/1000} else if (v ~ /ms$/) {sub("ms","",v); print v+0} else if (v ~ /s$/) {sub("s","",v); print v*1000} else print "" }'; }

cleanup() { $SSH $S1 sudo a11ctl prepare none base >/dev/null 2>&1 || true; }
trap cleanup EXIT

for rep in $(seq 1 "$REPS"); do
    ts=$(date +%Y%m%d-%H%M%S)
    $SSH $S1 sudo a11ctl prepare "$SCN" "$STATE"
    before=$($SSH $S1 sudo a11ctl stats)
    raw=$($SSH $C1 wrk -t2 -c"$CONNS" -d"${DUR}s" --timeout 5s --latency "$URL")
    after=$($SSH $S1 sudo a11ctl stats)
    echo "$raw" > "$OUT/raw/$ts-$SCN-$STATE-r$rep.txt"

    rps=$(echo "$raw" | awk '/^Requests\/sec:/{print $2}')
    lat() { to_ms "$(echo "$raw" | awk -v p="$1%" '$1==p{print $2}')"; }
    p50=$(lat 50); p75=$(lat 75); p90=$(lat 90); p99=$(lat 99)
    max=$(to_ms "$(echo "$raw" | awk '$1=="Latency"{print $4}')")
    errs=$(echo "$raw" | awk '/Socket errors/{gsub(",","");s=$4+$6+$8+$10} /Non-2xx/{s+=$NF} END{print s+0}')

    # önce/sonra farkları (g_ önekliler için sonraki değer)
    d=$(join <(echo "$before" | sort) <(echo "$after" | sort) | awk '{ if ($1 ~ /^g_/) v=$3; else v=$3-$2; print $1, v }')
    get() { echo "$d" | awk -v k="$1" '$1==k{print $2}'; }
    us=$((DUR * 1000000))
    pct() { awk -v a="$(get "$1")" -v b="$us" 'BEGIN{printf "%.1f", 100*a/b}'; }
    api_cpu=$(pct api_psi_cpu_some_us); api_mem=$(pct api_psi_mem_some_us); api_io=$(pct api_psi_io_some_us)
    batch_cpu=$(pct batch_cpu_usage_us)
    io_w=$(awk -v b="$(get batch_io_wbytes)" -v t="$DUR" 'BEGIN{printf "%.1f", b/t/1048576}')
    bmem=$(awk -v b="$(get g_batch_mem_current)" 'BEGIN{printf "%.0f", b/1048576}')
    bswap=$(awk -v b="$(get g_batch_mem_swap)" 'BEGIN{printf "%.0f", b/1048576}')

    echo "$ts,$SCN,$STATE,$rep,$DUR,$CONNS,$NETEM,$rps,$p50,$p75,$p90,$p99,$max,$errs,$api_cpu,$api_mem,$api_io,$(get api_pgmajfault),$(get api_nr_throttled),$batch_cpu,$(get batch_mem_high_events),$io_w,$bmem,$bswap" >> "$CSV"
    printf '  r%s: %s istek/sn  p50=%sms  p99=%sms  hata=%s | api PSI cpu=%s%% mem=%s%% io=%s%% | batch cpu=%s%% io=%sMB/s mem=%sMB\n' \
        "$rep" "$rps" "$p50" "$p99" "$errs" "$api_cpu" "$api_mem" "$api_io" "$batch_cpu" "$io_w" "$bmem"
done
