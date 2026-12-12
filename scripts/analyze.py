"""results/runs.csv -> results/report.html (+ results/summary.md)

Yalnız Python standart kütüphanesi kullanır (matplotlib gerekmez).
Kullanım:  python scripts/analyze.py [csv=results/runs.csv]
"""
import csv
import html
import statistics
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CSV = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "results" / "runs.csv"
OUT_HTML = ROOT / "results" / "report.html"
OUT_MD = ROOT / "results" / "summary.md"

SCENARIOS = [("cpu", "CPU komşusu", "cpu.weight 1000:10"),
             ("mem", "Bellek komşusu", "memory.high 400M"),
             ("io", "Disk komşusu", "io.max 10 MB/s")]
STATES = [("base", "Komşu sessiz"), ("noisy", "Komşu aktif"), ("isolated", "İzolasyonlu")]
# Senaryoya karşılık gelen PSI sütunu: komşunun sömürdüğü kaynağı api ne kadar bekledi
PSI_COL = {"cpu": "api_psi_cpu_pct", "mem": "api_psi_mem_pct", "io": "api_psi_io_pct"}

rows = [r for r in csv.DictReader(open(CSV, encoding="utf-8"))]
data = defaultdict(list)  # (scenario, state) -> rows
for r in rows:
    data[(r["scenario"], r["state"])].append(r)


def vals(scn, st, col):
    return [float(r[col]) for r in data[(scn, st)] if r[col] not in ("", None)]


def med(xs):
    return statistics.median(xs) if xs else float("nan")


def fmt(x, nd=1):
    return "–" if x != x else f"{x:,.{nd}f}".replace(",", " ")


# ---------- Markdown özet ----------
md = ["# Ölçüm özeti", "",
      f"Kaynak: `{CSV.name}` · {len(rows)} ölçüm · her hücre: medyan [min – max] (tekrar sayısı)", ""]
METRICS = [("p99_ms", "p99 (ms)", 1), ("p50_ms", "p50 (ms)", 1), ("rps", "istek/sn", 0)]
for scn, title, iso in SCENARIOS:
    md += [f"## {title} (izolasyon: `{iso}`)", "",
           "| metrik | " + " | ".join(lbl for _, lbl in STATES) + " | aktif/sessiz | izolasyonlu/sessiz |",
           "|---|---|---|---|---|---|"]
    for col, lbl, nd in METRICS + [(PSI_COL[scn], f"api PSI {scn} (%)", 1),
                                   ("api_majfault", "api major fault", 0),
                                   ("batch_cpu_pct", "batch CPU (%)", 0)]:
        cells, meds = [], {}
        for st, _ in STATES:
            v = vals(scn, st, col)
            meds[st] = med(v)
            cells.append(f"{fmt(med(v), nd)} [{fmt(min(v), nd)} – {fmt(max(v), nd)}] ({len(v)})" if v else "–")
        b = meds["base"]
        ratio = lambda s: "–" if not b or b != b else f"×{meds[s] / b:.2f}"
        md.append(f"| {lbl} | " + " | ".join(cells) + f" | {ratio('noisy')} | {ratio('isolated')} |")
    md.append("")
OUT_MD.write_text("\n".join(md), encoding="utf-8")


# ---------- SVG small multiples ----------
W, H = 300, 230
PAD_L, PAD_R, PAD_T, PAD_B = 48, 12, 16, 38


def nice_step(v):
    """v'den büyük-eşit en küçük 'yuvarlak' adım: 1, 2, 5 × 10^k"""
    import math
    if v <= 0 or v != v:
        return 1
    e = 10 ** math.floor(math.log10(v))
    for m in (1, 2, 5, 10):
        if v <= m * e:
            return m * e
    return 10 * e


def panel(scn, col, unit, nd):
    per_state = {st: vals(scn, st, col) for st, _ in STATES}
    import math
    # Ölçek medyanlara göre: tek tük uç değerler (laptop takılması) çubukları ezmesin;
    # ölçeğin dışındaki noktalar panelin tepesinde ▲ + değer olarak gösterilir
    meds = [med(v) for v in per_state.values() if v]
    inliers = [x for v in per_state.values() for x in v if x <= 2.5 * max(meds)]
    peak = max(inliers + meds, default=1) * 1.08
    step = nice_step(peak / 4)
    nticks = max(1, math.ceil(peak / step))
    top = step * nticks
    ph = H - PAD_T - PAD_B
    pw = W - PAD_L - PAD_R
    y = lambda v: PAD_T + ph - (v / top) * ph
    out = [f'<svg viewBox="0 0 {W} {H}" role="img" class="panel">']
    for i in range(nticks + 1):  # yatay ızgara + yuvarlak eksen etiketleri
        v = step * i
        out.append(f'<line class="grid" x1="{PAD_L}" x2="{W - PAD_R}" y1="{y(v):.1f}" y2="{y(v):.1f}"/>')
        out.append(f'<text class="tick" x="{PAD_L - 6}" y="{y(v) + 4:.1f}" text-anchor="end">{fmt(v, 0)}</text>')
    slot = pw / len(STATES)
    bw = min(46, slot * 0.5)
    for i, (st, lbl) in enumerate(STATES):
        v = per_state[st]
        cx = PAD_L + slot * (i + 0.5)
        if v:
            m = med(v)
            top_y, base_y = y(m), y(0)
            h = max(base_y - top_y, 0.5)
            r = min(4, h)
            x0 = cx - bw / 2
            # yalnız üst köşeleri yuvarlatılmış çubuk (veri ucu)
            path = (f"M{x0:.1f},{base_y:.1f} V{top_y + r:.1f} Q{x0:.1f},{top_y:.1f} {x0 + r:.1f},{top_y:.1f} "
                    f"H{x0 + bw - r:.1f} Q{x0 + bw:.1f},{top_y:.1f} {x0 + bw:.1f},{top_y + r:.1f} V{base_y:.1f} Z")
            tip = f"{lbl}: medyan {fmt(m, nd)} {unit} · min {fmt(min(v), nd)} · maks {fmt(max(v), nd)} · n={len(v)}"
            out.append(f'<g class="mark"><title>{html.escape(tip)}</title>'
                       f'<rect class="hit" x="{cx - slot / 2:.1f}" y="{PAD_T}" width="{slot:.1f}" height="{ph}"/>'
                       f'<path class="bar s-{st}" d="{path}"/>')
            k = 0  # aynı çubuktaki uç değerlerin etiketleri alt alta
            for j, x in enumerate(v):  # tek tek ölçümler
                jx = cx + (j - (len(v) - 1) / 2) * 5
                if x > top:  # ölçek dışı uç değer
                    ly = PAD_T + 6 + k * 11
                    out.append(f'<path class="out" d="M{cx - 4:.1f},{ly} L{cx:.1f},{ly - 7} L{cx + 4:.1f},{ly} Z"/>'
                               f'<text class="outv" x="{cx + 7:.1f}" y="{ly}">{fmt(x, 0)}</text>')
                    k += 1
                else:
                    out.append(f'<circle class="dot" cx="{jx:.1f}" cy="{y(x):.1f}" r="2.6"/>')
            out.append(f'<text class="val" x="{cx:.1f}" y="{top_y - 6:.1f}" text-anchor="middle">{fmt(m, nd)}</text></g>')
        out.append(f'<text class="cat" x="{cx:.1f}" y="{H - PAD_B + 16}" text-anchor="middle">{html.escape(lbl)}</text>')
    out.append(f'<line class="axis" x1="{PAD_L}" x2="{W - PAD_R}" y1="{y(0):.1f}" y2="{y(0):.1f}"/>')
    out.append("</svg>")
    return "".join(out)


def figure(title, sub, col, unit, nd, colmap=None):
    cells = []
    for scn, stitle, iso in SCENARIOS:
        c = colmap[scn] if colmap else col
        cells.append(f'<div class="cell"><h4>{html.escape(stitle)}</h4>'
                     f'<p class="iso">izolasyon: <code>{html.escape(iso)}</code></p>{panel(scn, c, unit, nd)}</div>')
    return (f'<section><h2>{html.escape(title)}</h2><p class="sub">{html.escape(sub)}</p>'
            f'<div class="grid3">{"".join(cells)}</div></section>')


legend = "".join(f'<span class="key"><i class="sw s-{st}"></i>{html.escape(lbl)}</span>' for st, lbl in STATES)
n_reps = max((len(v) for v in data.values()), default=0)

table_rows = []
for scn, stitle, _ in SCENARIOS:
    for st, lbl in STATES:
        def m(col, nd=1):
            return fmt(med(vals(scn, st, col)), nd)
        table_rows.append(f"<tr><td>{stitle}</td><td>{lbl}</td><td>{len(data[(scn, st)])}</td>"
                          f"<td>{m('rps', 0)}</td><td>{m('p50_ms')}</td><td>{m('p99_ms')}</td>"
                          f"<td>{m(PSI_COL[scn])}</td><td>{m('api_majfault', 0)}</td><td>{m('batch_cpu_pct', 0)}</td></tr>")

page = f"""<!DOCTYPE html>
<html lang="tr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>A11 · Gürültülü Komşu · Ölçüm Sonuçları</title>
<style>
.viz-root {{
  color-scheme: light;
  --surface-1: #ffffff; --surface-2: #f6f6f6;
  --text-primary: #191919; --text-secondary: #666666;
  --grid: #e6e6e6; --axis: #b3b3b3;
  --s-base: #257de0; --s-noisy: #f47230; --s-isolated: #00b894;
}}
@media (prefers-color-scheme: dark) {{
  :root:where(:not([data-theme="light"])) .viz-root {{
    color-scheme: dark;
    --surface-1: #191919; --surface-2: #222222;
    --text-primary: #efefef; --text-secondary: #9c9c9c;
    --grid: #303030; --axis: #555555;
    --s-base: #338ced; --s-noisy: #e76624; --s-isolated: #00a888;
  }}
}}
:root[data-theme="dark"] .viz-root {{
  color-scheme: dark;
  --surface-1: #191919; --surface-2: #222222;
  --text-primary: #efefef; --text-secondary: #9c9c9c;
  --grid: #303030; --axis: #555555;
  --s-base: #338ced; --s-noisy: #e76624; --s-isolated: #00a888;
}}
body {{ margin: 0; }}
.viz-root {{ background: var(--surface-1); color: var(--text-primary);
  font: 14px/1.5 system-ui, "Segoe UI", sans-serif; padding: 28px 32px 48px; max-width: 1040px; margin: 0 auto; }}
h1 {{ font-size: 22px; margin: 0 0 4px; }}
h2 {{ font-size: 17px; margin: 36px 0 2px; }}
h4 {{ font-size: 14px; margin: 0; }}
.sub, .iso, .note {{ color: var(--text-secondary); margin: 0 0 10px; }}
.iso {{ font-size: 12px; margin-bottom: 4px; }}
code {{ font-size: 12px; }}
.legend {{ display: flex; gap: 18px; flex-wrap: wrap; margin: 14px 0 0; }}
.key {{ display: inline-flex; align-items: center; gap: 6px; color: var(--text-primary); }}
.sw {{ width: 12px; height: 12px; border-radius: 3px; display: inline-block; }}
.grid3 {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 16px; }}
.cell {{ background: var(--surface-2); border-radius: 10px; padding: 12px 10px 4px; }}
svg.panel {{ width: 100%; height: auto; display: block; }}
.grid {{ stroke: var(--grid); stroke-width: 1; }}
.axis {{ stroke: var(--axis); stroke-width: 1; }}
.tick, .cat {{ fill: var(--text-secondary); font-size: 11px; }}
.val {{ fill: var(--text-primary); font-size: 11px; font-weight: 600; }}
.bar {{ stroke: var(--surface-2); stroke-width: 2; }}
.s-base {{ fill: var(--s-base); background: var(--s-base); }}
.s-noisy {{ fill: var(--s-noisy); background: var(--s-noisy); }}
.s-isolated {{ fill: var(--s-isolated); background: var(--s-isolated); }}
.dot {{ fill: var(--text-primary); opacity: .55; stroke: var(--surface-2); stroke-width: 1; }}
.out {{ fill: var(--text-secondary); }}
.outv {{ fill: var(--text-secondary); font-size: 10px; }}
.hit {{ fill: transparent; }}
.mark:hover .hit {{ fill: var(--grid); opacity: .5; }}
table {{ border-collapse: collapse; width: 100%; font-size: 13px; margin-top: 8px; }}
th, td {{ text-align: right; padding: 6px 8px; border-bottom: 1px solid var(--grid); }}
th:nth-child(-n+2), td:nth-child(-n+2) {{ text-align: left; }}
th {{ color: var(--text-secondary); font-weight: 600; }}
</style></head>
<body><main class="viz-root">
<h1>A11 · Gürültülü Komşu · Ölçüm Sonuçları</h1>
<p class="sub">Client1 → Router → Server1 api · <code>wrk -t2 -c8</code> · ölçüm başına 30 sn ·
{n_reps} tekrar, durumlar iç içe ölçüldü · çubuk = medyan, nokta = tek ölçüm.
Her panelin dikey ölçeği ayrıdır; ölçeğin dışında kalan tek tük uç ölçümler panelin
tepesinde ▲ ve değeriyle gösterilir (3. tekrarda laptop kaynaklı anlık takılma).</p>
<div class="legend">{legend}</div>
{figure("p99 gecikme", "İsteklerin %99'unun altında kaldığı süre (ms). Düşük iyi.", "p99_ms", "ms", 1)}
{figure("Verim", "Saniyede tamamlanan istek. Yüksek iyi.", "rps", "istek/sn", 0)}
{figure("api'nin kaynak beklediği süre (PSI)",
        "Komşunun sömürdüğü kaynağı api'nin beklediği zaman yüzdesi: cpu / memory / io.pressure 'some'.",
        None, "%", 1, PSI_COL)}
<section><h2>Tablo</h2><p class="sub">Medyan değerler. Ayrıntılı min–maks: <code>results/summary.md</code>.</p>
<table><thead><tr><th>Senaryo</th><th>Durum</th><th>n</th><th>istek/sn</th><th>p50 ms</th><th>p99 ms</th>
<th>api PSI %</th><th>api major fault</th><th>batch CPU %</th></tr></thead>
<tbody>{"".join(table_rows)}</tbody></table></section>
</main></body></html>"""
OUT_HTML.write_text(page, encoding="utf-8")
print(f"{len(rows)} satır okundu -> {OUT_HTML.name}, {OUT_MD.name}")
