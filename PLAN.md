# A11 · Konteyner Sunucusu: Gürültülü Komşu — Proje Planı

BMU1301 İşletim Sistemleri · 2026-2027 Güz · A grubu (ağ topolojisi)

## 1. Projenin tek cümlesi

Server1'de üç servis ayrı konteynerlerde çalışır. Biri CPU, bellek ya da diski sömürdüğünde
komşu servisin **p99 gecikmesinin** nasıl bozulduğunu ölçeriz. Sonra cgroup v2 ile
(`cpu.weight`, `memory.high`, `io.max`) izolasyon kurup **önce / sonra** karşılaştırırız.

Derse bağlantısı:

| Hafta | Konu | Projede nerede |
|---|---|---|
| H5 · CPU scheduling II | CFS/EEVDF, vruntime, ağırlık (nice → weight), cgroups `cpu.weight` / `cpu.max` | CPU komşusu, `cpu.weight` ile pay dağıtımı |
| H11 · Sanal Bellek II | page replacement, reclaim (kswapd), thrashing, working set, OOM killer, cgroup bellek sınırı | Bellek komşusu, `memory.high` ile reclaim'i komşuya yıkmak |
| (H13 · I/O) | disk kuyruğu | Disk komşusu, `io.max` |

Esin kaynağı Kubernetes QoS sınıfları. Servislerimizi bunlara eşleriz:
api = *Guaranteed*, cache = *Burstable*, batch = *BestEffort*.

## 2. Mimari

```
Laptop (Windows 11, 16 GB) → VirtualBox
│
├─ Router   Ubuntu Server 26.04   1 vCPU  1 GB
│    NIC1 NAT (internet) · NIC2 intnet "LAN1" .101.251 · NIC3 intnet "LAN2" .102.251
│    nftables (DROP politikası + log), NAT, tc netem
│
├─ Server1  Ubuntu Server 26.04   4 vCPU  3 GB   192.168.101.5
│    Podman + systemd (Quadlet), her konteyner kendi slice'ında
│    ├─ api    : kurban servis, HTTP :8080. p99'u ölçülen bu
│    ├─ cache  : Redis, api'nin arka ucu
│    └─ batch  : "gece rapor işi" kılığında gürültülü komşu (stress-ng)
│
├─ Server2  Ubuntu Server 26.04   1 vCPU  1 GB    192.168.101.6   (768 MB'ta açılışta kernel panic)
│    yedek hedefi (rsync over ssh)
│
├─ Client1  Ubuntu Server 26.04   2 vCPU  1 GB    192.168.102.5
│    wrk, ölçüm script'leri
│
└─ Client2  Windows 11 (eval)     2 vCPU  3 GB    192.168.102.6
     tarayıcı + Windows yük aracı (bombardier). Sadece kendi testinde açılır
```

Ağlar VirtualBox "Internal Network". Bridged yok, yani proje hangi Wi-Fi'de olursan ol aynı çalışır.
Günlük çalışma Router + Server1 + Client1 (~4.5 GB RAM).

### İzolasyonu nasıl kuracağız

Her konteyner bir systemd slice'ına girer. Slice ayarları doğrudan cgroup v2 dosyalarına yazılır:

| systemd ayarı | cgroup v2 dosyası | Ne yapar |
|---|---|---|
| `CPUWeight=` | `cpu.weight` | Göreli CPU payı (varsayılan 100) |
| `MemoryHigh=` | `memory.high` | Aşınca grubun sayfaları geri alınır, grup yavaşlatılır |
| `MemoryMax=` | `memory.max` | Sert sınır, aşınca OOM |
| `IOWriteBandwidthMax=` / `IOReadBandwidthMax=` | `io.max` | Disk hızı sınırı |
| `CPUQuota=` | `cpu.max` | Mutlak CPU sınırı |

Demo sırasında aynı değerleri doğrudan `/sys/fs/cgroup/.../cpu.weight` dosyasına `echo` ile de gösteririz.
Böylece "systemd sihri değil, kernel dosyası" olduğu görünür.

## 3. Deney tasarımı

Her kaynak için üç durum:

| Durum | batch | İzolasyon |
|---|---|---|
| **A · baseline** | sessiz | yok |
| **B · gürültülü** | stress-ng çalışıyor | yok |
| **C · izole** | stress-ng çalışıyor | var |

Üç senaryo:

1. **CPU:** `stress-ng --cpu 4`. İzolasyon: api `CPUWeight=1000`, batch `CPUWeight=10`.
2. **Bellek:** `stress-ng --vm 2 --vm-bytes ~2.5G`. İzolasyon: batch `MemoryHigh=512M`.
3. **Disk:** `stress-ng --hdd 2`. İzolasyon: batch `io.max` (ör. 10 MB/s yazma).

Her ölçüm 30 sn, 5 tekrar. Matris 3 senaryo × 3 durum, artı netem'li tekrar.

**Yük seviyesi: `wrk -t2 -c8`.** CPU deneme ölçümleri (15 sn, 2026-12-10):

| bağlantı | durum | istek/sn | p99 | api PSI cpu | api frenlenme |
|---|---|---|---|---|---|
| 4 | base / noisy / isolated | 916 / 790 / 967 | 10.8 / 13.2 / 10.0 ms | %22 / %41 / %26 | 0 |
| **8** | base / noisy / isolated | **1812 / 1036 / 1428** | **10.6 / 21.9 / 15.3 ms** | %31 / %52 / %33 | **0** |
| 12 | base / noisy / isolated | 2025 / 1166 / 1918 | 14.3 / 29.1 / 16.0 ms | %37 / %56 / %37 | 31 (base) |

- c4: api CPU'nun küçük bir kısmını istiyor; EEVDF zaten slice'lara eşit pay verdiği için
  komşu az etkiliyor. Gözlem: grup zamanlaması hafif servisi kendiliğinden korur.
- c12: baseline'da `CPUQuota` freni başlıyor. c8 frensiz en yüksek yük, standart bu.

**Bellek denemesi** (c8, 15 sn): base ~2000 istek/sn p99 ~10 ms · noisy **32 istek/sn p99 751 ms,
api 32.778 major fault, PSI mem %42 io %41** (thrashing) · isolated (`memory.high=400M`) 963 istek/sn
p99 26 ms, major fault 0. Kalibrasyon: stress-ng `--vm-bytes` toplamdır → tek işçi 2200M;
her ölçüm öncesi `swapoff -a; swapon -a` ile önceki deneyin swap kalıntısı temizlenir.

**Disk denemesi** — üç adımda kalibre edildi (c8, 15 sn):
1. İlk hâl: base 1410 p99 17.5 · noisy 1226 p99 17.3. Etki yok: komşu 29 MB/s, api io PSI %2
   (VirtualBox SATA diski fsync'i varsayılan olarak yok sayar, senkron yazma ucuz).
2. api'ye her istekte 1 GB dosyadan rastgele 4 KB **O_DIRECT okuma**, komşuya 4 işçi O_DIRECT
   yazma eklendi: komşu 148 MB/s yazdı ama api yine etkilenmedi; laptopun NVMe diski iki yükü
   birden taşıyor, çekişme yok.
3. **Server1'in sanal diski VirtualBox bant genişliği grubuyla 50 MB/s'ye sınırlandı**
   (`VBoxManage bandwidthctl Server1 add Disk50 --type disk --limit 50M`), bulut diski gibi:
   - base 1107 istek/sn p99 23.5 ms, io PSI %18
   - noisy **423 istek/sn p99 464 ms, io PSI %51**, komşu 58 MB/s
   - isolated (`io.max` 10 MB/s) **974 istek/sn p99 29 ms**, io PSI %24, komşu 13 MB/s

**Ölçüm kayması:** aynı ayarla baseline zamanla ~2000'den ~1400 istek/sn'ye kaydı (Server1 reboot
ve Opera'yı kapatmak düzeltmedi; Router/Client1/Server1 doymuş değil, istek başına ~1 ms ek gecikme
laptoptan geliyor). Önlem: durumlar sırayla değil **iç içe** ölçülür (base, noisy, isolated, base, ...),
karşılaştırma aynı oturumun içindeki oranlarla yapılır. Servis yeniden başladıktan sonraki ilk ölçüm
(ısınma) atılır. Ölçüm sırasında laptopta yalnız VirtualBox ve Claude açık olur.
Uygulama: `scripts/campaign.sh 5 30` — 5 tekrar × 3 senaryo × 3 durum = 45 ölçüm (~45 dk),
durum sırası her tekrarda döndürülür.

Önceki notlar:
- `-c20` → api `CPUQuota=300%` sınırına dayanıyor, 365 periyodun 139'unda frenlendi
  (`cpu.stat nr_throttled`), p99 224 ms. Ölçtüğümüz şey komşu değil, kendi kotası olur.
- `-c4` → frenleme yok, **baseline p50 3.8 ms · p99 9.7 ms · ~960 istek/sn** (2026-12-10).
- Bu fark raporda ayrı bir gözlem: `cpu.max` (mutlak sınır) kuyruk gecikmesi yaratır,
  `cpu.weight` (göreli pay) yaratmaz. H5'teki cgroups bölümünün canlı örneği.

**Toplanan veriler**
- İstemci (`wrk --latency`): p50 / p90 / p99, istek/sn, hata sayısı
- Server1 (her ölçümde): `cpu.stat` (usage, throttled), `memory.events` (high, oom), `memory.current`,
  `io.stat`, **PSI** (`cpu.pressure`, `memory.pressure`, `io.pressure`)
- Çıktı CSV olarak kaydedilir, Python/matplotlib ile grafikleri çizilir

Beklenen hikâye: B'de p99 ve PSI tavan yapar, C'de baseline'a yaklaşır.

### Kampanya sonuçları (2026-12-10, 45 ölçüm, 74 dk)

`scripts/campaign.sh 5 30` → `results/runs.csv`, rapor `results/report.html`, tablolar `results/summary.md`.
Medyan değerler (5 tekrar, c8, 30 sn):

| Senaryo | p99 sessiz → aktif → izole | istek/sn sessiz → aktif → izole | api PSI (ilgili kaynak) |
|---|---|---|---|
| CPU (`cpu.weight` 1000:10) | 19.9 → **31.2** → 17.6 ms (×1.6) | 1103 → **692** → 1033 | cpu %37 → **%55** → %38 |
| Bellek (`memory.high` 400M) | 17.9 → **50.2** → 23.2 ms (×2.8) | 1096 → **664** → 1000 | major fault 1 → **47** → 1 |
| Disk (`io.max` 10 MB/s) | 14.1 → **708** → 16.1 ms (×50) | 1214 → **269** → 1138 | io %15 → **%66** → %15 |

Gözlemler:
- **Bellek tekrarları arasında büyük fark:** 1. tekrarda kernel api'nin page'lerini de swap'a attı
  (38.896 major fault, p99 723 ms); 2–5'te komşu aynı baskıyı yaptığı hâlde (RAM'de ~1.7 GB +
  swap'ta 0.5–0.7 GB) kernel ağırlıkla **komşunun kendi page'lerini** attı, api'nin sık
  kullanılan çalışma kümesi RAM'de kaldı. H11: LRU yaklaşımı (MGLRU) sıcak page'i korur.
- **3. tekrarda üç senaryoda aynı anda uç değer** (cpu/base 502, mem/isolated 225,
  io/isolated 618 ms): aynı 5 dakikada laptop kaynaklı anlık takılma. Medyan bunlardan etkilenmez.
- Komşu aktifken bile izolasyonla api'nin bekleme süresi (PSI) baseline'a döner: üç
  cgroup denetimi de amaçlandığı gibi çalışıyor.

## 4. Zorunlu işletim sistemi katmanı (A grubu)

| # | Gereksinim | Bizim çözüm |
|---|---|---|
| 1 | systemd servisi: `User=`, `Restart=on-failure`, `MemoryMax=`, `CPUQuota=`, `NoNewPrivileges`, `ProtectSystem=strict`, `PrivateTmp` | Konteynerler Quadlet ile systemd servisi. Ayrı kullanıcı, sertleştirme direktifleri |
| 2 | Router'da varsayılan DROP, yalnız gerekli portlar, red kaydı, kalıcı kurallar | `/etc/nftables.conf`: forward DROP, LAN2→Server1:8080 izin, `log prefix "DROP "`, `nftables.service` enable |
| 3 | Her gece Server2'ye yedek + geri dönüş denemesi | ✅ **Bitti (2026-12-10).** Ayrıntı aşağıda |
| 4 | İki istemciden test | ✅ **Bitti (2026-12-11).** Client1 `wrk`; Client2 Windows 11 Pro, ayrıntı aşağıda |
| 5 | Gecikme/verim ölçümü + Router'da `tc netem` | ✅ **Bitti (2026-12-11).** Ayrıntı aşağıda |
| 6 | Bir isteğin system call izi | ✅ **Bitti (2026-12-11).** `scripts/strace-request.sh`, açıklamalı iz: `results/strace/aciklama.md` |
| 7 | Kırılma testi provası (KG ve KA kartları) | Kartların içeriği bilinmiyor. **Hocadan alınacak** |

### Yedekleme (madde 3) — `configs/server1/backup/`

- **Ne:** Redis verisi (`SAVE` sonrası `dump.rdb`), Quadlet ve slice birimleri, `/etc/a11`, `/opt/a11` (kod ve ayarlar).
  `api/blob.dat` (1 GB) yedeklenmez, api açılışta kendisi üretir.
- **Nasıl:** `a11-backup.timer` her gece 03:00 (`Persistent=true`: kaçırılırsa açılışta alınır) →
  `a11-backup.service` (oneshot; `ProtectSystem=full`, `ProtectHome`, `PrivateTmp`, `NoNewPrivileges`,
  `Nice=10`, `IOSchedulingClass=idle`) → rsync ile Server2'ye `snapshots/YYYYMMDD-HHMMSS/`.
  `--link-dest` ile değişmeyen dosyalar önceki görüntüye hard link: ilk görüntü 32 dosya,
  sonrakiler 1–2 dosya aktarır; son 7 görüntü tutulur.
- **Güvenlik:** Server2'de `a11backup` sistem kullanıcısı; Server1'in anahtarı
  `command="/usr/bin/rrsync /srv/a11-backup",restrict` ile yalnız o klasörde rsync yapabilir
  (kabuk açma denemesi: `rrsync error: SSH_ORIGINAL_COMMAND does not run rsync`).
  Server2'nin host anahtarı `/etc/a11/backup/known_hosts`'ta sabit, `StrictHostKeyChecking=yes`.
- **Geri dönüş testi:** sayaç `hits=2017789` iken `FLUSHALL` + `SAVE` ile veri silindi (sayaç boş),
  `a11-restore` ile son görüntüden geri yüklendi → `hits=2017789`, api `hit=2017790` ile devam etti.
- **Yolda çıkan sorunlar:** (1) `nologin` kabuklu kullanıcıda zorunlu komut da çalışmaz →
  kabuk `/bin/sh` (anahtar yine kısıtlı). (2) rrsync `--link-dest` içinde `..` kabul etmez →
  yol kısıtlı kökten: `--link-dest=/snapshots/<önceki>`.

### Ağ gecikmesi ve kaybı (madde 5) — `configs/router/a11-netem.sh`

Router'da `/usr/local/bin/a11-netem off|delay|loss`: netem her iki LAN bacağının çıkışında
(`delay`: 10 ms ± 2 ms normal dağılım; `loss`: + %1 kayıp). Kalıcı değil (ölçüm aracı).

Ping Client1 → Server1 (200 paket): normal RTT 1.5 ms · delay 22.8 ms · loss 22.3 ms, %3.5 kayıp.

CPU senaryosu, `results/runs.csv` (`netem` sütunu), medyan (normal: 5 tekrar, netem: 3 tekrar):

| Ağ | istek/sn sessiz/aktif/izole | p99 ms sessiz/aktif/izole | api PSI cpu % |
|---|---|---|---|
| normal | 1103 / 692 / 1033 | 19.9 / 31.2 / 17.6 | 37 / 55 / 38 |
| delay | 286 / 284 / 286 | 43.8 / 44.9 / 42.8 | 9 / 18 / 12 |
| loss | 248 / 250 / 250 | 258 / 258 / 258 | 8 / 13 / 10 |

- **Little yasası (H5):** kapalı döngü, n = 8 bağlantı, W ≈ 28 ms → λ = n/W ≈ 286 istek/sn = ölçülen.
- **Ağ gecikmesi komşuyu istemciden gizler:** delay'de üç durum istemci için aynı, ama
  sunucuda api'nin CPU beklemesi komşuyla %9 → %18, izolasyonla %12. Çekişme sürüyor,
  istemci gecikmesinin içinde kayboluyor → sunucu tarafı ölçüm (PSI) gerekli.
- **Kayıp p99'u ~258 ms'ye kilitler:** Linux TCP'de yeniden iletim zaman aşımı en az
  200 ms (`TCP_RTO_MIN`); her yönde %1 kayıp isteklerin %1'inden fazlasını bu beklemeye
  düşürür → p99 ≈ 200 ms + RTT'ler, komşudan bağımsız.

### Windows istemci (madde 4) — `scripts/create-client2.ps1`, `scripts/win-client-test.ps1`

- **VM:** Windows 11 Pro (TR), UEFI + sanal TPM 2.0 + Secure Boot, 2 vCPU, 4 GB, tek NIC: LAN2.
  VirtualBox otomatik kurulum + Guest Additions (laptoptan `VBoxManage guestcontrol` ile komut).
  Ürün anahtarı Microsoft'un genel Pro kurulum anahtarı: Windows etkinleştirilmedi.
- **Sorunlar:** kurulum sonrası script Guest Additions'ı kurdu ama yeniden başlatmadı → elle
  yeniden başlatıldı. `guestcontrol` komutları UAC yüzünden kısıtlı token'la çalışır → sabit IP
  (`192.168.102.6`, gw `.251`, DNS 1.1.1.1) VM içinde yönetici PowerShell'den verildi.
- **Test** (`results/client2-windows-test.txt`; .NET HttpClient ile wrk benzeri kapalı döngü yük):
  - `tracert`: Client2 → 192.168.102.251 (Router) → 192.168.101.5 (Server1)
  - ping 20/20, ort. 1 ms · api isteği OK · Server1:22 **KAPALI** (firewall)
  - 8 bağlantı, 30 sn, CPU komşusu: sessiz 584 istek/sn p99 31.4 · aktif 572 p99 **39.5** ·
    izole 642 p99 33.0 ms
- Windows istemci Linux `wrk`'ten yavaş (istemci tarafı yükü) → api'ye daha az yük gelir,
  komşu etkisi c4'teki gibi ılımlı (grup zamanlaması hafif yükü korur), ama yön aynı.

### Sertleştirme (madde 1'in tamamlayıcısı) — `scripts/harden.sh`, 2026-12-11

Kurulumda `lab` kullanıcısına verilen genel şifresiz sudo kaldırıldı (en az yetki):

- `/etc/sudoers.d/90-lab`: yalnız deney aracı şifresiz → Server1 `a11ctl`, Router `a11-netem`;
  Server2 ve Client1'de hiçbiri. Diğer her sudo parola ister. `visudo -cf` ile doğrulanarak kurulur.
- `a11ctl` girdileri izin listesiyle sınırlı (`none|cpu|mem|io`, `base|noisy|isolated`);
  araçlar `root:root 755`.
- `/etc/ssh/sshd_config.d/01-a11.conf`: `PasswordAuthentication no`, `PermitRootLogin no`.
  İlk denemede `90-a11.conf` adı etkisiz kaldı: sshd bir ayarın **ilk** değerini kullanır ve
  `50-cloud-init.conf` parola girişine izin veriyordu → dosya `01-` ile öne alındı.
- Doğrulama: 4 VM'de parolasız genel sudo reddedildi, `sudo cat /etc/shadow` reddedildi,
  `a11ctl prepare evil base` reddedildi, parolayla SSH reddedildi; `a11ctl` / `a11-netem`
  çalışıyor, `experiment.sh` ve `strace-request.sh` (parolayı `lab/vm-password.txt`'ten
  `sudo -S` ile verir) sorunsuz.

## 5. Aşamalar

| # | Aşama | Bitti sayılır | Süre |
|---|---|---|---|
| 0 | Hazırlık: VirtualBox, Ubuntu ISO, Hyper-V kararı | VirtualBox açılıyor, ISO indirildi | 1 sa |
| 1 | VM'ler + ağ | 4 Ubuntu VM kurulu. Client1'den Server1'e ping, her VM'den internete çıkış | 3–4 sa |
| 2 | Router: NAT + nftables DROP + log | Sadece izinli trafik geçiyor, reddedilenler logda, reboot sonrası kurallar duruyor | 2 sa |
| 3 | Server1: Podman + 3 servis + systemd | Client1'den `curl 192.168.101.5:8080` cevap veriyor, reboot sonrası servisler kalkıyor | 3–4 sa |
| 4 | Ölçüm altyapısı | Tek komutla bir senaryo koşuyor, CSV oluşuyor | 2–3 sa |
| 5 | Deneyler (A/B/C × 3 senaryo + netem) | Tüm CSV'ler ve grafikler hazır | 3–4 sa |
| 6 | Yedek + restore, strace, Client2 | Timer çalıştı, restore denendi, strace çıktısı ve Windows testi var | 3 sa |
| 7 | Rapor + kırılma provası | Rapor teslim formatında, demo senaryosu baştan sona denendi | 4–5 sa |

**Toplam ~25–30 saat.**

## 6. İş bölümü

**Claude (ben)**
- Tüm config ve kod: netplan, nftables, Quadlet/slice dosyaları, api servisinin kodu, Containerfile'lar,
  ölçüm ve analiz script'leri, yedek timer'ı, netem komutları
- VirtualBox VM'lerini laptoptan `VBoxManage` ile script'le oluşturmak (sen onaylayınca)
- Hata ayıklama: çıktıyı gönderirsin, ne olduğunu ve sıradaki adımı söylerim
- Grafikler ve rapor taslağı. Her bölümün arkasındaki OS kavramını (EEVDF, reclaim, PSI) açıklamak

**Sen**
- İndirmeler ve kurulumlar: VirtualBox, Ubuntu ve Windows ISO'ları, Windows için bombardier
- VM'lerin içinde komutları çalıştırmak, çıktıyı bana göstermek, ekran görüntüleri almak
- Kararlar: teslim tarihi, rapor formatı, KG/KA kartları (hocadan öğrenilecek)
- Savunma: her şeyi anlayarak sunabilmek. Her aşamada "bu neden böyle" kısmını birlikte konuşacağız

## 7. Açık konular / riskler

- **Hocadan öğrenilecekler:** teslim tarihi, rapor formatı, KG/KA kartları, kırılma testinin nasıl yapılacağı
- **Hyper-V aktif:** VirtualBox çalışır ama yavaş olabilir (Hyper-V arka ucu). Yavaşlık ölçüm gürültüsü yaratırsa
  Hyper-V kapatılır (WSL2 de kapanır). Karar senin
- **RAM 16 GB:** 5 VM aynı anda gerekmez. Client2 sadece kendi testinde açılır
- **Rootless Podman + `io.max`:** rootless modda io controller varsayılan olarak devredilmez.
  Gerekirse systemd `Delegate=` ayarı ya da rootful Podman + `User=` ile çözeriz
- **Ölçüm tekrarlanabilirliği:** ölçüm sırasında laptopta ağır program açık olmamalı.
  Server1'in vCPU sayısı sabit kalmalı
