#!/bin/bash
# Router güvenlik duvarı testi — Client1'de çalıştırılır.
# Her satır: beklenen sonuç, gerçek sonuç, açıklama.
SERVER1=192.168.101.5
SERVER2=192.168.101.6
ROUTER_LAN2=192.168.102.251
pass=0; fail=0

tcp() { timeout 3 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; }

check() {  # check <beklenen ACIK|KAPALI> <açıklama> <komut...>
    local want=$1 desc=$2; shift 2
    if "$@" >/dev/null 2>&1; then got=ACIK; else got=KAPALI; fi
    if [ "$got" = "$want" ]; then mark=OK; pass=$((pass+1)); else mark=HATA; fail=$((fail+1)); fi
    printf '  %-4s beklenen=%-6s gercek=%-6s %s\n' "$mark" "$want" "$got" "$desc"
}

echo "İzin verilmesi gerekenler:"
check ACIK   "Client1 -> Server1 api :8080"     curl -sf -m3 http://$SERVER1:8080/
check ACIK   "Client1 -> Server1 ping"          ping -c1 -W2 $SERVER1
check ACIK   "Client1 -> internet HTTPS (apt)"  tcp archive.ubuntu.com 443
check ACIK   "Client1 -> internet HTTP (apt)"   tcp archive.ubuntu.com 80
echo "Engellenmesi gerekenler:"
check KAPALI "Client1 -> Server1 SSH :22"       tcp $SERVER1 22
check KAPALI "Client1 -> Server1 Redis :6379"   tcp $SERVER1 6379
check KAPALI "Client1 -> Server2 SSH :22"       tcp $SERVER2 22
check KAPALI "Client1 -> Router SSH :22"        tcp $ROUTER_LAN2 22
check KAPALI "Client1 -> internet SSH :22"      tcp github.com 22
echo "Sonuç: $pass doğru, $fail hatalı"
