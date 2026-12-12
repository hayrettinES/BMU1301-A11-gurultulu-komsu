#!/bin/bash
# Dayanıklılık testleri (hata altında deneme) — laptoptan (Git Bash) çalışır.
#   scripts/fault-test.sh            → results/fault/<test>.txt
# Her testte Client1, api'yi 0,2 sn'de bir yoklar (curl /healthz, 1 sn zaman aşımı);
# kesinti süresi = ilk başarısız yoklamadan sonraki ilk başarılı yoklamaya kadar geçen süre.
#   1) kill:  api'nin ana süreci kill -9 → systemd Restart=on-failure geri getirir mi, kaç sn?
#   2) oom:   komşuya MemoryMax=300M, komşu 2200M ister → OOM killer yalnız komşunun cgroup'unda mı?
#   3) link:  Router'ın LAN1 bacağı 5 sn kapatılır → istemci ne görür, ağ gelince ne olur?
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$ROOT/results/fault
mkdir -p "$OUT"
SSH="ssh -i $HOME/.ssh/a11_lab -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
S1=lab@192.168.56.11; C1=lab@192.168.56.13; R=lab@192.168.56.10
PW=$(tr -d '\r\n' < "$ROOT/lab/vm-password.txt")
asroot() { printf '%s\n' "$PW" | $SSH "$1" "sudo -S -p '' bash -c '$2'"; }

# Client1'de N saniye boyunca yoklama; çıktı: "zaman_ms durum"
probe() {
    $SSH $C1 "end=\$((\$(date +%s)+$1)); while [ \$(date +%s) -lt \$end ]; do t=\$(date +%s%3N); if curl -sf -m1 http://192.168.101.5:8080/healthz >/dev/null; then echo \"\$t OK\"; else echo \"\$t HATA\"; fi; sleep 0.2; done"
}
outage() {  # yoklama çıktısından kesinti süresi
    awk '$2=="HATA" && !f {f=$1} $2=="OK" && f && !e {e=$1} END{ if(f) printf "ilk hata -> ilk basari: %.1f sn\n", (e?e-f:0)/1000; else print "kesinti yok" }'
}

echo "== 1) api süreci kill -9"
probe 20 > "$OUT/kill-probe.txt" &
P=$!; sleep 4
asroot $S1 'pid=$(podman inspect --format {{.State.Pid}} api); echo "api pid=$pid kill -9 $(date +%T.%3N)"; kill -9 $pid' | tee "$OUT/kill.txt"
wait $P
outage < "$OUT/kill-probe.txt" | tee -a "$OUT/kill.txt"
asroot $S1 'journalctl -u api.service --since -40s -o short-precise --no-pager | grep -E "Main process exited|Failed with result|Scheduled restart|Started api" ; systemctl show api.service -p NRestarts' | tee -a "$OUT/kill.txt"

echo "== 2) komşuya bellek sınırı (MemoryMax=300M), komşu 2200M ister"
asroot $S1 'systemctl set-property --runtime a11-batch.slice MemoryMax=300M MemoryHigh=infinity; printf "MODE=mem\nVM_WORKERS=1\nVM_BYTES=2200M\nHDD_WORKERS=4\n" > /etc/a11/batch.env; systemctl restart batch.service'
sleep 15
$SSH $C1 'wrk -t2 -c8 -d15s --latency http://192.168.101.5:8080/ | grep -E " 99%|Requests/sec|Socket errors"' | tee "$OUT/oom.txt"
asroot $S1 'echo "batch memory.events:"; cat /sys/fs/cgroup/a11.slice/a11-batch.slice/memory.events; echo "api memory.events:"; cat /sys/fs/cgroup/a11.slice/a11-api.slice/memory.events; echo; journalctl -k --since -60s --no-pager | grep -E "oom-kill:|Killed process" | tail -4 | cut -c1-260' | tee -a "$OUT/oom.txt"
asroot $S1 'systemctl set-property --runtime a11-batch.slice MemoryMax=infinity' ; $SSH $S1 'sudo -n a11ctl prepare none base' >/dev/null

echo "== 3) Router LAN1 bacağı 5 sn kapalı"
probe 20 > "$OUT/link-probe.txt" &
P=$!; sleep 4
asroot $R 'echo "enp0s8 down $(date +%T.%3N)"; ip link set enp0s8 down; sleep 5; ip link set enp0s8 up; echo "enp0s8 up $(date +%T.%3N)"' | tee "$OUT/link.txt"
wait $P
outage < "$OUT/link-probe.txt" | tee -a "$OUT/link.txt"
echo "yoklama: $(grep -c OK "$OUT/link-probe.txt") OK, $(grep -c HATA "$OUT/link-probe.txt") HATA" | tee -a "$OUT/link.txt"
