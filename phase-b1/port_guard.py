"""Guard speculative RAM reads and stop the disabled 24-bit display dither."""
from pathlib import Path


def replace(text, old, updated):
    if text.count(old) != 1:
        raise ValueError(f"Unexpected RAM binding: {old}")
    return text.replace(old, updated)


def protect(name, text, changes):
    if name == "gpu.vhd":
        # Both ports run on clk2x. Keep the wide write intact. A 16-bit
        # read in the very same 64-bit row would have undefined data.
        # reqVRAMDone is registered after the final beat, so the narrow
        # port has a full cycle to fetch before WRITING consumes it.
        anchor = "architecture arch of gpu is"
        text = replace(text, anchor, anchor + """
   signal b1_line_read, b1_line_read2 : std_logic;""")
        for suffix, writing in [
            ("", "vram_DOUT_READY and reqVRAMStore and (not reqVRAMStore2)"),
            ("2", "vram_DOUT_READY and reqVRAMStore2"),
        ]:
            label = f"   ilineram{suffix}: entity mem.dpram_dif"
            start = text.index(label)
            stop = text.index("   );", start)
            ram = text[start:stop]
            if (ram.count("=> clk2x,") != 2 or f"std_logic_vector(reqVRAMaddr{suffix})" not in ram or
                    "wren_b      => '0'" not in ram or f"wren_a      => ({writing})" not in ram or
                    "addr_width_a  => 8," not in ram or "addr_width_b  => 10," not in ram):
                raise ValueError(f"Unverified line buffer {suffix}")
            selected = f"b1_line_read{suffix}"
            wire = f"""   {selected} <= '0' when ({writing}) = '1'
      and reqVRAMaddr{suffix} = vramLineAddr(9 downto 2) else '1';

"""
            old = "      address_b   => std_logic_vector(vramLineAddr),"
            text = replace(text, ram, wire + replace(ram, old, f"      clken_b     => {selected},\n" + old))
        changes["line_read_enable"] = "Hold same-cycle B reads of the 64-bit word being filled"
    elif name == "gpu_videoout_async.vhd":
        # This is the optional output dither, not the PSX draw-mode logic.
        # Even with its output mux disabled it writes row zero at startup.
        # Disable the producer only for the fixed B1 configuration.
        wrapper = Path(__file__).parent / "rtl/graphics.vhd"
        if "dither24 => '0'" not in wrapper.read_text() or "igpu_dither : entity work.gpu_dither" not in text:
            raise ValueError("Revalidate the dither RAM before enabling 24-bit output dithering")
        text = replace(text, "      ce        => ditherCE,", "      ce        => '0',")
        changes["display_dither"] = "Hold disabled output dither at CE=0 (static dither24=0)"
    elif name == "gpu_pixelpipeline.vhd":
        # Texture fills occur during WAITTEXTURE. The stalled pipeline
        # cannot consume the old tag. Re-read on the completion cycle.
        if ("vram_DOUT_READY = '1' and state = WAITTEXTURE" not in text or
                "pipeline_stall <= '1' when (pixelStall = '1' or state /= IDLE" not in text):
            raise ValueError("Unexpected texture stall protocol")
        old = "         address_b   => std_logic_vector(cache_address_b(i)),"
        text = replace(text, old, "         clken_b     => (not cache_wren_a),\n" + old)
        changes["texture_read_enable"] = "Hold cache output during WAITTEXTURE writes"
    return text
