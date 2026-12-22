#!/usr/bin/env python3
"""Convert the EMS single-stroke SVG fonts into the compact pen-path JSON the app loads.

Usage: build_hands.py <svg-fonts checkout>/fonts/EMS <output directory>

Source: https://gitlab.com/oskay/svg-fonts (SIL Open Font License 1.1).
Each glyph is a list of pen strokes. The source polylines are smoothed with a
centripetal Catmull-Rom spline (keeping true corners) and resampled evenly, so
the renderer can treat consecutive points as equal steps of pen travel.
"""
import json, math, re, sys, xml.etree.ElementTree as ET
from pathlib import Path

HANDS = {  # file stem -> (id, relative size so that all hands look equally large)
    "EMSAllure": ("correspondent", 1.0),
    "EMSInvite": ("copperplate", 1.12),
    "EMSFelix": ("chancery", 1.05),
    "EMSNeato": ("scholar", 0.92),
}
STEP = 22.0
CORNER = math.radians(75)
NS = "{http://www.w3.org/2000/svg}"


def parse(d):
    tokens = re.findall(r"[MLC]|-?\d*\.?\d+(?:e[-+]?\d+)?", d)
    strokes, cmd, i = [], None, 0
    while i < len(tokens):
        if tokens[i] in "MLC":
            cmd = tokens[i]; i += 1
        n = {"M": 2, "L": 2, "C": 6}[cmd]
        v = [float(t) for t in tokens[i:i + n]]; i += n
        if cmd == "M":
            strokes.append([(v[0], v[1])]); cmd = "L"
        elif cmd == "L":
            strokes[-1].append((v[0], v[1]))
        else:
            p0 = strokes[-1][-1]
            for k in range(1, 9):
                t = k / 8; u = 1 - t
                strokes[-1].append(tuple(
                    u**3 * p0[a] + 3*u*u*t * v[a] + 3*u*t*t * v[2 + a] + t**3 * v[4 + a] for a in (0, 1)))
    return strokes


def dedupe(p):
    out = [p[0]]
    for q in p[1:]:
        if math.dist(q, out[-1]) > 0.5:
            out.append(q)
    return out


def smooth(p):
    if len(p) < 3:
        return p
    corners = [0]
    for i in range(1, len(p) - 1):
        a = math.atan2(p[i][1] - p[i-1][1], p[i][0] - p[i-1][0])
        b = math.atan2(p[i+1][1] - p[i][1], p[i+1][0] - p[i][0])
        if abs((b - a + math.pi) % (2 * math.pi) - math.pi) > CORNER:
            corners.append(i)
    corners.append(len(p) - 1)
    out = [p[0]]
    for s, e in zip(corners, corners[1:]):
        seg = p[s:e + 1]
        ext = [tuple(2*seg[0][a] - seg[1][a] for a in (0, 1))] + seg + [tuple(2*seg[-1][a] - seg[-2][a] for a in (0, 1))]
        for i in range(1, len(ext) - 2):
            P = ext[i-1:i+3]
            t = [0.0]
            for k in range(3):
                t.append(t[-1] + max(math.dist(P[k], P[k+1]), 1e-3) ** 0.5)
            for k in range(1, 9):
                x = t[1] + (t[2] - t[1]) * k / 8
                lerp = lambda A, B, ta, tb: tuple(((tb-x)*A[a] + (x-ta)*B[a]) / (tb-ta) for a in (0, 1))
                a1, a2, a3 = lerp(P[0],P[1],t[0],t[1]), lerp(P[1],P[2],t[1],t[2]), lerp(P[2],P[3],t[2],t[3])
                b1, b2 = lerp(a1,a2,t[0],t[2]), lerp(a2,a3,t[1],t[3])
                out.append(lerp(b1, b2, t[1], t[2]))
    return out


def resample(p):
    total = sum(math.dist(a, b) for a, b in zip(p, p[1:]))
    if total < 1:
        return [p[0], (p[0][0] + 1, p[0][1])]
    n = max(1, round(total / STEP)); step = total / n
    out, need, acc = [p[0]], step, 0.0
    for a, b in zip(p, p[1:]):
        d = math.dist(a, b)
        while d > 0 and acc + d >= need - 1e-6 and len(out) < n:
            f = (need - acc) / d
            out.append((a[0] + (b[0]-a[0])*f, a[1] + (b[1]-a[1])*f)); need += step
        acc += d
    out.append(p[-1])
    return out


# Extra room after letters the source sets so tightly that the next one lands inside them.
LOOSEN = {"correspondent": {"d": 80, "k": 50}}


def main(src, dst):
    Path(dst).mkdir(parents=True, exist_ok=True)
    for stem, (hid, size) in HANDS.items():
        root = ET.parse(Path(src) / f"{stem}.svg").getroot()
        glyphs = {}
        for g in root.iter(NS + "glyph"):
            u = g.get("unicode")
            if not u or len(u) != 1:
                continue
            strokes = []
            for s in parse(g.get("d") or ""):
                s = dedupe(s)
                if len(s) == 1:
                    s = [s[0], (s[0][0] + 6, s[0][1])]
                strokes.append([round(c) for pt in resample(smooth(s)) for c in pt])
            glyphs[u] = {"a": round(float(g.get("horiz-adv-x") or 378)), "s": strokes}
        for letter, room in LOOSEN.get(hid, {}).items():
            glyphs[letter]["a"] += room
        # Glyphs the sources lack, composed from ones they have.
        glyphs["\u2019"] = glyphs["'"]; glyphs["\u2018"] = glyphs["'"]
        dot = glyphs["."]
        glyphs["\u2026"] = {"a": dot["a"] * 3, "s": [[c + (dot["a"] * k if i % 2 == 0 else 0) for i, c in enumerate(s)] for k in range(3) for s in dot["s"]]}
        out = Path(dst) / f"{hid}.json"
        out.write_text(json.dumps({"id": hid, "source": stem, "size": size, "unitsPerEm": 1000, "glyphs": glyphs}, ensure_ascii=False, separators=(",", ":"), sort_keys=True))
        print(out, out.stat().st_size, len(glyphs))


if __name__ == "__main__":
    main(*sys.argv[1:3])
