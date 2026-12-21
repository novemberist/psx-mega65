# Phase D — Audio, CD-ROM, Memory Card, Gesamtsystem-Simulation & Vivado-OOC-Closure

Phase D erweitert den vollständigen PSX-Core (`d_psx_core` / `d_subsystem` für MEGA65 R6 `xc7a200tfbg484-2` @ `110 MHz`, `BANK_MODE=3`, `CPU_QUOTA=5`) um die drei fehlenden Konsolen-Subsysteme für ein erstes Spiel von der SD-Karte:

1. **D1 Audio-Resampling (`44,1 kHz -> 48 kHz`)**:
   - [`gen_audio_coeff.py`](../../phase-d/flow/gen_audio_coeff.py) erzeugt die 112-Tap-Blackman-Polyphase-Koeffizienten-ROM [`audio_coeff_112.hex`](../../phase-d/rtl/audio_coeff_112.hex) (`17.920` Einträge = `160 × 112`, `crc32=89e3dd6d`).
   - [`d1_audio_fir.sv`](../../phase-d/rtl/d1_audio_fir.sv) und [`d1_audio_path.sv`](../../phase-d/rtl/d1_audio_path.sv) koppeln die PSX-Audio-Domäne (`clk1x = 33,8688 MHz`) über einen 64-Entry-Dual-Clock-FIFO (`b2_async_fifo`, `REG_OUT=1`, 16-Sample-Prefill und High-Watermark-Drift-Schutz `ALMOST_FULL_MARGIN=8`) auf `clk_aud = 12,288 MHz`.
   - Ergebnis [`d1_audio.log`](sim/d1_audio.log): `PASS d1_audio fir_samples=4800 fir_crc=89e3dd6d valid_nom=2399 fifo_range=15..17 nom_under=0 nom_over=0 valid_resume=624` inkl. positiver Negativkontrolle (`ALL_D1_AUDIO_PASSED`).

2. **D2 P65CD-BRAM-Ringpuffer & echtes `cd_top.vhd`**:
   - [`d2_cd_ring.sv`](../../phase-d/rtl/d2_cd_ring.sv) realisiert einen `32`-Sektor-P65CD-Ringpuffer (`19 × RAMB36E1` = `37.632 × 16-Bit`) zwischen `dma_clk` (`100 MHz`) und `clk1x` (`33,8688 MHz`) inkl. registrierter TOC- und Tag-Handshakes (`commit_pay_1x`, `trackinfo_*`, `host_miss_lba`).
   - Ergebnis Ring-TB [`d2_cd_ring.log`](sim/d2_cd_ring.log): `PASS d2_cd_ring toc=400 seq=48 miss_seek=1 gen_inval=1 ticks=476873` (`ALL_D2_CD_RING_PASSED`).
   - Ergebnis echtes `cd_top.vhd` [`d2_cd_top.log`](sim/d2_cd_top.log): `PASS_D2_CD_TOP,toc=400,region=EU,sectors=21,bytes=43008,errors=0,slow=0` inkl. TOC-Region `EU`, Sektoren `150..151`, `166..183` sowie Miss+Refill bei Sektor `200` (`ALL_D2_CD_TOP_PASSED`).

3. **D3 Memory Card 1 (128 KiB BRAM & Dual-Copy-/CRC-32-Persistenz)**:
   - [`stage_core.py`](../../phase-d/flow/stage_core.py) behebt das Retry-Save-Problem in `memcard.vhd` (`memcard_retry_save`), während [`d3_memcard_store.sv`](../../phase-d/rtl/d3_memcard_store.sv) die `128 KiB` lokale BRAM (`16.384 × 64-Bit` = `32 × RAMB36E1`), `dirty_latched`, `active_copy`, `generation` und IEEE-CRC-32 in `clk2x` verwaltet.
   - Ergebnis echtes `memcard.vhd` + `joypad_mem.vhd` [`d3_memcard.log`](sim/d3_memcard.log): Abbruchschutz (`copy=0, gen=0, dirty=1`) und Retry-Commit (`loads=128, saves=128, copy=1, gen=1, crc=563088c1, dirty=0`) bestanden (`ALL_D3_MEMCARD_PASSED`).

4. **D4 Gesamtsystem-Simulation & Real-BIOS-Smoke-Probe (XSim)**:
   - Open-Source-Vollsystem [`d_system.log`](sim/d_system.log) (Boot ab `0xBFC00000` mit [`gen_d_bios.py`](../../phase-d/sim/gen_d_bios.py)): alle 8 Selbsttests (`flags=ff`: RAM/Scratchpad, KSEG0-I-Cache, GTE `1400`, SPU-DMA4 + Voice 0 -> `d1_audio_path`, Joypad Port 1 `bfd7` inkl. Menü-Lock, CD-ROM `ReadN` Frame 166 `CD001` = `30444301`, MemCard-1-SPI `a6a7a4a5` + 128-Block-Save/Commit `mc_gen=1` `mc_crc=a17230d7`, GPU DMA6/DMA2 `76800` px / `240` Zeilen / `crc=010bbc33`), `aud_valid=5201`, `aud_nz=4228`, `aud_under=0`, `max_gap=836` (`0` Errors/Fatals, `ALL_D4_SYSTEM_PASSED`).
   - Lokale Real-BIOS-Smoke-Probe (bereinigtes Metadaten-Log [`real_bios_probe.log`](sim/real_bios_probe.log), ohne proprietäre Assets oder lokale Dateipfade): `1.200.000` `clk1x`-Zyklen (`35,4 ms` PSX-Zeit) mit stetigen BIOS-Fetches (`bios_f=32758`), Main-RAM-Kopien (`ram_w=5355`, `ram_r=26`), EU-Disc-Region (`reg=3`), `1699` 48-kHz-Audio-Samples und `max_gap=836` (`0` Errors/Fatals, `ALL_D4_REAL_BIOS_PASSED`). *Hinweis:* Innerhalb der simulierten `35,4 ms` verbleibt das Retail-BIOS in seiner ungecachten KSEG1-Initialisierungs-/Kopierschleife (`ic=0`); das Weiterbooten in KSEG0 und ins Spiel wird im anschließenden FPGA-Hardware-Bring-up (Phase E) in Echtzeit geprüft.

## Vivado 2026.2 Out-of-Context Ergebnisse (`d_sdr110_bm3`)

Alle Skripte liegen unter [`phase-d/flow/`](../../phase-d/flow/) (einzelprozesstauglich, ohne Board-/Bitstream-Kommandos, ohne `set_clock_groups` oder `set_multicycle_path`):

| Metrik | Phase C (`c_subsystem`) | Phase D (`d_subsystem`) | Verfügbar (`xc7a200t`) | Frei |
| --- | ---: | ---: | ---: | ---: |
| Slice LUTs | 43.301 (32,36 %) | **45.299 (33,86 %)** | 133.800 | **88.501 (66,14 %)** |
| Slice Registers (FF) | 29.849 (11,15 %) | **32.372 (12,10 %)** | 267.600 | **235.228 (87,90 %)** |
| Block RAM Tiles | 206,5 (56,58 %) | **278 (76,16 %)** | 365 | **87 (23,84 %)** |
| DSP48E1 | 143 (19,32 %) | **146 (19,73 %)** | 740 | **594 (80,27 %)** |
| MMCM (`MMCME2_ADV`) | 3 (30,0 %) | **3 (30,0 %)** | 10 | **7** |

- **Timing-Closure (`endpoints.tsv` / `timing.rpt`)**:
  - `WNS = +0,060 ns` (`0 / 101.060` Setup-Verletzungen), `WPWS = +3,000 ns` (`0 / 34.863` Pulsweiten-Verletzungen).
  - Interne `reg->reg`-Verletzungen (`endpoints.tsv`): **`0` (`max`)** und **`0` (`min`)** über alle 10 Clock-Domänen (`reference`, `psx1`, `psx2`, `psx3`, `pixel`, `sdr`, `hr_clk`, `hdmi_clk`, `aud_clk`, `dma_clk`). Alle negativen `WHS`-Werte (`-3,298 ns`) in `timing.rpt` stammen ausschließlich von OOC-Eingangsports ohne Board-Pin-Verortung (`launch_*`).
  - Domänen-Setup-Slacks (`max`): `psx1 = +6,405 ns`, `psx2 = +0,954 ns`, `psx3 = +2,956 ns`, `sdr = +0,060 ns`, `pixel = +5,811 ns`, `hr_clk = +3,973 ns`, `hdmi_clk = +1,776 ns`, `aud_clk = +71,240 ns`, `dma_clk = +2,621 ns`.
- **Exceptions, Bus Skew & CDC**:
  - `ignored.rpt`: `0` ignorierte Exceptions.
  - `skew.rpt`: `18 / 18` `Slack (MET)`, `0` verletzt.
  - `check.rpt`: `0` `no_clock`, `0` `unconstrained_internal_endpoints`, `0` `loops`, `0` `latch_loops`, `0` `no_output_delay` (nur `no_input_delay (1)` auf dem asynchronen `reset_request`-Eingang).
  - `cdc.rpt`: `0` `CDC-11`, `0` `CDC-10`, `0` `CDC-4`; alle `8` `Critical`-Meldungen (`6 × CDC-1`, `2 × CDC-7`) liegen ausschließlich innerhalb von `u_scaler/i_ascal/`. Alle `u_audio`- und `u_cd_ring`-Übergänge sind sauber erfasst.

## Ehrliche Bewertung der XC7A200T-Reserven (Phase E Machbarkeit)

- **Fazit: Phase E (MEGA65-M2M-Gesamtintegration & Spielstart von SD-Karte) bleibt mit dem Artix-7 XC7A200T realistisch umsetzbar.**
- **Starke Reserven** bestehen bei LUTs (`66,1 %` frei), Flipflops (`87,9 %` frei) und DSPs (`80,3 %` frei).
- **Wichtigste Engpässe für Phase E** (sauber im Blick behalten):
  1. **Block RAM (`76,16 %` belegt -> `87` Tiles frei)**: `u_spu_local` (`112`), `u_psx` (`86,5`), `u_memcard_store` (`32`), `u_cd_ring` (`19`), `u_audio` (`18,5`) und `u_scaler` (`10`) lassen `87` freie BRAM-Tiles für das M2M-Framework/QNICE-Monitor-ROM/SD-Puffer (`~35–50` Tiles typisch). Sollten später doch zwei Memory Cards benötigt werden, müssten Card 2 in HyperRAM oder eine Block-Cache-Struktur ausgelagert werden.
  2. **SDRAM-Setup-Slack (`WNS = +0,060 ns` auf `sdr` / `u_bridge`)**: Auf dem Gesamtsystem inkl. echter IOB-Pins (`PHASE E`) müssen `SDRAM`- und `HyperRAM`-Pins mit sauberen Board-XDC-Delays/`IOB=TRUE`-Registern und ggf. leichter Pipeline-Entlastung auf `u_bridge/cur_addr` (`8,989 ns` Pfad) geschlossen werden.
