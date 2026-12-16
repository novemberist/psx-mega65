#!/usr/bin/env python3
"""Draw the clocks, crossing windows and additive FPGA budget with plain SVG."""
import argparse
from fractions import Fraction
import json
from pathlib import Path
from xml.sax.saxutils import escape

from prepare import ROOT

INK = "#14324b"
TEXT = "#345568"
TEAL = "#006c64"
BLUE = "#285887"
GOLD = "#b96b1b"
LIGHT = "#e6eef2"
PAPER = "#f4f8fa"
MINT = "#e0f3ef"
WIDTH = 1100


class Chart:
    def __init__(self, path, title, description, height):
        self.path = path
        self.lines = [
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {height}" '
            f'width="{WIDTH}" height="{height}" role="img" aria-labelledby="title description">',
            f'<title id="title">{escape(title)}</title><desc id="description">{escape(description)}</desc>',
            '<g font-family="Inter, DejaVu Sans, sans-serif">',
        ]
        self.box(0, 0, WIDTH, height, PAPER, 16)

    def label(self, x, y, text, size=20, color=TEXT, weight=500, anchor="start"):
        self.lines.append(f'<text x="{x}" y="{y}" text-anchor="{anchor}" font-size="{size}" '
                          f'font-weight="{weight}" fill="{color}">{escape(str(text))}</text>')

    def box(self, x, y, w, h, color, radius=0):
        self.lines.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{radius}" fill="{color}"/>')

    def arrow(self, x, y, right, color=TEAL):
        self.box(x, y-2, right-x-10, 4, color)
        self.lines.append(f'<path d="M {right-12} {y-8} l 12 8 -12 8 Z" fill="{color}"/>')

    def finish(self):
        self.path.write_text("\n".join([*self.lines, "</g>", "</svg>", ""]))


def number(value, digits=1):
    return f"{value:,.{digits}f}".translate(str.maketrans(",.", ".,"))


def clock_rates():
    # Keep the rational factors exact until rendering the labels.
    inter = Fraction(100) * 63 / 5 / Fraction("15.625")
    vco = inter * 63 / 5
    return dict(bridge=inter, clk1x=vco / 30, clk2x=vco / 15, clk3x=vco / 10,
                ntsc=Fraction(100) * Fraction("23.625") / 2 / 22,
                pal=Fraction(100) * Fraction("34.25") / 5 / Fraction("12.875"))


def clocks(out):
    vals = clock_rates()
    chart = Chart(out, "Takte der isolierten GPU",
                  "Zwei kaskadierte MMCMs liefern die drei phasengekoppelten PSX-Takte. "
                  "Ein dritter MMCM versorgt separat den Videopfad.", 392)
    chart.label(27, 38, "Taktbaum ab dem R6-Referenztakt", 25, INK, 700)
    chart.label(1071, 37, "Nennwerte in MHz", 20, TEXT, 500, "end")
    chart.box(26, 123, 142, 101, INK, 11)
    chart.label(97, 159, "Eingang", 20, "white", 550, "middle")
    chart.label(97, 199, "100", 30, "white", 700, "middle")
    chart.box(168, 171, 37, 4, TEAL)
    chart.box(201, 125, 4, 176, TEAL)
    chart.arrow(201, 127, 247)
    chart.arrow(201, 299, 247, BLUE)
    chart.box(247, 78, 196, 98, MINT, 10)
    chart.label(345, 113, "MMCM A", 20, TEAL, 700, "middle")
    chart.label(345, 150, number(float(vals["bridge"]), 2), 26, INK, 700, "middle")
    chart.arrow(443, 127, 499)
    chart.box(499, 78, 208, 98, MINT, 10)
    chart.label(603, 113, "MMCM B", 20, TEAL, 700, "middle")
    chart.label(603, 149, "÷ 30  /  15  /  10", 22, INK, 650, "middle")
    chart.arrow(707, 127, 762)
    chart.box(762, 60, 310, 134, TEAL, 11)
    for i, key in enumerate(("clk1x", "clk2x", "clk3x")):
        chart.label(783, 96+39*i, key, 20, "white", 550)
        chart.label(1049, 96+39*i, number(float(vals[key]), 4), 24, "white", 700, "end")
    chart.box(247, 250, 460, 98, "#e1ebf6", 10)
    chart.label(270, 287, "MMCM Video", 21, BLUE, 700)
    chart.label(270, 323, "Je Build eine feste Fernsehnorm", 21, INK)
    chart.arrow(707, 299, 762, BLUE)
    chart.box(762, 245, 310, 108, BLUE, 11)
    for i, key in enumerate(("ntsc", "pal")):
        chart.label(783, 287+43*i, key.upper(), 20, "white", 550)
        chart.label(1049, 287+43*i, number(float(vals[key]), 6), 24, "white", 700, "end")
    chart.finish()


def windows(out):
    chart = Chart(out, "Abtastung der beiden Datenbusse",
                  "Zeit ab dem Wechsel des Steuersignals. Die GP1-Bank ist spätestens nach "
                  "24 ns stabil und wird zwischen 35 und 63,5 ns übernommen. Bei der "
                  "Zeilennummer sind es 8 ns und 27 bis 55,5 ns.", 284)
    chart.label(27, 38, "Zeitfenster ab der markierenden Flanke", 25, INK, 700)
    chart.label(1071, 37, "Modell · Nanosekunden", 19, TEXT, 500, "end")
    for x, color, label in ((27, BLUE, "Daten spätestens stabil"), (381, TEAL, "Mögliche Abtastung"),
                            (703, GOLD, "Nächste Änderung frühestens")):
        chart.box(x, 59, 21, 17, color, 3)
        chart.label(x+31, 74, label, 19, TEXT)
    for i, (name, stable, early, late, change) in enumerate((
            ("GP1-Bank", 24, 35, 63.5, 71.6), ("VRAM-Zeile", 8, 27, 55.5, 60))):
        y = 104 + 86 * i
        x0 = 204
        def x(t):
            return x0 + round(10.65 * t, 1)
        chart.label(27, y+25, name, 21, INK, 650)
        chart.box(x0, y, x(80)-x0, 34, LIGHT, 5)
        chart.box(x0, y, x(stable)-x0, 34, BLUE, 5)
        chart.box(x(early), y, x(late)-x(early), 34, TEAL, 5)
        chart.box(x(change)-2, y-3, 5, 40, GOLD, 2)
        for value in (0, stable, early, late, change):
            chart.label(x(value), y+60, number(value, int(value != int(value))), 19, INK, 550, "middle")
    chart.finish()


def budget(out, data):
    used = data["core_with_buffers"]["used"]
    shell = data["phase_a_minus_demo"]
    core = data["buffers"]
    interface = data["gpu_boundary_only"]
    chart = Chart(out, "Planungswerte für den XC7A200T",
                  "Anteil der Bausteinressourcen im additiven Modell. Der reduzierte Kern "
                  "enthält die GPU bereits. Die gemeinsame Implementierung steht aus.", 376)
    chart.label(27, 38, "Rechnerische Belegung mit lokalem SPU- und CD-Speicher", 25, INK, 700)
    for x, color, label in ((27, TEAL, "Kern, Puffer und Taktlogik"), (414, BLUE, "Phase A ohne Demo"),
                            (743, GOLD, "Audio"), (889, "#c2d4dd", "Rest")):
        chart.box(x, 65, 23, 17, color, 3)
        chart.label(x+33, 81, label, 19, TEXT)
    for i, (k, label) in enumerate((("lut", "LUTs"), ("ff", "Flipflops"), ("dsp", "DSPs"),
                                    ("bram36_equivalent", "BRAM36"))):
        limit = data["limits"][k]
        fir = data["yosys"]["audio-fir-112"].get(k, 0)
        values = [(core[k]+interface[k], TEAL), (shell[k], BLUE), (fir, GOLD)]
        y = 110 + 54*i
        chart.label(27, y+24, label, 21, INK, 650)
        chart.box(170, y, 553, 32, "#c2d4dd")
        position = 0
        for amount, color in values:
            end = position + amount
            x, x2 = round(position * 553 / limit, 2), round(end * 553 / limit, 2)
            if amount:
                chart.box(170+x, y, round(x2-x, 2), 32, color)
            position = end
        if position != used[k] + fir or position > limit:
            raise ValueError(f"Check budget for {k}")
        amount = number(position, 1 if int(position) != position else 0)
        chart.label(945, y+24, amount + " / " + number(limit, 0), 21, INK, 600, "end")
        chart.label(1070, y+24, number(100*position/limit) + " %", 21, TEAL, 700, "end")
    chart.label(27, 353, "Beim separaten Audiofilter sind nur DSP und BRAM eingerechnet.", 18)
    chart.finish()


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--out", type=Path, default=ROOT / "assets")
    p.add_argument("--budget", type=Path, default=ROOT / "results/phase-b1/budget.json")
    args = p.parse_args()
    clocks(args.out / "phase-b1-clocks.svg")
    windows(args.out / "phase-b1-windows.svg")
    budget(args.out / "phase-b1-budget.svg", json.loads(args.budget.read_text()))
