# Phase B3 · Videoausgabepfad (Native RGB → M2M `ascal` / HyperRAM → HDMI)

## Überblick und Architektur

Phase B3 erweitert das in [Phase B2](../phase-b2/README.md) abgeschlossene GPU-/SDRAM-Subsystem (`110 MHz`, `BANK_MODE=3`) um den vollständigen Videoausgabepfad bis zum HDMI-TMDS-Encoder für den MEGA65 R6 (`xc7a200tfbg484-2`):

- **[`b3_video_tap`](../../phase-b3/rtl/b3_video_tap.sv)**: Synthetisierbarer Pre-Scaler-Tap in `clkvid` (`53,693 MHz` NTSC), misst pro Frame/Field Active-Pixel-CRC-32, aktive Pixel/Zeilen, Zeilenmin-/-max-Breite, Interlace-Parität sowie den HSync-zu-VSync-Halbzeilenversatz.
- **[`b3_scaler_wrapper`](../../phase-b3/rtl/b3_scaler_wrapper.vhd)**: Pin-genauer VHDL-Wrapper für die unveränderten M2M-Kerne [`ascal`](../../build/phase-a/demo/m2m/M2M/vhdl/av_pipeline/ascal.vhd) (Triple-Buffering, `RAMSIZE = 2 MiB × 3 = 6 MiB <= 8 MiB` HyperRAM, `960×720` 4:3-Pillarbox auf `1280×720 @ 60 Hz`) und [`avm_decrease`](../../build/phase-a/demo/m2m/M2M/vhdl/memory/avm_decrease.vhd) (`128 Bit` → `16 Bit`, `64`-Word/`128 B`-Bursts an `hr_clk = 100 MHz`).
- **[`b3_hdmi_encoder`](../../phase-b3/rtl/b3_hdmi_encoder.vhd)**: VHDL-Wrapper um den M2M-HDMI-Encoder [`vga_to_hdmi`](../../build/phase-a/demo/m2m/M2M/vhdl/controllers/HDMI/vga_to_hdmi.vhd) (CEA-861 `VIC=4`, 16:9, `74,25 MHz` Pixelclock, 3× 10-Bit-TMDS).
- **[`b3_subsystem`](../../phase-b3/rtl/b3_subsystem.sv)**: Kombiniertes Out-of-Context-Toplevel (`b2_subsystem` + `b3_video_tap` + `b3_scaler_wrapper` + `b3_hdmi_encoder`) inklusive registriertem Full-Throughput-Skid-Buffer auf der Bank-0-CPU-Schnittstelle (`clk_sdr`) und dedizierter Single-Fanout-Reset-Synchronisierung `tap_rst_launch -> rst_vid_sync`.

---

## B3.1 · Native-RGB-Co-Simulation (GPU + `110 MHz BANK_MODE=3` SDRAM vs. `vram_ideal`)

Getestet mit [`b3_rgb_tb.sv`](../../phase-b3/sim/b3_rgb_tb.sv) / [`run_rgb.sh`](../../phase-b3/sim/run_rgb.sh) in Vivado XSim ([`rgb_sim.csv`](rgb_sim.csv)):

| Fall | Modus | Referenz / Speicher | CPU-Last | Gemessene CRC-32 | CPU MB/s | `peak_debt` | Scanout-Zeilen | Max. Scanout (µs) |
|---|---|---|---:|---|---:|---:|---:|---:|
| `golden_240p` | `240p` (320×240) | `vram_ideal` | — | `373b6b2d` | 0,000 | 0 | 898 | 1,211 |
| `sdram_240p` | `240p` (320×240) | `110 MHz`, `bm=3` | 32 MB/s | **`373b6b2d`** (exakt) | **32,003** | **4** | 847 | **4,872** |
| `golden_480i` | `480i` (640×480i) | `vram_ideal` | — | `1a5ffebc` (even) / `1ee2271d` (odd) | 0,000 | 0 | 2274 | 1,919 |
| `sdram_480i` | `480i` (640×480i) | `110 MHz`, `bm=3` | 48 MB/s | **`1a5ffebc` / `1ee2271d`** (exakt) | **48,005** | **5** | 2118 | **9,566** |
| `sdram_switch` | `240p → 480i → 240p` | `110 MHz`, `bm=3` | 48 MB/s | **`373b6b2d`** (Erholung exakt) | **48,005** | **5** | 3218 | **9,507** |

- **Halbzeilen-VSync & Geometrie:** `field=0` (`h_off=1707`) und `field=1` (`h_off=0`) werden in `480i` mit `240` Zeilen × `640 px` je Field und beim dynamischen Moduswechsel `240p → 480i → 240p` ohne Scanout-Underflow (`max_scanout_us <= 9,566 µs << 63,555 µs`) und bei `100 %` CPU-Durchsatz (`48,005 MB/s`) bitgenau übertragen.

---

## B3.2 · M2M `ascal` + HyperRAM-Bandbreite (`hyperram_avm_model`)

Simuliert mit [`b3_scaler_tb.sv`](../../phase-b3/sim/b3_scaler_tb.sv) / [`run_scaler.sh`](../../phase-b3/sim/run_scaler.sh) an dem aus den [HyperRAM-Hardware-Messungen](../hyperram-probe.csv) (`185,5 MB/s` Write-Decke bei 64er-Bursts) kalibrierten 16-Bit-Avalon-Modell ([`scaler_sim.csv`](scaler_sim.csv)):

| Szenario | Format | Eingabe (erkannt) | HDMI-Ausgabe | Non-Black / Quadranten (`TL/TR/BL/BR`) | HR Write (MB/s) | HR Read (MB/s) | HR Gesamt (MB/s) | Anteil @ 185,5 MB/s | `peak_wait` |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|
| `scaler_240p_24bpp` | `01` (24 bpp) | `320×240` (`i_inter=0`) | `1280×720`, 720 Zeilen | **691 200** (`64000×4`) | 14,761 | 14,868 | **29,629** | 15,97 % | 107 |
| `scaler_480i_24bpp` | `01` (24 bpp) | `640×480` (`i_inter=1`) | `1280×720`, 720 Zeilen | **691 200** (`64000×4`) | 27,628 | 55,411 | **83,039** | **44,76 %** | 107 |
| `scaler_480i_16bpp` | `00` (16 bpp) | `640×480` (`i_inter=1`) | `1280×720`, 720 Zeilen | **691 200** (`64000×4`) | 18,419 | 36,941 | **55,360** | 29,84 % | 107 |
| `scaler_switch_24bpp` | `01` (24 bpp) | `240p → 480i → 240p` | `1280×720`, 720 Zeilen | **691 200** (`64000×4`) | 20,175 | 33,397 | **53,571** | 28,88 % | 107 |

- Alle vier Szenarien liefern exakt `921 600` aktive HDMI-Pixel (`720` Zeilen) und exakt `691 200` (`960 × 720`) farbige Pillarbox-Pixel bei `64`-Word (`128 B`)-Bursts. Selbst der Worst Case (`480i`, `24 bpp`, Deinterlacing + Bilinear-Zoom) belegt nur **44,76 %** (`83,039 MB/s`) der gemessenen `185,5 MB/s`-HyperRAM-Kapazität.
- Bei den Simulationen sichtbar gewordenes Realverhalten von `ascal.vhd`: Nach Reset/Moduswechsel `480i → 240p` benötigt `i_intercnt` (`3` Eingangs-VSyncs) plus Triple-Buffer-Flush rund `5–7` Ausgangsframes bis zum eingeschwungenen Betrieb; `video_vs` darf nie in `vactive` liegen.

---

## B3.3 · Vivado 2026.2 Out-of-Context Synthese, Timing & CDC (`xc7a200tfbg484-2`)

Die kombinierte Implementierung ([`build.tcl`](../../phase-b3/flow/build.tcl), [`crossings.tcl`](../../phase-b3/flow/crossings.tcl), [`review.tcl`](../../phase-b3/flow/review.tcl)) verzichtet vollständig auf `set_clock_groups -asynchronous` und pauschale Daten-False-Paths; sie nutzt ausschließlich explizite `set_max_delay -datapath_only`-, `set_bus_skew`- und `set_input/output_delay`-Grenzen (einziger `set_false_path` auf asynchronen `CLR`/`PRE`-Pins in `b1_clocks` und `ascal *_reset_na_reg`).

### Ressourcenverbrauch (`b3_sdr110_bm3`)

| Instanz / Bereich | Slice LUTs | Logic LUTs | LUTRAMs | SRLs | Flip-Flops | RAMB36 | RAMB18 | DSP48 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **`b3_subsystem` (Gesamt)** | **14 592** (**10,91 %**) | 14 196 | 235 | 161 | **11 779** (**4,40 %**) | **15** | **15** | **88** (**11,89 %**) |
| `u_b2` (GPU + Bridge + Arbiter + U44) | 9 407 | 9 187 | 181 | 39 | 7 626 | 11 | 3 | 45 |
| `u_scaler` (`ascal` + `avm_decrease`) | 4 336 | 4 229 | 0 | 107 | 2 503 | 4 | 12 | 43 |
| `u_hdmi` (`vga_to_hdmi`) | 648 | 579 | 54 | 15 | 1 230 | 0 | 0 | 0 |
| `u_tap` (`b3_video_tap`) | 106 | 106 | 0 | 0 | 218 | 0 | 0 | 0 |
| **Block RAM Tiles gesamt** | **22,5 / 365** (**6,16 %**) | — | — | — | — | `15` | `15` | — |

### Timing- & CDC-Abschluss (`endpoints.tsv`, `cdc.rpt`, `skew.rpt`, `ignored.rpt`, `check.rpt`)

| Takt / Übergang | Setup-Slack (`max`, ns) | Hold-Slack (`min`, ns) | Bewertung |
|---|---:|---:|---|
| Interne `reg -> reg` Verletzungen (`reg_violation`) | **0** | **0** | **Bestanden** |
| `reference` (`100 MHz`) | **+6,276** | **+0,161** | Bestanden |
| `psx1` (`33,87 MHz`) | **+9,437** | **+0,121** | Bestanden |
| `psx2` (`67,74 MHz`) | **+2,042** | **+0,059** | Bestanden |
| `pixel` (`53,69 MHz`) | **+5,592** | **+0,066** | Bestanden |
| `sdr` (`110,0 MHz`) | **+0,142** | **+0,093** | Bestanden |
| `hr_clk` (`100,0 MHz`) | **+2,552** | **+0,124** | Bestanden |
| `hdmi_clk` (`74,25 MHz`) | **+0,558** | **+0,056** | Bestanden |
| `psx2 <-> sdr` | +4,901 / +4,758 | — | Bestanden |
| `pixel <-> hr_clk`, `pixel <-> hdmi_clk`, `hr_clk <-> hdmi_clk` | +2,516 … +6,315 | — | Bestanden |
| OOC-CPU-Rand (`launch_cpu` / `capture_cpu` mit Skid-Buffer) | **+6,003** / **+2,673** | — | Bestanden |
| `skew.rpt` / `ignored.rpt` / `check.rpt` | **6/6 MET** (`+1,478..+1,960 ns`) | **0** ignoriert / `0` unconstrained | Sauber |
| `cdc.rpt` (`CDC-11` / eigene Criticals) | **0 `CDC-11`**, **0 eigene Criticals** | `8` Criticals nur in `u_scaler/i_ascal/` (`6× CDC-1`, `2× CDC-7`) | Sauber |

---

## Vollständiges MEGA65-R6-Systembudget (`xc7a200tfbg484-2`)

| Ressource | `b3_subsystem` (routed) | Geplantes Vollsystem (inkl. M2M + Phase A U44 + PSX) | Verfügbar (`xc7a200t`) | Reserve |
|---|---:|---:|---:|---:|
| **Slice LUTs** | 14 592 (10,91 %) | ~25 000–35 000 (inkl. R3000/SPU/CDROM/M2M) | 133 800 | > 73 % frei |
| **Block RAM Tiles** | 22,5 (6,16 %) | GPU/Scaler (22,5) + QNICE/Overlay/CPU/SPU (~25–45) | 365 | > 80 % frei |
| **DSP48E1** | 88 (11,89 %) | GPU/Scaler (88) + CPU/SPU (~10–20) | 740 | > 85 % frei |
| **`MMCME2_ADV`** | **3** (`b1_clocks`: `stage_a`, `stage_b`, `stage_v`) | **6**: GPU (3) + M2M Audio (1) + `video_out_clock` (1) + U44 SDRAM (1) | **10** | **4 frei** |
| **`PLLE2_ADV`** | **0** | **1**: `clk_m2m` (`i_clk_qnice`: 50/100/200/100°90 MHz) | **10** | **9 frei** |
| **Gesamt CMT (`MMCM + PLL`)** | 3 (15 %) | **7** (35 %) | **20** | **13 frei** |
| **`BUFGCTRL`** | 9 (28,13 %) | ~16–18 | 32 | ~14–16 frei |

---

## CDC-, Reset- & HDMI-Integration-Audit (Phase-A-Auflagen für Phase C)

Gemäß den Auflagen in [Phase A CDC-Review](../../phase-a/cdc-review.md) wurden alle vier Punkte vor der Vollsystem-Integration geprüft:

1. **HyperRAM `hyperram_rx` (RWDS + `hb_read_o`):** [`hyperram_rx.vhd`](../../build/phase-a/demo/m2m/M2M/vhdl/controllers/hyperram/hyperram_rx.vhd) verzögert `hr_rwds_in_i` per `IDELAYE2` (`IDELAY_VALUE=20` @ `200 MHz REFCLK` ≈ `2,5 ns`), taktet die 8× `IDDR` (`SAME_EDGE`) über `not rwds_in_delay` ohne BUFG (`CLOCK_BUFFER_TYPE NONE`) und übergibt über `hyperram_fifo` (16-Bit-LUTRAM mit Gray-Zeigern, `common.xdc` `set_max_delay 2 -datapath_only -from hr_rwds -to hr_clk`). `hb_read_o` wird über die Lesetransaktion gehalten und als `src_valid_i` im RWDS-Takt genutzt (27× `CDC-13` im M2M-Referenz-Report); bei Board-Inbetriebnahme muss das Gültigkeitsfenster am ersten/letzten RWDS-Takt gegen das reale IS66WVH8M8DBLL-Timing geprüft werden.
2. **M2M `ascal` CDCs (`18` Einträge in Phase A):** In `b3_sdr110_bm3` wurden alle aktiven Übergänge zwischen `pixel`, `hr_clk` und `hdmi_clk` explizit mit `set_max_delay -datapath_only 8.000` gebunden (`+2,516 .. +6,315 ns` Slack, `0` ignorierte Exceptions). Verbleibende `8` Critical-Meldungen (`6× CDC-1`, `2× CDC-7`) liegen ausschließlich im unveränderten M2M-`ascal`; alle B1/B2/B3-Module sind bei `0` Critical-CDCs.
3. **Reset-Reihenfolge (`clk_m2m` ↔ `ascal`):** [`clk_m2m.vhd`](../../build/phase-a/demo/m2m/M2M/vhdl/clk_m2m.vhd) erzwingt über `i_xpm_cdc_async_rst_hr` (`not (qnice_locked and sys_rstn_i and core_rstn_i)`), dass HyperRAM und `ascal` gemeinsam zurückgesetzt werden und nie mitten im Avalon-Burst auseinanderlaufen (`ascal_reset_n <= ~hr_rst` in [`b3_subsystem.sv`](../../phase-b3/rtl/b3_subsystem.sv)). Der Pre-Scaler-Tap erhält über ein dediziertes `clk1x`-Launch-Register (`tap_rst_launch`) einen sauberen 2-FF-`ASYNC_REG`-Reset in `clkvid`.
4. **8× `REQP-1580` in `video_out_clock.vhd`:** Ursache laut [`video_out_clock.vhd`](../../build/phase-a/demo/m2m/M2M/vhdl/controllers/HDMI/video_out_clock.vhd) (`U_BUFG_0`/`U_BUFG_1`) und [`mega65_r6_drc_routed.rpt`](../../build/phase-a/demo/m2m/CORE/CORE-R6.runs/impl_1/mega65_r6_drc_routed.rpt): `clko_x5` (`371,25 MHz`) läuft über einen `BUFG` (`U_BUFG_0`), während `clko` (`74,25 MHz`) über `BUFGCTRL` (`U_BUFG_1` / `bufgmux_ctrl`) geschaltet wird; Vivado verlangt für `OSERDESE2.CLK` und `CLKDIV` denselben Puffertyp. **Lösung für Phase C:** Für `U_BUFG_0` ebenfalls einen abgestimmten `BUFGCTRL` (`S => '1'`) verwenden oder im festen 720p60-Betrieb beide Leitungen über `BUFG` ohne Live-DRP-Umschaltung treiben.

---

## Gesamtfazit Phase B3

**Weiterhin voller Grüner Bereich — ein nutzbarer PSX-Core inklusive Video-/Scaler-/HDMI-Pfad auf dem MEGA65 R6 (`xc7a200tfbg484-2`) ist klar realistisch:**
- **Funktionale Kette:** `240p`, `480i` (Halbzeilen-VSync + Deinterlacing) und dynamische Moduswechsel `240p ↔ 480i` laufen vom PSX-GPU-Core über `110 MHz BANK_MODE=3` SDRAM, `b3_video_tap` und `ascal`/`avm_decrease` bis zum 720p60-HDMI-Strom fehlerfrei bei vollem `48 MB/s` CPU-Verkehr.
- **Bandbreite & Siliziumbudget:** HyperRAM-Spitzenlast liegt bei `83,039 MB/s` (`44,76 %` von `185,5 MB/s` in `480i 24bpp`, `29,84 %` in `16bpp`), der gesamte kombinierte GPU+SDRAM+Tap+Scaler+HDMI-Kern belegt nur **10,91 %** LUTs, **6,16 %** BRAM und **3/10 MMCMs**, mit Timing-Closure (`0` interne Verletzungen) bei `110 MHz`.
