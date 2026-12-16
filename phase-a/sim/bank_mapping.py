"""Permute complete rows in simulation while leaving all logical CPU and VRAM accesses intact."""

# Byte offsets in the 64 MiB R6 test. Bank 2, MiB 33 is unused by the proposed
# card and executable regions. A swap instead of a copy preserves all RAM.
SELECT = {"halves":19, "stripes":11}
VRAM = 16 << 20
SPARE = 33 << 20
MIB = 1 << 20
ROW = 1 << 11


def physical(logical, layout):
    if not 0 <= logical < 64*MIB:
        raise ValueError("Address outside U44")
    if layout == "single":
        return logical
    swap = bool(logical & (1 << SELECT[layout]))
    if swap and logical//MIB in (16,33):
        return logical ^ (VRAM ^ SPARE)
    return logical


def replace(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Source changed, recheck temporary wiring")
    return text.replace(old, new)


def specialize(copies, layout):
    """Add a combinational address permutation *before* the original controller."""
    bit = SELECT[layout]
    marker = "    u44_controller #(.MHZ(MHZ)) controller ("
    wire = f"""    // Simulation only. Preserve the byte within its complete 2 KiB row.
    wire swap_row = (index[22:17] == 6'd16 || index[22:17] == 6'd33) && index[{bit-3}];
    wire [22:0] physical_index = swap_row ? (index ^ 23'h620000) : index;
"""
    core = replace(copies["u44_probe.sv"], marker, wire+marker)
    copies["u44_probe.sv"] = replace(core,".addr(index)",".addr(physical_index)")

    # Derive byte addresses from the actual bank, open row and column pins.
    # This independent check uses range comparisons and addition/subtraction.
    probe = replace(copies["probe.cpp"], "        stats.tick(dut, ram);", """        stats.tick(dut, ram);
        const bool accepted = dut.accepted;
        const unsigned logical_byte = 8u*dut.word_index;""")
    check = """        ram.edge(dut);
        ram.check(accepted == (!dut.cs_n && (dut.command==4 || dut.command==5)), "column handshake");
        if (accepted) {
            unsigned expected_byte = logical_byte;
            if (logical_byte & (1u << BIT_NUMBER)) {
                if (logical_byte >= (16u<<20) && logical_byte < (17u<<20))
                    expected_byte += (17u<<20);
                if (logical_byte >= (33u<<20) && logical_byte < (34u<<20))
                    expected_byte -= (17u<<20);
            }
            ram.check(2u*ram.offset(dut.ba,ram.bank[dut.ba].row,dut.a) == expected_byte, "permuted column");
        }"""
    copies["probe.cpp"] = replace(probe,"        ram.edge(dut);",check.replace("BIT_NUMBER",str(bit)))

    # The event schedule models the timed window only. There are no transfers
    # to the spare logical region there. The upper half uses row indices 512+.
    model = replace(copies["schedule.cpp"], "int row[2] = {-1,-1};", "int row[3] = {-1,-1,-1};")
    model = replace(model, "row[0] = row[1] = -1;", "row[0] = row[1] = row[2] = -1;")
    model = replace(model,"Tick command = bus.issue(p, when, k != CPU, row,", f"""int bank = k == CPU ? 0 : 1;
        if (bank && (row & {1 << (bit-11)})) {{
            bank = 2;
            row += 512;
        }}
        Tick command = bus.issue(p, when, bank, row,""")
    copies["schedule.cpp"] = model
