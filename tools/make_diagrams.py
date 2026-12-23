#!/usr/bin/env python3
"""Generates the pictures in docs/images/ as SVG (shown on GitHub) and as draw.io
files (the editable source), from one description, so the two never drift apart.

    python3 tools/make_diagrams.py

Edit the descriptions below, or open a .drawio file in draw.io for a one-off change
(then export it as SVG over the .svg of the same name by hand).
"""
from pathlib import Path
from xml.sax.saxutils import escape

OUT = Path(__file__).resolve().parent.parent / "docs" / "images"
BG, PANEL, LINE, TEXT, MUTED = "#0a0e13", "#161b22", "#30363d", "#e6edf3", "#8b949e"
GREEN, CYAN, AMBER, VIOLET = "#3fb950", "#56d4dd", "#d29922", "#a371f7"
FONT = 'ui-monospace,SFMono-Regular,Menlo,Consolas,"Liberation Mono",monospace'

# A diagram is a dict: name, size, alt text and four lists.
#   frames: (id, x, y, w, h, heading)                     a dashed group; can be an edge end
#   boxes:  (id, x, y, w, h, title, subtitle, accent)     a card with a coloured edge
#   edges:  (from, to, label, mode)   "h": leaves sideways   "v": leaves from top or bottom
#   notes:  (x, y, text, kind)        "h" heading, "l" label

ARCH = {
    "name": "architecture", "w": 1320, "h": 600,
    "alt": "Architecture: browsers and native clients reach a pair of HAProxy load balancers, "
           "which spread sessions over two PrivX Cores; the Cores share PostgreSQL and the audit "
           "storage and connect to the targets; the optional Carriers, Web Proxies and Extenders "
           "register through the load balancer",
    "frames": [("cores", 690, 70, 240, 232, "CORES, ACTIVE-ACTIVE")],
    "boxes": [
        ("browser", 40, 96, 190, 76, "Browser", "UI and API", CYAN),
        ("native", 40, 200, 190, 76, "Native client", "SSH, RDP", CYAN),
        ("lb", 360, 119, 190, 134, "Load balancer", "HAProxy x2 + VIP", AMBER),
        ("core1", 710, 110, 200, 76, "PrivX Core 01", "nginx + services", GREEN),
        ("core2", 710, 206, 200, 76, "PrivX Core 02", "nginx + services", GREEN),
        ("db", 1080, 70, 200, 68, "PostgreSQL", "TLS verify-full", VIOLET),
        ("audit", 1080, 152, 200, 68, "Audit storage", "shared NFS or NAS", VIOLET),
        ("targets", 1080, 234, 200, 68, "Targets", "SSH and RDP hosts", CYAN),
        ("carrier", 360, 420, 190, 76, "Carrier", "browser in a container", GREEN),
        ("webproxy", 710, 420, 200, 76, "Web Proxy", "policy, secret injection", GREEN),
        ("web", 1080, 420, 200, 76, "Web targets", "HTTP, HTTPS", CYAN),
        ("extender", 40, 420, 190, 76, "Extender", "for unreachable networks", GREEN),
    ],
    "edges": [
        ("browser", "lb", "443", "h"),
        ("native", "lb", "2222, 3389", "h"),
        ("lb", "cores", "route cookie", "h"),
        ("cores", "db", "5432", "h"),
        ("cores", "audit", "", "h"),
        ("cores", "targets", "", "h"),
        ("carrier", "lb", "443", "v"),
        ("carrier", "webproxy", "18080/18443/18444", "h"),
        ("webproxy", "web", "", "h"),
    ],
    "notes": [
        (40, 50, "CLIENTS", "h"), (360, 50, "ENTRY POINT", "h"), (1080, 50, "BEHIND THE CORES", "h"),
        (40, 394, "OPTIONAL MODULES", "h"),
        (40, 540, "Carriers, Web Proxies and Extenders all register with PrivX through the load balancer, on 443.", "l"),
        (40, 564, "Extenders also use 2322. Only the Carriers may reach the Web Proxy ports.", "l"),
    ],
}

_STEPS = [
    ("1", "privx.env", "workstation, once", CYAN),
    ("2", "Baseline", "every node", CYAN),
    ("3", "Database", "privx-db", VIOLET),
    ("4", "Core 01", "primary", GREEN),
    ("5", "Core 02", "from Core 01 backup", GREEN),
    ("6", "Load balancer", "privx-lb", AMBER),
    ("7", "License", "first login", CYAN),
    ("8", "Core certificates", "prod: signed by a CA", AMBER),
    ("9", "Web Access", "optional", MUTED),
    ("10", "Extender", "optional", MUTED),
    ("11", "Go-live checks", "prod", AMBER),
]
_SCRIPT = ["gen-secrets.sh", "00-prepare-node.sh", "10-install-db.sh", "20-install-core.sh --primary",
           "20-install-core.sh --secondary", "30-install-lb.sh", "", "60-core-tls-cert.sh",
           "40-, 41-install-*.sh", "42-install-extender.sh", "GO-LIVE-CHECKLIST.md"]


def _order():
    boxes, edges, notes = [], [], [(40, 50, "INSTALL ORDER: ONE SCRIPT PER STEP, ALL READING privx.env", "h")]
    for i, (n, title, sub, color) in enumerate(_STEPS):
        row, col = divmod(i, 4)
        x, y = 40 + col * 290, 80 + row * 150
        boxes.append((f"s{n}", x, y, 250, 76, f"{n}. {title}", sub, color))
        if _SCRIPT[i]:
            notes.append((x, y + 98, _SCRIPT[i], "l"))
        if i:
            edges.append((f"s{_STEPS[i - 1][0]}", f"s{n}", "", "h" if col else "wrap"))
    return {"name": "install-order", "w": 1200, "h": 520,
            "alt": "Install order in eleven steps: prepare privx.env, baseline on every node, database, "
                   "Core 01, Core 02, load balancer, license, CA-signed Core certificates for production, "
                   "the optional Web Access and Extender modules, and the go-live checks",
            "frames": [], "boxes": boxes, "edges": edges, "notes": notes}


DIAGRAMS = [ARCH, _order()]


def _clamp(v, lo, hi):
    return max(lo, min(hi, v))


def _route(a, b, mode):
    """Points of an orthogonal path between two rectangles (x, y, w, h), and the label spot."""
    ax, ay, aw, ah = a
    bx, by, bw, bh = b
    if mode == "wrap":                               # end of a row to the start of the next
        x1, y1, x2, y2 = ax + aw / 2, ay + ah, bx + bw / 2, by
        mid = y2 - 22
        return [(x1, y1 + 26), (x1, mid), (x2, mid), (x2, y2 - 3)], None
    if mode == "v":
        up = by < ay
        x1 = ax + aw / 2
        y1, y2 = (ay, by + bh + 3) if up else (ay + ah, by - 3)
        return [(x1, y1), (x1, y2)], (x1 + 10, (y1 + y2) / 2 + 5, "start")
    right = bx > ax
    x1, x2 = (ax + aw, bx - 3) if right else (ax, bx + bw + 3)
    y2 = by + bh / 2
    y1 = _clamp(y2, ay + 15, ay + ah - 15)
    y2 = _clamp(y1, by + 15, by + bh - 15)
    if y1 == y2:
        return [(x1, y1), (x2, y2)], ((x1 + x2) / 2, y1 - 9, "middle")
    mx = (x1 + x2) / 2
    return [(x1, y1), (mx, y1), (mx, y2), (x2, y2)], ((x1 + mx) / 2 + 4, y1 - 9, "middle")


def svg(d):
    w, h = d["w"], d["h"]
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" '
         f'aria-label="{escape(d["alt"])}">',
         f"<style>.f{{font-family:{FONT}}}"
         f".t{{font-size:18px;font-weight:700;fill:{TEXT}}}.s{{font-size:13px;fill:{MUTED}}}"
         f".l{{font-size:13px;fill:{MUTED}}}.h{{font-size:14px;fill:{MUTED};letter-spacing:2px}}</style>",
         '<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="8" markerHeight="8" orient="auto">'
         f'<path d="M0 0L10 5L0 10z" fill="{MUTED}"/></marker>'
         '<pattern id="g" width="24" height="24" patternUnits="userSpaceOnUse">'
         '<circle cx="1" cy="1" r="1" fill="#1c2430"/></pattern></defs>',
         f'<rect width="{w}" height="{h}" rx="14" fill="{BG}"/><rect width="{w}" height="{h}" rx="14" fill="url(#g)"/>',
         f'<rect x="1" y="1" width="{w - 2}" height="{h - 2}" rx="14" fill="none" stroke="{LINE}" stroke-width="2"/>']
    pos = {b[0]: b[1:5] for b in d["boxes"]}
    pos.update({f[0]: f[1:5] for f in d["frames"]})
    for _, x, y, fw, fh, heading in d["frames"]:
        o.append(f'<rect x="{x}" y="{y}" width="{fw}" height="{fh}" rx="12" fill="none" stroke="{MUTED}" '
                 f'stroke-width="1.5" stroke-dasharray="6 5"/>'
                 f'<text x="{x + 20}" y="{y + 26}" class="f l">{escape(heading)}</text>')
    for a, b, label, mode in d["edges"]:
        pts, spot = _route(pos[a], pos[b], mode)
        path = "M" + "L".join(f"{x:.0f} {y:.0f}" for x, y in pts)
        o.append(f'<path d="{path}" fill="none" stroke="{MUTED}" stroke-width="2" marker-end="url(#a)"/>')
        if label and spot:
            o.append(f'<text x="{spot[0]:.0f}" y="{spot[1]:.0f}" text-anchor="{spot[2]}" class="f l">{escape(label)}</text>')
    for _, x, y, bw, bh, title, sub, color in d["boxes"]:
        o.append(f'<rect x="{x}" y="{y}" width="{bw}" height="{bh}" rx="10" fill="{PANEL}" stroke="{LINE}" stroke-width="2"/>'
                 f'<rect x="{x}" y="{y + 10}" width="4" height="{bh - 20}" fill="{color}"/>'
                 f'<text x="{x + 20}" y="{y + bh / 2 - 3:.0f}" class="f t">{escape(title)}</text>'
                 f'<text x="{x + 20}" y="{y + bh / 2 + 19:.0f}" class="f s">{escape(sub)}</text>')
    for x, y, text, kind in d["notes"]:
        o.append(f'<text x="{x}" y="{y}" class="f {kind}">{escape(text)}</text>')
    o.append("</svg>")
    return "\n".join(o) + "\n"


def drawio(d):
    def cell(cid, value, style, x, y, bw, bh):
        return (f'<mxCell id="{cid}" value="{escape(value, {chr(34): "&quot;"})}" style="{style}" vertex="1" parent="1">'
                f'<mxGeometry x="{x}" y="{y}" width="{bw}" height="{bh}" as="geometry"/></mxCell>')

    cells = ['<mxCell id="0"/>', '<mxCell id="1" parent="0"/>']
    for fid, x, y, fw, fh, heading in d["frames"]:
        cells.append(cell(fid, heading,
                          f"rounded=1;whiteSpace=wrap;html=1;fillColor=none;strokeColor={MUTED};dashed=1;"
                          f"fontColor={MUTED};fontFamily=Courier New;fontSize=11;verticalAlign=top;align=left;"
                          "spacingLeft=14;spacingTop=6;arcSize=6;", x, y, fw, fh))
    for bid, x, y, bw, bh, title, sub, color in d["boxes"]:
        cells.append(cell(bid, f'<b>{title}</b><br><font color="{MUTED}" style="font-size:11px">{sub}</font>',
                          f"rounded=1;whiteSpace=wrap;html=1;fillColor={PANEL};strokeColor={color};strokeWidth=2;"
                          f"fontColor={TEXT};fontFamily=Courier New;fontSize=14;align=left;spacingLeft=14;arcSize=12;",
                          x, y, bw, bh))
    for i, (x, y, text, kind) in enumerate(d["notes"]):
        cells.append(cell(f"n{i}", text,
                          "text;html=1;strokeColor=none;fillColor=none;fontFamily=Courier New;verticalAlign=middle;"
                          f"fontColor={MUTED};fontSize=11;align=left;", x, y - 16, min(d["w"] - x - 20, 1100), 22))
    for i, (a, b, label, _) in enumerate(d["edges"]):
        cells.append(f'<mxCell id="e{i}" value="{escape(label)}" style="edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;'
                     f"strokeColor={MUTED};strokeWidth=2;fontColor={MUTED};fontFamily=Courier New;fontSize=11;"
                     f'labelBackgroundColor={BG};endArrow=block;" edge="1" parent="1" source="{a}" target="{b}">'
                     '<mxGeometry relative="1" as="geometry"/></mxCell>')
    return (f'<mxfile host="app.diagrams.net"><diagram name="{d["name"]}" id="{d["name"]}">'
            f'<mxGraphModel dx="1200" dy="700" grid="1" gridSize="10" page="1" pageWidth="{d["w"]}" '
            f'pageHeight="{d["h"]}" background="{BG}"><root>' + "".join(cells) +
            "</root></mxGraphModel></diagram></mxfile>\n")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for d in DIAGRAMS:
        (OUT / f'{d["name"]}.svg').write_text(svg(d), encoding="utf-8")
        (OUT / f'{d["name"]}.drawio').write_text(drawio(d), encoding="utf-8")
        print("written:", d["name"])
