#!/usr/bin/env python3
"""Compare sheet 8 of the published TE0765-06 schematic with an R6 manifest."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

SCHEMATIC_SHA256 = "ac5d1675e82394631371e00c59390c10952e2caed382f9a0103022137b3cab2a"


def net_name(port):
    """Translate a top-level port name without looking up any pin numbers."""
    name = re.sub(r"_i?o(\[|$)", r"\1", port).replace("_n", "#")
    return name.replace("[", "").replace("]", "").upper()


def read_schematic(pdf):
    if hashlib.sha256(pdf.read_bytes()).hexdigest() != SCHEMATIC_SHA256:
        raise ValueError("This parser is limited to the reviewed TE0765-06.PDF")
    xml = subprocess.check_output(["pdftotext", "-bbox", "-f", "8", "-l", "8", pdf, "-"])
    words = [(e.text, float(e.attrib["xMin"]), float(e.attrib["xMax"]), float(e.attrib["yMax"]))
             for e in ET.fromstring(xml).iter() if e.tag.endswith("word")]
    pins = {"fpga": {}, "u44": {}}
    for net, x0, x1, y in words:
        if not re.fullmatch(r"SDRAM_(?:A\d+|BA\d+|DQ\d+|DQM[HL]|CLK|CKE|(?:CAS|RAS|CS|WE)#)", net):
            continue
        # The FPGA banks occupy the upper row. U44 is below them. Each pin
        # label and its adjacent net share a baseline within 0.13 PDF points.
        hits = [pin for pin, px0, px1, py in words if re.fullmatch(r"[A-Z]{1,2}\d{1,2}", pin)
                and abs(py - y) < 0.2 and min(abs(px1 - x0), abs(px0 - x1)) < 40]
        block = pins["fpga" if y < 300 else "u44"]
        if len(hits) != 1 or net in block:
            raise ValueError(f"Ambiguous schematic pin for {net}: {hits}")
        block[net] = hits[0]
    for chip, signals in pins.items():
        if len(signals) != 39 or len(set(signals.values())) != 39:
            raise ValueError(f"Expected 39 distinct pins on {chip}")
    return pins


def compare(pins, manifest):
    ports = manifest["u44_pins"]
    if len(ports) != 39 or set(map(net_name, ports)) != set(pins["fpga"]) or set(pins["fpga"]) != set(pins["u44"]):
        raise ValueError("Net sets differ")
    rows = []
    for port, package_pin in sorted(ports.items()):
        net = net_name(port)
        if package_pin != pins["fpga"][net]:
            raise ValueError(f"Pin mismatch for {net}")
        rows.append((net, port, package_pin, pins["u44"][net]))
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("schematic", type=Path)
    parser.add_argument("manifest", type=Path)
    args = parser.parse_args()
    matches = compare(read_schematic(args.schematic), json.loads(args.manifest.read_text()))
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("net", "port", "fpga_ball", "u44_ball"))
    writer.writerows(matches)
