#!/usr/bin/env python3
"""Build a paginated, searchable German PDF. Requires Markdown and WeasyPrint."""

import argparse
from pathlib import Path
import re

import markdown
from weasyprint import HTML

ROOT = Path(__file__).resolve().parents[1]
SECTIONS = (
    "Entscheidung",
    "Referenzsystem",
    "Zielarchitektur",
    "1   /   Ressourcen",
    "1   /   Portierung",
    "1   /   Taktplan",
    "2   /   Speicher",
    "2   /   GPU-Simulation",
    "2   /   Bandbreite",
    "2   /   SDRAM",
    "2   /   Arbitration",
    "2   /   Bus-Simulation",
    "2   /   Speichervergleich",
    "2   /   HyperRAM",
    "3   /   Host-Ersatz",
    "3   /   Image-Format",
    "3   /   Disc-Timeline",
    "3   /   SD-Streaming",
    "3   /   CD-Simulation",
    "3   /   Persistenz",
    "4   /   Video",
    "4   /   Bild und Ton",
    "4   /   Audiofilter",
    "5   /   Eingabe",
    "6   /   Risiken",
    "6   /   Entwicklungsplan",
    "Anhang   /   Methodik",
)


def render(source, dest):
    style = (ROOT / "assets/report.css").read_text()
    html = [
        '<!doctype html><html lang="de"><head><meta charset="utf-8">',
        "<title>PSX_MiSTer auf dem MEGA65 · Technische Machbarkeitsstudie</title>",
        '<meta name="description" content="FPGA-Ressourcen, Speicher, CD-Streaming und Portierungsplan für den MEGA65.">',
        "<style>",
        style,
        "</style></head><body>",
    ]
    pages = re.split(r"<!-- page (\w+) -->", source.read_text())
    assert len(pages) == 1 + 2 * len(SECTIONS) and not pages[0].strip()
    for title, key, page in zip(SECTIONS, pages[1::2], pages[2::2], strict=True):
        # Markdown carries explicit anchors. In PDF the section itself has this ID.
        page = page.strip().removeprefix(f'<a id="s{key}"></a>')
        content = markdown.markdown(
            page.strip(), extensions=["tables", "fenced_code", "sane_lists"]
        )
        # Avoid absolute local links to the build machine. Keep external source links.
        content = re.sub(
            r'<a href="(?:results/|tools/|experiments/|tests/|README\.md)[^"]*">',
            '<a href="#s22">',
            content,
        )
        if key == "01":
            content = '<div class="hero">' + content.replace("</p>", "</p></div>", 1)
        html.append(f'<section id="s{key}" data-section="{title}">{content}</section>')
    html.append("</body></html>")
    doc = HTML(string="\n".join(html), base_url=str(ROOT) + "/").render()
    doc.write_pdf(dest)
    print(f"{dest}: {len(doc.pages)} pages")
    if len(doc.pages) != len(SECTIONS):
        raise SystemExit("Unexpected pagination. Check fonts, column widths and section lengths.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=ROOT / "feasibility-study.md")
    parser.add_argument("--dest", type=Path, default=ROOT / "feasibility-study.pdf")
    args = parser.parse_args()
    render(args.source, args.dest)
