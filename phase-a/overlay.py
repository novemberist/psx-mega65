"""Apply a minimal R6-only overlay to an archived M2M staging tree."""

from fractions import Fraction
import hashlib
from pathlib import Path
import re
import shutil

HERE = Path(__file__).resolve().parent
CLOCKS = {100: (1, 8.0, 8), 110: (1, 11.0, 10), 133: (5, 33.25, 5), 162: (5, 40.5, 5)}


def clock_plan(mhz, steps):
    """Clock phase can move by one eighth of a VCO period per step."""
    div, mult, out = CLOCKS[mhz]
    vco = Fraction(100) * Fraction(mult) / div
    # Keep CK strictly between consecutive data edges. Avoid the zero-phase
    # boundary where the multicycle relationship changes by a full period.
    if vco / out != mhz or not 600 <= vco <= 1200 or not -4 * out < steps < 4 * out:
        raise ValueError("Invalid clock parameters")
    phase = 180.0 + 45.0 * steps / out
    return dict(mhz=mhz, div=div, mult=mult, out=out, phase=phase, steps=steps)


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Expected exactly one occurrence of {old!r}")
    return text.replace(old, new)


def wire_probe(top):
    entity = top.split("end entity mega65_r6;", 1)[0]
    declarations = re.findall(
        r"^   ((?:clk_i|reset_button_i|uart_\w+|sdram_\w+) +: *in(?:out)? +std_logic[^;]*|"
        r"(?:uart_\w+|sdram_\w+) +: *out +std_logic[^;]*)(?:;|$)", entity.rstrip().removesuffix(");").rstrip(),
        flags=re.MULTILINE,
    )
    names = [line.split()[0] for line in declarations]
    if len(set(names)) != 15:
        raise ValueError(f"Unexpected R6 ports: {names}")
    declarations.insert(1, "reference_i             : in    std_logic")
    declaration = "   component u44_r6 is\n      port (\n         " + ";\n         ".join(declarations)
    declaration += "\n      );\n   end component;\n"
    marker = "architecture synthesis of mega65_r6 is\n"
    top = replace_once(top, marker, marker + declaration)
    bindings = ",\n      ".join([f"{n} => {n}" for n in names] + ["reference_i => qnice_clk"])
    inst = "   i_probe : u44_r6 port map (\n      " + bindings + "\n   );\n"
    lines = top.splitlines(keepends=True)
    unused = [line for line in lines if re.match(r"^   sdram_\w+\s*<=", line)]
    if len(unused) != 11:
        raise ValueError("R6 SDRAM tie-offs changed")
    # Keep both SPI chip-selects and MOSI high and both card clocks low.
    for prefix in ("sd", "sd2"):
        for suffix, value in (("reset_o", "1"), ("clk_o", "0"), ("mosi_o", "1")):
            inst += f"   {prefix}_{suffix} <= '{value}';\n"
    top = replace_once(top, "".join(unused), inst)
    replacements = {"uart_txd_o": "open", "uart_rxd_i": "'1'"}
    # Keep both the analog DAC and HDMI silent, including the first clocks
    # before the mute control has crossed into the audio domain.
    for channel in ("l", "r"):
        top = replace_once(top, f"main_audio_{channel}_i          => main_audio_{channel},",
                          f"main_audio_{channel}_i          => (others => '0'),")
    top = replace_once(top, "qnice_audio_mute_i      => qnice_audio_mute,",
                       "qnice_audio_mute_i      => '1',")
    for prefix in ("sd", "sd2"):
        for suffix in ("reset_o", "clk_o", "mosi_o"):
            replacements[f"{prefix}_{suffix}"] = "open"
        for suffix in ("cd_i", "miso_i"):
            replacements[f"{prefix}_{suffix}"] = "'1'"
    for name, value in replacements.items():
        # Restrict to the original framework instance, excluding our new instance.
        left, framework = top.split("i_framework : entity work.framework")
        framework, count = re.subn(rf"(?m)^( +{name}\s*=>\s*){name},", rf"\g<1>{value},", framework)
        if count != 1:
            raise ValueError(f"Cannot reroute {name}")
        top = left + "i_framework : entity work.framework" + framework
    return top


def overlay(root, mhz, steps):
    params = clock_plan(mhz, steps)
    directory = root.parent / "probe"
    directory.mkdir()
    top = root / "M2M/vhdl/top_mega65-r6.vhd"
    top.write_text(wire_probe(top.read_text()))
    src = (HERE / "board/u44_r6.sv.in").read_text()
    for key, value in params.items():
        src = src.replace(f"@{key.upper()}@", str(value))
    if re.search(r"@[A-Z]+@", src):
        raise ValueError("Unknown placeholder in board module")
    (directory / "u44_r6.sv").write_text(src)
    shutil.copyfile(HERE / "board/u44.xdc", directory / "u44.xdc")
    shutil.copyfile(HERE / "board/u44_meter.sv", directory / "u44_meter.sv")
    for path in (HERE / "rtl").glob("*.sv*"):
        shutil.copyfile(path, directory / path.name)
    hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in directory.iterdir()}
    return {"clock": params, "probe_files": hashes, "uart_baud": 115200, "audio_muted": True,
            "seed": "65a15eed", "short_ms": 10, "long_ms": 1800000, "cpu_quota": 5}
