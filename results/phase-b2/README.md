# Phase B2 · GPU-SDRAM-Brücke & Vollsystem-Kopplung

## Überblick und Architektur

Phase B2 koppelt die in [Phase B1](../phase-b1/README.md) isolierte PSX-GPU (`b1_gpu`) über eine Taktgrenzen-Brücke (`clk2x` = 67,738 MHz ↔ `clk_sdr` = 100/110 MHz) und einen Multi-Bank-Arbiter an den verifizierten U44-SDRAM-Controller ([`u44_controller`](../../phase-a/rtl/u44_controller.sv)):

- **[`b2_async_fifo`](../../phase-b2/rtl/b2_async_fifo.sv)**: Dual-Clock-Gray-FIFO auf Distributed-RAM-Basis mit `ASYNC_REG`-Synchronisierern, `KEEP`/`DONT_TOUCH` auf Gray-Registern und optionaler Ausgangsregister-Stufe (`REG_OUT=1`).
- **[`b2_vram_bridge`](../../phase-b2/rtl/b2_vram_bridge.sv)**: RaW-kohärente Brücke (`clk2x` ↔ `clk_sdr`) mit registriertem 99-Bit-Kommando-FIFO (`REG_OUT=1`, inkl. `cmd_is_short`), `RSP_DEPTH=32`-Antwort-FIFO mit registriertem Backpressure (`rsp_can_accept_reg`, Schwelle `RSP_DEPTH - 3`), `vram_busy` und synchronisiertem `bridge_drained`.
- **[`b2_arbiter`](../../phase-b2/rtl/b2_arbiter.sv)**: Turnaround-bewusster Two-Client-Arbiter (VRAM vs. CPU-Bank-0 mit `CPU_QUOTA=5`, `cmd_wait`, `wr_wait`-Read-Bypass, `wr_streak < 8`, `short_streak < 4`) und vier bijectiven `BANK_MODE`-Mappings (`0=single`, `1=stripes`, `2=halves`, `3=three_bank` mit Zeile = SDRAM-Row in Bank 1/2/3, kompatibel mit Bank-2-Spare-Region 33 MiB).
- **[`b2_cpu_load`](../../phase-b2/rtl/b2_cpu_load.sv)** & **[`b2_sequencer`](../../phase-b2/rtl/b2_sequencer.sv)**: Synthetisierbarer 32/48-MB/s-CPU-Verkehrsgenerator (Bank 0) mit LFSR-Musterprüfung sowie vollständige GPU-Workload- und CRC-32-Sequenzmaschine.
- **[`b2_subsystem`](../../phase-b2/rtl/b2_subsystem.sv)**: Synthetisierbares Out-of-Context-Toplevel (`xc7a200tfbg484-2`).

---

## Funktionale Integrität (Verilator, XSim Mode 0, Post-Synthese)

| Prüfung | Umfang | Ergebnis | Log |
|---|---|---|---|
| Verilator `-Wall` Pin-Level-Testbench | 8 Konfigurationen (`100/110 MHz × BANK_MODE 0..3`, 48 MB/s CPU) + Negativkontrolle | **8/8 PASS**, `0` `-Wall`-Warnungen, CPU `48.003–48.009 MB/s`, Negativkontrolle abgefangen | [verilator_bridge.log](sim/verilator_bridge.log) |
| XSim Full-GPU Co-Sim (Mode 0) | Golden (`vram_ideal`) vs. `u44_controller` (`BANK_MODE 0..3`, 48 MB/s CPU) | **ALL_COSIM_MODE0_PASSED**, bitexakte CRC `c1e6f89e`, Teilwort-`GPUREAD` `0a020a02/0a020a02/0a020a02`, CPU `48.003–48.012 MB/s` | [cosim_mode0.log](sim/cosim_mode0.log) |
| Post-Synthese XSim (`funcsim`) | Vivado-Netzliste `sdr110_bm3` (`110 MHz`, `BANK_MODE=3`, Mode 0 + 48 MB/s CPU) | **POSTSYNTH_PASSED**, CRC `c1e6f89e`, `0a020a02`, CPU `48.019 MB/s`, `peak_debt=5` | [postsynth_110_bm3.log](sim/postsynth_110_bm3.log) |

---

## Workload-Performance & Deadlines (`run_perf.py`)

Verglichen werden drei Messreihen:
1. **[`perf_baseline.csv`](perf_baseline.csv)** (32 Zeilen): Vor Turnaround-Optimierung.
2. **[`perf_bank_sweep.csv`](perf_bank_sweep.csv)** (28 Zeilen): Turnaround-Arbiter + Bank-Mode-Sweep (`BANK_MODE=0..3` bei 110 MHz), zeigt **`BANK_MODE=3`** als konsistent schnellstes Mapping.
3. **[`perf_final_bm3.csv`](perf_final_bm3.csv)** (12 Zeilen): Finale timing-/CDC-geschlossene RTL (`REG_OUT=1`, `BANK_MODE=3`).

### Golden-Referenz (`USE_IDEAL=1`) vs. Final `BANK_MODE=3`

| Workload | CRC-32 | Ideal (ms) | Baseline 100 (`bm=0`, ms) | Final 100 (`bm=3`, ms) | Final 110 (`bm=3`, ms) | Fields (100/110) | CPU MB/s (110) | Max Scanout (110, µs) |
|---|---|---:|---:|---:|---:|:---:|---:|---:|
| **Fall 7** (`texture15`, 32 MB/s) | `6554357f` | 2.5515 | 5.5263 | **5.4882** | **5.1888** | `0 / 0` | 32.003 | — |
| **Fall 10** (`mixed`, 32 MB/s) | `89958c30` | 5.8157 | 13.1191 | **12.5150** | **11.4130** | `0 / 0` | 32.004 | 5.639 |
| **Fall 11** (`interlace_skip`, 48 MB/s) | `e2fd2162` / `0e3c982d` | 5.4030 | 20.3414 (`fields=1`, `peak_debt=690`) | **17.0751** (`fields=1`, `peak_debt=5`) | **14.6463** (`fields=0`, `peak_debt=5`) | `1 / 0` | 48.004 | 10.408 |
| **Fall 13** (`stress`, 48 MB/s) | `89958c30` | 9.3599 | 34.7501 (`fields=2`, `peak_debt=985`) | **29.8058** (`fields=1`, `peak_debt=5`) | **25.4679** (`fields=1`, `peak_debt=5`) | `1 / 1` | 48.004 | 10.275 |

**Bewertung der Budgets:**
- **Fall 7 (< 6,80 ms):** Bestanden bei 100 MHz (**5,49 ms**) und 110 MHz (**5,19 ms**).
- **Fall 10 (< 12,0 ms):** Bestanden bei **110 MHz (`11,41 ms`, `fields=0`)**; bei 100 MHz liegt `bm=3` bei 12,52 ms.
- **Fall 11 (NTSC 1-Field < 16,72 ms):** Bei **110 MHz `BANK_MODE=3`** in einem einzelnen Field abgeschlossen (**14,65 ms, `fields=0`, `peak_debt=5`**; Baseline 100 MHz benötigte 20,34 ms und `peak_debt=690`). Beide gültigen Interlace-Paritäts-CRCs (`e2fd2162` für ungerades Field, `0e3c982d` für gerades Field) sind bitexakt zur Ideal-Referenz.
- **Fall 13 (Stress):** Reduktion von **34,75 ms** (Baseline 100 MHz) auf **25,47 ms** (Final 110 MHz `bm=3`, −26,7 %).
- **CPU-Durchsatz & Scanout:** In allen Messreihen `cpu_MB_s >= 99,99 %` des Zielwerts (`32,000–32,006 MB/s` bzw. `47,999–48,019 MB/s`), `max_scanout_us <= 12,563 µs` (Budget `< 63,555 µs` je NTSC-Zeile), `0` `errorRECT`/FIFO-Überläufe/Refresh-Verletzungen.

---

## Vivado 2026.2 Out-of-Context Synthese, Timing & CDC (`xc7a200tfbg484-2`)

Die OOC-Builds ([`build.tcl`](../../phase-b2/flow/build.tcl), [`crossings.tcl`](../../phase-b2/flow/crossings.tcl), [`review.tcl`](../../phase-b2/flow/review.tcl)) verwenden explizite `set_max_delay -datapath_only`-, `set_bus_skew`- und `set_input/output_delay`-Vorgaben ohne `set_clock_groups -asynchronous`.

### Ressourcenbedarf (`hierarchy.rpt` / `utilization.rpt`)

| Build | Slice LUTs | Slice FFs | LUTRAM | SRL | BRAM Tiles | DSPs | MMCMs |
|---|---:|---:|---:|---:|---:|---:|---:|
| **`sdr100_bm3`** | 9 356 (6,99 %) | 7 624 (2,85 %) | 181 | 39 | 12,5 (3,42 %) | 45 (6,08 %) | 3 (30,00 %) |
| **`sdr110_bm3`** | 9 380 (7,01 %) | 7 637 (2,85 %) | 181 | 39 | 12,5 (3,42 %) | 45 (6,08 %) | 3 (30,00 %) |
| Davon **B2-Zusatzlogik** (`u_bridge + u_arbiter + u_ctrl` @ 110 MHz) | **618** | **593** | 125 | 3 | **0** | **0** | 0 |

### Timing- & CDC-Audit (`timing.rpt`, `endpoints.tsv`, `cdc.rpt`, `skew.rpt`, `ignored.rpt`)

| Metrik | `sdr100_bm3` | `sdr110_bm3` | Bewertung |
|---|---:|---:|---|
| Interne `reg -> reg` Verletzungen (`reg_violations`) | **0** | **0** | Bestanden (Setup & Hold) |
| Internes `reg_sdr` Setup (`WNS`) / Hold (`WHS`) | **+1,253 ns / +0,085 ns** | **+0,220 ns / +0,085 ns** | Bestanden |
| Internes `reg_psx2` Setup (`WNS`) / Hold (`WHS`) | **+0,756 ns / +0,056 ns** | **+0,719 ns / +0,058 ns** | Bestanden |
| Inter-Clock `psx2 -> sdr` / `sdr -> psx2` | **+4,797 ns / +4,612 ns** | **+4,842 ns / +4,706 ns** | Bestanden |
| Bus-Skew-Checks (`skew.rpt`) | 6/6 MET (min +1,562 ns) | 6/6 MET (min +1,575 ns) | Bestanden |
| Ignorierte Exceptions (`ignored.rpt`) | **0** | **0** | Sauber |
| Critical CDCs (`cdc.rpt`: `CDC-1` / `CDC-13`) | **0** | **0** | Sauber (nur Info + bekannte B1-Warnings) |

**Hinweis zu verbleibenden OOC-Portpfaden:**
- Am OOC-Rand des `b2_subsystem` bestehen auf den kombinatorischen Arbitration-Ports (`cpu_req_write -> cpu_req_ready`, mit zusammen `4,0 ns` künstlicher OOC-Eingangs-/Ausgangsverzögerung) Setup-Pfade (`-1,154 ns` @ 100 MHz, `-2,045 ns` @ 110 MHz) sowie der aus Phase B1 übernommene OOC-Port-Hold auf `bus_data_write -> fifoIn_Din` (`-3,420 / -3,389 ns`). Beide sind Artefakte unregistrierter OOC-Testgrenzen (`b1_gpu`-`psx1`-Clock an `stage_b/CLKOUT0`) und verschwinden bei Systemintegration mit registrierter CPU-Bus/Arbiter-Stufe.

---

## Gesamtfazit und Übergabe an Phase B3

**Kein Blocker erkennbar — ein nutzbarer PSX-Core auf dem MEGA65 R6 (`xc7a200tfbg484-2`) ist mit dem U44-SDRAM klar realistisch:**
1. **Empfohlene Zielkonfiguration:** **`110 MHz` SDRAM + `BANK_MODE=3`** (alle Echtzeit-Workloads inkl. `Mode 10 < 12,0 ms` und `Mode 11 < 16,72 ms` in einem Field erfüllt, CPU Bank 0 mit 48 MB/s verlustfrei bedient, `peak_debt <= 5`, Scanout `< 10,5 µs`).
2. **Ressourcenspielraum:** Das komplette GPU+SDRAM-Subsystem belegt nur **7,01 % LUTs** und **3,42 % BRAM** (0 zusätzliche BRAMs für Phase B2).
3. **Hinweise für Phase B3 (Vollsystem-Integration):**
   - CPU/DMA-Requests auf Bank 0 an der `b2_arbiter`-Schnittstelle registrieren (trennt kombinatorischen Pfad vor `cpu_req_ready`).
   - Im Vollsystem den realen IOB/DDIO-SDRAM-Pfad mit phasenverschobenem `sdram_clk_o` (`phase-a/board/u44.xdc`) einbinden und die Rahmen-CDCs (HDMI/Scaler/HyperRAM gemäß `phase-a/cdc-review.md`) gemeinsam prüfen.
