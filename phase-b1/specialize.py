"""Two local GPU transformations for the fixed B1 boundary only."""
import re


def omit_secondary_framebuffer(data):
    # The source commit is pinned. Keep explicit upstream line numbers for review.
    # This is the optional 480p work-around, distinct from native interlace.
    lines = data.splitlines(keepends=True)
    for position, needle in {
        704: "-- 480i framebuffer logic", 761: "end if;", 763: "-- fps counter",
        1697: "if (videoout_reports.irq_VBLANK", 1698: "interlaced480pHack = '1'",
        1705: "end if;", 1794: "elsif (frameClearRequest", 1795: "<= CLEARLINESTART;",
        1863: "when CLEARLINESTART =>", 1875: "when CLEARLINE =>", 1888: "end case;"
    }.items():
        if needle not in lines[position-1]:
            raise ValueError(f"Unexpected gpu.vhd at {position}")
    if data.count("<= CLEARLINESTART;") != 1 or data.count("<= CLEARLINE;") != 1:
        raise ValueError("Additional framebuffer state transition")
    # Keep the enumeration and a defined fallback for corrupt state encodings.
    lines[1862:1886] = [
        "               when CLEARLINESTART | CLEARLINE =>\n",
        "                  vramState <= IDLE;\n",
    ]
    del lines[1793:1795]
    del lines[1696:1705]
    lines[703:761] = [
        "            -- B1 only: the secondary 480p framebuffer is statically disabled.\n",
        "            -- synthesis translate_off\n",
        "            assert interlaced480pHack='0' severity failure;\n",
        "            -- synthesis translate_on\n",
    ]
    return "".join(lines)


def register_span(data):
    # The only predecessor of CALCBOUNDARY1 is SORTVERTICES, which permutes
    # the three coordinates. Their maximum pairwise distance is invariant.
    lines = data.splitlines(keepends=True)
    if (data.count("<= CALCBOUNDARY1;") != 1 or "SORTVERTICES =>" not in lines[587]
            or "<= CALCBOUNDARY1;" not in lines[588] or "signal vt " not in lines[152]
            or not re.search(r"x\s+:\s+integer range -2048 to 2047", data)):
        raise ValueError("Unexpected polygon scheduling")
    span = lines[631:634]
    if sum(s.count("xMax :=") for s in span) != 3:
        raise ValueError("Unexpected span calculation")
    for pos in (635, 637):
        if "targetTiming <=" not in lines[pos] or "* xMax *" not in lines[pos]:
            raise ValueError("Unexpected timing expression")
        lines[pos] = lines[pos].replace("* xMax *", "* b1_span *")
    # Recompute after sorting during simulation. Keep the comparison out of hardware.
    lines[631:634] = [
        "                  -- synthesis translate_off\n",
        *span,
        '                  assert xMax=b1_span report "Width changed during vertex sort" severity failure;\n',
        "                  -- synthesis translate_on\n",
    ]
    lines[588:588] = [
        "                  -- B1: register width one existing state before the multiply.\n",
        *span,
        "                  b1_span <= xMax;\n",
    ]
    lines.insert(153, "   signal b1_span : integer range 0 to 4095;\n")
    return "".join(lines)


def signed_clip(data):
    # numeric_std's "natural > unsigned" overload cannot accept negative x.
    # Compare as integers, so partially visible triangles also reach clipping.
    condition = "to_integer(xStart(43 downto 32)) > drawingAreaRight"
    if data.count(condition) != 1:
        raise ValueError("Unexpected clipping expression")
    return data.replace(condition, "to_integer(xStart(43 downto 32)) > to_integer(drawingAreaRight)")


def fixed_gpu(name, data, changes):
    if name == "gpu.vhd":
        changes["secondary_framebuffer"] = "off"
        return omit_secondary_framebuffer(data)
    if name == "gpu_poly.vhd":
        changes["span_register"] = "SORTVERTICES"
        changes["signed_clip"] = "integer comparison"
        return signed_clip(register_span(data))
    return data
