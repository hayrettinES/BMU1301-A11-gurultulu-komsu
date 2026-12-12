#!/bin/bash
# Kurulum kolaylığı için verilen genel şifresiz sudo'yu kaldırır, SSH'ı sertleştirir.
# Her Linux VM'de root olarak çalışır:  sudo bash harden.sh <router|server1|server2|client1>
#
#  - /etc/sudoers.d/90-lab: lab kullanıcısı yalnız deney aracını şifresiz çalıştırabilir
#      server1 -> /usr/local/bin/a11ctl     router -> /usr/local/bin/a11-netem
#      server2, client1 -> hiçbiri
#    Geri kalan her sudo kullanımı parola ister (lab, sudo grubunda kalır).
#  - /etc/ssh/sshd_config.d/01-a11.conf: yalnız anahtarla giriş, root girişi kapalı
#    (sshd bir ayarın İLK değerini kullanır; 50-cloud-init.conf'tan önce okunsun diye 01-)
set -euo pipefail
ROLE=${1:?rol: router|server1|server2|client1}

case "$ROLE" in
    server1) RULE='lab ALL=(root) NOPASSWD: /usr/local/bin/a11ctl' ;;
    router)  RULE='lab ALL=(root) NOPASSWD: /usr/local/bin/a11-netem' ;;
    server2|client1) RULE='' ;;
    *) echo "bilinmeyen rol: $ROLE" >&2; exit 2 ;;
esac

# Şifresiz çalıştırılacak araç root'a ait olmalı ve başkası yazamamalı
for f in /usr/local/bin/a11ctl /usr/local/bin/a11-netem; do
    [ -e "$f" ] && chown root:root "$f" && chmod 755 "$f"
done

TMP=$(mktemp)
{
    echo "# A11 sertleştirme: genel NOPASSWD kaldırıldı ($(date -I))"
    [ -n "$RULE" ] && echo "$RULE"
} > "$TMP"
visudo -cf "$TMP" >/dev/null            # sözdizimi hatalıysa dur, mevcut dosyaya dokunma
install -m 440 -o root -g root "$TMP" /etc/sudoers.d/90-lab
rm -f "$TMP"

rm -f /etc/ssh/sshd_config.d/90-a11.conf
cat > /etc/ssh/sshd_config.d/01-a11.conf <<'EOF'
# A11 sertleştirme: yalnız anahtarla giriş
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
sshd -t                                 # yapılandırma geçerli değilse dur
systemctl reload ssh

echo "[$ROLE] sudoers.d/90-lab:"; sed 's/^/    /' /etc/sudoers.d/90-lab
echo "[$ROLE] sshd: $(sshd -T 2>/dev/null | grep -E '^(passwordauthentication|permitrootlogin) ' | tr '\n' ' ')"
