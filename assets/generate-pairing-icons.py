#!/usr/bin/env python3
"""Makes the apps' data for the 64 pairing icons (the icons both sides show
when a device pairs with a snakey server by matching icons).

The icons are the person's own drawings. snakey-protocol keeps them, in the
order both sides use, as snakey/pair/icons/NN-name.svg (NN = 00..63, the
number the handshake picks). This reads that folder and writes:

  mac/Sources/SnakeKit/PairingIconData.swift   (Mac and iPhone)
  android/app/src/main/java/com/ariuan/snake/ui/PairingIconData.kt
  windows/SnakeKit/PairingIconData.cs

Each icon becomes a list of shapes. A shape is SVG path data with only
M L H V C Q Z (absolute), so IconPath.steps can read it, and how to paint
it: filled even-odd, filled non-zero, or stroked with round caps and joins
at a width. Circles become four cubic curves and arcs (A a) become cubic
curves, as in https://www.w3.org/TR/SVG2/implnote.html#ArcImplementationNotes

  python3 assets/generate-pairing-icons.py ../snakey-protocol/snakey/pair/icons
  python3 assets/generate-pairing-icons.py DIR --check   # fail if out of date
"""
import math
import os
import re
import sys
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "mac/Sources/SnakeKit/PairingIconData.swift")
OUT_KT = os.path.join(ROOT, "android/app/src/main/java/com/ariuan/snake/ui/PairingIconData.kt")
OUT_CS = os.path.join(ROOT, "windows/SnakeKit/PairingIconData.cs")
NS = "{http://www.w3.org/2000/svg}"
KAPPA = 0.5522847498307936  # 4/3 * (sqrt(2) - 1): a quarter circle as a cubic


def fmt(v):
    v = round(v, 3)
    if v == 0:
        v = 0.0
    s = ("%.3f" % v).rstrip("0").rstrip(".")
    return s if s != "-0" else "0"


def tokens(d):
    for m in re.finditer(r"[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?", d):
        yield m.group(0)


def arc_to_cubics(x1, y1, rx, ry, phi, large, sweep, x2, y2):
    """SVG 2 implementation notes B.2.4/B.2.5: endpoint arc -> centre form,
    then one cubic per quarter turn at most."""
    if (x1, y1) == (x2, y2):
        return []
    if rx == 0 or ry == 0:
        return [(x1, y1, x2, y2, x2, y2)]
    rx, ry = abs(rx), abs(ry)
    cp, sp = math.cos(math.radians(phi)), math.sin(math.radians(phi))
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = cp * dx + sp * dy, -sp * dx + cp * dy
    lam = x1p ** 2 / rx ** 2 + y1p ** 2 / ry ** 2
    if lam > 1:
        rx, ry = rx * math.sqrt(lam), ry * math.sqrt(lam)
    num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
    den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
    co = math.sqrt(max(0.0, num / den))
    if large == sweep:
        co = -co
    cxp, cyp = co * rx * y1p / ry, -co * ry * x1p / rx
    cx = cp * cxp - sp * cyp + (x1 + x2) / 2
    cy = sp * cxp + cp * cyp + (y1 + y2) / 2

    def angle(ux, uy, vx, vy):
        a = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        return a

    t1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dt = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if not sweep and dt > 0:
        dt -= 2 * math.pi
    elif sweep and dt < 0:
        dt += 2 * math.pi
    n = max(1, int(math.ceil(abs(dt) / (math.pi / 2) - 1e-9)))
    step = dt / n
    k = 4 / 3 * math.tan(step / 4)

    def point(t):
        x, y = rx * math.cos(t), ry * math.sin(t)
        return cp * x - sp * y + cx, sp * x + cp * y + cy

    def deriv(t):
        x, y = -rx * math.sin(t), ry * math.cos(t)
        return cp * x - sp * y, sp * x + cp * y

    out = []
    for i in range(n):
        a, b = t1 + i * step, t1 + (i + 1) * step
        (ax, ay), (bx, by) = point(a), point(b)
        (dax, day), (dbx, dby) = deriv(a), deriv(b)
        if i == n - 1:
            bx, by = x2, y2
        out.append((ax + k * dax, ay + k * day, bx - k * dbx, by - k * dby, bx, by))
    return out


def normalise(d):
    """Path data -> absolute M L C Q Z (H V kept as L)."""
    tok = list(tokens(d))
    i, cmd = 0, "M"
    x = y = sx = sy = 0.0
    out = []

    def num():
        nonlocal i
        v = float(tok[i])
        i += 1
        return v

    while i < len(tok):
        if tok[i].isalpha():
            cmd = tok[i]
            i += 1
            if cmd in "Zz":
                out.append("Z")
                x, y = sx, sy
                continue
        rel = cmd.islower()
        ox, oy = (x, y) if rel else (0.0, 0.0)
        c = cmd.upper()
        if c == "M":
            x, y = num() + ox, num() + oy
            sx, sy = x, y
            out.append("M%s %s" % (fmt(x), fmt(y)))
            cmd = "l" if rel else "L"
        elif c == "L":
            x, y = num() + ox, num() + oy
            out.append("L%s %s" % (fmt(x), fmt(y)))
        elif c == "H":
            x = num() + ox
            out.append("L%s %s" % (fmt(x), fmt(y)))
        elif c == "V":
            y = num() + oy
            out.append("L%s %s" % (fmt(x), fmt(y)))
        elif c == "C":
            p = [num() + (ox if j % 2 == 0 else oy) for j in range(6)]
            out.append("C" + " ".join(fmt(v) for v in p))
            x, y = p[4], p[5]
        elif c == "Q":
            p = [num() + (ox if j % 2 == 0 else oy) for j in range(4)]
            out.append("Q" + " ".join(fmt(v) for v in p))
            x, y = p[2], p[3]
        elif c == "A":
            rx, ry, phi, large, sweep = num(), num(), num(), num(), num()
            ex, ey = num() + ox, num() + oy
            for p in arc_to_cubics(x, y, rx, ry, phi, int(large), int(sweep), ex, ey):
                out.append("C" + " ".join(fmt(v) for v in p))
            x, y = ex, ey
        else:
            sys.exit("unsupported path command %r" % cmd)
    return "".join(out)


def circle(cx, cy, r):
    k = r * KAPPA
    d = "M%s %s" % (fmt(cx + r), fmt(cy))
    quarters = [
        (cx + r, cy + k, cx + k, cy + r, cx, cy + r),
        (cx - k, cy + r, cx - r, cy + k, cx - r, cy),
        (cx - r, cy - k, cx - k, cy - r, cx, cy - r),
        (cx + k, cy - r, cx + r, cy - k, cx + r, cy),
    ]
    for q in quarters:
        d += "C" + " ".join(fmt(v) for v in q)
    return d + "Z"


def shapes(path):
    tree = ET.parse(path)
    title = tree.find(NS + "title")
    name = title.text.strip() if title is not None else ""
    out = []

    def walk(el, inherited):
        attrs = dict(inherited)
        for k in ("fill", "fill-rule", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin"):
            if k in el.attrib:
                attrs[k] = el.attrib[k]
        tag = el.tag.replace(NS, "")
        if tag == "path":
            d = normalise(el.attrib["d"])
        elif tag == "circle":
            d = circle(float(el.attrib["cx"]), float(el.attrib["cy"]), float(el.attrib["r"]))
        else:
            for child in el:
                walk(child, attrs)
            return
        if attrs.get("fill", "black") != "none":
            out.append(("evenOdd" if attrs.get("fill-rule") == "evenodd" else "nonZero", d))
        if attrs.get("stroke", "none") != "none":
            for k, want in (("stroke-linecap", "round"), ("stroke-linejoin", "round")):
                if attrs.get(k) != want:
                    sys.exit("%s: %s is %r; the apps draw round only" % (path, k, attrs.get(k)))
            out.append(("stroke(%s)" % fmt(float(attrs.get("stroke-width", "1"))), d))

    walk(tree.getroot(), {})
    return name, out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        sys.exit(__doc__)
    src = args[0]
    files = sorted(f for f in os.listdir(src) if re.match(r"^\d\d-.*\.svg$", f))
    if [int(f[:2]) for f in files] != list(range(64)):
        sys.exit("want 00-*.svg .. 63-*.svg in %s, found %d files" % (src, len(files)))
    icons = [shapes(os.path.join(src, f)) for f in files]
    lines = [
        "// Made by assets/generate-pairing-icons.py from snakey-protocol's",
        "// snakey/pair/icons (the person's own drawings). Do not edit.",
        "",
        "extension PairingIcon {",
        "    /// The 64 icons in the order of the pairing handshake (snakey/pair",
        "    /// IconNames): the number both sides show is the index here.",
        "    public static let all: [PairingIcon] = [",
    ]
    for name, parts in icons:
        lines.append("        PairingIcon(name: %s, shapes: [" % swift_string(name))
        for paint, d in parts:
            lines.append("            .init(paint: .%s, path: %s)," % (paint, swift_string(d)))
        lines.append("        ]),")
    lines += ["    ]", "}", ""]
    outputs = {OUT: "\n".join(lines), OUT_KT: kotlin(icons), OUT_CS: csharp(icons)}
    if "--check" in sys.argv:
        stale = []
        for path, text in outputs.items():
            if not os.path.exists(path) or open(path).read() != text:
                stale.append(os.path.relpath(path, ROOT))
        if stale:
            sys.exit("out of date (run assets/generate-pairing-icons.py): " + ", ".join(stale))
        return
    for path, text in outputs.items():
        with open(path, "w") as fh:
            fh.write(text)


def paint_parts(paint):
    """("evenOdd" | "nonZero" | "stroke(w)") -> (kind, width)."""
    if paint.startswith("stroke("):
        return "stroke", paint[len("stroke("):-1]
    return paint, "0"


def kotlin(icons):
    kinds = {"evenOdd": "PairPaint.EVEN_ODD", "nonZero": "PairPaint.NON_ZERO", "stroke": "PairPaint.STROKE"}
    out = [
        "// Made by assets/generate-pairing-icons.py from snakey-protocol's",
        "// snakey/pair/icons (the person's own drawings). Do not edit.",
        "package com.ariuan.snake.ui",
        "",
        "/** The 64 icons in the order of the pairing handshake: the number both sides show is the index. */",
        "val PAIRING_ICONS: List<PairingIcon> = listOf(",
    ]
    for name, parts in icons:
        out.append("    PairingIcon(")
        out.append("        %s," % kotlin_string(name))
        out.append("        listOf(")
        for paint, d in parts:
            kind, width = paint_parts(paint)
            out.append("            PairShape(%s, %sf, %s)," % (kinds[kind], width, kotlin_string(d)))
        out.append("        ),")
        out.append("    ),")
    out += [")", ""]
    return "\n".join(out)


def csharp(icons):
    kinds = {"evenOdd": "PairPaint.EvenOdd", "nonZero": "PairPaint.NonZero", "stroke": "PairPaint.Stroke"}
    out = [
        "// Made by assets/generate-pairing-icons.py from snakey-protocol's",
        "// snakey/pair/icons (the person's own drawings). Do not edit.",
        "",
        "namespace SnakeKit;",
        "",
        "public static partial class PairingIcons",
        "{",
        "    /// The 64 icons in the order of the pairing handshake: the number both",
        "    /// sides show is the index. Paths are in a 32 x 32 box (XAML path",
        "    /// markup without the fill rule prefix).",
        "    public static readonly PairingIcon[] All =",
        "    [",
    ]
    for name, parts in icons:
        out.append("        new(%s,"  % csharp_string(name))
        out.append("        [")
        for paint, d in parts:
            kind, width = paint_parts(paint)
            out.append("            new(%s, %s, %s)," % (kinds[kind], width, csharp_string(d)))
        out.append("        ]),")
    out += ["    ];", "}", ""]
    return "\n".join(out)


def csharp_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def kotlin_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$") + '"'


def swift_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


if __name__ == "__main__":
    main()
