#!/bin/bash
# VM'ler kurulup ağa bağlandıktan sonra (create-vms.ps1 + apply-net.ps1) bütün yazılım kurulumunu
# laptoptan tek komutla yapar. Git Bash'te, proje kökünden:   bash scripts/deploy.sh
# Tekrar çalıştırmak güvenlidir (her adım var olanın üstüne yazar).
#   1) Router:  ağ, IP iletimi, nftables (DROP), a11-netem
#   2) Server1: Podman, imajlar, systemd dilimleri, Quadlet servisleri, a11ctl
#   3) Yedek:   Server1 anahtarı → Server2'de rrsync ile kısıtlı kullanıcı → Server1 timer + ilk yedek
#   4) Client1: wrk
#   5) Sertleştirme: dört Linux VM'de sudo ve SSH
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SSH="ssh -i $HOME/.ssh/a11_lab -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10"
SCP="scp -q -i $HOME/.ssh/a11_lab -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
R=lab@192.168.56.10; S1=lab@192.168.56.11; S2=lab@192.168.56.12; C1=lab@192.168.56.13
PW=$(tr -d '\r\n' < "$ROOT/lab/vm-password.txt")

asroot() { printf '%s\n' "$PW" | $SSH "$1" "sudo -S -p '' bash -c '$2'"; }

push() {  # depodaki kodu VM'de /opt/a11'e koyar
    tar -C "$ROOT" -czf "$TMPDIR_A11/a11.tgz" services scripts configs
    $SCP "$TMPDIR_A11/a11.tgz" "$1:/tmp/a11.tgz"
    asroot "$1" 'rm -rf /opt/a11 && mkdir -p /opt/a11 && tar -xzf /tmp/a11.tgz -C /opt/a11 && rm /tmp/a11.tgz'
}

TMPDIR_A11=$(mktemp -d); trap 'rm -rf "$TMPDIR_A11"' EXIT

echo "== 1) Router"
if $SSH $R true 2>/dev/null; then
    push $R; asroot $R 'bash /opt/a11/scripts/setup-router.sh'
else
    # İlk kurulum: Router'ın yönetim adresini setup-router.sh verir; o zamana kadar
    # VirtualBox NAT port yönlendirmesiyle (127.0.0.1:2201) bağlanılır
    echo "   (yönetim adresi henüz yok, NAT üzerinden 127.0.0.1:2201)"
    tar -C "$ROOT" -czf "$TMPDIR_A11/a11.tgz" services scripts configs
    $SCP -P 2201 "$TMPDIR_A11/a11.tgz" lab@127.0.0.1:/tmp/a11.tgz
    printf '%s\n' "$PW" | $SSH -p 2201 lab@127.0.0.1 "sudo -S -p '' bash -c 'rm -rf /opt/a11 && mkdir -p /opt/a11 && tar -xzf /tmp/a11.tgz -C /opt/a11 && bash /opt/a11/scripts/setup-router.sh'"
fi
echo "== 2) Server1"; push $S1; asroot $S1 'bash /opt/a11/scripts/install-server1.sh 2>&1 | grep -E "^==|Active:|^ok hit"'
echo "== 3) Yedek"
PUB=$(asroot $S1 'bash /opt/a11/scripts/setup-backup.sh key')
push $S2; asroot $S2 "bash /opt/a11/scripts/setup-server2.sh \"$PUB\""
asroot $S1 'bash /opt/a11/scripts/setup-backup.sh install'
echo "== 4) Client1"; asroot $C1 'command -v wrk >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq wrk >/dev/null; wrk --version 2>&1 | head -1'
echo "== 5) Sertleştirme"
for pair in "$R router" "$S1 server1" "$S2 server2" "$C1 client1"; do
    set -- $pair
    $SCP "$ROOT/scripts/harden.sh" "$1:/tmp/harden.sh"
    asroot "$1" "bash /tmp/harden.sh $2" | grep sshd
done
echo "== Kontrol: Client1 -> Router -> Server1"
$SSH $C1 'curl -s -m5 http://192.168.101.5:8080/'
