#!/usr/bin/env python3
"""Build a print edition of the Phase A findings from the same Markdown source."""
import argparse
from pathlib import Path
import re

import markdown
from weasyprint import HTML

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "results/phase-a"
LABELS = {
    "decision": "Entscheidung",
    "board": "Messungen am R6",
    "series": "Wiederholbarkeit und Modellvergleich",
    "bounds": "Formale Prüfung des Controllers",
    "budget": "Bandbreite und Taktbudget",
    "interlace": "Zusatzlast aus dem Interlace-Versuch",
    "banks": "VRAM-Adressierung im Vergleich",
    "stride": "Zeilenauswahl und Bankkonflikte",
    "paired": "Zusätzlicher R6-Vergleich",
    "packets": "Zeitliche Verteilung der Leseaufträge",
    "hardware": "Referenzaufbau",
    "routing": "Signalwege und Taktübergänge",
    "alignment": "Diagnose des ersten Lesezugriffs",
    "clocks": "Taktwahl und Reserven",
    "margin": "Phasenlage und Reproduzierbarkeit",
    "simulation": "Digitale Simulation",
    "arbitration": "Lastverteilung und Datenprüfung",
    "implementation": "Implementierung und Timing",
}
STYLE = """
@page {
    @bottom-left { content: "MEGA65 R6     /     SDRAM-Prüfung     /     16.12.2026"; }
}
@page:first { @top-left {content: "PHASE A    /    MESSBERICHT";} }
#decision h1 { font-size: 24pt; }
#decision h2 { font-size: 17pt; }
#decision table td:first-child { width: 21%; }
#decision table td:last-child { width: 33%; }
#decision blockquote { margin-top: 4mm; }
#board, #series, #hardware, #routing, #alignment, #clocks, #bounds, #margin { font-size: 10pt; line-height: 1.40; }
#board img, #series img, #alignment img, #bounds img, #margin img {width: 100%;}
#bounds table {font-size: 8.6pt;}
#budget table {font-size: 8.8pt;}
#budget {line-height: 1.4;}
#interlace, #banks, #stride, #paired, #packets {font-size:10pt; line-height:1.4;}
#interlace img, #banks img, #stride img, #paired img {width:100%;}
#interlace table, #stride table, #paired table {font-size:8.7pt;}
#banks table {font-size:8.6pt;}
#packets table {font-size:8.5pt;}
#packets th, #packets td {padding: 1.65mm 1.35mm;}
#packets td {white-space:nowrap;}
#banks td, #banks th {padding: 1.65mm 1.2mm;}
#banks td {white-space: nowrap;}
#banks tr:nth-child(4) td, #banks tr:nth-child(7) td, #banks tr:nth-child(10) td {border-top: .45mm solid #71939F;}
#board table, #series table, #clocks table, #hardware table, #margin table {font-size: 8.6pt;}
#board td, #board th, #series td, #series th, #clocks td, #clocks th, #margin td, #margin th {padding: 1.7mm 1.5mm;}
#clocks td {white-space: nowrap;}
#simulation, #arbitration {font-size: 9.55pt !important; line-height: 1.38;}
#simulation table {font-size: 7.65pt;}
#simulation th, #simulation td {padding: 1.65mm 1.05mm;}
#simulation th:nth-child(4) {width: 12%;}
#simulation td {white-space: nowrap;}
#simulation img {width: 98%; margin-left: 1%;}
#arbitration ul {padding-left: 5mm;}
#arbitration li {margin-bottom: 2mm;}
#implementation table {font-size: 9pt;}
#implementation p {margin-bottom: 3.2mm;}
"""


def render(destination):
    chunks = re.split(r"<!-- page (\w+) -->", (RESULTS / "README.md").read_text())
    sections = chunks[1::2]
    if chunks[0].strip() or sections[0] != "decision" or len(sections) != len(set(sections)):
        raise ValueError("Invalid page markers")
    style = (ROOT / "assets/report.css").read_text() + STYLE
    html = ['<!doctype html><html lang="de"><head><meta charset="utf-8">',
            '<title>Phase A · SDRAM auf dem MEGA65 R6</title>',
            f'<style>{style}</style></head><body>']
    for key, text in zip(sections, chunks[2::2], strict=True):
        content = markdown.markdown(text.strip(), extensions=["tables", "sane_lists", "fenced_code"])
        # Printed copies have no access to the project folder. Use regular
        # text for local artifacts, and keep public primary sources clickable.
        content = re.sub(r'<a href="(?!https?://)[^"]*">(.*?)</a>', r'\1', content)
        if key == "decision":
            content = re.sub(r"<p>(.*?)</p>",
                             "<p>16. Dezember 2026  ·  Messdaten und Arbeitsmappe in results/phase-a/</p>",
                             content, count=1)
            content = '<div class="hero">' + content.replace("</p>", "</p></div>", 1)
        html.append(f'<section id="{key}" data-section="{LABELS[key]}">{content}</section>')
    html.append("</body></html>")
    document = HTML(string="\n".join(html), base_url=RESULTS.as_uri() + "/").render()
    if any(link[0] == "external" and not link[1].startswith("https://")
           for page in document.pages for link in page.links):
        raise ValueError("Unexpected local link")
    if len(document.pages) != len(sections):
        raise ValueError(f"{len(document.pages)} printed pages, expected {len(sections)}")
    document.write_pdf(destination)
    print(f"{len(document.pages)} pages written to {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=RESULTS / "phase-a.pdf")
    render(parser.parse_args().out)
