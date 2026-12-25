# Phase E – MEGA65-R6-M2M-Gesamtintegration, QNICE-SD-Loader & Full-Chip-Closure

Phase E integriert den vollständigen PlayStation-Core (`d_psx_core` / Revision `94c0dec69e6c062b0790851d1ea0e68974f80726`) inklusive M2M-Framework (`MEGA65-R6`), U44-SDRAM-Controller (`110 MHz`, `BANK_MODE=3`), HyperRAM-Scaler (`ascal`), HDMI/VGA-Pipeline, PSX-Pad-Mapping (`e1_pad_mapper`) und synthetisierbarer QNICE-MMIO-Bridge (`e2_qnice_bridge`, `DEV_ID = 0x0110`) bis zum vollständig gerouteten **Vivado-2026.2-Full-Chip-Checkpoint** ([`mega65_r6_routed.dcp`](../../build/phase-e/vivado/mega65_r6_routed.dcp)) für den MEGA65 R6 (`xc7a200tfbg484-2`).

Alle Hardware-/Bitstream-Befehle (`write_bitstream`, `connect_hw_server`, `program_hw_devices`) werden vom Automatisierungsfluss strikt ausgespart; die lokale Bitstream-Erzeugung auf dem Entwickler-PC ist im letzten Abschnitt dokumentiert.

---

## 1. Architekturüberblick (`mega65_r6`)

Die Top-Level-Integration folgt dem M2M-R6-Gerüst [`top_mega65-r6.vhd`](../../build/phase-e/m2m-stage/M2M/Hardware/MEGA65/R6/top_mega65-r6.vhd) (gestaged durch [`stage_m2m.py`](../../phase-e/flow/stage_m2m.py) inkl. `u_clk100_bufg : BUFG` für das Board-Taktsignal `clk`) und instanziiert im `CORE`-Slot [`MEGA65_Core`](../../phase-e/m2m/mega65.vhd) → [`e1_psx_m2m_core`](../../phase-e/rtl/e1_psx_m2m_core.sv):

| Komponente | Quelle | Taktdomäne(n) | Rolle im R6-Vollsystem |
|---|---|---|---|
| `gen_clocks.u_clocks` | [`b1_clocks`](../../phase-b1/rtl/b1_clocks.sv) | `clk` → `psx1` (`33,8688 MHz`), `psx2` (`67,7376 MHz`), `psx3` (`101,6064 MHz`), `pixel` (`53,6928 MHz`) | PSX-Systemtakte (OOC `BUFFER_INPUT=0`, gespeist über `u_clk100_bufg`) |
| `u_psx` | [`d_psx_core`](../../phase-d/rtl/d_psx_core.vhd) | `psx1` / `psx2` / `psx3` | Vollständiger PSX-Core (CPU, GTE, MDEC, GPU, SPU, CD, Joypad/Maus/MemCard; inkl. `ddram_busy_i`-Schutz zwischen VRAM & MC1), OOC-Checkpoint [`d_psx_core_ooc.dcp`](../../build/phase-e/ooc/d_psx_core_ooc.dcp) |
| `u_sdram_phy` | [`e1_sdram_phy`](../../phase-e/rtl/e1_sdram_phy.sv) + [`b2_arbiter`](../../phase-b2/rtl/b2_arbiter.sv) + [`u44_controller`](../../phase-a/rtl/u44_controller.sv) | `u44_logic` (`110 MHz`), `u44_ck` (`243°` Phase), `u44_forward` | U44-SDRAM (`BANK_MODE=3`: Bank 0 CPU/BIOS/DMA, Bänke 1–3 VRAM), 2-Register-Skid-Buffer vor `u_arbiter` Port 0 |
| `u_cpu_bridge` | [`c2_cpu_bridge`](../../phase-c/rtl/c2_cpu_bridge.sv) | `psx1` / `psx3` ↔ `u44_logic` | Bank-0-CPU-/DMA-/BIOS-Master (`CPU_QUOTA=5`) |
| `u_vram_bridge` | [`e1_vram_bridge`](../../phase-e/rtl/e1_vram_bridge.sv) | `psx2` ↔ `u44_logic` | VRAM-Master (`b2_async_fifo` + entkoppelter 2-Register-Skid-Buffer am Ausgang) |
| `u_spu_local` | [`c_spu_local`](../../phase-c/rtl/c_spu_local.sv) | `psx1` | `448 KiB` lokaler SPU-BRAM (`112 × RAMB36E1`) ohne SDRAM-Konflikt |
| `u_audio` | [`d1_audio_path`](../../phase-d/rtl/d1_audio_path.sv) + [`d1_audio_fir`](../../phase-d/rtl/d1_audio_fir.sv) | `psx1` ↔ `audio_clk` (`12,288 MHz`) | `44,1 kHz → 48 kHz` 112-Tap-Blackman-Polyphase-FIR → M2M `audio_out` |
| `u_cd_ring` | [`d2_cd_ring`](../../phase-d/rtl/d2_cd_ring.sv) | `qnice_clk` ↔ `psx1` | `32`-Sektor-P65CD-BRAM-Ring (`19 × RAMB36E1`) + TOC-RAM + Miss-/Refill-Handshake |
| `u_memcard_store` | [`d3_memcard_store`](../../phase-d/rtl/d3_memcard_store.sv) | `psx2` ↔ `qnice_clk` | `128 KiB` Dual-Copy-/CRC-32-Memory-Card (`32 × RAMB36E1`) |
| `u_video_tap` | [`b3_video_tap`](../../phase-b3/rtl/b3_video_tap.sv) | `psx1` → `pixel` (`53,6928 MHz`) | Native RGB24-Ausgabe + Interlace-Field-Polarity (`video_field_o` → M2M `ascal` `INTER=true`) + CRC-32-/Pixel-/Zeilen-Telemetrie |
| `u_mouse_decoder` | [`e1_mouse_decoder`](../../phase-e/rtl/e1_mouse_decoder.sv) | `psx1` | Umschaltbare PSX-Maus (`SCPH-1030`) über DB9 Port 1/2: 1351 Proportional (16-Takt-CDC-Stabilitätsfilter, entkoppelte X/Y-Achsen, Wrap/Deadband, gehärteter DB9-`+5V`-Recovery-Watchdog über `joystick_5v_disable_o`) & Amiga-Quadratur (inkl. 15-µs-Fast-Debounce) + Debug-Telemetrie |
| `u_pad_mapper` | [`e1_pad_mapper`](../../phase-e/rtl/e1_pad_mapper.sv) | `psx1` | Runtime-remappbares 14×2-Tastatur-LUT (`PSX$KEY_IDX/CFG`) + Joy1 (`joy1_mask` bei Maus an DB9 Port 1) + Live-80-Key-Scanner + OSD-Lock |
| `u_qnice_bridge` | [`e2_qnice_bridge`](../../phase-e/rtl/e2_qnice_bridge.sv) | `qnice_clk` (`50 MHz`) ↔ `{u44_logic, psx1, psx2, psx3, audio_clk, pixel}` | QNICE `ramrom` MMIO (`DEV_ID = 16'h0110`), BIOS-/RAM-Loader mit IEEE-CRC-32, CD-/MemCard-Streaming & Telemetrie |

---

## 2. Verifikationsergebnisse (E1 / E2 & RTL-Fix-Regression)

| Testbench | Simulator | Kommando | Gemessene Kernwerte | Log |
|---|---|---|---|---|
| **RTL-Fix-Regression** | Verilator `5.055` | `verify_rtl_fixes.sh` | Cached BIOS I-Cache Single-Word (`B2`), `loader_active` Ownership (`F04`), `dma_fifo_will_full` 40-Wort-Burst (`R01`), `bridge_idle` (`F05`), Arbiter-Fairness (`F07`), Audio-Reset (`AUD-01` & isoliertes `rst_aud` `T3b`), CD-Ring-Guard/Slot-Lock (`CD-05`/`CD-06`), MemCard-Dirty-Clear/65536 (`MC-03`), QNICE-CRC-/Abort-Drain, isolierte Reset-Recovery/Phantom-ACK (`T6c`) & CD-Regions-Übersetzung (`T6d`), `ALL_RTL_FIXES_PASSED` | [`rtl_fixes.log`](sim/rtl_fixes.log) |
| **E1 Pad Mapper** | Verilator `5.055` | `verify_e1_pad.sh` | `keys=25`, `joy1=ok`, `osd_lock=ok`, `combo=4028`, `remap=ok`, `lock_keys=ok`, `ALL_E1_PAD_PASSED` | [`e1_pad.log`](sim/e1_pad.log) |
| **E1 Mouse Decoder** | Verilator `5.055` | `verify_e1_mouse.sh` | `pot1351=ok`, `cdc_glitch=ok`, `wrap=ok`, `jitter=ok`, `amiga_quad=ok`, `btns=ok`, `dbg=ok`, `lock=ok`, `wdt=ok`, `speed=ok`, `ALL_E1_MOUSE_PASSED` | [`e1_mouse.log`](sim/e1_mouse.log) |
| **E1 VRAM Bridge** | Verilator `5.055` | `verify_e1_vram_bridge.sh` | `mhz=110`, `bank_mode=0` (`0.878 ms`) & `bank_mode=3` (`0.864 ms`), `writes=1675`, `reads=11169`, `cpu_MB_s=48.006`, Negativkontrolle bestanden, `ALL_E1_VRAM_BRIDGE_PASSED` | [`e1_vram_bridge.log`](sim/e1_vram_bridge.log) |
| **E2 QNICE End-to-End** | Vivado XSim `2026.2` | `verify_e2_qnice.sh` | `bios_crc=53954734` (`neg_crc=d711fbf2`), TOC `400w` + `16` CD-Sektoren (`cd_misses=0`), MC1 `128` Sektoren Load + Abort/Commit (`mc_gen=1`, `mc_crc=a17230d7`), Vollsystem `magic=d4505001`, `flags=ff`, `pad=bfd7`, `gte=1400`, `cd=30444301`, `mc=a6a7a4a5`, `aud_valid=5056` (`aud_nz=4881`, `aud_under=0`), `px=76800`, `lines=240`, `tap_crc=010bbc33`, `ALL_E2_QNICE_PASSED` | [`e2_qnice.log`](sim/e2_qnice.log) |
| **B1 Produktive QNICE-Firmware (E3)** | Vivado XSim `2026.2` | `verify_e3_firmware.sh` | Echte `QNICE`-CPU + assembliertes [`m2m-rom.rom`](../../build/phase-e/m2m-stage/CORE/m2m-rom/m2m-rom.rom) (`506.430 B`, `sha256=26d72d31f820`, `END_OF_ROM=0x6FE1`, `MENU_HEAP_SIZE=1280`, `WELCOME_ACTIVE=false` + 1-s-Warmup, `OPTM_SIZE=59`, Live-`HELP`-Menü Open/Close): EU-Slot `0x120000` volle 512-QWORD-CRC (`bios_crc=53954734`, `0x100000` unberührt), Extent-SD-Block-Streaming, `PSX_SYNC_MOUSE`, `PSX_REMAP_UI`, `PSX_LOAD/SAVE_KEYS` (`/psx/keys.cfg`) & `HELP`-Telemetrie (`PSX_DUMP_DBG` inkl. `PSX$MOUSE_POT`/`PSX$MOUSE_DBG`), `toc=499`, `16` Preload-Sektoren, Live-CD-Miss-Refill `LBA 180` (`lba180_crc=bf5a27e7`), Live-MC1-Flush `256` SD-Sektoren ab `lba=1067` (`E3_SD_WRITE_CRC crc=585764d6`), Negativlauf `--no-bios` (`Missing /psx/bios.bin` + `E101`); `ALL_E3_FIRMWARE_PASSED` | [`e3_firmware.log`](sim/e3_firmware.log) |
| **P0 Vollintegration QNICE ↔ PSX-Core (E4)** | Vivado XSim `2026.2` | `verify_e4_boot.sh` | Echte `QNICE`-CPU + `m2m-rom.rom` gekoppelt mit vollem `e1_psx_m2m_core` (echte `d_psx_core` CPU + `memorymux.vhd` + `cd_top.vhd` + `memcard.vhd` + `c_sdram_model`): EU-BIOS-Boot `0x120000` ohne Shortcuts (`bios_crc=53954734`), alle 8 BIOS-Selbsttests (`flags=ff`, `cd=30444301`, `mc=a6a7a4a5`), Live-CD-Miss Frame 166 (`cd_misses=1`), direkter MC1-Preload ohne Reset-Deadlock & realer `memcard.vhd`-Rückflush (`mc_gen=1`, `mc_crc=a17230d7`, `E3_SD_WRITE_CRC wr_cnt=256 crc=a17230d7`), `ALL_E4_JOINT_BOOT_PASSED` | [`e4_boot.log`](sim/e4_boot.log) |

---

## 3. Full-Chip Vivado-2026.2-Closure (`mega65_r6` auf `xc7a200tfbg484-2`)

> **Stand 25.12.2026:** Die Werte gehören zum Build nach den Review-Korrekturen. [`build_id.txt`](vivado/e_r6_sdr110_bm3/build_id.txt) bindet den Checkpoint per SHA-256 an RTL, Constraints und Firmware-ROM. Auf einem MEGA65 R6 getestet mit Broken Sword 1: Start, Disc-Laden, Speichern auf Memory Card 1 (von der SD-Karte zurückgelesen, Prüfsummen gültig) und Laden des Spielstands nach einem Neustart. `--dual-card` und andere Spiele sind nicht auf Hardware getestet.

Erzeugt durch [`run_r6_build.sh`](../../phase-e/flow/run_r6_build.sh) (inkl. SHA-256-Guard [`d_psx_core_ooc.sha256`](../../build/phase-e/ooc/d_psx_core_ooc.sha256)) → [`build_r6.tcl`](../../phase-e/flow/build_r6.tcl) (`Explore` / `ExtraPostPlacementOpt` / `AggressiveFanoutOpt` / `AggressiveExplore`) und geprüft mit [`review.tcl`](../../phase-e/flow/review.tcl).

### 3.1 Timing-, I/O-, Routing-, Bus-Skew- & CDC-Gates

| Prüfpunkt | Ergebnis | Schwellwert / Details | Bericht |
|---|---|---|---|
| **Setup (`WNS` / `TNS`)** | **`+0,273 ns`** / `0,000 ns` | `0` Failing Endpoints von `134.853` (HyperRAM-Taktausgang `hr_clk → hr_clk_del` im Framework; `u44_logic` bei **`+1,100 ns`**) | [`timing.rpt`](vivado/e_r6_sdr110_bm3/timing.rpt) |
| **Hold (`WHS` / `THS`)** | **`+0,013 ns`** / `0,000 ns` | `0` Failing Endpoints von `133.717` | [`timing_min.rpt`](vivado/e_r6_sdr110_bm3/timing_min.rpt) |
| **Pulse Width (`WPWS` / `TPWS`)** | **`+0,264 ns`** / `0,000 ns` | `0` Failing Endpoints von `47.507` | [`timing.rpt`](vivado/e_r6_sdr110_bm3/timing.rpt) |
| **Interne Register-Violations** | **`0` `max` / `0` `min`** | Geprüft über `clk`, `qnice_clk`, `hr_clk`, `audio_clk`, `hdmi_clk`, `psx1..3`, `pixel`, `u44_logic` | [`endpoints.tsv`](vivado/e_r6_sdr110_bm3/endpoints.tsv) |
| **U44 SDRAM I/O (`110 MHz`)** | **`0` Violations** | `u44_in`: `+0,572 ns` (max) / `+0,540 ns` (min); `u44_out`: `+3,573 ns` (max) / `+0,562 ns` (min) | [`endpoints.tsv`](vivado/e_r6_sdr110_bm3/endpoints.tsv) |
| **SD-SPI I/O (`sdcard_clk`)** | **`0` Violations** | `qnice_clk → sdcard_clk`: `+3,152 ns` (max) / `+0,134 ns` (min), intra `sdcard_clk` `+18,599 / +0,262 ns`; alle `10` SD-Ports nicht mehr unter `HIGH` unconstrained | [`check-timing.rpt`](vivado/e_r6_sdr110_bm3/check-timing.rpt) |
| **U44 DQ IOB Packing** | **`48 / 48` gepackt** | `16 × ILOGICE2.IFF`, `16 × OLOGICE2.OUTFF`, `16 × OLOGICE2.TFF` | [`dq-registers.tsv`](vivado/e_r6_sdr110_bm3/dq-registers.tsv) |
| **Routing Status** | **`0` Routing-Fehler** | `100.586 / 100.586` routable Nets vollständig geroutet | [`route_status.rpt`](vivado/e_r6_sdr110_bm3/route_status.rpt) |
| **Bus Skew** | **`35 / 35` `MET`** | `0` Verletzungen über XPM-QNICE-FIFOs, `ascal` und PSX-Bridges | [`bus-skew.rpt`](vivado/e_r6_sdr110_bm3/bus-skew.rpt) |
| **DRC** | **`0` Errors / Criticals** | `REQP-1580 = 0` (`U_BUFG_0` `bufgmux_ctrl`), `REQP-1839 = 0`, `REQP-1840 = 0` (`aud_local_rst_q` + `avl_armed`); nur `DPIP-1`/`DPOP-*` sowie `2 × FLBO-1` Warnings | [`drc.rpt`](vivado/e_r6_sdr110_bm3/drc.rpt) |
| **Ignorierte Exceptions** | **`0` in `CORE/` / `phase-e`** | Nur `3` bekannte Upstream-M2M-XPM-Einträge (`src_arst`); `0` `Vivado 12-4739` in `vivado.log` | [`exceptions.rpt`](vivado/e_r6_sdr110_bm3/exceptions.rpt) |
| **CDC-Audit (`report_cdc`)** | **`0` `CORE/` / `0` Boundary / `0` `sd_cd` `CDC-1`** | `82` Critical gesamt (`82` rein im M2M-Framework; `0` in `CORE/`, `0` M2M↔CORE, `0` `ascal`-`LUTAR-1`) | [`cdc.rpt`](vivado/e_r6_sdr110_bm3/cdc.rpt) |

### 3.2 Domain-Timing (`endpoints.tsv`)

| Domäne | Periode / Edge-Requirement | `max` Slack (`ns`) | `min` Slack (`ns`) |
|---|---|---|---|
| `clk` (`100 MHz`) | `10,000 ns` | `+1,743` | `+0,125` |
| `qnice_clk` (`50 MHz`, `20,000 ns` / Halbzyklus `10,000 ns` bei Negedge) | `10,000 ns` | `+0,763` | `+0,036` |
| `hr_clk` (`100 MHz`) | `10,000 ns` | `+3,074` | `+0,063` |
| `audio_clk` (`12,288 MHz`) | `81,380 ns` | `+62,579` | `+0,043` |
| `hdmi_clk` (`74,25 MHz`) | `13,468 ns` | `+0,948` | `+0,059` |
| `psx1` (`33,87 MHz`, `max` auf `psx2 → psx1`-Halbzyklus `14,763 ns`) | `14,763 ns` | `+6,065` | `+0,023` |
| `psx2` (`67,74 MHz`) | `14,763 ns` | `+0,926` | `+0,013` |
| `psx3` (`101,61 MHz`) | `9,842 ns` | `+2,683` | `+0,044` |
| `pixel` (`53,69 MHz`, Halbzyklus `9,312 ns` durch invertierte Phase) | `9,312 ns` | `+6,070` | `+0,060` |
| `u44_logic` (`110 MHz`) | `9,091 ns` | `+1,100` | `+0,087` |

### 3.3 Post-Route-Ressourcenverbrauch (`xc7a200tfbg484-2`)

| Ressource | Belegt (`mega65_r6`) | Verfügbar | Auslastung | Verbleibende Reserve | Davon `CORE` (`u_psx_m2m`) | Davon `i_framework` |
|---|---:|---:|---:|---:|---:|---:|
| **Slice LUTs** | `58.332` | `133.800` | `43,60 %` | `75.468` (`56,40 %`) | `43.792` | `14.501` |
| **Slice Registers (FFs)** | `43.596` | `267.600` | `16,29 %` | `224.004` (`83,71 %`) | `31.380` | `12.157` |
| **Block RAM Tiles** | `324` | `365` | `88,77 %` | `41` (`11,23 %`) | `268,5` (`252×36 + 33×18`) | `55,5` (`47×36 + 17×18`) |
| **DSP48E1** | `161` | `740` | `21,76 %` | `579` (`78,24 %`) | `103` | `58` |
| **MMCME2_ADV** | `6` | `10` | `60,00 %` | `4` | — | — |
| **PLLE2_ADV** | `1` | `10` | `10,00 %` | `9` | — | — |
| **BUFGCTRL** | `20` | `32` | `62,50 %` | `12` | — | — |

---

## 4. QNICE MMIO-Registerkarte (`DEV_ID = 0x0110`)

Alle Register liegen im M2M-`ramrom`-Raum unter `dev_id_i == 16'h0110` (`qnice_clk = 50 MHz`, `wait_o = 0`, Taktung gemäß M2M-Konvention auf fallender Flanke).

| Fenster (`addr[27:12]`) | Offset (`addr[11:0]`) | Zugriff | Name / Funktion |
|---|---|---|---|
| `0x0000` | `0x000` | R | `MAGIC` (`16'h5053`, „PS“) |
| `0x0000` | `0x001` | R | `VERSION` (`16'h0E01`, Phase E v0.1) |
| `0x0000` | `0x002` | R/W | `CTRL`: `[1]=loader_active`, `[2]=core_reset_req`, `[3]=has_cd`, `[4]=lid_open`, `[5]=is_pal`, `[7:6]=biosregion`, `[9:8]=cd_region_in`, `[10]=pad1_enable`, `[11]=mc1_mounted`, `[12]=mc1_available`, W1 `bit[13]`=Reset-Puls (`32` Takte) |
| `0x0000` | `0x003` | R | `STATUS`: `[0]=ctrl_initialized`, `[1]=bridges_idle`, `[2]=vram_drained`, `[3]=is_paused`, `[4]=refresh_late`, `[5]=aud_active`, `[6]=cd_commit_busy`, `[7]=cd_toc_busy`, `[8]=cd_miss_valid`, `[9]=cd_replay_busy`, `[10]=mc1_dirty`, `[11]=mc1_saving`, `[12]=mc1_active_copy`, `[13]=ldr_busy`, `[14]=reset_from_cd`, `[15]=b1_locked` |
| `0x0000` | `0x004`–`0x009` | R | Refresh-Gap `[10:0]`, `{cd_region_out[1:0], aud_fifo_level[6:0]}`, `aud_underrun_cnt[31:0]`, `aud_overrun_cnt[31:0]` |
| `0x0000` | `0x010`–`0x015` | R/W | BIOS-/RAM-Loader QWORD-Adresse `[20:0]` (`0x010..0x011`) sowie 64-Bit-WDATA/RDATA (`0x012..0x015`) |
| `0x0000` | `0x016`–`0x01A` | R/W | `LDR_CMD`: W `[0]=write`, `[1]=auto_inc`, `[2]=crc_reset`; R `{wr_done_seen, rsp_seen, busy}`; `0x017..0x01A` IEEE-CRC-32 Write/Readback |
| `0x0000` | `0x020`–`0x02C` | R/W | CD-TOC-RAM (`0x020..0x022` mit Auto-Inc), Slot/Gen/Invalidate (`0x023`), Commit-LBA (`0x024..0x025`), Miss-LBA (`0x026..0x027`), Last-LBA/Slot & Zähler (`0x028..0x02C`) |
| `0x0000` | `0x030`–`0x039` | R/W | MemCard 1 Kontrolle (`[0]=load_req`, `[1]=save_req`, `[2]=save_commit`, `[3]=save_abort`, `[4]=xfer_start`, `[5]=direct_sector_wr` mit `lba=[15:9]`, `[6]=direct_done` mit `copy=[8]`), Status, `generation`, `committed_crc`, `export_crc`, `export_word_cnt` |
| `0x0000` | `0x040`–`0x045` | R/W | Eingabe/Maus/Remap: `0x040 KEY_SCAN` (`{any, 8'd0, code[6:0]}`), `0x041 KEY_IDX` (`idx[3:0]`, W bit 15 = Default-Reset), `0x042 KEY_CFG` (`{sec[6:0], pri[6:0]}`), `0x043 MOUSE_CFG` (`[5]=remap_cap`, `[4]=db9_port`, `[3:2]=psx_port`, `[1:0]=hw_mode`), `0x044 MOUSE_POT` (`{px, py}`), `0x045 MOUSE_DBG` (`{mode, psx, db9, L, R, motion_cnt[8:0]}`) |
| `0x0001` | `0x000`–`0x497` | W | CD-Sektor-DMA-Puffer (`1.176 × 16-Bit` Wörter → `d2_cd_ring`; volle 12-Bit-Prüfung `>= 0x498` verworfen) |
| `0x0002` | `0x000`–`0x1FF` | R/W | MemCard-1-Sektor-Fenster (`512 × 16-Bit` Host↔Core Bounce-BRAM; volle 12-Bit-Prüfung `>= 0x200` verworfen) |
| `0x0003` | `0x000`–`0x005` | R | Video-Tap-Telemetrie (`frame_count`, `frame_crc32`, `frame_pixels`, `{valid, field, pal, lines}`) |

---

## 5. SD-Karten-Layout (`/psx/`), Produktive QNICE-Firmware (B1) & R6-Bring-up-Checkliste

Konfiguriert in [`config.vhd`](../../phase-e/m2m/config.vhd) (`OPTM_SIZE = 59`, `WELCOME_ACTIVE = false` für direkten Konsolenstart, OSD-Gruppen `8..18`) sowie implementiert in [`m2m-rom.asm`](../../phase-e/m2m/m2m-rom/m2m-rom.asm) und [`psx_firmware.asm`](../../phase-e/m2m/m2m-rom/psx_firmware.asm) (`PSX_LOAD_BIOS`, `PSX_INIT_MC`, `PSX_FLUSH_MC`, `PSX_OPEN_CD`, `PSX_LOAD_SECTOR`, `PSX_SYNC_MOUSE`, `PSX_REMAP_UI`, `PSX_LOAD_KEYS`, `PSX_SAVE_KEYS`, `PSX_PREP_START`, `PSX_SERVICE_TICK`, `PSX_OSM_SEL_POST`, `PSX_FILTER_FILES`):

- **`/psx/`**: Wurzelverzeichnis im M2M-Dateibrowser (`DIR_START = "/psx"`).
- **`/psx/psxcfg`**: Persistente Core-Konfiguration (`CFG_FILE`, `SAVE_SETTINGS = true`).
- **`/psx/keys.cfg`** (optional, 32 Byte: Magic `"P65K"` + 14× Primary- + 14× Secondary-Scancodes): Persistente Tastenbelegung für `Remap Controls...`; Live-Remapping funktioniert im RAM und `e1_pad_mapper`-LUT auch ohne vorhandene Datei.
- **`/psx/bios.bin`** (Fallback `/psx/scph5501.bin`, `/psx/scph1001.bin`): Pflicht-BIOS (`512 KiB`; `4 KiB` nur bei `M2M$GENERAL[0] == 1` in Simulation). `PSX_SYNC_REG` wählt den aktiven Regions-Slot vor dem Upload (`0x100000` JP, `0x110000` US, `0x120000` EU Standard), verifiziert per Hardware-IEEE-CRC-32 (`0x017..0x01A`) und lädt bei OSD-Regionswechsel im Reset nach; bei Fehlen bleibt `core_reset_req = 1` mit exakter Meldung `Missing /psx/bios.bin` (`E101`).
- **`/psx/boot.p65`** sowie Dateibrowser-Filter `*.p65`: Konvertierte P65CD-v1-Images (`python3 tools/p65.py pack "disc.cue" "disc.p65" --region eu` und `python3 tools/p65.py check "disc.p65" --boot-layout`), vor jedem Wechsel Header-/Größen-validiert (`PSX_TMP_FDH` Magic-, Sector-/Header- & `IO$EAE`-Größenprüfung), beim Start optional automatisch gemountet (inkl. `O(1)` FAT32-Extent-Tabelle `PSX_CD_BUILD_EXTENTS`/`PSX_CD_FAST_SEEK` für große Images, 400w TOC + LBA `150..165` Preload) und im laufenden Betrieb über `PSX_SERVICE_TICK` (inkl. bis zu `24`-Sektor-Prefetch und Block-Stream `PSX_F32_RD_BLK`) nachgeladen.
- **`/psx/saves/card1_a.mcd` / `card1_b.mcd` + `card1.meta`** (Dual A/B) oder **`/psx/saves/card1.mcd`** / `/psx/card1.mcd`: `128 KiB` Memory-Card-1-Images, vor Core-Reset-Freigabe reset-unabhängig direkt über Window `0x0002` + `PSX$MC_CMD[5..6]` in den `d3_memcard_store`-BRAM geladen, im Betrieb über `PSX_SERVICE_TICK` / manuelles Save mit ~2 s Debounce sowie SD-Hot-Swap-/Buffer-Kohärenzschutz zurückgeschrieben (`PSX_F32_WR_BLK` + `f32_fflush` + `65536w`-Commit-Verify).
- **OSD-Steuerung (`config.vhd` Gruppen `8..18`):** `Load CD (.p65)`, `Eject / Swap Disc`, `Save MemCard 1`, `BIOS Region: EU/US/JP`, `Reset PSX`, `HDMI: Sharp Scaling` (`System`), sowie Untermenü `Input & Mouse` (`Mouse: Off / PSX Port 1 / PSX Port 2`, `Type: 1351 (POT) / Amiga (Quad)`, `DB9 Port: Port 1 / Port 2` als logischer Port nach `Flip Joystick Ports`, `Mouse Speed: 1.0x / 1.5x / 2.0x`, `Remap Controls...`, `Reset Default Keys`).

### Gestufter Hardware-Bring-up (MEGA65 R6) & P1/Block-E-Hardware-Härtung

1. **Verifikation ohne Hardware (abgeschlossen inkl. P0, P1 & Block E):** Alle Simulationen (`verify_rtl_fixes.sh` inkl. `T3b`/`T6c`/`T6d`, `verify_e1_pad.sh`, `verify_e1_mouse.sh`, `verify_e1_vram_bridge.sh`, `verify_e2_qnice.sh`, `verify_e3_firmware.sh`, `verify_e4_boot.sh`), Full-Chip-Closure (`mega65_r6_routed.dcp`) und `python3 -B -m unittest discover -s tests -q`.
2. **P1- & Block-E-Hardware-Härtung (abgeschlossen):**
   - `H1` / `M1`: `b2_arbiter`-Ausgangsregister + `ctrl_fire`-Turnaround (`wr_wait <= 7`) halten `reg_u44_logic` bei **`+1,100 ns`** (Global-`WNS = +0,273 ns` im Vollchip-P&R inkl. `pblock_hyperram_rx_fifo` und aktiviertem HDMI Triple Buffering `qnice_ascal_triplebuf_o <= '1'`). Atomare Null-Lücken-DMA-Read-Bursts inkl. `<= 2` In-Flight-Bursts in `c2_cpu_bridge.sv` verhindern Ordering-Table-Desynchronisation bei GPU-Linked-List-Transfers. VGA-Scandoubler (`31,5 kHz / 60 Hz`) mit Zero-Jitter-Ausgleich bei ungerader Eingangszeilenlänge (`htotal=3413` in [`scandoubler.v`](../../phase-e/flow/stage_m2m.py)), HSync-phasengekoppelter `/2`-Overlay-Taktung (`p_vga_ovl_ce` in `analog_pipeline.vhd`), `stage8.vga_de`-Overlay-Gate in `video_overlay.vhd` (verhindert OSM-Back-Porch-Leck bei `(N-1)*div+1` PSX-`hblank`-Breiten), registrierter HSync-gekoppelter VBlank-`hblank`-Synthese (`vid_hb_out_q` mit `+8`-Takt-Rechts-Padding in `e1_psx_m2m_core`), synthetischem 60-Hz-Reset-VGA-Sync während des PSX-Kaltstart-Resets (`vid_use_syn` inkl. VSync-Handover) sowie fest verdrahteter VGA-sicherer `60 Hz`/`syncInterlace`/`fixedVBlank`-Vorgabe (`pal60_i => '1'` in `mega65.vhd`) sind aktiv.
   - `H9` / `F06` / `R-H1`–`R-H4`: Registrierter `aud_local_rst_q` (`L1`: `INIT=1`) + `avl_armed`-Ausgangs-Gate in `ascal.vhd` (`REQP-1839/1840 = 0`), HDMI-`U_BUFG_0` auf `bufgmux_ctrl` mit `MUX_WAIT` über `rsto_req='1'` (`REQP-1580 = 0`), registrierter `hr_clk_i`-`vid_rst_hr`-Synchronisierer in `digital_pipeline.vhd` (**`0` Boundary-Criticals**, **`0` `ascal`-`LUTAR-1`**, **`0` `Vivado 12-4739`**), `e2_qnice_bridge.sv` Lock-Loss-/Phantom-ACK-Schutz sowie `cd_top_abort_fix`.
   - `SD-Hot-Swap` / `H3` (`C01`, `H01`–`H05`, `M01`): 2-FF-`sd_cd`-Synchronizer + 100-ms-`s_reset_controller`-Fix in `sdmux.vhd` (**`0` `sd*_cd_i` `CDC-1`**), `FAT32$FLUSH` `R9=0`-Schutz, `PSX_INVAL_SDBUF` / `PSX_SD_MOUNTED`-Fix ohne `HANDLE_DEV`-Korruption, `sdmux`-Lock & Sektor-Check im `256`-Sektor-MC-Flush, `card1.meta`-Persistenz vor `mc_save_commit`, `PSX_REMOUNT_SD` und sicheres BIOS-Regions-Rollback.
3. **Stufe 1 – Bitstream lokal erzeugen (nur manuell am Board-PC):** Routed Checkpoint in Vivado öffnen und `.bit`/`.cor` lokal generieren (siehe Abschnitt 6).
4. **Stufe 2 – M2M-Start & SD-Mount:** `.cor` via JTAG oder SD-Slot laden; direkten Konsolenstart / Help-Menü (`WHS`), `720p50`/`60`-HDMI-Ausgabe und `STATUS` (`0x0003`: `ctrl_initialized=1`) prüfen.
5. **Stufe 3 – BIOS- & P65CD-Smoke-Boot:** `512 KiB` PSX-BIOS laden, CRC-32 vergleichen, `core_reset_req` freigeben und `e2_qnice`-Telemetrie (`tap_frame_count`, `aud_active`, `max_refresh_gap`) im Betrieb prüfen.

---

## 6. Lokale Bitstream-/Core-Erzeugung (nur manuell durch den Benutzer)

Die Automatisierungskette bricht bewusst nach [`mega65_r6_routed.dcp`](../../build/phase-e/vivado/mega65_r6_routed.dcp) ab. Um auf dem lokalen Entwicklungsrechner außerhalb des Projekt-Flows einen Bitstream bzw. eine `.cor`-Datei für den MEGA65 R6 zu erzeugen, den gerouteten Checkpoint `build/phase-e/vivado/mega65_r6_routed.dcp` in der Vivado-GUI oder Vivado-Tcl-Shell öffnen, den Bitstream `build/phase-e/hw/psx_mega65_r6.bit` exportieren und anschließend mit `bit2core` / `m2m_build` für `mega65r6` paketieren.
