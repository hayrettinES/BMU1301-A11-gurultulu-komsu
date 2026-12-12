"""BMU1301 rapor şablonunu (docx) doldurur: kapak, proje bilgileri, PÇ tablosu, 1–6. bölümler,
kaynaklar, ek. Şablonun XML'i korunur; yalnız yer tutucular ve yönerge paragrafları değişir.

  python scripts/build-report.py <şablon.docx> <çıktı.docx>

Sayılar results/runs.csv'den hesaplanır (ortalama ± örneklem std. sapması, medyan)."""
import csv
import re
import shutil
import statistics as st
import sys
import tempfile
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
ROOT = Path(__file__).resolve().parent.parent
TEMPLATE, OUT = Path(sys.argv[1]), Path(sys.argv[2])

# ---------------------------------------------------------------- XML yardımcıları
FONT = '<w:rFonts w:ascii="Times New Roman" w:cs="Times New Roman" w:eastAsia="Times New Roman" w:hAnsi="Times New Roman"/>'
MONO = '<w:rFonts w:ascii="Consolas" w:cs="Consolas" w:eastAsia="Consolas" w:hAnsi="Consolas"/>'


def esc(s):
    return s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')


def run(t, bold=False, italic=False, code=False, size=None):
    rpr = (MONO if code else FONT) + ('<w:b/><w:bCs/>' if bold else '') + ('<w:i/><w:iCs/>' if italic else '')
    sz = size or (21 if code else None)
    if sz:
        rpr += f'<w:sz w:val="{sz}"/><w:szCs w:val="{sz}"/>'
    return f'<w:r><w:rPr>{rpr}</w:rPr><w:t xml:space="preserve">{esc(t)}</w:t></w:r>'


def runs(md, size=None):
    """**kalın**, `kod`, _italik_ işaretli satırı run'lara çevirir."""
    out = []
    for part in re.split(r'(\*\*.+?\*\*|`.+?`|_[^_]+?_)', md):
        if not part:
            continue
        if part.startswith('**'):
            out.append(run(part[2:-2], bold=True, size=size))
        elif part.startswith('`'):
            out.append(run(part[1:-1], code=True, size=(size - 2 if size else None)))
        elif part.startswith('_') and part.endswith('_') and len(part) > 2:
            out.append(run(part[1:-1], italic=True, size=size))
        else:
            out.append(run(part, size=size))
    return ''.join(out)


def P(md, jc='both', after=None, keep=False, ind=None, size=None):
    ppr = ('<w:keepNext/>' if keep else '')
    if after is not None:
        ppr += f'<w:spacing w:after="{after}"/>'
    if ind:
        ppr += ind
    ppr += f'<w:jc w:val="{jc}"/>'
    return f'<w:p><w:pPr>{ppr}</w:pPr>{runs(md, size)}</w:p>'


def bullets(items):
    ind = '<w:ind w:left="360" w:hanging="240"/>'
    return ''.join(P('– ' + it, after=60, ind=ind) for it in items)


def numbered(items):
    ind = '<w:ind w:left="360" w:hanging="300"/>'
    return ''.join(P(f'{i}. ' + it, after=60, ind=ind) for i, it in enumerate(items, 1))


def sub(title):  # şablonun "Kurulum ve çalıştırma" alt başlık biçimi
    return (f'<w:p><w:pPr><w:keepNext/><w:spacing w:after="60" w:before="160"/><w:jc w:val="left"/></w:pPr>'
            f'{run(title, bold=True)}</w:p>')


def caption(t):  # şablonun "Şekil 1." / "Tablo 1." biçimi
    return (f'<w:p><w:pPr><w:keepNext/><w:spacing w:after="160" w:before="80"/><w:jc w:val="center"/></w:pPr>'
            f'{run(t, bold=True, size=20)}</w:p>')


def fig_caption(t):  # şekil başlığı şeklin altında: sonraki paragrafa bağlanmaz
    return (f'<w:p><w:pPr><w:spacing w:after="200" w:before="60"/><w:jc w:val="center"/></w:pPr>'
            f'{run(t, bold=True, size=20)}</w:p>')


def code_block(lines):
    out = []
    for i, ln in enumerate(lines):
        last = i == len(lines) - 1
        after = 160 if last else 0
        keep = '' if last else '<w:keepNext/><w:keepLines/>'
        out.append(f'<w:p><w:pPr>{keep}<w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/><w:spacing w:after="{after}" w:line="240"/>'
                   f'<w:ind w:left="113" w:right="113"/><w:jc w:val="left"/></w:pPr>{run(ln if ln else " ", code=True, size=17)}</w:p>')
    return ''.join(out)


BORDERS = ('<w:tblBorders><w:top w:val="single" w:color="808080" w:sz="4"/><w:left w:val="single" w:color="808080" w:sz="4"/>'
           '<w:bottom w:val="single" w:color="808080" w:sz="4"/><w:right w:val="single" w:color="808080" w:sz="4"/>'
           '<w:insideH w:val="single" w:color="808080" w:sz="4"/><w:insideV w:val="single" w:color="808080" w:sz="4"/></w:tblBorders>')
MAR = ('<w:tcMar><w:top w:type="dxa" w:w="60"/><w:left w:type="dxa" w:w="100"/><w:bottom w:type="dxa" w:w="60"/>'
       '<w:right w:type="dxa" w:w="100"/></w:tcMar>')


def cell(md, w, head=False, jc='left', size=19):
    shd = '<w:shd w:fill="E8EEF7" w:color="auto" w:val="clear"/>' if head else ''
    paras = ''.join(f'<w:p><w:pPr><w:spacing w:after="0" w:line="240"/><w:jc w:val="{jc}"/></w:pPr>'
                    f'{runs("**" + ln + "**" if head else ln, size)}</w:p>' for ln in md.split('\n'))
    return f'<w:tc><w:tcPr><w:tcW w:type="dxa" w:w="{w}"/>{shd}{MAR}<w:vAlign w:val="center"/></w:tcPr>{paras}</w:tc>'


def table(widths, header, rows, jcs=None, size=19):
    assert sum(widths) == 9072, sum(widths)
    jcs = jcs or ['left'] * len(widths)
    grid = ''.join(f'<w:gridCol w:w="{w}"/>' for w in widths)
    hdr = '<w:tr><w:trPr><w:cantSplit/><w:tblHeader/></w:trPr>' + ''.join(cell(h, w, True, size=size) for h, w in zip(header, widths)) + '</w:tr>'
    body = ''.join('<w:tr><w:trPr><w:cantSplit/></w:trPr>' + ''.join(cell(c, w, jc=j, size=size) for c, w, j in zip(r, widths, jcs)) + '</w:tr>' for r in rows)
    return f'<w:tbl><w:tblPr><w:tblW w:type="dxa" w:w="9072"/>{BORDERS}</w:tblPr><w:tblGrid>{grid}</w:tblGrid>{hdr}{body}</w:tbl>' + P('', after=0)


def image(rid, pid, name, cx_in, px_w, px_h):
    cx = int(cx_in * 914400); cy = int(cx * px_h / px_w)
    return ('<w:p><w:pPr><w:keepNext/><w:spacing w:after="0"/><w:jc w:val="center"/></w:pPr><w:r><w:drawing>'
            f'<wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="{cx}" cy="{cy}"/><wp:docPr id="{pid}" name="{name}"/>'
            '<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/></wp:cNvGraphicFramePr>'
            '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
            f'<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="{pid}" name="{name}"/><pic:cNvPicPr/></pic:nvPicPr>'
            f'<pic:blipFill><a:blip r:embed="{rid}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
            f'<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
            '</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>')


def fill(xml, old, new):
    """Yer tutucuyu değiştirir; o run'daki gri renk ve italiği kaldırır (yer tutucu biçimi)."""
    i = xml.find(old)
    assert i >= 0, old
    rs = xml.rfind('<w:r>', 0, i); re_ = xml.find('</w:r>', i) + 6
    r = xml[rs:re_].replace(old, esc(new))
    r = re.sub(r'<w:color w:val="7F7F7F"/>', '', r).replace('<w:i/>', '').replace('<w:iCs/>', '')
    return xml[:rs] + r + xml[re_:]


def check_box(xml, n):
    """n'inci (0'dan) onay kutusunu işaretler."""
    parts = xml.split('<w:sdt>')
    p = parts[n + 1]
    p = p.replace('<w14:checked w14:val="0"/>', '<w14:checked w14:val="1"/>', 1).replace('w:char="2610"', 'w:char="2612"', 1)
    parts[n + 1] = p
    return '<w:sdt>'.join(parts)


# ---------------------------------------------------------------- ölçüm istatistikleri
rows = [r for r in csv.DictReader(open(ROOT / 'results/runs.csv', encoding='utf-8'))]
camp = [r for r in rows if r['netem'] == 'off']


def g(scn, state, col, net='off'):
    return [float(r[col]) for r in rows if r['scenario'] == scn and r['state'] == state and r['netem'] == net]


def tr(x, nd=1):
    return f'{x:,.{nd}f}'.replace(',', ' ').replace('.', ',')


def msd(v, nd=1):
    return tr(st.mean(v), nd), tr(st.stdev(v), nd), tr(st.median(v), nd)


SCN = [('cpu', 'CPU'), ('mem', 'Bellek'), ('io', 'Disk')]
STATE = [('base', 'kom. sessiz'), ('noisy', 'kom. aktif'), ('isolated', 'izolasyonlu')]
res_rows = []
for s, sname in SCN:
    for k, kname in STATE:
        v = g(s, k, 'p99_ms'); m, sd, md = msd(v)
        res_rows.append([f'p99 · {sname}', kname, str(len(v)), m, sd, md, 'ms'])
for s, sname in SCN:
    for k, kname in STATE:
        v = g(s, k, 'rps'); m, sd, md = msd(v, 0)
        res_rows.append([f'Verim · {sname}', kname, str(len(v)), m, sd, md, 'istek/sn'])
med = {(s, k): st.median(g(s, k, 'p99_ms')) for s, _ in SCN for k, _ in STATE}
ratio = {s: med[(s, 'noisy')] / med[(s, 'base')] for s, _ in SCN}
iso_ratio = {s: med[(s, 'isolated')] / med[(s, 'base')] for s, _ in SCN}
psi = {(s, k): st.median(g(s, k, {'cpu': 'api_psi_cpu_pct', 'mem': 'api_majfault', 'io': 'api_psi_io_pct'}[s])) for s, _ in SCN for k, _ in STATE}

# ---------------------------------------------------------------- bölüm içerikleri
REPO = 'https://github.com/hayrettinES/BMU1301-A11-gurultulu-komsu'

OZET = P(
    'Aynı Linux çekirdeğini paylaşan konteynerlerden biri kaynak sömürdüğünde komşusu yavaşlar (gürültülü komşu). '
    'Bu projede VirtualBox üzerinde beş makinelik A topolojisi kuruldu; Server1\'de üç servis Podman ile systemd '
    'dilimlerinde çalıştırıldı, Client1 Router üzerinden yük üretti. Komşu konteyner CPU, bellek ya da diski '
    'sömürürken kurban servisin p99 gecikmesi 5 tekrarla ölçüldü, ardından cgroup v2 denetimleriyle (cpu.weight, '
    f'memory.high, io.max) izolasyon kuruldu. Komşu, p99 medyanını CPU\'da {tr(ratio["cpu"])}, bellekte {tr(ratio["mem"])}, '
    f'diskte {tr(ratio["io"], 0)} kat artırdı; izolasyon üç senaryoda da p99\'u komşusuz düzeyin {tr(min(iso_ratio.values()))}–'
    f'{tr(max(iso_ratio.values()))} katına indirdi. Çekirdeğin basınç sayaçları (PSI) nedeni doğruladı: disk senaryosunda '
    f'api\'nin diski beklediği süre zamanın %{tr(psi[("io","base")],0)} düzeyinden %{tr(psi[("io","noisy")],0)} düzeyine çıktı. A grubunun yedi zorunlu maddesi '
    've hata altındaki davranış (öldürülen süreç, bellek sınırı, ağ kesintisi) de denendi.')

GIRIS = (
    P('Konteynerler ayrı sanal makine değildir: aynı çekirdeğin zamanlayıcısını, belleğini ve blok G/Ç kuyruğunu '
      'paylaşırlar. Bu yüzden bir konteyner kaynak sömürdüğünde aynı makinedeki servisin gecikmesi bozulur. Bulut '
      'sağlayıcılarında ve Kubernetes kümelerinde bu durum "gürültülü komşu" (noisy neighbor) olarak bilinir; Kubernetes '
      'kaynak QoS sınıfları (Guaranteed, Burstable, BestEffort) bu sorunu cgroup sınırlarıyla çözer [8].')
    + P('**Amaç:** komşunun etkisini kurban servisin **p99 gecikmesiyle** ölçmek ve etkiyi cgroup v2 ile gidermek. '
        'p99, isteklerin %99\'unun altında kaldığı süredir; ortalama nadir uzun beklemeleri gizler, kullanıcının gördüğü '
        'kötü deneyim ise kuyruğun ucundadır.')
    + P('**Kapsam:** CPU, bellek ve disk için ayrı ayrı "komşu sessiz / komşu aktif / izolasyonlu" ölçümü; A grubunun '
        'zorunlu katmanı (systemd servisi, güvenlik duvarı, yedek, iki istemci, tc netem, strace); hata altında deneme. '
        '**Kapsam dışı:** gerçek bir Kubernetes kümesi kurulmadı; QoS sınıfları cgroup dilimleriyle elle modellendi. '
        'Ağ bant genişliği (komşunun ağı sömürmesi) ölçülmedi.')
    + P('**Başarı ölçütü:** (1) her senaryoda komşu, p99 medyanını en az 1,5 kat artırmalı (etki ölçülebilir olmalı); '
        '(2) izolasyonla p99 medyanı komşusuz düzeyin en çok 1,5 katına dönmeli; (3) ölçümler en az 5 tekrarlı olmalı.'))

TABLO1 = table(
    [1300, 3000, 900, 900, 2972],
    ['VM', 'İşletim sistemi', 'vCPU', 'RAM', 'Rol'],
    [['Router', 'Ubuntu Server 26.04, kernel 7.0', '1', '1 GB', 'Yönlendirme, NAT, nftables, tc netem'],
     ['Server1', 'Ubuntu Server 26.04', '4', '3 GB', 'api, cache, batch (Podman); disk 50 MB/s'],
     ['Server2', 'Ubuntu Server 26.04', '1', '1 GB', 'Yedek hedefi (rsync, rrsync)'],
     ['Client1', 'Ubuntu Server 26.04', '2', '1 GB', 'wrk ile yük ve ölçüm'],
     ['Client2', 'Windows 11 Pro', '2', '4 GB', 'Windows istemci testi']],
    jcs=['left', 'left', 'center', 'center', 'left'])

TASARIM_A = (
    P('Proje beş işletim sistemi mekanizmasına dokunur:')
    + bullets([
        '**cgroup v2:** her servis kendi systemd dilimindedir (`a11-api.slice` vb.); dilim ayarları çekirdekte '
        '`/sys/fs/cgroup/a11.slice/...` altındaki `cpu.weight`, `cpu.max`, `memory.high`, `memory.max`, `io.max` dosyalarına yazılır [3, 6].',
        '**CPU zamanlama (H5):** Linux 6.6+ EEVDF zamanlayıcısı [5] her gruba ağırlığıyla orantılı pay verir; `cpu.weight` '
        'göreli pay, `cpu.max` mutlak kotadır. Kapalı döngü yükte verim Little yasasına uyar (λ = n / W) [11].',
        '**Bellek (H11):** RAM dolunca çekirdek sayfaları geri alır (reclaim) ve swap\'a yazar; LRU yaklaşımı (MGLRU) sık kullanılan '
        'sayfayı korumaya çalışır. `memory.high` aşıldığında geri alma yalnız o grubun sayfalarından yapılır; `memory.max` + swap yoksa OOM killer devreye girer.',
        '**Blok G/Ç ve dosya:** api her istekte `O_DIRECT` ile sayfa önbelleğini atlayıp diskten okur; `io.max` grubun MB/s hızını sınırlar.',
        '**Ölçüm ve gözlem:** PSI basınç sayaçları (`cpu/memory/io.pressure`) bir grubun kaynak beklediği süreyi verir [4]; '
        '`strace` bir isteğin system call\'larını (socket, epoll, pread64, futex) gösterir.',
    ])
    + P('Konteynerler ayrıcalıksız kullanıcıyla, `NoNewPrivileges` ve tüm yetenekler (capability) düşürülmüş olarak çalışır; '
        'izolasyonun kalanı (süreç, ağ, dosya sistemi görünümü) çekirdeğin ad alanlarıyla (namespace) sağlanır.')
    + P('Mimari Şekil 1\'dedir. LAN1 ve LAN2 VirtualBox iç ağlarıdır; istemci trafiği yalnız Router üzerinden geçer ve Router\'ın '
        'güvenlik duvarı LAN2\'den Server1\'e yalnız TCP 8080\'e izin verir. Makineler Tablo 1\'dedir.', keep=True))

TASARIM_B = (
    P('Server1\'de üç servis vardır ve Kubernetes QoS sınıflarına eşlenmiştir: **api** (kurban, Go, HTTP :8080; Guaranteed: '
      '`CPUQuota=300%`, `MemoryMax=1G`), **cache** (Redis 7; Burstable: `MemoryMax=512M`), **batch** (stress-ng ile komşu; '
      'BestEffort: bilerek sınırsız). api her istekte dört kaynağa da biraz dokunur, böylece komşu hangi kaynağı sömürürse '
      'sömürsün etkisi gecikmede görünür: 256 KB SHA-256 (CPU), 256 MB çalışma kümesinden rastgele 64 sayfa (bellek), '
      '1 GB dosyadan rastgele 4 KB `O_DIRECT` okuma ve log yazma (disk), Redis `INCR` (ağ).')
    + P('Laptop: Intel i5-14500HX, 16 GB RAM, Windows 11, VirtualBox 7.2 (VT-x). Disk çekişmesinin görünmesi için Server1\'in '
        'sanal diski VirtualBox bant genişliği grubuyla 50 MB/s\'ye sınırlandı; bu, IOPS ve MB/s sınırıyla satılan bir bulut diskini taklit eder.'))

GERCEK = (
    P('**Dil ve araçlar:** api Go 1.24 (yalnız standart kütüphane); kurulum ve ölçüm betikleri Bash ve PowerShell; analiz Python. '
      'Konteynerler Podman 5.7 Quadlet birimleriyle systemd servisi olarak çalışır; VM\'ler VirtualBox otomatik kurulumuyla '
      '(`scripts/create-vms.ps1`) betikle kurulur. Kodun tamamı depodadır: ' + REPO + '.')
    + P('**Kod 1 — servis ve dilim (Quadlet).** Konteyner bir systemd servisidir; `Slice=` onu kendi cgroup dilimine koyar:', keep=True)
    + code_block([
        '# /etc/containers/systemd/api.container  ->  api.service',
        '[Container]',
        'Image=localhost/a11-api:latest',
        'PublishPort=8080:8080',
        'User=65534:65534',
        'NoNewPrivileges=true',
        'ReadOnly=true',
        'DropCapability=ALL',
        '[Service]',
        'Slice=a11-api.slice        # MemoryMax=1G, CPUQuota=300% bu dilimde',
        'Restart=on-failure',
    ])
    + P('**Kod 2 — izolasyon (büküm).** `a11ctl` her senaryoda yalnız o kaynağın denetimini, kalıcı olmayan biçimde açar:', keep=True)
    + code_block([
        'isolate() {',
        '  case "$1" in',
        '    cpu) systemctl set-property --runtime a11-api.slice   CPUWeight=1000',
        '         systemctl set-property --runtime a11-batch.slice CPUWeight=10 ;;',
        '    mem) systemctl set-property --runtime a11-batch.slice MemoryHigh=400M ;;',
        '    io)  systemctl set-property --runtime a11-batch.slice \\',
        '           "IOReadBandwidthMax=/dev/sda 10M" "IOWriteBandwidthMax=/dev/sda 10M" ;;',
        '  esac',
        '}',
    ])
    + P('**Kod 3 — kurban servisin bellek ve disk işi (Go).** Swap\'a atılmış sayfaya erişim major page fault olur; `O_DIRECT` okuma disk kuyruğuna girer:', keep=True)
    + code_block([
        'func memWork(r *rand.Rand) (x byte) {        // 256 MB çalışma kümesi',
        '    pages := len(workingSet) / pageSize',
        '    for i := 0; i < pageTouch; i++ {         // istek başına 64 sayfa',
        '        x ^= workingSet[r.Intn(pages)*pageSize]',
        '    }',
        '    return x',
        '}',
        'func diskRead(r *rand.Rand) (byte, error) { // O_DIRECT: sayfa önbelleği yok',
        '    buf := alignedPool.Get().([]byte)        // 4096\'ya hizalı tampon',
        '    defer alignedPool.Put(buf)',
        '    _, err := dataFile.ReadAt(buf, r.Int63n(dataPages)*pageSize)',
        '    return buf[0], err',
        '}',
    ])
    + P('**Bükümün uygulanması.** Komşu `MODE=cpu|mem|io` ile seçilir: `stress-ng --cpu 0` (4 çekirdek), `--vm 1 --vm-bytes 2200M` '
        '(Server1\'in 2,6 GB RAM\'ini doldurur), `--hdd 4 --hdd-opts direct`. `experiment.sh` her ölçümde durumu kurar, Client1\'de '
        '`wrk -t2 -c8 -d30s --latency` çalıştırır ve öncesi/sonrası cgroup sayaçlarını (`cpu.stat`, PSI, `memory.stat`, `memory.events`, '
        '`io.stat`) okur; `campaign.sh` durumları iç içe ve her tekrarda döndürülmüş sırayla ölçer (5 × 3 × 3 = 45 ölçüm, 74 dk).', jc='left')
    + P('**Kalibrasyon.** Ölçülen şeyin gerçekten hedeflenen kaynak olması için dört düzeltme gerekti: (1) yük 8 bağlantıya '
        'çekildi, çünkü 20 bağlantıda api kendi `CPUQuota` sınırına dayandı (365 dönemin 139\'unda frenlendi, p99 224 ms); '
        '(2) bellek komşusu ilk hâlinde CPU yakıyordu (api PSI mem %0) ve stress-ng\'de `--vm-bytes` toplamdır; tek işçi 2200 MB\'a '
        'geçildi, her ölçümden önce swap boşaltıldı; (3) disk komşusu VirtualBox `fsync`\'i yok saydığı ve laptop NVMe diski hızlı '
        'olduğu için etkisizdi; api\'ye `O_DIRECT` okuma eklendi ve disk 50 MB/s\'ye sınırlandı; (4) laptoptan gelen yavaş kayma '
        '(taban 2000 → 1400 istek/sn) için durumlar iç içe ölçüldü. Ayrıntılar depodaki `PLAN.md` dosyasındadır.', jc='left'))

res_widths = [1810, 1480, 680, 1270, 1220, 1270, 1342]
TABLO2 = table(res_widths, ['Ölçüm', 'Koşul', 'n', 'Ortalama', 'Std. sapma', 'Medyan', 'Birim'], res_rows,
               jcs=['left', 'left', 'center', 'right', 'right', 'right', 'left'], size=18)

net = []
for n, nname in (('off', 'normal'), ('delay', '+10 ms her yön'), ('loss', '+ %1 kayıp')):
    for k, kname in STATE:
        v99 = [float(r['p99_ms']) for r in rows if r['scenario'] == 'cpu' and r['state'] == k and r['netem'] == n]
        vr = [float(r['rps']) for r in rows if r['scenario'] == 'cpu' and r['state'] == k and r['netem'] == n]
        vp = [float(r['api_psi_cpu_pct']) for r in rows if r['scenario'] == 'cpu' and r['state'] == k and r['netem'] == n]
        net.append([nname, kname, str(len(v99)), tr(st.median(vr), 0), tr(st.median(v99)), tr(st.median(vp), 0)])
TABLO3 = table([1900, 1600, 700, 1550, 1550, 1772], ['Ağ (Router netem)', 'Koşul', 'n', 'istek/sn (medyan)', 'p99 ms (medyan)', 'api CPU PSI %'],
               net, jcs=['left', 'left', 'center', 'right', 'right', 'right'], size=18)

TABLO4 = table(
    [1900, 3300, 3872],
    ['Hata', 'Ne yapıldı', 'Sonuç ve teşhis'],
    [['Öldürülen süreç', 'api\'nin ana süreci `kill -9`; Client1 api\'yi 0,2 sn\'de bir yokladı',
      'systemd `status=137` gördü, `RestartSec=2` sonra yeniden başlattı (`NRestarts=1`); istemci **5,2 sn** cevap alamadı, sonra kendiliğinden düzeldi'],
     ['Bellek sınırı, swap açık', 'Komşuya `MemoryMax=300M`, komşu 2200 MB ister',
      '`memory.events max=4291`, OOM yok: çekirdek sayfaları swap\'a yazdı; swap aynı 50 MB/s diskte olduğundan api p99 **222 ms**. Sınır, baskıyı belleğe değil diske kaydırdı'],
     ['Bellek sınırı, swap kapalı', 'Ayrıca `MemorySwapMax=0`',
      'OOM killer yalnız komşunun grubunda çalıştı (`constraint=CONSTRAINT_MEMCG, oom_memcg=/a11.slice/a11-batch.slice`, 40 öldürme); api `oom_kill=0`, p99 37 ms'],
     ['Ağ kesintisi', 'Router\'ın LAN1 bacağı 5,1 sn kapatıldı (`ip link set enp0s8 down`)',
      'İstemci **6,1 sn** hata aldı (4 yoklama); bağlantı gelince TCP kendiliğinden toparlandı'],
     ['Veri kaybı', 'Redis `FLUSHALL`, ardından `a11-restore`',
      'Server2\'deki son görüntüden sayaç `hits=2017789` geri geldi, api kaldığı yerden devam etti'],
     ['Yeniden açılış', 'Laptop ve tüm VM\'ler kapatılıp açıldı',
      'Servisler, nftables kuralları ve yedek zamanlayıcısı kendiliğinden kalktı; kaçırılan 03:00 yedeği `Persistent=true` ile açılışta alındı']],
    size=18)

TEST = (
    P('**Koşul.** Client1 → Router → Server1, `wrk -t2 -c8 -d30s`; her durum **5 tekrar**, durumlar iç içe ve sırası döndürülerek '
      'ölçüldü. Tablo 2 ortalama ± örneklem standart sapmasını ve medyanı verir. 3. tekrarda aynı beş dakikada üç farklı senaryoda '
      'birden uç değer görüldü (CPU/sessiz 502 ms, bellek/izole 225 ms, disk/izole 618 ms): bu, laptop kaynaklı anlık bir '
      'takılmadır ve ortalama ile standart sapmayı şişirir. Bu yüzden karşılaştırma **medyanla** yapıldı; uç değerler atılmadı.')
    + caption('Tablo 2. Ölçüm sonuçları (results/runs.csv, 2026-12-10)') + TABLO2
    + image('rIdA11p99', 902, 'sekil2-p99.png', 6.2, 1344, 586)
    + fig_caption('Şekil 2. p99 medyanının komşu sessiz duruma göre katı (logaritmik eksen)')
    + P(f'Şekil 2 sonucu özetler: komşu p99\'u CPU\'da ×{tr(ratio["cpu"])}, bellekte ×{tr(ratio["mem"])}, diskte ×{tr(ratio["io"])} '
        f'artırdı; izolasyonla oran ×{tr(iso_ratio["cpu"])}, ×{tr(iso_ratio["mem"])} ve ×{tr(iso_ratio["io"])} oldu. Nedenler çekirdek '
        'sayaçlarından okundu:')
    + bullets([
        f'**CPU:** api\'nin CPU bekleme süresi (PSI cpu) %{tr(psi[("cpu","base")],0)} → %{tr(psi[("cpu","noisy")],0)} → %{tr(psi[("cpu","isolated")],0)}. '
        '`cpu.weight` 1000:10 ile EEVDF çekişmede payı api\'ye verdi; komşu boştaki çekirdekleri kullanmaya devam etti (%297 → %206 CPU).',
        f'**Bellek:** api\'nin major page fault sayısı (medyan) {tr(psi[("mem","base")],0)} → {tr(psi[("mem","noisy")],0)} → {tr(psi[("mem","isolated")],0)}. '
        'İlk tekrarda çekirdek api\'nin sayfalarını da swap\'a attı (38 896 fault, p99 723 ms); 2–5. tekrarlarda ise ağırlıkla komşunun '
        'sayfalarını attı ve api\'nin sık kullanılan çalışma kümesi RAM\'de kaldı: LRU yaklaşımı (MGLRU) sıcak sayfayı korudu. '
        '`memory.high` ile geri alma komşunun kendi sayfalarından yapıldı (yaklaşık 5 000 `high` olayı).',
        f'**Disk:** api\'nin disk bekleme süresi (PSI io) %{tr(psi[("io","base")],0)} → %{tr(psi[("io","noisy")],0)} → %{tr(psi[("io","isolated")],0)}. '
        'strace izinde bir isteğin ~13 ms\'sinin ~4,5 ms\'si tek `pread64` çağrısıdır; komşu 50 MB/s\'lik diski doldurunca bu okuma '
        'kuyrukta bekler. `io.max` komşuyu 58\'den 13 MB/s\'ye indirdi.',
    ])
    + sub('Ağ koşulları (tc netem)')
    + P('Router\'ın iki LAN bacağına her yönde 10 ms ± 2 ms gecikme, ardından %1 kayıp eklendi (Client1 → Server1 ping: 1,5 ms → 22,8 ms). '
        'Gecikmeli ağda verim Little yasasıyla birebir örtüştü: n = 8, W ≈ 28 ms → λ ≈ 286 istek/sn, ölçülen 286. Komşunun etkisi istemciden '
        'görünmez oldu, ama sunucudaki CPU basıncı %9 → %18 → %12 ile çekişmeyi gösterdi. Kayıpta p99, Linux TCP\'nin en az 200 ms\'lik '
        'yeniden iletim zaman aşımı yüzünden ~258 ms\'ye kilitlendi (Tablo 3).', keep=True)
    + caption('Tablo 3. CPU senaryosu, ağ koşullarına göre (normal: 5, netem: 3 tekrar)') + TABLO3
    + sub('Windows istemci')
    + P('Client2\'den (Windows 11) `tracert` Router üzerinden geçti, Server1:22 güvenlik duvarında kapalı kaldı; .NET HttpClient ile 8 bağlantılı '
        'yükte CPU komşusu p99\'u 31,4 → 39,5 → 33,0 ms yaptı. Windows istemcisi daha yavaş olduğundan api\'ye daha az yük gitti ve etki '
        'ılımlı kaldı: EEVDF\'nin grup zamanlaması az CPU isteyen servisi zaten korur.')
    + sub('Hata altında deneme')
    + P('`scripts/fault-test.sh` ile sistem dört hata altında denendi; teşhis `journalctl`, `memory.events` ve çekirdek günlüğüyle yapıldı (Tablo 4).', keep=True)
    + caption('Tablo 4. Hata altında deneme (results/fault/)') + TABLO4
    + sub('Bir isteğin system call izi')
    + P('`strace -f -tt -T -y` ile tek bir istek izlendi: `epoll_pwait` (bağlantı bekleme) → `accept4` (Client1, 192.168.102.5) → '
        '`read` (HTTP isteği) → `pread64(/data/blob.dat)` ~4,5 ms → `write`/`read` (Redis `INCR`) → `write(requests.log)` → '
        '`write` (HTTP 200) → `read = EAGAIN`. İzde `fork` yoktur: Go istek başına süreç ya da thread açmaz, 11 thread\'lik havuzda goroutine '
        'çalıştırır (M:N, H3); bağlantıyı kabul eden thread (2277) ile isteği işleyen (1528) farklıdır. 10 saniyelik yükte en sık çağrılar '
        '`read` (17 397), `write` (14 175), `futex` (5 754), `pread64` (4 723) ve `fsync`\'tir (236). Açıklamalı iz: `results/strace/aciklama.md`.', jc='left'))

GOREV = table(
    [1984, 2892, 1300, 2896],
    ['Görev', 'Görev tanımı (katalogdan)', 'Durum', 'Kanıt (dosya, çıktı, rapor bölümü)'],
    [['Çekirdek', 'Server1\'de üç servis ayrı konteynerlerde çalışır; Client1 ve Client2 yük üretir', 'Tamam', 'configs/server1/quadlet/, Şekil 1, Bölüm 4 (Windows istemci)'],
     ['Büküm 1', 'Bir konteyner CPU, bellek ya da diski tüketirken komşu servisin p99 gecikmesini ölç', 'Tamam', 'experiment.sh, campaign.sh, Tablo 2, Şekil 2'],
     ['Büküm 2', 'cpu.weight, memory.high ve io.max ile izolasyonu sağlayıp önce ve sonrayı karşılaştır', 'Tamam', 'a11ctl.sh, Kod 2, Tablo 2, Şekil 2'],
     ['Ölçüm ve kanıt', 'İki ölçülebilir büyüklük (p99, verim), 5 tekrar, karşılaştırma', 'Tamam', 'results/runs.csv, results/raw/, Tablo 2'],
     ['Dayanıklılık', 'Hata altında deneme', 'Tamam', 'fault-test.sh, results/fault/, Tablo 4'],
     ['A-1 systemd', 'Ayrı kullanıcı, Restart=on-failure, MemoryMax, CPUQuota, sertleştirme', 'Tamam', 'quadlet/, slices/, harden.sh, Bölüm 3 Kod 1'],
     ['A-2 güvenlik duvarı', 'Router varsayılan DROP, gerekli portlar, red kaydı, kalıcı', 'Tamam', 'configs/router/nftables.conf, fw-test.sh (9/9)'],
     ['A-3 yedek', 'Her gece Server2\'ye yedek, geri dönüş denemesi', 'Tamam', 'configs/server1/backup/, Tablo 4 (veri kaybı)'],
     ['A-4 iki istemci', 'Client1 Linux, Client2 Windows', 'Tamam', 'win-client-test.ps1, results/client2-windows-test.txt'],
     ['A-5 ölçüm + netem', 'İstemci → Router → sunucu gecikme ve verim; tc netem', 'Tamam', 'a11-netem.sh, Tablo 3'],
     ['A-6 system call izi', 'Bir isteğin system call izi ve kernel mekanizmaları', 'Tamam', 'strace-request.sh, results/strace/, Bölüm 4'],
     ['A-7 kırılma testi', 'KG ve KA kartlarının provası', 'Kısmen', 'Kartlar sunumda verilecek; hata senaryoları Tablo 4\'te denendi']],
    jcs=['left', 'left', 'center', 'left'], size=18)

SONUC = (
    P(f'Başarı ölçütüne ulaşıldı: komşu üç senaryoda da p99 medyanını en az 1,5 kat artırdı (×{tr(ratio["cpu"])}, ×{tr(ratio["mem"])}, '
      f'×{tr(ratio["io"])}) ve izolasyon p99\'u komşusuz düzeyin en çok {tr(max(iso_ratio.values()))} katına indirdi; tüm ölçümler 5 tekrarlıdır.')
    + P('**En önemli bulgu:** istemcinin gördüğü gecikme her zaman nedeni söylemez. Ağ gecikmesi komşuyu istemciden gizledi, bellek '
        'sınırı ise sorunu diske kaydırdı; her iki durumda da nedeni çekirdeğin basınç sayaçları (PSI) ve `memory.events` gösterdi. '
        'Ayrıca mutlak kota (`cpu.max`) göreli paydan (`cpu.weight`) farklı olarak servisin kendi kuyruk gecikmesini bozabilir.')
    + P('**Yapılamayanlar:** bellek senaryosunun tekrarları arasındaki fark büyüktür (çekirdeğin hangi sayfayı atacağı tekrardan tekrara '
        'değişir); ölçümler tek bir laptop üzerindeki sanal makinelerde yapıldığından mutlak sayılar başka donanıma taşınmaz, oranların yönü taşınır. '
        'Ağ bant genişliği komşusu denenmedi.')
    + P('**Sonraki adım:** bellek senaryosunu daha çok tekrarla ve `memory.low` ile (api\'nin sayfalarını koruyan taban) karşılaştırmak; '
        'aynı deneyi gerçek bir Kubernetes kümesinde QoS sınıflarıyla tekrarlamak.'))

KAYNAK = [
    'A. Silberschatz, P. B. Galvin, G. Gagne, Operating System Concepts, 10. baskı, Wiley, 2018.',
    'R. H. Arpaci-Dusseau, A. C. Arpaci-Dusseau, Operating Systems: Three Easy Pieces, sürüm 1.10, 2023, https://pages.cs.wisc.edu/~remzi/OSTEP/',
    'The Linux Kernel documentation, “Control Group v2”, https://docs.kernel.org/admin-guide/cgroup-v2.html',
    'The Linux Kernel documentation, “PSI – Pressure Stall Information”, https://docs.kernel.org/accounting/psi.html',
    'The Linux Kernel documentation, “EEVDF Scheduler”, https://docs.kernel.org/scheduler/sched-eevdf.html',
    'systemd.resource-control(5) kılavuz sayfası, https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html',
    'podman-systemd.unit(5) (Quadlet) kılavuz sayfası, https://docs.podman.io/en/latest/markdown/podman-systemd.unit.5.html',
    'Kubernetes documentation, “Pod Quality of Service Classes”, https://kubernetes.io/docs/concepts/workloads/pods/pod-qos/',
    'D. ARI, BMU1301 İşletim Sistemleri ders notları, Hafta 5 (CPU Scheduling II) ve Hafta 11 (Sanal Bellek II), https://davut.tech/courses/2026-2027/fall/BMU01301',
    'tc-netem(8) kılavuz sayfası, https://man7.org/linux/man-pages/man8/tc-netem.8.html',
    'J. D. C. Little, “A Proof for the Queuing Formula: L = λW”, Operations Research, 9(3), 383–387, 1961.',
    'Hazır araçlar: Ubuntu Server 26.04, Windows 11, VirtualBox 7.2, Podman 5.7, Redis 7, stress-ng, wrk, strace, nftables, rsync/rrsync. Kaynak kodları projeye kopyalanmadı.',
]
KAYNAKLAR = ''.join(P(f'[{i}] {k}', jc='left', after=80, ind='<w:ind w:left="454" w:hanging="454"/>') for i, k in enumerate(KAYNAK, 1))

KURULUM = (
    P('Gereken: Windows 10/11, VirtualBox 7.2+, Git Bash, Python 3, ~10 GB boş RAM, Ubuntu Server 26.04 ve Windows 11 ISO\'ları '
      '(proje kökünde `Iso\'s/`). Windows\'ta Bellek Bütünlüğü/VBS kapalı olmalı: VirtualBox günlüğünde `HM: Using VT-x` görülmelidir. '
      'Dört adımın her biri tek komuttur ve tekrar çalıştırılabilir (ayrıntı: depodaki README.md):')
    + numbered([
        'Linux VM\'leri: `.\\scripts\\create-vms.ps1 -Only Router` (Server1, Client1, Server2 için de); SSH anahtarı ve VM parolası yerelde üretilir.',
        'Topolojiye bağlama: `.\\scripts\\apply-net.ps1 -Vm Server1` (Server2, Client1 için de); Server1\'in diskini 50 MB/s ile sınırlar.',
        'Bütün yazılım: `bash scripts/deploy.sh` (~2 dk): Router, Server1 servisleri, gece yedeği ve Server2, Client1, sertleştirme, uçtan uca kontrol.',
        'Client2 (isteğe bağlı): `.\\scripts\\create-client2.ps1`, ardından VM içinde IP 192.168.102.6/24, ağ geçidi 192.168.102.251.',
    ])
    + P('Ölçümleri yeniden üretmek (Git Bash, Router + Server1 + Client1 açık):', keep=True)
    + code_block(['bash scripts/campaign.sh 5 30      # 45 ölçüm, ~75 dk -> results/runs.csv',
                  'python scripts/analyze.py          # results/report.html, results/summary.md',
                  'bash scripts/fault-test.sh         # hata altında deneme -> results/fault/']))

YZ = table(
    [1814, 2268, 2495, 2495],
    ['Araç', 'Bölüm ya da dosya', 'Ne için kullanıldı', 'Nasıl doğrulandı'],
    [['Claude (Anthropic), Claude Code masaüstü uygulaması',
      'scripts/, configs/, services/, PLAN.md, README.md',
      'Proje planı; betik, yapılandırma ve servis kodunun yazılması; VM kurulumunun otomasyonu; hata ayıklama',
      'Her adım gerçek VM\'lerde çalıştırılıp çıktısıyla kontrol edildi (güvenlik duvarı 9/9, geri yükleme, sertleştirme 9/9, hata testleri)'],
     ['Claude (Anthropic), Claude Code masaüstü uygulaması',
      'results/ analizi, bu rapor ve sunum taslağı',
      'Ölçüm verisinin analizi, tablo ve grafiklerin üretimi, rapor metninin taslağı',
      'Sayılar betikle doğrudan results/runs.csv\'den hesaplandı; ham wrk çıktıları results/raw/\'da; metin öğrenci tarafından okunup düzeltildi']],
    size=18)

# ---------------------------------------------------------------- şablonu doldur
from docx_blocks_local import split_body, text  # noqa: E402

work = Path(tempfile.mkdtemp())
with zipfile.ZipFile(TEMPLATE) as z:
    z.extractall(work)
docp = work / 'word/document.xml'
doc = docp.read_text(encoding='utf-8')
pre, B, post = split_body(doc)
B = [x for _, x in B]

B[10] = fill(fill(B[10], '[Proje No]', '31'), '[Proje Adı]', 'A11 · Konteyner Sunucusu: Gürültülü Komşu')
t = B[12]
t = fill(t, '[Adı SOYADI]', 'Hayrettin Efe AKPOLAT')
t = fill(t, '[Öğrenci numarası]', '24080410304')
t = fill(t, '[gg.aa.2026]', '20.12.2026')
t = fill(t, '[gg.aa.2026]', '24.12.2026')
B[12] = t
t = B[17]
t = fill(t, '[No · Proje adı]', '31 · A11 · Konteyner Sunucusu: Gürültülü Komşu')
t = check_box(t, 1)                                       # 0 Genel, 1 A, 2 B, 3 C
t = t.replace('[★★★]', '★★★')
oe = re.search(r'\[ör\. Ubuntu[^<]*\]', t).group(0)
t = fill(t, oe, 'Ubuntu Server 26.04 (kernel 7.0), Windows 11, VirtualBox 7.2 · Go, Bash, PowerShell, Python')
i = t.find('[GitHub bağlantısı]'); rs = t.rfind('<w:r>', 0, i); re_ = t.find('</w:r>', i) + 6
t = t[:rs] + ('<w:hyperlink r:id="rIdA11repo"><w:r><w:rPr>' + FONT + '<w:color w:val="0563C1"/><w:u w:val="single"/>'
              '<w:sz w:val="21"/><w:szCs w:val="21"/></w:rPr><w:t xml:space="preserve">' + esc(REPO) + '</w:t></w:r></w:hyperlink>') + t[re_:]
B[17] = t
evid = ['Bölüm 2, Bölüm 4', 'Bölüm 4 (PSI, memory.events, strace)', 'Bölüm 2, Şekil 1, Tablo 1', 'Bölüm 3–4: strace, /proc ve cgroup dosyaları, tc, VirtualBox',
        'Tablo 2 (n = 5, ortalama ± std. sapma), Şekil 2', 'Bu rapor ve sunum', 'Bölüm 3: cgroup v2 PSI, Podman Quadlet, rrsync, VirtualBox bant genişliği grubu']
t = B[20]
for k in range(7):
    t = check_box(t, k)
for e in evid:
    t = fill(t, '[ör. Bölüm 4, Tablo 1]', e)
B[20] = t
B[22] = B[22].replace('……………………………    ', 'Hayrettin Efe AKPOLAT    ', 1)   # beyan: ad (imza ve tarih öğrencide)

anahtar = fill(B[28], '[3–5 kelime]', 'cgroup v2, gürültülü komşu, p99 gecikme, konteyner izolasyonu, PSI')
NEW = {
    19: '',                                    # PÇ tablosu yönergesi
    24: '',                                    # şablon kullanım kutusu
    26: OZET, 27: '', 28: anahtar,
    30: GIRIS, 31: '',
    33: TASARIM_A + caption('Tablo 1. Sanal makineler') + TABLO1, 34: '',
    35: image('rIdA11topo', 901, 'sekil1-topoloji.png', 5.6, 1344, 982),
    36: fig_caption('Şekil 1. A topolojisi ve Server1\'deki konteyner servisleri') + TASARIM_B,
    38: GERCEK, 39: '',
    41: TEST, 42: '', 43: '', 44: '', 45: '',
    46: B[46].replace('<w:pPr>', '<w:pPr><w:pageBreakBefore/>', 1),
    47: GOREV, 48: '', 49: '', 50: '',
    52: SONUC, 53: '',
    55: KAYNAKLAR, 56: '',
    59: KURULUM, 60: '',
    62: YZ, 63: '', 64: '',
}
for i, x in NEW.items():
    B[i] = x
body = ''.join(B)
docp.write_text(pre + body + post, encoding='utf-8')

# görseller ve bağlantılar
media = work / 'word/media'
shutil.copy(ROOT / 'docs/sekil1-topoloji.png', media / 'a11-topoloji.png')
shutil.copy(ROOT / 'docs/sekil2-p99.png', media / 'a11-p99.png')
relp = work / 'word/_rels/document.xml.rels'
rel = relp.read_text(encoding='utf-8')
rel = rel.replace('</Relationships>',
                  '<Relationship Id="rIdA11topo" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/a11-topoloji.png"/>'
                  '<Relationship Id="rIdA11p99" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/a11-p99.png"/>'
                  f'<Relationship Id="rIdA11repo" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="{REPO}" TargetMode="External"/>'
                  '</Relationships>')
relp.write_text(rel, encoding='utf-8')

OUT.parent.mkdir(parents=True, exist_ok=True)
if OUT.exists():
    OUT.unlink()
with zipfile.ZipFile(OUT, 'w', zipfile.ZIP_DEFLATED) as z:
    ct = work / '[Content_Types].xml'
    z.write(ct, '[Content_Types].xml')
    for f in sorted(work.rglob('*')):
        if f.is_file() and f != ct:
            z.write(f, f.relative_to(work).as_posix())
shutil.rmtree(work)
left = re.findall(r'\[[^\]\d][^\]]*\]', ''.join(re.findall(r'<w:t[^>]*>([^<]*)</w:t>', body)))
print('yazıldı:', OUT, '| kalan köşeli parantez:', left)
