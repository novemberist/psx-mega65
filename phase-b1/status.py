#!/usr/bin/env python3
"""Create a B1 workbook snapshot, preserving all Phase A run records and decisions."""
import argparse
import json
from pathlib import Path
import re
from xml.sax.saxutils import escape
from zipfile import ZipFile

from budget import evaluate

ROOT = Path(__file__).resolve().parents[1]
PHASE_A = ROOT / "results/phase-a/status.xlsx"
EVIDENCE = ROOT / "results/phase-b1"


def replace_cell(xml, addr, text, previous_count=None):
    found, = re.finditer(rf'<c r="{addr}" s="(\d+)"(?: t="\w+")?(?:/>|>.*?</c>)', xml)
    if previous_count is not None:
        old = f"<v>{previous_count}</v>"
        if "<f>" not in found[0] or old not in found[0]:
            raise ValueError(f"{addr} is not the expected formula")
        new = found[0].replace(old, f"<v>{escape(text)}</v>", 1)
    else:
        if "<f>" in found[0]:
            raise ValueError(f"Refusing to overwrite formula at {addr}")
        new = f'<c r="{addr}" s="{found[1]}" t="inlineStr"><is><t>{escape(text)}</t></is></c>'
    return xml[:found.start()] + new + xml[found.end():]


def check_results():
    def read(name):
        return json.loads((EVIDENCE / name).read_text())

    budget = evaluate(EVIDENCE)
    sim = read("sim/summary.json")
    if (budget != read("budget.json") or sim["rtl"]["rams"] != 8 or sim["rtl"]["fifos"] != 19
            or sim["netlists"]["rams"] != 9 or sim["netlists"]["fifos"] != 6
            or sim["replay"]["cases"] != 6 or sim["transactions"]["cases"] != 14
            or sim["polygons"]["commands"] != [12, 12, 13, 13]):
        raise ValueError("Check B1 evidence before marking B1 complete")
    return budget


def build(path):
    if path.resolve() in (PHASE_A.resolve(), (ROOT / "work-plan.xlsx").resolve()):
        raise ValueError("Use a new snapshot")
    budget = check_results()
    lut = f'{budget["profile"]["lut"]:,}'.replace(",", ".")
    updates = {
        1: [
            ("A2", "Phase B1 abgeschlossen · GPU in Vivado geprüft · Reduzierter Kern mit "
             + lut + " LUTs · Nächster Schritt B2"),
            ("J9", "1 / 4", "0 / 4"),
            ("C16", "A1 bis A5 und B1 sind geprüft. Die Spalte „Ist · PT“ summiert nur manuell erfasste Personentage."),
            ("C18", "Die Sollwerte stammen aus der Simulation. Die GPU-Messungen auf dem R6 folgen in B4."),
            ("A21", "B1 prüft die isolierte GPU. Erst B2 bis B4 zeigen, ob die GPU mit dem SDRAM auf dem R6 die Bildfristen hält."),
        ],
        2: [("G10", "Erledigt"), ("K10", "results/phase-b1/README.md")],
        5: [
            ("G5", "100 MHz · 30 min bestanden. B1 wurde beauftragt. Siehe results/phase-a/README.md."),
            ("G6", "B1 geprüft. GPU mit SDRAM und Ausgabe auf dem R6 noch offen. Siehe results/phase-b1/README.md."),
        ]
    }
    sheets = {f"xl/worksheets/sheet{i}.xml": edits for i, edits in updates.items()}
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(PHASE_A) as source, ZipFile(path, "w") as out:
        for record in source.infolist():
            content = source.read(record)
            if record.filename in sheets:
                before = content.decode()
                xml = before
                for item in sheets[record.filename]:
                    xml = replace_cell(xml, *item)
                if re.findall("<f>.*?</f>", before) != re.findall("<f>.*?</f>", xml):
                    raise ValueError(f"Unexpected formula change in {record.filename}")
                content = xml.encode()
            out.writestr(record, content)
    path.with_suffix(".runs.json").write_bytes(PHASE_A.with_suffix(".runs.json").read_bytes())


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("out", type=Path, nargs="?", default=EVIDENCE / "status.xlsx")
    build(p.parse_args().out)
