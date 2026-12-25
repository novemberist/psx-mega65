#!/usr/bin/env python3
"""Copy ROM identity and simulation results from manifest, listing and logs into results/phase-e.

Vivado figures are left alone: they belong to the last reviewed full build (see build_id.txt).
"""
from __future__ import annotations

import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "results" / "phase-e"
STAGE = ROOT / "build" / "phase-e"


def pass_line(log: str, tag: str) -> dict[str, str]:
    text = (RES / "sim" / log).read_text()
    match = re.search(rf"^{tag},(.*)$", text, re.M)
    if not match:
        raise SystemExit(f"{log}: no {tag} line")
    return dict(item.split("=", 1) for item in match.group(1).split(","))


def main() -> None:
    manifest = json.loads((STAGE / "stage_manifest.json").read_text())
    listing = (STAGE / "m2m-stage/CORE/m2m-rom/m2m-rom.lis").read_text()
    symbol = lambda name: re.search(rf"\b{name}\s*:\s*(0x[0-9A-F]+)", listing).group(1)
    summary = json.loads((RES / "summary.json").read_text())

    rom = {"rom_bytes": manifest["m2m_rom_bytes"], "rom_sha256": manifest["m2m_rom_sha256"]}
    summary["stage"].update(
        m2m_rom_bytes=rom["rom_bytes"],
        m2m_rom_sha256=rom["rom_sha256"],
        m2m_source_sha256=manifest["m2m_source_sha256"],
    )
    e3 = pass_line("e3_firmware.log", "PASS_E3_FIRMWARE")
    pass_line("e3_firmware.log", "PASS_E3_SD_FAULT")
    summary["e3_firmware"].update(
        **rom, end_of_rom=symbol("END_OF_ROM"), heap=symbol("HEAP"), toc=int(e3["toc"]),
        bios_crc=e3["bios_crc"], lba180_crc=e3["lba180_crc"], mc_crc=e3["mc_crc"], sd_fault_recovered=True,
    )
    e2 = pass_line("e2_qnice.log", "PASS_E2_QNICE")
    e4 = pass_line("e4_boot.log", "PASS_E4_JOINT_BOOT")
    for section, values in (("e2_qnice", e2), ("e4_joint_boot", e4)):
        for key in summary[section].keys() & values.keys():
            summary[section][key] = type(summary[section][key])(values[key])
    fixes = (RES / "sim" / "rtl_fixes.log").read_text()
    if "ALL_RTL_FIXES_PASSED" not in fixes:
        raise SystemExit("rtl_fixes.log did not pass")
    summary["rtl_fixes"]["checks"] = len(re.findall(r"^PASS T", fixes, re.M))
    pad = re.search(r"^PASS e1_pad keys=(\d+)", (RES / "sim" / "e1_pad.log").read_text(), re.M)
    summary["e1_pad"]["keys"] = int(pad.group(1))
    (RES / "summary.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n")

    readme = (RES / "README.md").read_text()
    size = f"{rom['rom_bytes']:,}".replace(",", ".")
    for pattern, new in (
        (r"`[\d.]+ B`, `sha256=[0-9a-f]{12}`, `END_OF_ROM=0x[0-9A-F]+`",
         f"`{size} B`, `sha256={rom['rom_sha256'][:12]}`, `END_OF_ROM={symbol('END_OF_ROM')}`"),
        (r"`toc=\d+`, `16` Preload", f"`toc={e3['toc']}`, `16` Preload"),
        (r"`aud_nz=\d+`", f"`aud_nz={e2['aud_nz']}`"),
        (r"`keys=\d+`, `joy1=ok`", f"`keys={pad.group(1)}`, `joy1=ok`"),
    ):
        readme, count = re.subn(pattern, new, readme)
        if count != 1:
            raise SystemExit(f"README.md: pattern matched {count} times: {pattern}")
    (RES / "README.md").write_text(readme)
    print(f"summary updated: rom={rom['rom_sha256'][:12]} toc={e3['toc']} pad_keys={pad.group(1)}")


if __name__ == "__main__":
    main()
