# A11 · Konteyner Sunucusu: Gürültülü Komşu

**BMU1301 İşletim Sistemleri · 2026–2027 Güz · Dönem Projesi No 31 · A grubu · Zorluk ★★★**
Hayrettin Efe AKPOLAT · 24080410304 · Ders sorumlusu: Dr. Öğr. Üyesi Davut ARI

Server1'de üç servis (api, cache, batch) ayrı konteynerlerde çalışır. Komşu konteyner (batch)
CPU, bellek ya da diski sömürürken kurban servisin (api) **p99 gecikmesi** ölçülür; ardından
**cgroup v2** denetimleriyle (`cpu.weight`, `memory.high`, `io.max`) izolasyon kurulup önce/sonra
karşılaştırılır. Esin kaynağı: Kubernetes kaynak QoS sınıfları. İlgili haftalar: H5 (CPU zamanlama II),
H11 (Sanal Bellek II).

## Ana sonuç

5 tekrar × 30 sn, `wrk -t2 -c8`, Client1 → Router → Server1. Medyan p99 (ms):

| Senaryo | Komşu sessiz | Komşu aktif | İzolasyonlu | İzolasyon ayarı |
|---|---|---|---|---|
| CPU | 19,9 | **31,2** (×1,6) | 17,6 | `cpu.weight` api 1000 / batch 10 |
| Bellek | 17,9 | **50,2** (×2,8) | 23,2 | batch `memory.high=400M` |
| Disk | 14,1 | **708,1** (×50) | 16,1 | batch `io.max` 10 MB/s |

Ayrıntılı grafikler: [`results/report.html`](results/report.html) · min–maks tabloları:
[`results/summary.md`](results/summary.md) · tüm ölçümler: [`results/runs.csv`](results/runs.csv) ·
tasarım kararları ve kalibrasyon notları: [`PLAN.md`](PLAN.md).

## Topoloji

```
Client1 (Ubuntu, 192.168.102.5) ┐                     ┌ Server1 (Ubuntu, 192.168.101.5)
                                ├─ LAN2 ─ Router ─ LAN1 ┤   api · cache · batch  (Podman + systemd)
Client2 (Windows 11, .102.6)   ┘   .102.251 │ .101.251 └ Server2 (Ubuntu, 192.168.101.6) — gece yedeği
                                           NAT → İnternet
```

| VM | İşletim sistemi | vCPU | RAM | Rol |
|---|---|---|---|---|
| Router | Ubuntu Server 26.04 (kernel 7.0) | 1 | 1 GB | Yönlendirme, NAT, nftables (DROP), `tc netem` |
| Server1 | Ubuntu Server 26.04 | 4 | 3 GB | Konteynerler; sanal disk VirtualBox ile 50 MB/s sınırlı |
| Server2 | Ubuntu Server 26.04 | 1 | 1 GB | Yedek hedefi (rsync + rrsync) |
| Client1 | Ubuntu Server 26.04 | 2 | 1 GB | `wrk` ile ölçüm |
| Client2 | Windows 11 Pro | 2 | 4 GB | Windows istemci testi |

LAN1 ve LAN2 VirtualBox iç ağlarıdır. Laptoptan yönetim erişimi ayrı bir host-only ağdan
(192.168.56.0/24: Router .10, Server1 .11, Server2 .12, Client1 .13) yapılır.

## Depo yapısı

| Klasör | İçerik |
|---|---|
| `services/api/` | Kurban servis (Go): her istekte SHA-256, 256 MB çalışma kümesinden rastgele sayfa okuma, 1 GB dosyadan `O_DIRECT` okuma, Redis `INCR`, log yazma |
| `services/batch/` | Gürültülü komşu: stress-ng, `MODE=idle\|cpu\|mem\|io` |
| `configs/server1/quadlet/`, `slices/` | Podman Quadlet servisleri ve systemd dilimleri (cgroup) |
| `configs/server1/backup/` | Gece yedeği (`a11-backup.timer`), geri yükleme (`a11-restore`) |
| `configs/router/` | netplan, `nftables.conf`, `a11-netem.sh` |
| `configs/<vm>/01-lab.yaml`, `configs/netplan.ps1` | Sunucu ve istemcilerin ağ ayarları |
| `scripts/` | Kurulum, ölçüm, test ve sertleştirme betikleri (aşağıda) |
| `results/` | Ölçüm verileri (CSV), ham `wrk` çıktıları (`raw/`), strace izleri, rapor |

## Adım adım çalıştırma

**Gereken:** Windows 10/11, VirtualBox 7.2+, Git Bash, Python 3, ~10 GB boş RAM, iki ISO:
`ubuntu-26.04.x-live-server-amd64.iso` ve Windows 11 ISO, proje kökünde `Iso's/` klasörüne
(depoya dahil değildir).

> **VT-x notu:** Windows'ta Bellek Bütünlüğü (HVCI) ya da VBS açıksa VirtualBox VT-x yerine Hyper-V
> üzerinden (NEM) çok yavaş çalışır ve ölçümler anlamsızlaşır. VirtualBox log'unda
> `HM: Using VT-x` görülmelidir; `fall back to NEM` görülüyorsa bu ikisi kapatılmalıdır.

Dört adım; her biri tek komut, tekrar çalıştırmak güvenlidir.

1. **Linux VM'leri kur** (PowerShell, proje kökünde, her biri ~10–15 dk; VirtualBox otomatik
   kurulumu, kullanıcı `lab`. SSH anahtarı ve VM parolası ilk çalıştırmada `~/.ssh/a11_lab` ve
   `lab/` altında yerelde üretilir, depoya girmez):
   ```powershell
   .\scripts\create-vms.ps1 -Only Router
   .\scripts\create-vms.ps1 -Only Server1
   .\scripts\create-vms.ps1 -Only Client1
   .\scripts\create-vms.ps1 -Only Server2
   ```
2. **Sunucu ve istemcileri topolojiye bağla** (her VM kurulumu bitince; netplan'ı kurar, kurulum
   NAT kartının kablosunu çeker, son CPU/RAM'i verir; Server1'in diskini 50 MB/s ile sınırlar):
   ```powershell
   .\scripts\apply-net.ps1 -Vm Server1
   .\scripts\apply-net.ps1 -Vm Server2
   .\scripts\apply-net.ps1 -Vm Client1
   ```
3. **Bütün yazılımı kur** (Git Bash, ~2 dk): Router (ağ, NAT, nftables DROP, `a11-netem`) →
   Server1 (Podman, imajlar, dilimler, Quadlet, `a11ctl`) → gece yedeği (Server1 anahtarı, Server2'de
   `rrsync` ile kısıtlı `a11backup`, timer, ilk yedek) → Client1 (`wrk`) → dört VM'de sertleştirme →
   uçtan uca istek kontrolü:
   ```bash
   bash scripts/deploy.sh
   ```
   (Ayrı ayrı: `setup-router.sh`, `install-server1.sh`, `setup-backup.sh key|install`,
   `setup-server2.sh`, `harden.sh <rol>`.)
4. **Client2 (Windows, isteğe bağlı):** `.\scripts\create-client2.ps1`, ardından VM içinde yönetici
   PowerShell'de `192.168.102.6/24`, ağ geçidi `192.168.102.251`; test: `scripts/win-client-test.ps1`.

Kontrol: `bash scripts/fw-test.sh` (Client1'de) 9/9 vermeli; `bash scripts/experiment.sh io noisy 1 15`
p99'u yüzlerce ms'ye çıkarmalı.

### Canlı demo (~1,5 dk, Router + Server1 + Client1 açık)

```bash
bash scripts/demo.sh          # her adımdan sonra Enter bekler; DEMO_AUTO=1 ile beklemeden
```

Disk komşusu: sessiz → komşu diski boğuyor → `io.max` ile dizginlendi; her adımda Client1'den
10 sn `wrk` ve api'nin `io.pressure` değeri. Prova: p99 18 ms → 1,0 s → 28 ms, diski bekleme
%9 → %56 → %16.

### Ölçümleri yeniden üretmek (Git Bash, Router + Server1 + Client1 açık)

```bash
bash scripts/experiment.sh cpu noisy 5 30     # tek senaryo/durum
bash scripts/campaign.sh 5 30                 # 45 ölçüm, iç içe sıra, ~75 dk → results/runs.csv
python scripts/analyze.py                     # results/report.html + results/summary.md
```

### Zorunlu katman testleri

| Betik | Ne yapar |
|---|---|
| `scripts/fw-test.sh` (Client1'de) | Router güvenlik duvarı: 4 izin + 5 engel kontrolü |
| `sudo a11-netem delay\|loss\|off` (Router) | Yola 10 ms ± 2 ms gecikme / + %1 kayıp ekler |
| `scripts/strace-request.sh` | Bir isteğin system call izi → `results/strace/` |
| `sudo a11-restore` (Server1) | Server2'deki son yedekten Redis verisini geri yükler |
| `scripts/win-client-test.ps1` (Client2) | tracert, ping, firewall, .NET ile yük testi |
| `scripts/fault-test.sh` | Hata altında deneme: api `kill -9` (5,2 sn kesinti, systemd geri getirir), komşuya bellek sınırı (OOM yalnız komşunun cgroup'unda), Router bağlantısı 5 sn kapalı → `results/fault/` |

Rapor: `scripts/build-report.py <şablon.docx> <çıktı.docx>` ders şablonunu `results/runs.csv`'den
hesaplanan sayılarla doldurur; şekiller `docs/` altındadır.

## Kullanılan hazır yazılım ve kaynaklar

Kod bu depoda yazılmıştır; aşağıdakiler hazır araç olarak kullanılmıştır (kaynak kodları kopyalanmadı):

- Ubuntu Server 26.04 LTS, Windows 11 Pro, Oracle VirtualBox 7.2 (otomatik kurulum şablonları)
- Podman 5.7 ve Quadlet, systemd, nftables, iproute2 (`tc netem`), rsync / rrsync, strace
- Redis 7 (`docker.io/library/redis:7-alpine`), stress-ng, wrk, Go 1.24 standart kütüphanesi
- Linux çekirdek belgeleri: *Control Group v2* (`Documentation/admin-guide/cgroup-v2.rst`),
  *PSI – Pressure Stall Information* (`Documentation/accounting/psi.rst`)
- Ders notları: davut.tech BMU1301, Hafta 5 (CPU zamanlama II) ve Hafta 11 (Sanal Bellek II)
- Kubernetes belgeleri: *Pod Quality of Service Classes*

## Yapay zekâ kullanım beyanı

| Araç | Nerede | Ne için | Nasıl doğrulandı |
|---|---|---|---|
| Claude (Anthropic), Claude Code masaüstü uygulaması | Tüm depo: betikler, yapılandırmalar, `services/` kodu, `analyze.py`, `PLAN.md`, rapor taslağı | Proje planı, kod ve yapılandırma dosyalarının yazılması, VM kurulumunun otomasyonu, hata ayıklama, ölçüm sonuçlarının analizi ve rapor metninin taslağı | Her adım gerçek VM'lerde çalıştırılıp çıktısıyla kontrol edildi: güvenlik duvarı testi 9/9, yedekten geri yükleme sayaç değeriyle, sertleştirme testleri 9/9, 45 ölçümlük kampanya ham `wrk` çıktılarıyla (`results/raw/`). Kalibrasyondaki hatalar (ör. çöken komşu, CPU'ya dönüşen bellek testi) ölçüm verisinden fark edilip düzeltildi ve `PLAN.md`'de belgelendi. |
