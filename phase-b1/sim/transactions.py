#!/usr/bin/env python3
"""Compare accepted memory transfers and probe sensitivity to coincident accesses."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parents[1]
ROOT = HERE.parent
EXPERIMENTS = ROOT / "experiments"
sys.path.insert(0, str(HERE))
from prepare import DEFAULT, REV, digest, verify

CASES = (0, 1, 2, 3, 7, 8, 9)
MODES = ("reference", "native", "collision")
OBSERVER = """
  process(clk2x)
    variable masked : std_logic_vector(63 downto 0);
  begin
    if rising_edge(clk2x) then
      if reset='0' and busy='0' and (rd='1' or wr='1') then
        assert not is_x(address_bus & burst) severity failure;
        if wr='1' then
          masked := (others => '0');
          for lane in 0 to 7 loop
            if enables(lane)='1' then
              masked(8*lane+7 downto 8*lane) := write_data(8*lane+7 downto 8*lane);
            end if;
          end loop;
          report "B1,W," & integer'image(cycles) & "," & to_hstring(address_bus) &
            "," & to_hstring(burst) & "," & to_hstring(enables) & "," & to_hstring(masked);
        else
          report "B1,R," & integer'image(cycles) & "," & to_hstring(address_bus) &
            "," & to_hstring(burst);
        end if;
      end if;
    end if;
  end process;
"""


def once(text, key, value):
    if text.count(key) != 1:
        raise ValueError(f"Unexpected match count for {key}")
    return text.replace(key, value)


def pessimistic(source):
    # Simulation-only fault injection. When both ports have a rising edge
    # at the same time and one writes the other port's lane, contaminate
    # the read result. Two writes to the same lane are a failure.
    pairs = (
        ("q_a", "clock_b", "clken_b", "wren_b", "address_a=address_b", "wren_a"),
        ("q_b", "clock_a", "clken_a", "wren_a", "address_a=address_b", "wren_b"),
        ("wq((i+1)*lane_bits-1 downto i*lane_bits)", "lc", "le", "lw", "index=unsigned(la)", "ww"),
        ("lq", "wc", "we", "ww", "la(lane_addr-1 downto extra)=wa", "lw"),
    )
    for out, clock, enabled, writing, overlap, simultaneous in pairs:
        key = re.search(re.escape(out) + r" <= ram\([^\n]+;", source)[0]
        source = once(source, key, f"""
        if rising_edge({clock}) and {enabled}='1' and {writing}='1' and {overlap} then
          assert {simultaneous}/='1' report "Two writes to a single lane" severity failure;
          report "B1,OVERLAP," & {out.split('(')[0]}'path_name;
          {out} <= (others => 'X');
        else
          {key}
        end if;""")
    return source


def build(psx, work, mode):
    folder = work / mode
    folder.mkdir()
    harness = (EXPERIMENTS / "gpu_probe.vhd").read_text()
    harness = once(harness, "1234123412341234", "43125A7C28C10901")
    harness = once(harness, "end architecture;", OBSERVER + "\nend architecture;")
    (folder / "gpu_probe.vhd").write_text(harness)
    # Start with exactly the same non-functional GHDL adjustments as in the study.
    script = (EXPERIMENTS / "build_gpu.sh").read_text()
    script = once(script, 'base=$(cd "$(dirname "$0")" && pwd)', 'base=$3')
    script = once(script, '"$base/gpu_probe.vhd"', 'gpu_probe.vhd')
    if mode != "reference":
        memories = (HERE / "rtl/memories.vhd").read_text()
        if mode == "collision":
            memories = pessimistic(memories)
        (folder / "memories.vhd").write_text(memories)
        head, tail = script.split('ghdl -a "${args[@]}" --work=mem')
        _, end = tail.split('"$sim/dpram.vhd"')
        script = head + """ghdl -a "${args[@]}" --work=mem --workdir=mem memories.vhd "$4/fifos.vhd"
ghdl -a "${args[@]}" --work=psx --workdir=psx memories.vhd """ + end
    subprocess.run(["bash", "-s", "--", psx, folder, EXPERIMENTS, HERE / "rtl"],
                   input=script, check=True, text=True)


def overlap_group(signal):
    for name in ("iclutram", "icache", "ilineram2", "ilineram"):
        if name in signal.lower():
            return name
    raise ValueError(f"Unknown memory {signal}")


def run(work, mode, workload, interval, collect):
    folder = work / mode
    path = folder / f"{workload}-{interval}.log"
    if not collect:
        with path.open("w") as stream:
            subprocess.run(["./gpu_probe", f"-gworkload={workload}", "-gactive_width=48",
                            "-gactive_lines=3", f"-gwrite_interval={interval}",
                            f"-gread_interval={interval}", "-gread_latency=9",
                            "--ieee-asserts=disable", "--assert-level=error"],
                           cwd=folder, stdout=stream, stderr=subprocess.STDOUT, check=True)
    data = path.read_text()
    if "simulation finished" not in data:
        raise ValueError(f"Incomplete run {path}")
    accesses = re.findall(r"note\): B1,([RW],.+)", data)
    clashes = re.findall(r"note\): B1,OVERLAP,(.+)", data)
    metrics = [int(x) for x in re.search(r"note\): PROBE,([^\n]+)", data)[1].split(",")]
    reads = sum(row[0] == "R" for row in accesses)
    writes = len(accesses) - reads
    if not writes or (reads, writes, 288) != (metrics[7], metrics[10], metrics[11]):
        raise ValueError(f"Inconsistent transfer counts in {path}")
    changes = {}
    for item in clashes:
        key = overlap_group(item)
        changes[key] = changes.get(key, 0) + 1
    return accesses, changes


def check(work, collect):
    result = []
    for case in CASES:
        for interval in (1, 3):
            records, overlaps = {}, {}
            for mode in MODES:
                records[mode], overlaps[mode] = run(work, mode, case, interval, collect)
            base = records["reference"]
            if any(not re.fullmatch(r"[RW],\d+,[A-F0-9]{7},[A-F0-9]{2}(?:,[A-F0-9]{2},[A-F0-9]{16})?", s) for s in base):
                raise ValueError(f"Undefined data in reference case {case}/{interval}")
            for mode in MODES[1:]:
                if base != records[mode]:
                    first = next((i for i, (a, b) in enumerate(zip(base, records[mode])) if a != b),
                                 min(len(base), len(records[mode])))
                    raise ValueError(f"{case}/{interval} {mode} at {first}: "
                                     f"{base[first:first+1]} vs {records[mode][first:first+1]}")
            rec = dict(case=case, interval=interval, accesses=len(base),
                       writes=sum(s.startswith("W") for s in base),
                       data_sha256=sha256("\n".join(base).encode()).hexdigest(),
                       overlapping_reads=overlaps["collision"])
            result.append(rec)
            print("Matched", case, interval, len(base), overlaps["collision"], flush=True)
    return result


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("--source", type=Path, default=DEFAULT)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    work = args.work.resolve()
    verify(args.source)
    if not args.collect:
        work.mkdir(parents=True, exist_ok=False)
        for mode in MODES:
            print("Build", mode, flush=True)
            build(args.source.resolve(), work, mode)
    files = [HERE / "rtl/memories.vhd", HERE / "rtl/fifos.vhd", Path(__file__).resolve(),
             EXPERIMENTS / "gpu_probe.vhd", EXPERIMENTS / "build_gpu.sh"]
    meta = dict(revision=REV, sources={str(path.relative_to(ROOT)): digest(path) for path in files},
                cases=check(work, args.collect))
    (work / "transactions.json").write_text(json.dumps(meta, indent=2) + "\n")
