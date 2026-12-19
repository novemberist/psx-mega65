# Phase C · Vom Resetvektor bis zum BIOS-Menü (`c_subsystem`)

## Überblick und Architektur

Phase C integriert den vollständigen `psx_mister`-Core (Revision `94c0dec69e6c062b0790851d1ea0e68974f80726`) mit den in den Phasen A–B3 verifizierten SDRAM-, HyperRAM-Scaler- und HDMI-Bausteinen auf dem MEGA65 R6 (`xc7a200tfbg484-2`):

- **Core-Staging ([`stage_core.py`](../../phase-c/flow/stage_core.py)) & lokales SPU-RAM ([`c_spu_local.sv`](../../phase-c/rtl/c_spu_local.sv))**: Staged alle VHDL-Module von `psx_mister` zusammen mit den 7-Series-RAM/FIFO-Wrappers (`memories.vhd`, `fifos.vhd`, `SyncFifoFallThroughMLAB.vhd`, `clocks.sv`), deaktiviert `gexport` bei `IS_SIMU=1`, integriert das lokale `448 KiB`-SPU-BRAM (`7 × 64 KiB`, `112 × RAMB36E1`, `u_spu_local`) für latenzfreie SPU-Stimmen (`0x001000..0x06FFFF`) und ergänzt die chirurgische Savestate-Video-CDC-Kapselung (`c_savestate_pause_1x` / `c_ss_in_cap`) in `gpu_videoout_async.vhd`.
- **Bank-0 CPU-/DMA-/BIOS-Bridge ([`c2_cpu_bridge.sv`](../../phase-c/rtl/c2_cpu_bridge.sv))**: Verbindet `psx_mister`-`mem` (`33,87 MHz`/`101,61 MHz` `clk3x`) sowie den externen BIOS-/EXE-Loader (`clk_sdr`, `110 MHz`, `BANK_MODE=3`) mit Port 0 des `b2_arbiter`. Nutzt `REG_OUT=1` auf `u_rsp_fifo`, `bridge_rd_inflight`-Schutz und `dma_emit_tokens` zur strikten RaW- und FIFO-`READHEADER`-Reihenfolge.
- **Core-Wrapper & OOC-System ([`c_psx_core.vhd`](../../phase-c/rtl/c_psx_core.vhd), [`c_subsystem.sv`](../../phase-c/rtl/c_subsystem.sv))**: Kombiniert `b1_clocks`, `c_psx_core`, `c_spu_local`, `c2_cpu_bridge`, einen `clk_sdr`-CPU-Skid-Buffer, `b2_vram_bridge`, `b2_arbiter`, `u44_controller`, `b3_video_tap`, `b3_scaler_wrapper` (`ascal` + `avm_decrease`) und `b3_hdmi_encoder` (`vga_to_hdmi`). Digitale Pad-Port-1-Steuerung liegt an; CD-Laufwerk ist in Phase C bewusst abgemeldet (`hasCD=0`, `LIDopen=1`), CD-Submodule bleiben aber im synthetisierten Core enthalten.

---

## C2 · Bank-0 CPU-/I-Cache-/DMA-Bridge (Verilator)

Getestet mit [`cpu_bridge_tb.sv`](../../phase-c/sim/cpu_bridge_tb.sv) / [`verify_cpu_bridge.sh`](../../phase-c/sim/verify_cpu_bridge.sh) ([`c2_bridge.log`](sim/c2_bridge.log)):

- Positivlauf @ `110 MHz`, `BANK_MODE=3`: `PASS cpu_bridge_tb mhz=110 bank_mode=3 vram_checks=344 idle=1`
- Negativkontrolle (injizierter Datenfehler erkannt): `PASS negative control caught injected mismatch`
- Ergebnis: `ALL_C2_BRIDGE_PASSED` (`verilator --lint-only -Wall` ohne Warnungen).

---

## C4.1 · Cold-Boot-Simulation ab Resetvektor `0xBFC00000` (Vivado XSim)

Getestet mit einem Open-Source-MIPS-R3000A-Mini-BIOS ([`gen_mini_bios.py`](../../phase-c/sim/gen_mini_bios.py), `512` Wörter) in [`c_coldboot_tb.sv`](../../phase-c/sim/c_coldboot_tb.sv) / [`run_coldboot.sh`](../../phase-c/sim/run_coldboot.sh) ([`coldboot.log`](sim/coldboot.log), [`coldboot_elab.log`](sim/coldboot_elab.log)):

- **BIOS-Preload & erster Fetch**: `512` Wörter in Bank 0 (`row[12:10] = 3'b100`) geladen/rückgelesen; erster CPU-Fetch auf `0xBFC00000` nach `boot_cyc=5`.
- **Verifizierte Subsysteme (`flags=7f`)**: RAM/Scratchpad, `8` I-Cache-Fills, GTE-Transformation (`gte=1400`), `c_spu_local` (`spu_wr=8`, `spu_rd=40`), Joypad Port 1 (`pad=bfd7`), DMA6 OTC (`dma_wr=8`) sowie GPU DMA2 Linked-List (`dma_rd=32`) bei Signatur `magic=c01db007` nach `boot_cyc=217205`.
- **Native-RGB-Frameausgabe über `b3_video_tap`**: `px=76800` (`320×240`), `lines=240`, `nonblack=76800`, `colors=64`, **`crc=010bbc33`** (`bg=102131`, `red=ff0000`, `grn=00ff00`, `blu=0000ff`, `yel=ffff00`, `tri=525252`), `max_gap=836` Zyklen (`<= 858`).
- **Status**: `PASS_COLDBOOT` / `ALL_C4_COLDBOOT_PASSED`, `0` `Error:`-Zeilen im Simulationslog.

---

## C4.2 · Vivado 2026.2 Out-of-Context Synthese, Timing & CDC (`xc7a200tfbg484-2`)

Der zweistufige Bottom-up-OOC-Flow ([`synth_psx.tcl`](../../phase-c/flow/synth_psx.tcl), [`build.tcl`](../../phase-c/flow/build.tcl), [`crossings.tcl`](../../phase-c/flow/crossings.tcl), [`review.tcl`](../../phase-c/flow/review.tcl), `maxThreads=1`) läuft ohne `set_clock_groups -asynchronous` und ohne pauschale Daten-False-Paths.

### Ressourcenverbrauch (`c_sdr110_bm3`)

| Instanz / Ressource | Slice LUTs | Flip-Flops | RAMB36 | RAMB18 | BRAM Tiles | DSP48E1 | Auslastung (`xc7a200t`) |
|---|---:|---:|---:|---:|---:|---:|---|
| **`c_subsystem` (Gesamt)** | **43 301** | **29 849** | **185** | **43** | **206,5** | **143** | LUTs **32,36 %**, FF **11,15 %**, BRAM **56,58 %**, DSP **19,32 %** |
| `u_psx` (`c_psx_core` / `psx_mister`) | 36 770 | 24 347 | 69 | 31 | 84,5 | 100 | CPU `4461` LUT / `20` BRAM, GPU `8987` LUT / `12,5` BRAM, CD `3268` LUT / `18` BRAM, SPU `4691` LUT / `21` BRAM, GTE `6302` LUT / `17` DSP |
| `u_spu_local` (`448 KiB` SPU-BRAM) | 68 | 4 | 112 | 0 | 112,0 | 0 | `30,68 %` der FPGA-BRAMs |
| `u_scaler` (`ascal` + `avm_decrease`) | 4 344 | 2 503 | 4 | 12 | 10,0 | 43 | M2M Triple-Buffer-Scaler |
| `u_hdmi` + `u_tap` | 767 | 1 448 | 0 | 0 | 0,0 | 0 | HDMI TMDS + Video-Tap |
| `u_cpu_bridge` + `u_bridge` + `u_arbiter` + `u_ctrl` + `u_clocks` | 1 245 | 1 326 | 0 | 0 | 0,0 | 0 | SDRAM-Controller & Brücken |
| **`MMCME2_ADV` / `BUFGCTRL`** | **3 / 10** (30 %) | **9 / 32** (28,13 %) | — | — | — | — | — |

### Timing- & CDC-Abschluss (`endpoints.tsv`, `cdc.rpt`, `skew.rpt`, `ignored.rpt`, `check.rpt`)

| Prüfung / Domäne | Ergebnis Setup (`max`) | Ergebnis Hold (`min`) | Bewertung |
|---|---:|---:|---|
| Interne `reg -> reg`-Verletzungen (`reg_violation`) | **0** | **0** | **Bestanden** |
| `reference` (`100 MHz`) / `psx1` (`33,87 MHz`) | `+6,700` / `+6,604 ns` | `+0,162` / `+0,057 ns` | Bestanden |
| `psx2` (`67,74 MHz`) / `psx3` (`101,61 MHz`) | `+0,470` / `+3,484 ns` | `+0,059` / `+0,065 ns` | Bestanden |
| `sdr` (`110,0 MHz`) | **`+0,092 ns`** | **`+0,098 ns`** | Bestanden |
| `pixel` (`53,69 MHz`) / `hr_clk` (`100 MHz`) / `hdmi_clk` (`74,25 MHz`) | `+5,050` / `+4,413` / `+1,820 ns` | `+0,105` / `+0,142` / `+0,056 ns` | Bestanden |
| Cross-Clock `psx1/2/3 <-> sdr`, `pixel <-> hr_clk <-> hdmi_clk` | `+0,943` … `+6,254 ns` | alle internen `>= +0,101 ns` | Bestanden |
| `skew.rpt` / `ignored.rpt` / `check.rpt` | **12/12 MET** (`+0,849..+1,868 ns`) | **`0` ignoriert**, **`0` unconstrained** | Sauber |
| `cdc.rpt` (`CDC-11` / `CDC-10` / `CDC-4` / eigene Criticals) | **0** `CDC-11`, **0** `CDC-10`, **0** `CDC-4`, **0 eigene Criticals** | `8` Criticals nur in `u_scaler/i_ascal/` (`6× CDC-1`, `2× CDC-7`) | Sauber |

---

## Bewertung der XC7A200T-Reserven (Phase D/E: Echtes BIOS, CD-ROM, M2M)

- **Freie FPGA-Reserven nach geroutetem Voll-Core**: **90 499 LUTs (67,64 %)**, **237 751 FFs (88,85 %)**, **158,5 BRAM-Tiles (43,42 %)**, **597 DSPs (80,68 %)**, **7 MMCMs (70 %)** und **10 PLLE2s (100 %)**.
- **Einschätzung**: Da CD-ROM-, GTE-, MDEC-, SPU- und vollständige `448 KiB`-SPU-BRAM-Komponenten bereits enthalten sind, bleibt für das MEGA65-M2M-Framework (QNICE/OSD ~10–25 BRAM-Tiles, Audio/SD/Pad-Wrapper, HyperRAM-PHY, TOP-IO) deutlicher Spielraum (`> 130` BRAM-Tiles, `> 60 %` LUTs). Ein nutzbarer PSX-Core auf dem `xc7a200tfbg484-2` ist nach aktuellem Implementierungsstand **realistisch und nicht durch FPGA-Fläche blockiert** (engerer Hebel im Vollsystem bleibt das `110 MHz`-`sdr`-Timing um `u_arbiter` / `c2_cpu_bridge` / `b2_vram_bridge`, aktuell `+0,092 ns` Setup-Slack).
