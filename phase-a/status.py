#!/usr/bin/env python3
"""Populate a separate Phase A workbook snapshot from verified R6 captures."""

import argparse
import csv
import json
import math
from pathlib import Path
import re
from xml.sax.saxutils import escape
from zipfile import ZipFile

from hardware import check_demo, read_timing
from measure import NAMES, analyze
from prepare import digest

PROJECT = Path(__file__).resolve().parents[1]
COLUMNS = {(100, "M"): "C", (100, "S"): "D", (133, "M"): "E",
           (133, "S"): "F", (162, "M"): "G", (162, "S"): "H"}


def cell(xml, address, value, *, cached=False):
    """Keep sheet layout, formula definitions, styles and validations intact."""
    expr = rf'<c r="{address}" s="(\d+)"(?: t="\w+")?(?:/>|>.*?</c>)'
    matches = list(re.finditer(expr, xml))
    if len(matches) != 1:
        raise ValueError(f"Missing template cell: {address}")
    found = matches[0]
    previous = found[0]
    if cached:
        if "<f>" not in previous:
            raise ValueError("Formula cache expected")
        replacement = re.sub("<v>.*?</v>", f"<v>{escape(str(value))}</v>", previous, count=1)
    else:
        if "<f>" in previous:
            raise ValueError(f"Refusing to overwrite formula: {address}")
        prefix = f'<c r="{address}" s="{found[1]}"'
        if isinstance(value, str):
            replacement = prefix + f' t="inlineStr"><is><t>{escape(value)}</t></is></c>'
        else:
            replacement = prefix + f"><v>{value}</v></c>"
    return xml[:found.start()] + replacement + xml[found.end():]


def provenance(directory, target):
    meta = json.loads((directory / "run.json").read_text())
    manifest = json.loads((directory / "manifest.json").read_text())
    sha = (directory / "reports/bitstream.sha256").read_text().split()[0]
    if (meta["origin"] != "board" or meta["revision"] != "R6" or sha != meta["bitstream_sha256"]
            or not re.fullmatch(r"[a-f0-9]{64}", sha) or manifest["target"] != target):
        raise ValueError(f"Expected an R6 {target} archive")
    return manifest, read_timing(directory / "reports"), sha


def archived(frame):
    manifest, timing, sha = provenance(frame.parent, "probe")
    meta = json.loads((frame.parent / "run.json").read_text())
    if "frame_sha256" in meta and meta["frame_sha256"].get(frame.name) != digest(frame):
        raise ValueError("Archived UART hash mismatch")
    recorded = json.loads(frame.with_suffix(".json").read_text())
    r = analyze(frame.read_bytes(), origin="board")
    if "diagnostic" in r or "load11" in manifest:
        raise ValueError("Keep the interlace diagnostics separate from the phase A qualification")
    if recorded["errors"] or recorded["origin"] != "board" or r["errors"]:
        raise ValueError(f"Review failed run before import: {frame}")
    if recorded.get("corrupt_frames") != 0 or any(recorded[k] != v for k, v in r.items()):
        raise ValueError("Capture and archive differ")
    if (manifest["clock"]["mhz"], manifest["clock"]["steps"]) != (r["mhz"], r["phase_steps"]):
        raise ValueError("Unexpected clock parameters")
    if r["profile"] in "MS" and r["window_ms"] != manifest["short_ms"]:
        raise ValueError("Unexpected short test duration")
    return r, timing, sha


def select_point(measurements, reviewed, qualified):
    """Require the complete protocol on one reviewed image before closing A5."""
    if qualified not in reviewed:
        raise ValueError("The chosen bitstream needs an I/O and CDC review")
    runs = [r for _, r, _, sha in measurements if sha == qualified]
    if not set("IFMSD") <= {r["profile"] for r in runs}:
        raise ValueError("Need I, F, M, S and D on the same bitstream")
    for r in runs:
        if r["profile"] not in "MD":
            continue
        if (r["missed_targets"] or any(c["peak_at_ms_end"] != 0 for c in r["classes"].values())
                or r["profile"] == "D" and not r["long_run_candidate"]):
            raise ValueError("The chosen point requires separate engineering assessment")
    return next(r for r in runs if r["profile"] == "D")


def routing_stop(folder):
    """Load an unprogrammed negative route without passing it through the board importer."""
    manifest = json.loads((folder/"manifest.json").read_text())
    report = json.loads((folder/"summary.json").read_text())
    lanes = json.loads((folder/"lanes.json").read_text())
    with (folder/"timing.tsv").open() as stream:
        rows = list(csv.DictReader(stream,delimiter="\t"))
    timing = {r["metric"]:float(r["value_ns"]) for r in rows}
    if (len(rows)!=4 or set(timing)!={"WNS","TNS","WHS","THS"}
            or not all(math.isfinite(v) for v in timing.values()) or timing!=report["timing_ns"]
            or min(timing["WNS"],timing["WHS"])>=0 or lanes["passed"]
            or manifest["board_revision"]!="R6" or manifest["target"]!="probe"
            or manifest["clock"]!=report["clock"] or "load11" in manifest
            or report["bitstream_sha256"] or any(folder.glob("*/run.json"))):
        raise ValueError(f"{folder}: expected a failed full R6 route without a bitstream")
    for file,key in (("timing.tsv","reports/timing.tsv"),("manifest.json","manifest.json")):
        if digest(folder/file)!=lanes["checkpoint"][file] or digest(folder/file)!=report["source_sha256"][key]:
            raise ValueError(f"{folder}: timing and project hashes differ")
    return manifest["clock"]["mhz"],timing


def export(destination, *, captures=(), demo=None, screen=False, reviewed=(), qualified=None, stops=()):
    template = PROJECT / "work-plan.xlsx"
    if destination.exists():
        raise FileExistsError(destination)
    with ZipFile(template) as src:
        entries = [(key, src.read(key)) for key in src.infolist()]
    sheets = {n: f"xl/worksheets/sheet{n}.xml" for n in (1, 2, 3, 5)}
    text = {n: next(data.decode() for key, data in entries if key.filename == name)
            for n, name in sheets.items()}
    progress = ["In Arbeit"] * 5
    notes = ["JTAG und ROM geprüft", "RTL und Pinmodell", "Vollsimulation, 4 Bänke",
             "Modelle M und S", "R6-Dauerlauf offen"]
    if screen and not demo:
        raise ValueError("A confirmed display requires a demo archive")
    if demo:
        provenance(demo, "demo")
        check_demo((demo / "demo.uart").read_bytes())
        progress[0] = "Erledigt" if screen else "In Arbeit"
        notes[0] = "Bild und UART bestätigt" if screen else "UART erfasst, Bild offen"
    used, seen, index = set(), {}, {}
    long_clocks = []
    measurements = [(frame, *archived(frame)) for frame in captures]
    for _, r, _, sha in measurements:
        seen.setdefault(sha, set()).add(r["profile"])
    if any("I" not in seen.get(sha, set()) for sha in reviewed):
        raise ValueError("An engineering review requires a clean I run for the same bitstream")
    if qualified and not (demo and screen):
        raise ValueError("A5 requires the A1 reference and display check")
    chosen = select_point(measurements, reviewed, qualified) if qualified else None
    for frame, r, timing, sha in measurements:
        mode = r["profile"]
        if mode not in "MSD":
            continue
        if mode in "MS" and (r["mhz"], mode) not in COLUMNS:
            raise ValueError(f"No {r['mhz']} MHz column in the original workbook. Export this diagnostic run separately.")
        column = ("J" if "I" in used else "I") if mode == "D" else COLUMNS[r["mhz"], mode]
        if column in used:
            raise ValueError(f"Duplicate measurement for {column}")
        used.add(column)
        if mode == "D":
            long_clocks.append(r["mhz"])
            if len(set(long_clocks)) > 1:
                text[3] = cell(text[3], "J4", "2. Taktstufe")
        key = f"{sha[:6]}-{r['sequence']}"
        if key in index:
            raise ValueError(f"Duplicate run key: {key}")
        index[key] = str(frame.resolve().relative_to(PROJECT))
        rates = [r["classes"][n]["useful_bytes"] / (1000 * r["window_ms"]) for n in NAMES]
        fields = {6: key, 7: r["measured_mhz"], 8: r["window_ms"] / 1000, 18: r["mean_ns"],
                  19: r["median_ns"], 20: r["p99_ns"], 21: r["max_ns"], 22: r["drain_ms"],
                  23: r["data_errors"], 26: timing["WNS"], 27: timing["WHS"]}
        fields.update(dict(enumerate(rates, start=10)))
        # An empty queue at every millisecond boundary proves that debt
        # never crosses windows. Nonzero queues need separate assessment.
        if sha in reviewed:
            if all(c["peak_at_ms_end"] == 0 for c in r["classes"].values()):
                fields[24] = "Ja"
            elif mode == "S" and chosen and r["drain_ms"] > 1:
                # This overload run exceeds the specified drain limit.
                fields[24] = "Nein"
            fields[25] = "Ja"
        for row, value in fields.items():
            if value is not None:
                text[3] = cell(text[3], f"{column}{row}", value)
        ratio = min(c["useful_bytes"] / c["target_bytes"] for c in r["classes"].values())
        text[3] = cell(text[3], column+"14", round(sum(rates), 6), cached=True)
        text[3] = cell(text[3], column+"16", ratio, cached=True)
        if 24 in fields and all(v is not None for v in fields.values()):
            msg = "Diagnose" if mode == "S" else "Ziel erfüllt" if mode == "D" else "Kurztest OK"
            if mode != "S" and r["missed_targets"]:
                msg = "Prüfen"
            text[3] = cell(text[3], column+"28", msg, cached=True)
    for sha, modes in seen.items():
        if "I" in modes:
            progress[1:3] = ["Erledigt", "Erledigt"]
            notes[1:3] = [sha[:16], "R6 · 64 MiB geprüft"]
        if set("FMS") <= modes:
            progress[3] = "Erledigt"
            notes[3] = "R6 · F, M und S erfasst"
        if "D" in modes:
            notes[4] = "Dauerlauf erfasst, prüfen"
    message = "Phase A läuft. Siehe results/phase-a/README.md. Freigabe offen."
    if chosen:
        progress[4] = "Erledigt"
        notes[1] = qualified[:16]
        notes[4] = f'{chosen["mhz"]} MHz · 30 min bestanden'
        mean = str(round(chosen["mean_ns"], 1)).replace(".", ",")
        message = (f'{chosen["mhz"]} MHz, 30 min M, Ø {mean} ns. '
                   'Siehe results/phase-a/README.md. Projektentscheid offen.')
        text[1] = cell(text[1], "A2",
                       f'Phase A abgeschlossen · R6 bei {chosen["mhz"]} MHz · 30 min Mischlast · '
                       f'Ø {mean} ns je kurzem Lesezugriff · Entscheidung über B offen')
        text[1] = cell(text[1], "C16",
                       "A1 bis A5 sind geprüft. Die Spalte „Ist · PT“ summiert nur manuell erfasste "
                       "Personentage. Ohne Einträge steht dort 0.")
        text[1] = cell(text[1], "C17",
                       "Die ausgefüllten Messspalten enthalten je einen R6-Lauf. Weitere Messwerte "
                       "und Timingberichte stehen in results/phase-a/.")
        text[1] = cell(text[1], "A21",
                       "Der Speichertest prüft synthetische Zugriffe. Erst die GPU-Messungen in B "
                       "zeigen, ob der Port die Fristen für die Bildausgabe einhält.")
        text[3] = cell(text[3], "A1", "A   /   SDRAM auf dem R6   /   Messungen")
        text[3] = cell(text[3], "A2",
                       "M steht für Mischlast, S für Stress. Leere Spalten enthalten keine Hardwaremessung. "
                       "Die eingetragenen Werte stammen aus den jeweiligen Läufen auf einem R6.")
        recovery = [key for key, path in index.items()
                    if json.loads((PROJECT / path).with_name("run.json").read_text()).get("uart_recovery")]
        footer = "Die Zuordnung der Lauf-IDs zu den Rohdaten steht in der zugehörigen Datei .runs.json."
        if recovery:
            footer += f' Bei {", ".join(recovery)} kam der vollständige Abschlussrahmen nach einer UART-Unterbrechung an.'
        text[3] = cell(text[3], "A38", footer)
    if stops:
        for folder in stops:
            mhz,timing = routing_stop(folder)
            for mode in "MS":
                column = COLUMNS.get((mhz,mode))
                if column is None or column in used or mhz in long_clocks:
                    raise ValueError("No unused timing columns for the rejected clock")
                used.add(column)
                text[3] = cell(text[3], column+"26", timing["WNS"])
                text[3] = cell(text[3], column+"27", timing["WHS"])
        text[1] = cell(text[1], "C17",
                       "Spalten mit Lauf-ID enthalten Messungen auf dem R6. Negative WNS- oder WHS-Werte "
                       "ohne Lauf-ID stammen aus dem Routing. Siehe results/phase-a/routed.csv.")
        text[3] = cell(text[3], "A2",
                       "M steht für Mischlast, S für Stress. Bei negativem Timing ohne Lauf-ID blieb der "
                       "Boardtest aus. Die Zeilen 26 und 27 zeigen dann nur das Routing-Ergebnis.")
    for i, (state, note) in enumerate(zip(progress, notes), 5):
        text[2] = cell(text[2], f"G{i}", state)
        text[2] = cell(text[2], f"K{i}", note)
    text[1] = cell(text[1], "J8", f"{progress.count('Erledigt')} / 5", cached=True)
    text[5] = cell(text[5], "G5", message)
    changes = {sheets[k]: v.encode() for k, v in text.items()}
    with ZipFile(destination, "x") as out:
        for key, content in entries:
            out.writestr(key, changes.get(key.filename, content))
    if index:
        destination.with_suffix(".runs.json").write_text(json.dumps(index, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--demo", type=Path)
    parser.add_argument("--screen-confirmed", action="store_true")
    parser.add_argument("--reviewed", action="append", default=[], metavar="SHA256")
    parser.add_argument("--qualified", metavar="SHA256", help="Mark A5 done after reviewing the full campaign")
    parser.add_argument("--frame", action="append", default=[], type=Path)
    parser.add_argument("--routing-stop", action="append", default=[], type=Path,
                        help="Include WNS/WHS only for an unprogrammed negative R6 route")
    args = parser.parse_args()
    export(args.destination, captures=args.frame, demo=args.demo, screen=args.screen_confirmed,
           reviewed=args.reviewed, qualified=args.qualified, stops=args.routing_stop)


if __name__ == "__main__":
    main()
