"""document.xml gövdesini üst düzey bloklara (w:p, w:tbl, w:sdt, w:sectPr) ayırır.
İçe içe w:p (tablo hücreleri) üst düzey sayılmaz. String düzeyinde çalışır: ad alanı önekleri korunur."""
import re

TOP = re.compile(r'<(/?)w:(p|tbl|sdt|sectPr)\b([^>]*?)(/?)>')


def split_body(doc):
    b0 = doc.index('<w:body>') + len('<w:body>')
    b1 = doc.rindex('</w:body>')
    body = doc[b0:b1]
    blocks, depth, start, kind = [], 0, None, None
    for m in TOP.finditer(body):
        closing, tag, _, selfclose = m.group(1), m.group(2), m.group(3), m.group(4)
        if depth == 0 and not closing:
            start, kind = m.start(), tag
            if selfclose:
                blocks.append((kind, body[start:m.end()])); continue
            depth = 1
        elif depth > 0:
            if tag == kind and not closing and not selfclose:
                depth += 1
            elif tag == kind and closing:
                depth -= 1
                if depth == 0:
                    blocks.append((kind, body[start:m.end()]))
    return doc[:b0], blocks, doc[b1:]


def text(xml):
    return ''.join(re.findall(r'<w:t(?: [^>]*)?>([^<]*)</w:t>', xml))


def style(xml):
    m = re.search(r'<w:pStyle w:val="([^"]+)"', xml[:400])
    return m.group(1) if m else ''
