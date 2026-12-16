#!/usr/bin/env python3
"""Render the nine-page B1 report from the archived Markdown and SVGs."""
import argparse
from pathlib import Path
import re

import markdown
from weasyprint import HTML

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "results/phase-b1"
LABELS = {
    "decision": "Ergebnis und Reichweite",
    "clocking": "Takte und Reset",
    "ram": "Speicher und FIFOs",
    "logic": "GPU und Netzliste",
    "timing": "Zeitreserven der GPU",
    "domains": "Taktübergänge",
    "profile": "Reduzierter Kern",
    "capacity": "Ressourcen des R6",
    "load": "Lastfälle und nächster Schritt",
}
STYLE = """
@page {
    @bottom-left { content: "MEGA65 R6     /     PSX-GPU in Vivado     /     Phase B1"; }
}
@page:first { @top-left {content: "PHASE B1    /    ENTWICKLUNGSBERICHT";} }
#decision h1 { font-size: 24pt; }
#decision h2 { font-size: 17pt; }
#decision table td:first-child { width: 23%; }
#decision blockquote { margin-top: 4mm; }
#decision .hero p { font-size: 9.5pt; }
#clocking, #ram, #logic, #timing, #domains, #profile, #capacity, #load {font-size:10pt !important; line-height:1.41;}
#clocking img, #capacity img {width:100%;}
#ram td:first-child, #domains td:first-child { width: 24%; }
#timing table, #capacity table, #profile table { font-size: 8.6pt; }
#load table { font-size: 8.75pt; }
#timing td, #timing th, #capacity td, #capacity th, #load td, #load th { padding:1.7mm 1.4mm; }
#capacity td, #load td { white-space:nowrap; }
#capacity td:not(:first-child), #load td:not(:first-child) {text-align:right;}
"""


def render(destination):
    chunks = re.split(r"<!-- page (\w+) -->", (RESULTS / "README.md").read_text())
    sections = chunks[1::2]
    if chunks[0].strip() or sections != list(LABELS):
        raise ValueError(f"Unexpected sections: {sections}")
    style = (ROOT / "assets/report.css").read_text() + STYLE
    html = ['<!doctype html><html lang="de"><head><meta charset="utf-8">',
            '<title>Phase B1 · PSX-GPU in Vivado auf dem MEGA65 R6</title>',
            f'<style>{style}</style></head><body>']
    for key, text in zip(sections, chunks[2::2], strict=True):
        content = markdown.markdown(text.strip(), extensions=["tables", "sane_lists", "fenced_code"])
        # Keep public source links live, with no machine-specific file URIs.
        content = re.sub(r'<a href="(?!https://)[^"]*">(.*?)</a>', r'\1', content)
        if key == "decision":
            content = re.sub(r"<p>(.*?)</p>",
                             "<p>MEGA65 R6  ·  XC7A200T-2  ·  Vivado 2026.2  ·  Dezember 2026</p>",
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
    parser.add_argument("--out", type=Path, default=RESULTS / "phase-b1.pdf")
    render(parser.parse_args().out)
