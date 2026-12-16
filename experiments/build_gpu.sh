#!/usr/bin/env bash
# Build the isolated PSX_MiSTer GPU with its upstream simulation RAMs.
# Usage: build_gpu.sh /path/to/PSX_MiSTer /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
source_dir=$(realpath "${1:?PSX_MiSTer directory required}")
rtl="$source_dir/rtl"
sim="$source_dir/sim/system/src/mem"
mkdir -p "${2:?Build directory required}"
cd "$2"
mkdir -p mem psx

# Only disable upstream trace files that use Windows paths. No functional edits.
sed -E 's/(goutput2? *: if) 1 = 1 generate/\1 0 = 1 generate/' "$rtl/gpu.vhd" >gpu.vhd
sed -E 's/(goutput2? *: if) 1 = 1 generate/\1 0 = 1 generate/' "$rtl/gpu_vram2cpu.vhd" >gpu_vram2cpu.vhd
# Make nine-bit wrapping during blanking explicit. Negative natural conversions fail in GHDL.
sed -E '/to_unsigned.*(vdispNew - vDisplayStart|lineMax - )/s/to_unsigned\((.*), 9\)/to_unsigned((\1) mod 512, 9)/' "$rtl/gpu_videoout_async.vhd" >gpu_videoout_async.vhd
# GHDL checks bounds on natural-to-constrained-integer port associations.
python3 - "$rtl/gpu_videoout.vhd" <<'PY'
from pathlib import Path
import sys
gpu = Path(sys.argv[1]).read_text()
for i, src in enumerate(('Gun1Y_screen', 'Gun2Y_screen', 'videoout_request_clkvid.lineDisp')):
    signal = f'bounded_y{i}'
    gpu = gpu.replace(f'=> to_integer({src}),', f'=> {signal},')
    gpu = gpu.replace('\nbegin ', f'\n   signal {signal} : integer range 0 to 1023;\nbegin \n   {signal} <= to_integer({src});', 1)
# A passive observer times only a complete line fetch, including GPU arbitration.
observer = """
  process(clk2x)
    variable count : natural := 0;
    variable measuring : boolean := false;
  begin
    if rising_edge(clk2x) then
      if measuring then
        count := count + 1;
        if state = WAITREAD and requestVRAMDone = '1' then
          report "FETCH," & integer'image(count);
          measuring := false;
        end if;
      elsif state = WAITNEWLINE and videoout_on = '1' and
            videoout_request_clk2x.lineInNext /= lineAct and
            videoout_request_clk2x.fetch = '1' and videoout_settings.GPUSTAT_DisplayDisable = '0' then
        count := 0;
        measuring := true;
      end if;
    end if;
  end process;
"""
start = gpu.rfind('end ')
assert start > 0 and gpu[start:].strip().count(';') == 1
Path('gpu_videoout.vhd').write_text(gpu[:start] + observer + gpu[start:])
PY
args=(--std=08 -frelaxed -Pmem -Ppsx)
ghdl -a "${args[@]}" --work=mem --workdir=mem "$sim"/{dpram,RamMLAB}.vhd \
  "$rtl"/{SyncRam,SyncFifo,SyncFifoFallThrough,SyncFifoFallThroughMLAB}.vhd
ghdl -a "${args[@]}" --work=psx --workdir=psx "$sim/dpram.vhd" \
  "$rtl"/{divider,pGPU,mul32u,mul9s,gpu_fillVram,gpu_cpu2vram,gpu_vram2vram}.vhd \
  gpu_vram2cpu.vhd "$rtl"/{gpu_line,gpu_rect,gpu_poly,gpu_pixelpipeline,gpu_overlay,gpu_dither}.vhd \
  gpu_videoout_async.vhd "$rtl"/{gpu_videoout_sync,gpu_crosshair,justifier_sensor}.vhd gpu_videoout.vhd gpu.vhd
ghdl -a "${args[@]}" "$base/sdr_service.vhd" "$base/gpu_probe.vhd"
ghdl -e "${args[@]}" gpu_probe
