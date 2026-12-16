#!/usr/bin/env python3
"""Render the model results directly from unframed, full-size DUT records."""

import argparse
from html import escape
from pathlib import Path
from measure import analyze


def number(value, decimals=1):
    return f"{value:.{decimals}f}".replace(".", ",")


def plot(path):
    out = [
        '<svg xmlns="http://www.w3.org/2000/svg" width="1040" height="426" viewBox="0 0 1040 426" role="img">',
        '<title>Simulation des R6-Speicherpfads mit zwei Lastprofilen</title>',
        '<desc>Bei Mischlast besteht der Speicherpfad das mittlere Latenzziel bei allen drei Takten. '
        'Bei Stress erfüllt nur das 162-MHz-Modell die angeforderte Rate in allen vier Auftragsklassen.</desc>',
        '<rect width="1040" height="426" rx="10" fill="#f3f7fa"/>',
        '<g font-family="DejaVu Sans, sans-serif" fill="#17344c">',
    ]

    def label(x, y, value, size=14, weight=400, anchor="start", color="#17344c"):
        out.append(f'<text x="{x}" y="{y}" text-anchor="{anchor}" font-weight="{weight}" '
                   f'font-size="{size}" fill="{color}">{escape(value)}</text>')

    def line(x1, y1, x2, y2, color="#cbd9e2", dashed=False):
        dash = ' stroke-dasharray="4,4"' if dashed else ""
        out.append(f'<path d="M{x1} {y1} L{x2} {y2}" stroke="{color}" stroke-width="1.25"{dash}/>')

    label(26, 34, "R6  /  U44     ·     64 MiB im digitalen Modell     ·     10 ms je Lastprofil     ·     Gewichtete Zuteilung",
          16, 700)
    line(26, 52, 1014, 52)
    label(26, 85, "M   Lesezeit für 8 Byte", 18, 700)
    label(544, 85, "S   Anteil der bedienten Nutzbytes", 18, 700)
    label(26, 111, "Mittelwert und 99. Perzentil in ns", 14)
    label(544, 111, "Pro Klasse, bezogen auf die jeweilige Sollrate", 14)
    line(522, 69, 522, 371)
    for i in range(0, 301, 100):
        x = 119 + i * 1.15
        line(x, 152, x, 318)
        label(x, 342, str(i), 12, 400, "middle")
    target = 119 + 1.15 * 16e9 / 67_737_600
    line(target, 145, target, 318, "#a84d22", True)
    label(target, 139, "Ziel 236 ns im Mittel", 12, 700, "middle", "#a84d22")
    for x, name in zip((684, 776, 868, 960), ("CPU", "8 B lesen", "64 B lesen", "64 B schreiben")):
        label(x, 145, name, 11.5, 700, "middle")
    for idx, mhz in enumerate((100, 133, 162)):
        mixed, stress = [analyze((path / f"q5-{mhz}-{mode}.bin").read_bytes(), framed=False) for mode in "MS"]
        for data in (mixed, stress):
            if data["fast"] or data["errors"] or data["mhz"] != mhz or data["window_ms"] != 10:
                raise ValueError("Wrong run for chart")
        y = 179 + idx * 57
        label(27, y + 5, f"{mhz} MHz", 15, 700)
        a, b = [119 + mixed[key] * 1.15 for key in ("mean_ns", "p99_ns")]
        line(a, y, b, y, "#6a8495")
        out.append(f'<circle cx="{a}" cy="{y}" r="6" fill="#12766d"/>')
        out.append(f'<rect x="{b-5}" y="{y-5}" width="10" height="10" fill="#325987"/>')
        label(a - 12, y + 5, number(mixed["mean_ns"], 0), 14, 700, "end", "#12766d")
        x99 = target + 9 if abs(b + 11 - target) < 8 else b + 11
        label(x99, y + 5, number(mixed["p99_ns"], 0), 14, 700, color="#325987")
        label(545, y + 5, f"{mhz} MHz", 15, 700)
        for pos, cls in enumerate(stress["classes"].values()):
            x = 684 + 92 * pos
            rate = cls["served_percent"]
            good = rate >= 99
            fill, ink = ("#d5ebe7", "#0c6058") if good else ("#f5e1d3", "#90411b")
            out.append(f'<rect x="{x-43}" y="{y-21}" width="86" height="42" rx="4" fill="{fill}"/>')
            label(x, y+5, number(rate, 0 if rate == 100 else 1) + " %", 14, 700, "middle", ink)
    label(119, 367, "● Mittelwert", 14, 700, color="#12766d")
    label(273, 367, "■ p99", 14, 700, color="#325987")
    label(544, 352, "M erreicht in allen Klassen jeweils 100 %.", 14)
    line(26, 384, 1014, 384)
    label(26, 410, "Betrachtet werden vollständige Aufträge im Zeitfenster. Der Nachlauf zählt separat.", 14)
    out.extend(["</g>", "</svg>"])
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("raw", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    args.out.write_text(plot(args.raw))
