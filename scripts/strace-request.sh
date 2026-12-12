#!/bin/bash
# Tek bir isteğin system call izini çıkarır (zorunlu katman madde 6).
# Laptoptan (Git Bash) çalışır:  scripts/strace-request.sh
# Çıktılar: results/strace/tek-istek.txt  (zaman damgalı tam iz)
#           results/strace/ozet.txt       (yük altında syscall sayıları, strace -c)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$ROOT/results/strace
mkdir -p "$OUT"
SSH="ssh -i $HOME/.ssh/a11_lab -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
S1=lab@192.168.56.11
C1=lab@192.168.56.13
# Sertleştirmeden sonra genel sudo parola ister: parola dosyadan okunur, stdin ile verilir
PW=$(tr -d '\r\n' < "$ROOT/lab/vm-password.txt")
s1sudo() { printf '%s\n' "$PW" | $SSH $S1 "sudo -S -p '' bash -c '$1'"; }

# 1) Tek istek: strace, laptoptan açık tutulan bir SSH oturumunda ön planda 8 sn çalışır;
#    bu sırada Client1'den (Router üzerinden) tek bir curl gönderilir.
#    -f: tüm thread'ler, -tt: zaman, -T: syscall süresi, -y: fd'nin neye ait olduğu (socket/dosya)
s1sudo 'rm -f /tmp/tek.txt; timeout -s INT 8 strace -f -tt -T -y -s 64 -p $(podman inspect --format {{.State.Pid}} api) -o /tmp/tek.txt' &
TRACER=$!
sleep 3
$SSH $C1 'curl -s http://192.168.101.5:8080/'
wait $TRACER || true
s1sudo 'cat /tmp/tek.txt' > "$OUT/tek-istek.txt"

# 2) Yük altında 10 sn: hangi syscall kaç kez, ne kadar sürdü
s1sudo 'rm -f /tmp/ozet.txt; timeout -s INT 12 strace -f -c -p $(podman inspect --format {{.State.Pid}} api) -o /tmp/ozet.txt' &
TRACER=$!
sleep 1
$SSH $C1 'wrk -t2 -c8 -d10s http://192.168.101.5:8080/ | grep Requests/sec'
wait $TRACER || true
s1sudo 'cat /tmp/ozet.txt' > "$OUT/ozet.txt"

echo "== tek istekte görülen syscall'lar"
grep -oE '^[0-9]+ +[0-9:.]+ [a-z_0-9]+' "$OUT/tek-istek.txt" | awk '{print $3}' | sort | uniq -c | sort -rn
echo "== yük altında en sık 12 syscall"
head -16 "$OUT/ozet.txt"
