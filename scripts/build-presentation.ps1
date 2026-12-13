# Sunumu PowerPoint ile üretir (6 slayt, 16:9) ve slaytları PNG olarak dışa aktarır.
#   powershell -ExecutionPolicy Bypass -File scripts\build-presentation.ps1 <çıktı.pptx> [png_klasörü]
param([Parameter(Mandatory)][string]$Out, [string]$PngDir)
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Out = [IO.Path]::GetFullPath($Out)

# ---- renk paleti (RGB -> PowerPoint BGR tamsayı)
function C([string]$hex) { $r = [Convert]::ToInt32($hex.Substring(0,2),16); $g = [Convert]::ToInt32($hex.Substring(2,2),16); $b = [Convert]::ToInt32($hex.Substring(4,2),16); return $r + 256*$g + 65536*$b }
$NAVY  = C '13233A'   # baskın: koyu lacivert (terminal/çekirdek)
$INK   = C '1B2733'   # açık zeminde yazı
$MUTED = C '5B6B7A'   # ikincil yazı
$TEAL  = C '0E9F8E'   # sağlıklı / izolasyonlu
$CORAL = C 'E4572E'   # gürültülü komşu
$TINT  = C 'EEF3F7'   # kart zemini
$WHITE = C 'FFFFFF'
$ICE   = C 'B9D3E6'
$HEAD = 'Cambria'; $BODY = 'Calibri'

$app = New-Object -ComObject PowerPoint.Application
$pres = $app.Presentations.Add(0)               # pencere açmadan
$pres.PageSetup.SlideWidth = 960; $pres.PageSetup.SlideHeight = 540   # 13,33" x 7,5"
$blank = $pres.SlideMaster.CustomLayouts.Item(7) # boş düzen

function NewSlide([int]$bg) {
    $s = $pres.Slides.AddSlide($pres.Slides.Count + 1, $blank)
    $s.FollowMasterBackground = 0
    $s.Background.Fill.Solid(); $s.Background.Fill.ForeColor.RGB = $bg
    return $s
}
function T($s, [string]$text, $x, $y, $w, $h, $size, [int]$color, [string]$font = $BODY, [bool]$bold = $false, [int]$align = 1, [string]$name = '') {
    $b = $s.Shapes.AddTextbox(1, $x, $y, $w, $h)
    if ($name) { $b.Name = $name }
    $tf = $b.TextFrame; $tf.WordWrap = -1; $tf.AutoSize = 0
    $tf.MarginLeft = 0; $tf.MarginRight = 0; $tf.MarginTop = 0; $tf.MarginBottom = 0
    $r = $tf.TextRange; $r.Text = $text
    $r.Font.Name = $font; $r.Font.Size = $size; $r.Font.Color.RGB = $color; $r.Font.Bold = $(if ($bold) { -1 } else { 0 })
    $r.ParagraphFormat.Alignment = $align
    return $b
}
function Card($s, $x, $y, $w, $h, [int]$fill, [string]$name = '') {
    $c = $s.Shapes.AddShape(5, $x, $y, $w, $h)      # yuvarlatılmış dikdörtgen
    [void]$c.Adjustments.GetType().InvokeMember('Item', [Reflection.BindingFlags]::SetProperty, $null, $c.Adjustments, @(1, [single]0.06))
    $c.Fill.ForeColor.RGB = $fill; $c.Line.Visible = 0; $c.Shadow.Visible = 0
    if ($name) { $c.Name = $name }
    return $c
}
function Dot($s, $x, $y, $d, [int]$fill, [string]$label, [int]$lc = $WHITE) {
    $o = $s.Shapes.AddShape(9, $x, $y, $d, $d); $o.Fill.ForeColor.RGB = $fill; $o.Line.Visible = 0
    $r = $o.TextFrame.TextRange; $r.Text = $label; $r.Font.Name = $HEAD; $r.Font.Bold = -1; $r.Font.Size = [int][Math]::Round($d * 0.42); $r.Font.Color.RGB = $lc
    $o.TextFrame.MarginLeft = 0; $o.TextFrame.MarginRight = 0; $o.TextFrame.MarginTop = 0; $o.TextFrame.MarginBottom = 0
    return $o
}
function Title($s, [string]$text) { T $s $text 48 34 864 50 30 $INK $HEAD $true 1 'Baslik' | Out-Null }
function Foot($s, [string]$text) { T $s $text 48 506 864 18 11 $MUTED $BODY $false 1 'Kaynak' | Out-Null }
function Notes($s, [string]$text) { $s.NotesPage.Shapes.Placeholders.Item(2).TextFrame.TextRange.Text = $text }

# ============ 1. Başlık
$s = NewSlide $NAVY
T $s 'BMU1301 İşletim Sistemleri  ·  Dönem Projesi 31  ·  A grubu  ·  ★★★' 64 70 832 22 14 $ICE | Out-Null
T $s 'Gürültülü Komşu' 64 150 832 80 60 $WHITE $HEAD $true | Out-Null
T $s "Aynı çekirdeği paylaşan konteynerler birbirini ne kadar yavaşlatır,`rcgroup v2 bunu nasıl durdurur?" 64 238 832 80 24 $ICE | Out-Null
foreach ($i in 0..2) {
    $col = @($TEAL, $CORAL, $TEAL)[$i]; $lab = @('api', 'batch', 'cache')[$i]
    $c = Card $s (64 + $i * 92) 356 80 34 $col; $c.TextFrame.TextRange.Text = $lab
    $c.TextFrame.TextRange.Font.Name = $BODY; $c.TextFrame.TextRange.Font.Size = 14; $c.TextFrame.TextRange.Font.Bold = -1; $c.TextFrame.TextRange.Font.Color.RGB = $WHITE
}
T $s 'Server1 · Podman + systemd · tek çekirdek, üç konteyner' 64 400 500 20 13 $ICE | Out-Null
T $s "Hayrettin Efe AKPOLAT  ·  24080410304`rDr. Öğr. Üyesi Davut ARI  ·  24.12.2026" 64 452 600 44 14 $WHITE | Out-Null
Notes $s "(15 sn) Projem A11, gürültülü komşu. Konteynerler ayrı makine gibi görünür ama aynı çekirdeği paylaşır. Bir komşu kaynak sömürünce yanındaki servisin ne kadar yavaşladığını ölçtüm ve cgroup v2 ile durdurdum."

# ============ 2. Problem
$s = NewSlide $WHITE
Title $s 'Konteynerler ayrı makine değil: aynı çekirdeği paylaşırlar'
$pic = $s.Shapes.AddPicture((Join-Path $Root 'docs\sekil1-topoloji.png'), 0, -1, 430, 96, 482, 352)
$items = @(
    @('CPU', 'Aynı zamanlayıcı kuyruğu (EEVDF)'),
    @('RAM', 'Aynı fiziksel bellek ve swap'),
    @('Disk', 'Aynı blok G/Ç kuyruğu (50 MB/s)')
)
for ($i = 0; $i -lt 3; $i++) {
    $y = 112 + $i * 84
    Card $s 48 $y 352 68 $TINT | Out-Null
    Dot $s 62 ($y + 12) 44 $CORAL ($i + 1) | Out-Null
    T $s $items[$i][0] 122 ($y + 12) 260 22 18 $INK $HEAD $true | Out-Null
    T $s $items[$i][1] 122 ($y + 37) 270 20 14 $MUTED | Out-Null
}
T $s 'Komşu batch bunlardan birini sömürünce kurban api''nin p99 gecikmesi bozulur. Ölçüt: p99, isteklerin %99''unun altında kaldığı süre.' 48 370 352 80 15 $INK | Out-Null
Foot $s 'A topolojisi: Client1/Client2 → Router (nftables DROP, yalnız :8080) → Server1. VirtualBox, 5 VM.'
Notes $s "(40 sn) Topoloji ödevdeki A topolojisi: iki istemci, Router, Server1 ve yedek için Server2. Server1'de üç konteyner var: kurban api, Redis cache ve gürültülü komşu batch. Üçü aynı CPU zamanlayıcısını, aynı RAM'i ve aynı disk kuyruğunu paylaşıyor. Başarıyı p99 ile ölçtüm, çünkü ortalama nadir uzun beklemeleri gizler."

# ============ 3. İşletim sistemi mekanizmaları
$s = NewSlide $WHITE
Title $s 'Her kaynağın çekirdekte bir düğmesi var: cgroup v2'
$cols = @(
    @('CPU · H5', 'EEVDF her gruba ağırlığıyla orantılı pay verir', 'cpu.weight', 'api 1000 : batch 10'),
    @('Bellek · H11', 'RAM dolunca sayfalar geri alınır ve swap''a gider; LRU sıcak sayfayı korur', 'memory.high', 'batch 400 MB''ta tutulur'),
    @('Disk', 'Tüm okuma ve yazmalar aynı blok kuyruğunda bekler', 'io.max', 'batch 10 MB/s')
)
for ($i = 0; $i -lt 3; $i++) {
    $x = 48 + $i * 296
    Card $s $x 104 272 300 $TINT | Out-Null
    T $s $cols[$i][0] ($x + 20) 124 232 26 20 $INK $HEAD $true | Out-Null
    T $s $cols[$i][1] ($x + 20) 160 232 70 15 $MUTED | Out-Null
    $k = Card $s ($x + 20) 250 232 46 $NAVY
    $k.TextFrame.TextRange.Text = $cols[$i][2]; $k.TextFrame.TextRange.Font.Name = 'Consolas'; $k.TextFrame.TextRange.Font.Size = 20; $k.TextFrame.TextRange.Font.Color.RGB = $WHITE
    T $s $cols[$i][3] ($x + 20) 312 232 22 15 $TEAL $BODY $true | Out-Null
    T $s 'systemctl set-property --runtime' ($x + 20) 346 232 40 11 $MUTED 'Consolas' | Out-Null
}
Card $s 48 420 864 62 $NAVY | Out-Null
T $s 'Ölçen: PSI basınç sayaçları (cpu / memory / io.pressure) — bir grubun kaynak beklediği zaman yüzdesi. Her servis kendi systemd diliminde: /sys/fs/cgroup/a11.slice/a11-api.slice' 68 432 824 40 14 $WHITE | Out-Null
Notes $s "(45 sn) Dokunduğum mekanizmalar: CPU'da EEVDF zamanlayıcısı ve cpu.weight, bellekte geri alma, swap, LRU ve memory.high, diskte blok kuyruğu ve io.max. Her konteyner kendi systemd dilimine giriyor, ayarlar doğrudan cgroup dosyalarına yazılıyor. Bunu ölçmek için çekirdeğin PSI sayaçlarını kullandım: bir grubun kaynak beklediği süre."

# ============ 4. En önemli ölçüm
$s = NewSlide $WHITE
Title $s 'Komşu p99''u 1,6–50 kat bozdu, izolasyon geri getirdi'
$s.Shapes.AddPicture((Join-Path $Root 'docs\sekil2-p99.png'), 0, -1, 48, 100, 600, 262) | Out-Null
$stats = @(@('×50', 'disk komşusu: p99 14 → 708 ms', $CORAL), @('×1,1', 'io.max ile: 16 ms', $TEAL), @('45', 'ölçüm · 5 tekrar · iç içe sıra', $INK))
for ($i = 0; $i -lt 3; $i++) {
    $y = 104 + $i * 92
    T $s $stats[$i][0] 680 $y 232 50 42 $stats[$i][2] $HEAD $true | Out-Null
    T $s $stats[$i][1] 680 ($y + 52) 232 22 14 $MUTED | Out-Null
}
Card $s 48 392 864 70 $TINT | Out-Null
T $s 'Kalibrasyon da sonuç: 20 bağlantıda api kendi CPUQuota''sına takıldı (cpu.max frenler, cpu.weight frenlemez); bellek komşusu önce CPU yakıyordu; disk etkisi ancak 50 MB/s''lik "bulut diskinde" göründü.' 68 404 824 50 15 $INK | Out-Null
Foot $s 'wrk -t2 -c8 -d30s, Client1 → Router → Server1 · medyan, 5 tekrar · results/runs.csv'
Notes $s "(45 sn) En önemli ölçüm: komşu aktifken p99 CPU'da 1,6, bellekte 2,8, diskte 50 kat arttı. İzolasyonla üçü de komşusuz düzeyin 0,9 ile 1,3 katına döndü. 45 ölçüm, 5 tekrar, durumlar iç içe ölçüldü çünkü laptop zamanla kayıyordu. Kalibrasyon da öğretici oldu: örneğin mutlak kota cpu.max servisi kendi kendine frenliyor, göreli pay cpu.weight frenlemiyor."

# ============ 5. Nedeni çekirdek söylüyor
$s = NewSlide $WHITE
Title $s 'Nedeni istemci değil, çekirdeğin sayaçları söylüyor'
$rows = @(
    @('Disk', 'api diski bekleme süresi (PSI io)', '%15', '%66', '%15'),
    @('Bellek', 'api major page fault (medyan)', '1', '47', '1'),
    @('CPU', 'api CPU bekleme süresi (PSI cpu)', '%37', '%55', '%38')
)
T $s 'sessiz' 552 100 100 20 13 $MUTED $BODY $true 2 | Out-Null
T $s 'komşu aktif' 672 100 110 20 13 $CORAL $BODY $true 2 | Out-Null
T $s 'izolasyonlu' 792 100 110 20 13 $TEAL $BODY $true 2 | Out-Null
for ($i = 0; $i -lt 3; $i++) {
    $y = 126 + $i * 62
    Card $s 48 $y 864 52 $TINT | Out-Null
    T $s $rows[$i][0] 68 ($y + 14) 100 24 18 $INK $HEAD $true | Out-Null
    T $s $rows[$i][1] 170 ($y + 17) 370 22 15 $MUTED | Out-Null
    T $s $rows[$i][2] 552 ($y + 12) 100 28 22 $INK $HEAD $true 2 | Out-Null
    T $s $rows[$i][3] 672 ($y + 12) 110 28 22 $CORAL $HEAD $true 2 | Out-Null
    T $s $rows[$i][4] 792 ($y + 12) 110 28 22 $TEAL $HEAD $true 2 | Out-Null
}
$facts = @(
    @('kill -9 api', 'systemd 5,2 sn''de geri getirdi'),
    @('Komşuya bellek sınırı', 'OOM yalnız komşunun cgroup''unda'),
    @('Router linki 5 sn kapalı', 'istemci 6,1 sn sonra toparlandı')
)
for ($i = 0; $i -lt 3; $i++) {
    $x = 48 + $i * 296
    Card $s $x 330 272 92 $NAVY | Out-Null
    T $s $facts[$i][0] ($x + 18) 346 236 24 17 $WHITE $HEAD $true | Out-Null
    T $s $facts[$i][1] ($x + 18) 378 236 40 14 $ICE | Out-Null
}
T $s 'strace: accept4 → read → pread64 (~4,5 ms, isteğin en pahalı adımı) → Redis INCR → write. fork yok: Go 11 thread''lik havuzda goroutine çalıştırır.' 48 440 864 44 14 $INK | Out-Null
Notes $s "(35 sn) İstemci yavaşladığını görür ama nedenini görmez. Nedeni çekirdeğin sayaçları söylüyor: disk senaryosunda api zamanının yüzde 66'sını diski bekleyerek geçiriyor, izolasyonla 15'e iniyor. Hata altında da denedim: api'yi öldürünce systemd 5 saniyede geri getirdi, komşuya bellek sınırı koyunca OOM killer sadece komşuyu vurdu. strace bir isteğin en pahalı adımının disk okuması olduğunu gösteriyor."

# ============ 6. Canlı demo
$s = NewSlide $NAVY
T $s 'Canlı demo: komşuyu sal, sonra dizginle' 48 34 864 50 30 $WHITE $HEAD $true 1 'Baslik' | Out-Null
$steps = @(
    @('Sessiz', 'sudo a11ctl prepare io base', 'p99 ≈ 15–20 ms'),
    @('Komşu diski boğar', 'sudo a11ctl prepare io noisy', 'p99 ≈ 0,5–1 sn'),
    @('io.max ile dizginle', 'sudo a11ctl prepare io isolated', 'p99 ≈ 15–30 ms'),
    @('Çekirdeğe sor', 'head -1 .../a11-api.slice/io.pressure', 'avg10 ↑ sonra ↓')
)
for ($i = 0; $i -lt 4; $i++) {
    $y = 108 + $i * 78
    Dot $s 48 ($y + 6) 46 @($TEAL, $CORAL, $TEAL, $ICE)[$i] ($i + 1) @($WHITE, $WHITE, $WHITE, $NAVY)[$i] | Out-Null
    T $s $steps[$i][0] 112 ($y + 4) 300 24 19 $WHITE $HEAD $true | Out-Null
    T $s $steps[$i][1] 112 ($y + 32) 470 20 14 $ICE 'Consolas' | Out-Null
    T $s $steps[$i][2] 640 ($y + 12) 272 30 22 @($TEAL, $CORAL, $TEAL, $ICE)[$i] $HEAD $true 3 | Out-Null
}
T $s 'Tek komut: bash scripts/demo.sh  (her adımda Client1''den 10 sn wrk)   ·   Kırılma testi VM anlık görüntüsü üzerinde' 48 438 864 40 14 $ICE | Out-Null
T $s 'github.com/hayrettinES/BMU1301-A11-gurultulu-komsu' 48 488 864 22 14 $WHITE $BODY $true | Out-Null
Notes $s "(80 sn demo) Client1'de wrk açık. Önce komşu sessizken p99 15-20 ms. Sonra a11ctl ile disk komşusunu başlatıyorum: p99 yarım ile 1 saniye arasına çıkıyor (provalar: 21 -> 493 -> 22 ms ve 18 -> 1000 -> 28 ms). Ardından io.max ile komşuyu 10 MB/s'ye sınırlıyorum: p99 tekrar 15-30 ms'ye iniyor. Her adımdan sonra api diliminin io.pressure dosyasındaki 'some avg10' değerini okuyorum: son 10 saniyede api'nin diski beklediği yüzde; provada yaklaşık 9 -> 56 -> 16. Kalan 3 dakika kırılma testi ve sorular; anlık görüntü hazır."

$pres.SaveAs($Out)
$pdf = [IO.Path]::ChangeExtension($Out, '.pdf'); $pres.SaveAs($pdf, 32)
if ($PngDir) {
    New-Item -ItemType Directory -Force $PngDir | Out-Null
    for ($i = 1; $i -le $pres.Slides.Count; $i++) { $pres.Slides.Item($i).Export((Join-Path ([IO.Path]::GetFullPath($PngDir)) "slayt-$i.png"), 'PNG', 1600, 900) }
}
"slayt: $($pres.Slides.Count) -> $Out ; $pdf"
$pres.Close(); $app.Quit()
