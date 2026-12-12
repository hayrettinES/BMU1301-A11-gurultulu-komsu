"""Teslim zip'ini oluşturur ve doğrular.

  python scripts/make-submission.py

BMU1301_24080410304.zip
 ├─ 1-Kod/    git HEAD'in kopyası (lab/, Iso's/ ve VM diskleri depoda yoktur) + BENIOKU.md
 ├─ 2-Rapor/  BMU1301_24080410304_A11-Gurultulu-Komsu.pdf
 └─ 3-Sunum/  BMU1301_24080410304_A11-Sunum.pptx (+ aynı sunumun PDF'i)
"""
import io
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NO = '24080410304'
OUT = ROOT / 'teslim' / f'BMU1301_{NO}.zip'
RAPOR = ROOT / 'teslim/2-Rapor' / f'BMU1301_{NO}_A11-Gurultulu-Komsu.pdf'
SUNUM = [ROOT / 'teslim/3-Sunum' / f'BMU1301_{NO}_A11-Sunum.pptx', ROOT / 'teslim/3-Sunum' / f'BMU1301_{NO}_A11-Sunum.pdf']
LIMIT_MB = 240
YASAK = re.compile(r'\.(vdi|vmdk|qcow2|ova|iso|vhd|vhdx|sav)$', re.I)

dirty = subprocess.run(['git', '-C', str(ROOT), 'status', '--porcelain'], capture_output=True, text=True).stdout.strip()
if dirty:
    sys.exit('Commit edilmemiş değişiklik var; 1-Kod git HEAD\'den alınır:\n' + dirty)
for f in [RAPOR, *SUNUM]:
    if not f.is_file():
        sys.exit(f'Eksik: {f}')

tar_bytes = subprocess.run(['git', '-C', str(ROOT), 'archive', '--format=tar', 'HEAD'], capture_output=True, check=True).stdout
OUT.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(OUT, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    with tarfile.open(fileobj=io.BytesIO(tar_bytes)) as t:
        for m in t.getmembers():
            if m.isfile():
                data = t.extractfile(m).read()
                z.writestr(f'1-Kod/{m.name}', data)
                if m.name == 'README.md':
                    z.writestr('1-Kod/BENIOKU.md', data)
    z.write(RAPOR, f'2-Rapor/{RAPOR.name}')
    for f in SUNUM:
        z.write(f, f'3-Sunum/{f.name}')

# ---- doğrulama: aç, oku, kuralları denetle
with zipfile.ZipFile(OUT) as z:
    bad = z.testzip()
    names = z.namelist()
    tops = sorted({n.split('/')[0] for n in names})
    yasak = [n for n in names if YASAK.search(n) or n.startswith('1-Kod/lab/')]
    pdf_ok = z.read(f'2-Rapor/{RAPOR.name}')[:5] == b'%PDF-'
    pptx_ok = zipfile.is_zipfile(io.BytesIO(z.read(f'3-Sunum/{SUNUM[0].name}')))
    with tempfile.TemporaryDirectory() as d:
        z.extractall(d)
        acilan = sum(1 for _ in Path(d).rglob('*') if _.is_file())
size_mb = OUT.stat().st_size / 1048576
kontroller = [
    ('Üç klasör: 1-Kod, 2-Rapor, 3-Sunum', tops == ['1-Kod', '2-Rapor', '3-Sunum']),
    ('Zip bütünlüğü (CRC)', bad is None),
    ('BENIOKU.md ve README.md var', '1-Kod/BENIOKU.md' in names and '1-Kod/README.md' in names),
    ('Rapor PDF ve adı kurala uygun', pdf_ok and re.fullmatch(rf'BMU1301_{NO}_.+\.pdf', RAPOR.name) is not None),
    ('Sunum .pptx açılabilir', pptx_ok),
    ('VM diski / kalıp / parola dosyası yok', not yasak),
    (f'Boyut {LIMIT_MB} MB altında ({size_mb:.2f} MB)', size_mb < LIMIT_MB),
    (f'Açılan dosya sayısı = zip içeriği ({acilan})', acilan == len(names)),
]
for ad, ok in kontroller:
    print(('  OK   ' if ok else '  HATA ') + ad)
print(f'{OUT}  ·  {len(names)} dosya')
sys.exit(0 if all(ok for _, ok in kontroller) else 1)
