#!/usr/bin/env bash
# Usage: build_audio.sh /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
mkdir -p "${1:?Build directory required}"
cd "$1"
cp "$base/audio_fir.v" .
for taps in 64 112; do
  python3 -B "$base/audio_vectors.py" --taps "$taps" | tee "audio-$taps.log"
  iverilog -g2012 -s audio_fir_tb -P "audio_fir_tb.TAPS=$taps" -o audio_tb \
    audio_fir.v "$base/audio_fir_tb.sv"
  vvp audio_tb | sed -E 's#^/.*/audio_fir_tb.sv:#audio_fir_tb.sv:#' | tee -a "audio-$taps.log"
  yosys -Q -p "read_verilog audio_fir.v; chparam -set TAPS $taps audio_fir; synth_xilinx -family xc7 -top audio_fir -noiopad -noclkbuf; check -assert; tee -o audio-fir-$taps.json stat -json -tech xilinx" >"build-$taps.log" 2>&1
done
