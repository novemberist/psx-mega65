#!/usr/bin/env python3
"""Draw paired, deadline-referenced bars from the 162 MHz GPU probes."""

import csv
from html import escape
from pathlib import Path
from math import ceil

ROOT = Path(__file__).resolve().parents[1]
LABELS = (
    ("mixed", "Gemischt"),
    ("interlace_skip", "Interlace mit Zeilenauswahl"),
    ("stress", "Stress, alle Zeilen"),
)
COLORS = (("split", "Getrennt", "#12766d"), ("shared", "Ein SDRAM", "#af591f"))


def draw(rows):
    values = {(r["name"], r["layout"]): float(r["draw_ms"]) for r in rows if r["mhz"] == "162"}
    limit = 1000 / 60
    maximum = max(values[name, layout] for name, _ in LABELS for layout, _, _ in COLORS)
    span = 5 * ceil((max(limit, maximum) + 2.4) / 5)
    origin = 253
    scale = 634 / span
    items = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 932 360" role="img">',
        "<title>Zeichenzeiten bei 162 MHz SDRAM-Takt</title>",
        "<desc>Gemessene Zeiten im Modell mit getrennten Speichern und mit einem gemeinsamen SDRAM-Bus.</desc>",
        '<rect width="932" height="360" rx="8" fill="#f3f7fa"/>',
    ]

    def label(x, y, text, color="#17364b", size=17, bold=480, anchor="start"):
        items.append(
            f'<text x="{x:.2f}" y="{y}" text-anchor="{anchor}" font-family="Inter, sans-serif" '
            f'font-size="{size}" font-weight="{bold}" fill="{color}">{escape(text)}</text>'
        )

    label(18, 33, "Zeichenzeit in ms", bold=700, size=20)
    for i, (_, name, color) in enumerate(COLORS):
        left = origin + i * 140
        items.append(f'<rect x="{left}" y="19" width="17" height="13" rx="2" fill="{color}"/>')
        label(left + 24, 32, name, size=16)
    label(906, 33, "60 Hz  ·  16,67 ms", color="#405465", size=16, bold=650, anchor="end")
    items.append(
        '<path d="M715 26h31" stroke="#435467" stroke-width="2.5" stroke-dasharray="6 4"/>'
    )
    for tick in range(0, span + 1, 5):
        x = origin + tick * scale
        items.append(f'<path d="M{x:.2f} 50 V316" stroke="#ccdbe3" stroke-width="1"/>')
        label(x, 341, str(tick), size=15, anchor="middle")
    for group, (case, name) in enumerate(LABELS):
        top = 62 + 90 * group
        label(18, top + 34, name, size=16, bold=620)
        for i, (layout, _, color) in enumerate(COLORS):
            y = top + 31 * i
            duration = values[case, layout]
            width = duration * scale
            items.append(
                f'<rect x="{origin}" y="{y}" width="{width:.2f}" height="23" rx="3" fill="{color}"/>'
            )
            x = origin + width
            target = origin + limit * scale
            # Keep numbers clear of the vertical deadline rule.
            if x + 3 < target < x + 59:
                label(x - 7, y + 17, f"{duration:.2f}".replace(".", ","), "#ffffff", 16, 670, "end")
            else:
                label(x + 7, y + 17, f"{duration:.2f}".replace(".", ","), color, 16, 680)
    items.append(
        f'<path d="M{origin+limit*scale:.2f} 50 V316" stroke="#243e52" stroke-width="2.7" stroke-dasharray="6 4"/>'
    )
    return "\n".join(items + ["</svg>", ""])


if __name__ == "__main__":
    with (ROOT / "results/sdr-probe.csv").open() as stream:
        rendered = draw(csv.DictReader(stream))
    (ROOT / "assets/sdram-comparison.svg").write_text(rendered, encoding="utf-8")
