# PSX_MiSTer auf dem MEGA65

Die [Machbarkeitsstudie als PDF](feasibility-study.pdf) und der [Markdown-Report](feasibility-study.md) beschreiben den vorgeschlagenen Port für den XC7A200T. Die Studie empfiehlt einen R6-Prototyp mit separaten Datenpfaden für SDRAM, HyperRAM und lokalen Block-RAM.

## Abgeschlossene Phase E

**Phase E ist abgeschlossen (`mega65_r6` @ `110 MHz`, `BANK_MODE=3`, Full-Chip-Vivado-2026.2-Closure ohne Bitstream-Erzeugung).** Der komplette PSX-Core ist in das M2M-R6-System ([`mega65.vhd`](phase-e/m2m/mega65.vhd), [`e1_psx_m2m_core`](phase-e/rtl/e1_psx_m2m_core.sv)) inklusive [`e1_pad_mapper`](phase-e/rtl/e1_pad_mapper.sv), [`e1_vram_bridge`](phase-e/rtl/e1_vram_bridge.sv), [`e1_sdram_phy`](phase-e/rtl/e1_sdram_phy.sv) und der QNICE-MMIO-Bridge [`e2_qnice_bridge`](phase-e/rtl/e2_qnice_bridge.sv) (`DEV_ID = 0x0110`) integriert und Ende-zu-Ende verifiziert:

- **RTL-Bugfix-Regression & E1/E2/B1/E4-Simulationen (`ALL_RTL_FIXES_PASSED`, `ALL_E1_PAD_PASSED`, `ALL_E1_MOUSE_PASSED`, `ALL_E2_QNICE_PASSED`, `ALL_E3_FIRMWARE_PASSED`, `ALL_E4_JOINT_BOOT_PASSED`):** Gezielte Verifikation der Post-Review-Korrekturen (`c2_cpu_bridge` inkl. atomarer Null-Lücken-DMA-Read-Bursts & `<= 2` In-Flight-Bursts, `b2_arbiter`, `d1_audio_path`, `d2_cd_ring`, `d3_memcard_store`, `e2_qnice_bridge`, `d_psx_core` `ddram_busy_i`), Pad-Mapper (`keys=14`, `joy1=ok`, `osd_lock=ok`, `combo=4028`, `remap=ok`), Maus-Decoder [`e1_mouse_decoder`](phase-e/rtl/e1_mouse_decoder.sv) (`pot1351=ok`, `cdc_glitch=ok`, `wrap=ok`, `jitter=ok`, `amiga_quad=ok` inkl. 15-µs-M2M-Fast-Debounce, `btns=ok`, `dbg=ok`, `lock=ok`), VRAM-Bridge (`mhz=110`, `bank_mode=0/3`, `cpu_MB_s=48.006` + Negativkontrolle), QNICE-Bridge End-to-End (`bios_crc=53954734`, TOC `400w` + `16` CD-Sektoren, MC1 Load/Commit `mc_gen=1`, `flags=ff`, `aud_valid=5056`, `aud_under=0`, `px=76800`, `lines=240`, `tap_crc=010bbc33`), gehärtete **QNICE-PSX-Firmware (E3)** in [`m2m-rom.asm`](phase-e/m2m/m2m-rom/m2m-rom.asm) / [`psx_firmware.asm`](phase-e/m2m/m2m-rom/psx_firmware.asm) (`OPTM_SIZE = 55`, `WELCOME_ACTIVE = false` + 1-s-Warmup & synthetischer 60-Hz-Reset-VGA-Sync in [`e1_psx_m2m_core`](phase-e/rtl/e1_psx_m2m_core.sv) / [`config.vhd`](phase-e/m2m/config.vhd), `505.937 B` ROM inkl. Extent-SD-Block-Streaming, `Input & Mouse`-Menü mit 1351/Amiga-Umschaltung & interaktivem `Remap Controls...`/`PSX_REMAP_UI` + `/psx/keys.cfg`, `HELP`-Maus-Telemetrie, EU-BIOS `0x120000` mit voller 512-QWORD-CRC `53954734`, 256-Sektor-SD-CRC `585764d6`, Negativlauf `--no-bios` mit exakter `Missing /psx/bios.bin` + `E101`-Prüfung) sowie die **gemeinsame Vollintegration QNICE ↔ PSX-Core (E4)** ([`e4_boot_tb.sv`](phase-e/sim/e4_boot_tb.sv): `ALL_E4_JOINT_BOOT_PASSED`).
- **Full-Chip-Vivado-2026.2-Closure & P1-/Block-E-Härtung (`xc7a200tfbg484-2`):** **`WNS = +0,091 ns`** (`133.875` Endpoints; **`reg_u44_logic = +1,321 ns`**), **`WHS = +0,026 ns`** (`132.741` Endpoints), **`WPWS = +0,264 ns`** (`47.148` Endpoints), `0` Register-/U44-I/O-/SD-SPI-Violations (`u44_in`: `+0,572 / +0,540 ns`, `u44_out`: `+3,573 / +0,562 ns`, `sdcard_clk`: `+2,666 / +0,085 ns`), **`48 / 48` U44-DQ-IOB-Register**, `99.796 / 99.796` geroutete Netze (`0` Fehler), **`35 / 35` Bus-Skew-Checks `MET`**, `0` DRC-Errors/Criticals inklusive **`REQP-1580 = 0`, `REQP-1839 = 0`, `REQP-1840 = 0`**, **`0` `Vivado 12-4739` / Critical Warnings**, **`0` interne `CORE/`- und `0` `M2M↔CORE`-Boundary-Critical-CDCs (`0` `sd_cd` `CDC-1`, `0` `ascal`-`LUTAR-1`)** sowie `0` ignorierte `CORE/`-/`phase-e`-Exceptions bei **`57.869` LUTs (`43,25 %`)**, **`43.239` FFs (`16,16 %`)**, **`323,5 / 365` BRAM-Tiles (`88,63 %`, `41,5` frei)**, **`161` DSPs (`21,76 %`)**, `6` MMCMs, `1` PLL und `20` BUFGCTRL. Gerouteter Checkpoint: `build/phase-e/vivado/mega65_r6_routed.dcp`.

## Lizenz & Upstream-Credits

Dieses Projekt steht unter der **GNU General Public License v3.0** ([`LICENSE`](LICENSE)):
- **PlayStation Core:** basiert auf [PSX_MiSTer](https://github.com/MiSTer-devel/PSX_MiSTer) (Robert Peip / FPGAzumSpass, Sorgelig — GPL-lizenzierter Upstream-Core, im Gesamtprojekt unter GPL-3.0).
- **MEGA65 Framework & QNICE SoC:** basiert auf [MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65) (sy2002, MJoergen — `GPL-3.0`).
- **Nutzungshinweis:** Der Core enthält **kein** BIOS und keine Spiele-Images; Nutzer stellen ihr eigenes 512-KiB-PS1-BIOS (`/psx/bios.bin`) und eigene konvertierte `.p65`-Images auf der SD-Karte bereit.

[E-Bericht](results/phase-e/README.md) · [E-Zusammenfassung](results/phase-e/summary.json) · [RTL-Fixes-Log](results/phase-e/sim/rtl_fixes.log) · [QNICE-XSim-Log](results/phase-e/sim/e2_qnice.log) · [Firmware-E2E-Log](results/phase-e/sim/e3_firmware.log) · [Joint-E4-Boot-Log](results/phase-e/sim/e4_boot.log)

## Abgeschlossene Phase D

**Phase D ist abgeschlossen und für Phase E (MEGA65-R6-M2M-Vollintegration & QNICE-SD-Loader) freigegeben.** Auf Basis des vollständigen `psx_mister`-Cores ([`d_psx_core`](phase-d/rtl/d_psx_core.vhd) / [`d_subsystem`](phase-d/rtl/d_subsystem.sv)) sind nun alle fehlenden Konsolen-Subsysteme für `xc7a200tfbg484-2` @ `110 MHz` (`BANK_MODE=3`, `CPU_QUOTA=5`) funktional, in XSim und in Vivado 2026.2 verifiziert:

- **D1 Audio (`ALL_D1_AUDIO_PASSED`):** `44,1 kHz -> 48 kHz` 112-Tap-Blackman-Polyphase-FIR ([`d1_audio_fir`](phase-d/rtl/d1_audio_fir.sv), [`d1_audio_path`](phase-d/rtl/d1_audio_path.sv), [`audio_coeff_112.hex`](phase-d/rtl/audio_coeff_112.hex) mit `17.920` Einträgen), `fir_samples=4800`, `fir_crc=89e3dd6d`, `nom_under=0`, `nom_over=0` inkl. Negativkontrolle.
- **D2 CD-ROM (`ALL_D2_CD_RING_PASSED`, `ALL_D2_CD_TOP_PASSED`):** `32`-Sektor-P65CD-BRAM-Ringpuffer ([`d2_cd_ring`](phase-d/rtl/d2_cd_ring.sv), `19 × RAMB36E1`), verifiziert gegen echtes `cd_top.vhd` mit `400` TOC-Wörtern (`region=EU`), `21` Sektoren (`43.008 B`), Miss+Refill bei Frame `200`, `errors=0`, `slow=0`.
- **D3 Memory Card 1 (`ALL_D3_MEMCARD_PASSED`):** `128 KiB` lokale BRAM ([`d3_memcard_store`](phase-d/rtl/d3_memcard_store.sv), `32 × RAMB36E1`) plus Retry-Fix in `memcard.vhd` ([`stage_core.py`](phase-d/flow/stage_core.py)), Dual-Copy-/CRC-32-Abbruchschutz & Retry-Commit (`loads=128`, `saves=128`, `copy=1`, `gen=1`, `crc=563088c1`, `dirty=0`).
- **D4 Gesamtsystem & Real-BIOS-Smoke-Probe (`ALL_D4_SYSTEM_PASSED`, `ALL_D4_REAL_BIOS_PASSED`):** Open-Source-Vollsystem ([`gen_d_bios.py`](phase-d/sim/gen_d_bios.py), [`d_system_tb`](phase-d/sim/d_system_tb.sv)) besteht alle 8 Selbsttests ab `0xBFC00000` (`flags=ff`, `magic=d4505001`, `pad=bfd7`, `gte=1400`, `cd=30444301`, `mc=a6a7a4a5`, `aud_valid=5201`, `aud_under=0`, `mc_gen=1`, `px=76800x240`, `crc=010bbc33`, `max_gap=836`). Bereinigte lokale Real-BIOS-Smoke-Probe über `1.200.000` `clk1x`-Zyklen (`35,4 ms`, `bios_f=32758`, `ram_w=5355`, `ram_r=26`, `reg=3`, `aud=1699`, `max_gap=836`, `0` Fehler).
- **Vivado-2026.2-OOC-Closure (`xc7a200tfbg484-2`):** `d_subsystem` belegt **`45.299` LUTs (`33,86 %`)**, **`32.372` FFs (`12,10 %`)**, **`278 / 365` BRAMs (`76,16 %`, `87` Tiles frei)**, **`146` DSPs (`19,73 %`)** und **`3 / 10` MMCMs** mit **`WNS = +0,060 ns`**, **`0` internen `reg_violation` (`max`/`min`)**, **`0` ignorierten Exceptions**, **`18 / 18` Bus-Skew-Checks MET**, **`0` `CDC-11` / `CDC-10` / `CDC-4`** sowie **`0` eigenen Critical-CDCs** (`8` bekannte `ascal`-Criticals). Alle `164` Unittests (`A`–`D`) bestehen.

[D-Bericht](results/phase-d/README.md) · [D-Zusammenfassung](results/phase-d/summary.json) · [Vollsystem-Log](results/phase-d/sim/d_system.log)

## Abgeschlossene Phase C

**Phase C ist abgeschlossen und für Phase D (Audio, CD-ROM, Memory Card, echtes BIOS & M2M) freigegeben.** Der vollständige `psx_mister`-Core (`94c0dec69e6c062b0790851d1ea0e68974f80726`) ist über [`stage_core.py`](phase-c/flow/stage_core.py), [`c_psx_core`](phase-c/rtl/c_psx_core.vhd), das lokale `448 KiB`-SPU-BRAM [`c_spu_local`](phase-c/rtl/c_spu_local.sv) und die Bank-0-CPU-/DMA-/BIOS-Bridge [`c2_cpu_bridge`](phase-c/rtl/c2_cpu_bridge.sv) mit den in B2/B3 verifizierten SDRAM-, HyperRAM-Scaler- und HDMI-Bausteinen verbunden ([`c_subsystem`](phase-c/rtl/c_subsystem.sv)):

- **Bank-0-CPU-/DMA-Bridge (Verilator `ALL_C2_BRIDGE_PASSED`):** `PASS cpu_bridge_tb mhz=110 bank_mode=3 vram_checks=344 idle=1` inklusive Negativkontrolle.
- **Cold-Boot ab Resetvektor `0xBFC00000` (XSim `ALL_C4_COLDBOOT_PASSED`):** Open-Source-MIPS-R3000A-Mini-BIOS ([`gen_mini_bios.py`](phase-c/sim/gen_mini_bios.py), `512` Wörter) verifiziert `boot_cyc=5`, RAM/Scratchpad, `8` I-Cache-Fills, GTE (`gte=1400`), SPU-BRAM (`spu_wr=8`, `spu_rd=40`), Joypad Port 1 (`pad=bfd7`), DMA6 OTC (`dma_wr=8`), GPU DMA2 Linked-List (`dma_rd=32`) bei `flags=7f` / `magic=c01db007` und `320×240`-Native-RGB-Ausgabe auf `b3_video_tap` (`px=76800`, `lines=240`, `crc=010bbc33`, `0` Fehler).
- **Vivado-2026.2-OOC-Closure (`xc7a200tfbg484-2`):** `c_subsystem` belegt **`43 301` LUTs (`32,36 %`)**, **`29 849` FFs (`11,15 %`)**, **`206,5 / 365` BRAMs (`56,58 %`)**, **`143` DSPs (`19,32 %`)** und **`3 / 10` MMCMs** (verbleibende Reserve: `90 499` LUTs, `158,5` BRAM-Tiles, `597` DSPs, `7` MMCMs, `10` PLLs) mit **`0` internen `reg_violation`**, **`0` ignorierten Exceptions**, **`12 / 12` Bus-Skew-Checks MET**, **`0` `CDC-11` / `CDC-10` / `CDC-4`** sowie **`0` eigenen Critical-CDCs** (`8` bekannte `ascal`-Criticals). Alle `155` Unittests (`A`–`C`) bestehen.

[C-Bericht](results/phase-c/README.md) · [C-Zusammenfassung](results/phase-c/summary.json) · [Cold-Boot-Log](results/phase-c/sim/coldboot.log)

## Abgeschlossene Phase B3

**Phase B3 ist abgeschlossen und für die Systemintegration (Phase C) freigegeben.** Der komplette Videoausgabepfad vom nativen PSX-GPU-RGB-Signal ([`b3_video_tap`](phase-b3/rtl/b3_video_tap.sv)) über den unveränderten M2M-Scaler [`ascal`](build/phase-a/demo/m2m/M2M/vhdl/av_pipeline/ascal.vhd) + [`avm_decrease`](build/phase-a/demo/m2m/M2M/vhdl/memory/avm_decrease.vhd) ([`b3_scaler_wrapper`](phase-b3/rtl/b3_scaler_wrapper.vhd)) bis zum HDMI-TMDS-Encoder [`b3_hdmi_encoder`](phase-b3/rtl/b3_hdmi_encoder.vhd) schließt funktional und zeitlich am `110 MHz BANK_MODE=3`-SDRAM:

- **Native-RGB-Co-Simulation (`ALL_B3_RGB_PASSED`):** `240p` (`320×240`, CRC `373b6b2d`, 32 MB/s CPU), `480i` Interlace inkl. Halbzeilen-VSync (`640×480i`, `1a5ffebc`/`1ee2271d`, `h_off=1707`/`0`, 48,005 MB/s CPU) und dynamischer Wechsel `240p → 480i → 240p` (Erholung auf `373b6b2d`) bitexakt zur `vram_ideal`-Referenz (`max_scanout_us <= 9,566 µs << 63,555 µs`).
- **M2M `ascal` + HyperRAM (`ALL_B3_SCALER_PASSED`):** Alle 4 Szenarien (`240p 24bpp`, `480i 24bpp`, `480i 16bpp`, `switch 24bpp`) liefern `1280×720` (`720` Zeilen, `921 600` aktive Pixel, `691 200` Pillarbox-Pixel) bei maximal **`83,039 MB/s`** HyperRAM-Last (`44,76 %` der gemessenen `185,5 MB/s`-Decke; `55,360 MB/s` / `29,84 %` bei `16bpp`).
- **Vivado-2026.2-OOC-Closure (`xc7a200tfbg484-2`):** Das kombinierte [`b3_subsystem`](phase-b3/rtl/b3_subsystem.sv) belegt **`14 592` LUTs (`10,91 %`)**, **`22,5` BRAMs (`6,16 %`)**, **`88` DSPs** und **`3/10` MMCMs** (Vollbudget `6/10` MMCMs + `1/10` PLLs) mit **`0` internen Setup-/Hold-Verletzungen** (`sdr` `+0,142 ns / +0,093 ns` dank Bank-0-Skid-Buffer), **`0` ignorierten Exceptions**, **`6/6` Bus-Skew-Checks MET** sowie **`0` `CDC-11`** und **`0` eigenen Critical-CDCs**. Alle 150 Unittests (`A` + `B1` + `B2` + `B3`) bestehen.

[B3-Bericht](results/phase-b3/README.md) · [B3-Zusammenfassung](results/phase-b3/summary.json) · [RGB-Sim](results/phase-b3/rgb_sim.csv) · [Scaler-Sim](results/phase-b3/scaler_sim.csv)

## Abgeschlossene Phase B2

**Phase B2 ist abgeschlossen und für die Systemintegration (Phase B3) freigegeben.** Die PSX-GPU (`b1_gpu`) wurde über [`b2_vram_bridge`](phase-b2/rtl/b2_vram_bridge.sv) (`b2_async_fifo` mit `REG_OUT=1`) und den Turnaround-bewussten Multi-Bank-Arbiter [`b2_arbiter`](phase-b2/rtl/b2_arbiter.sv) an den realen [`u44_controller`](phase-a/rtl/u44_controller.sv) gekoppelt (`b2_subsystem`). Bei **`110 MHz` + `BANK_MODE=3`** bestehen alle Echtzeit-Workloads bitexakt zur Ideal-Referenz und innerhalb ihrer Budgets (`Fall 7 = 5,19 ms`, `Fall 10 = 11,41 ms`, `Fall 11 = 14,65 ms` in einem Field mit `fields=0`, `Fall 13 = 25,47 ms`; CPU-Bank-0-Durchsatz `>= 99,99 %` bis `48 MB/s`, `max_scanout_us <= 12,56 µs`). Im gerouteten Vivado-2026.2-OOC-Design (`9.380` LUTs / `7,01 %`, `7.637` FFs, `12,5` BRAM, `45` DSPs; `+618` LUTs B2-Overhead ohne zusätzliches BRAM) liegen auf `100 MHz` und `110 MHz` jeweils **`0` interne Register-zu-Register-Timingverletzungen** und **`0` Critical CDCs** vor (`0` ignorierte Exceptions, `6/6` Bus-Skew-Checks erfüllt). Verilator-Pin-Level (8/8 + Negativkontrolle), XSim-Mode-0-Co-Sim (`ALL_COSIM_MODE0_PASSED`) sowie die Post-Synthese-Netzliste (`crc=c1e6f89e`, `48,019 MB/s`) liefen fehlerfrei.

[B2-Bericht](results/phase-b2/README.md) · [B2-Zusammenfassung](results/phase-b2/summary.json) · [Final-Matrix B2](results/phase-b2/perf_final_bm3.csv)

## Abgeschlossene Phase B1

**Phase B1 ist abgeschlossen und für B2 freigegeben.** Die angepasste PSX-GPU synthetisiert und routet auf dem `XC7A200T` mit `8.797` LUTs, `7.032` FFs, `45` DSPs und `12,5` BRAM36 (`+1,505 ns` Setup / `+0,057 ns` Hold bei NTSC und `+0,710 ns` / `+0,048 ns` bei PAL mit registrierten Gegenstellen; im offenen OOC-Aufbau ohne Gegenstellen `−0,349 ns` Setup auf dem 20-stufigen `vram_WE -> vram_BURSTCNT`-Pfad). Die BRAM-Lesesperre (`port_guard.py`) beseitigt alle gleichzeitigen Lese-/Schreibkollisionen über 14 Lastfälle, 64 GPUREAD-Fälle und XSim-Netzlisten. Im additiven Ressourcenbudget bleiben nach Kern, SPU-/CD-Puffern und Audiofilter rechnerisch `77,5` BRAM36 frei; das blockierende 1-Bank-SDRAM-Modell zeigt bei Interlace/Stress unter 100–110 MHz die Notwendigkeit des 2-Bank-SDRAM-Pfads in B2.

[B1-Bericht](results/phase-b1/README.md) · [B1-Bericht als PDF](results/phase-b1/phase-b1.pdf) · [Arbeitsmappe B1](results/phase-b1/status.xlsx)

## Abgeschlossene Phase A

**Der geprüfte MEGA65 R6 hat Phase A bei 100 MHz bestanden.** Im 30-Minuten-Lauf mit konkurrierenden CPU- und VRAM-Anfragen erreichte U44 die vorgesehenen 98,944 MB/s. Bei 2,592 Milliarden kurzen Lesezugriffen ergaben sich im Mittel 178,766 ns, beim 99. Perzentil 280 ns und maximal 430 ns. Alle vier Klassen wurden zu 100 % bedient. Es gab keine erkannten Fehler und keinen Rückstau an den Millisekundengrenzen. Der synthetische Stresstest mit 170,112 MB/s überlastet den Controller.

Bei **110 MHz** bestand der R6 einen weiteren [30-Minuten-Lauf](results/phase-a/vivado/110/20261216T050020Z/01-D.json). Die mittlere Lesezeit sank auf 151,214 ns. Der PC empfing den vollständigen Abschlussrahmen nach einer [Unterbrechung der seriellen Verbindung](results/phase-a/vivado/110/20261216T050020Z/run.json). Die Überlast durch das Stressprofil blieb bestehen. Für B1 empfiehlt sich wegen der größeren internen Setup-Reserve zunächst der Betrieb bei 100 MHz.

Ein [zweiter Build bei 100 MHz](results/phase-a/reproducibility.json) lieferte einen bytegleichen Konfigurationsblock. Bei [133 und 162 MHz](results/phase-a/routed.csv) verfehlten die vollständigen Entwürfe mit den verwendeten Laufzeitannahmen die Zeitvorgaben. Beide Builds endeten vor der Bitstream-Erzeugung.

Für den [Zusatzversuch mit Interlace-Datenraten](results/phase-a/interlace/board.csv) wurden 132,168 MB/s gleichmäßig angeboten. Bei 110 MHz waren mit dem VRAM in einer Bank nach 100 ms noch 29.951 CPU-Aufträge offen. Mit abwechselnd auf zwei Bänke verteilten 2-KiB-Zeilen waren alle Aufträge abgeschlossen. Im [zusätzlichen Dauerlauf](results/phase-a/interlace/windows.csv) standen nach 30 Minuten noch 36 Byte aus, die nach 273 ns abgearbeitet waren. Es gab keine erkannten Datenfehler.

Bei Zugriff nur auf gerade oder nur auf ungerade Zeilen kann [der Vorteil der zweiten Bank entfallen](results/phase-a/interlace/stride/summary.csv). Die [Simulation mit den Startzeiten der Zeilenabrufe](results/phase-a/interlace/cadence/summary.csv) berücksichtigt die Austastpause. Die Adressfolge der echten GPU ist in Phase B zu prüfen.

**Rückkehr zum regulären Start-Core** · Das Gerät aus- und wieder einschalten. Ein Reset behält die flüchtige FPGA-Konfiguration bei. Bei der Demo beginnt auch der Ton erneut. Alle für die R6-Messreihe geladenen Speichertests sind stumm. Sie überschreiben den gesamten U44 und halten beide SD-Steckplätze inaktiv.

Der [R6-Speichertest](phase-a/README.md) verbindet einen eigenen SDRAM-Controller mit der M2M-Vorlage. Die [Ergebnisse](results/phase-a/README.md) trennen Simulation, Routing und Messungen am Board. Das [Messverfahren](phase-a/measurement.md) erläutert Zeitbeziehungen, Zählweise und serielle Schnittstelle. **Empfehlung für B1** · Die originale PSX-GPU in Vivado integrieren. GPU-Fristen, HyperRAM-Scaler und Spielkompatibilität sind noch offen. Die [Taktübergänge im Prüfaufbau](phase-a/cdc-review.md) sind getrennt von den offenen Punkten der M2M-Vorlage bewertet.

[Messbericht als PDF](results/phase-a/phase-a.pdf) · [Aktuelle Arbeitsmappe](results/phase-a/status.xlsx) · [Einzelmessungen](results/phase-a/board.csv) · [Messreihen](results/phase-a/windows.csv) · [Timing nach Routing](results/phase-a/routed.csv) · [Simulation](results/phase-a/full/summary.csv)

Die [formale Prüfung](phase-a/measurement.md#formale-prüfung-und-grenze-der-bedienzeit) grenzt die Wartezeit eines gehaltenen 8-Byte-Leseauftrags bei 100 MHz auf höchstens 320 ns direkt am Controller ein. Die Wartezeit vor dem Controller kommt hinzu. Das [Taktbudget](results/phase-a/budget.csv) zeigt, warum selbst eine günstigere Verteilung der unveränderten Zugriffe bei 100 und 110 MHz für die volle Stresslast nicht ausreicht.

## Arbeitsplan für den R6-Prototyp

Der [Arbeitsplan](work-plan.md) steht auch als [PDF](work-plan.pdf) und als [bearbeitbare Arbeitsmappe](work-plan.xlsx) bereit. Die erste Entscheidung über den Speicherpfad ist nach 5–10 Personentagen vorgesehen. Die GPU-Prüfung in B folgt bei positivem Ergebnis. Bis zum Ende von B sind insgesamt 20–30 Personentage angesetzt.

Die Arbeitsmappe trennt Sollwerte, Simulation und Messungen auf dem Board. Sie enthält 17 Arbeitspakete mit Aufwand und Abhängigkeiten. Für die spätere Community-Lösung wird die Eingabeschnittstelle vorgesehen. Die Entwicklung des physischen Controller-Adapters liegt außerhalb des Plans.

## Inhalt

| Verzeichnis | Was dort liegt |
|---|---|
| [phase-a](phase-a/) | R6-Projektvorbereitung, RTL, Zeitvorgaben, Simulation und Messwerkzeuge für U44 |
| [phase-b1](phase-b1/) | Isolierte PSX-GPU für Vivado (Block-RAM-Ersatz, Takte, CDC-Prüfung, OOC-Builds) |
| [phase-b2](phase-b2/) | GPU-SDRAM-Brücke (`b2_vram_bridge`), Multi-Bank-Arbiter (`b2_arbiter`), OOC-Subsystem |
| [phase-b3](phase-b3/) | Videoausgabepfad (Native-RGB-Tap, M2M-`ascal`/HyperRAM-Wrapper, HDMI-TMDS-Encoder, OOC-Subsystem) |
| [phase-c](phase-c/) | Vollständiger PSX-Core (`stage_core.py`, `c_spu_local`, `c2_cpu_bridge`, `c_psx_core`, `c_subsystem`, Cold-Boot-TB) |
| [phase-d](phase-d/) | Audio-FIR (`44,1->48 kHz`), P65CD-BRAM-Ring (`32` Sektoren), MemCard-1-Store (`128 KiB`), Vollsystem-XSim & Vivado-OOC |
| [phase-e](phase-e/) | MEGA65-R6-M2M-Gesamtintegration, Pad-Mapper, QNICE-MMIO-Bridge (`0x0110`), Full-Chip-Vivado-Closure (bis Routed DCP) |
| [tools](tools/) | PC-Konverter und Prüfer für P65CD, SDRAM-Adressmodell, Bandbreitenrechnung und PDF-Erzeugung |
| [tests](tests/) | Unittests mit synthetischen Daten und Gegenproben zu den Messwerten |
| [experiments](experiments/) | Isolierte RTL-Versuche, Testbenches und Syntheseskripte |
| [results](results/) | Quartus-Auszüge, Yosys-Statistiken und Messreihen als CSV |
| [assets](assets/) | Vektorzeichnung der Zielarchitektur und Layout der PDF-Fassung |

## Lokale Prüfung ohne FPGA-Software

Für Konverter, Modelle und Tests genügt Python ab Version 3.10 mit Standardbibliothek. Die folgenden Befehle laufen vom Projektverzeichnis aus. Die Tests verwenden keine BIOS- oder Spieldateien.

```bash
python3 -B -m unittest discover -s tests -v
python3 tools/bandwidth.py
python3 tools/draw_comparison.py
```

`bandwidth.py` liest [GPU-Messungen](results/gpu-probe.csv) und [HyperRAM-Messungen](results/hyperram-probe.csv) und schreibt `capacity.csv`, `bandwidth.csv` und `bus-service.csv` neu. Die CSV-Dateien verwenden den Dezimalpunkt und Kommas als Spaltentrenner. Die Lasten `menu`, `mixed`, `pal` und `stress` sind reproduzierbare Rechenbeispiele. Änderungen an den Annahmen in `CASES` können bewusst zu Abweichungen von den Referenztests führen. `draw_comparison.py` erzeugt die Grafik aus der separaten [Simulation mit konkurrierenden Buszugriffen](results/sdr-probe.csv).

[`memory_map.py`](tools/memory_map.py) modelliert getrennte logische Eingangsadressen, physische Fenster, DQM-Masken und Aufteilung an 2-KiB-Zeilengrenzen. Der [U44-Controller](phase-a/rtl/u44_controller.sv) implementiert Initialisierung, Refresh, Zeilensteuerung und BL4 für den Prüfaufbau.

Die [40 Messprotokolle](results/gpu-traces/) enthalten 24 GPU-Versuche, drei zusätzliche Latenzvarianten und 13 Versuche mit dem SDRAM-Zeitmodell. Der Latenzfall mit acht Takten steckt bereits in den 24 Versuchen. Absolute Verzeichnispfade in den Meldungen wurden entfernt. Die VHDL-Zeilennummern können zwischen den Versuchsständen abweichen. Ein Unittest wertet alle Protokolle neu aus und vergleicht die drei resultierenden CSV-Dateien byteweise. Für eine getrennte Auswertung ohne HDL-Software eignen sich diese Befehle.

```bash
traces=$(mktemp -d)
cp results/gpu-traces/*.log "$traces/"
python3 experiments/run_gpu.py "$traces" --collect
python3 experiments/run_sdr.py "$traces" --collect
diff -u results/gpu-probe.csv "$traces/gpu-probe.csv"
diff -u results/gpu-latency.csv "$traces/gpu-latency.csv"
diff -u results/sdr-probe.csv "$traces/sdr-probe.csv"
```

## P65CD v1 am PC

```bash
python3 tools/p65.py pack "disc.cue" "disc.p65" --region eu
python3 tools/p65.py check "disc.p65"
```

- Der Konverter akzeptiert ein UTF-8-CUE mit relativen BINARY-Pfaden im gleichen Verzeichnis oder darunter. Er erwartet eine PSX-Datenspur zuerst und rohe Sektoren mit 2.352 Byte. Unterstützt sind `MODE1/2352`, `MODE2/2352`, `AUDIO`, `INDEX 00/01` und virtuelle `PREGAP`-Angaben. Die erste Spur muss bei Dateiframe 0 beginnen und erhält insgesamt 150 Nullframes davor. Audio muss als interleaved Stereo-PCM mit 16 Bit Little Endian, L vor R vorliegen.
- Verfügbare Regionen sind `auto` (unbekannt, Metadatenwert 0), `jp`, `us` und `eu`. Der Konverter analysiert keine Spielkennung. Eine vorhandene Ausgabedatei wird nicht überschrieben.
- `check` verifiziert Header, TOC-Konsistenz, Dateilänge, ersten Pregap und beide CRCs. Es prüft weder die Gültigkeit eines BIOS noch Sektor-EDC/ECC oder Spielkompatibilität. Bei `flags 1` meldet es, dass erweiterte RTL-Unterstützung nötig ist. Die Datei selbst kann dabei gültig sein.
- Für das erste Testspiel zusätzlich `python3 tools/p65.py check "disc.p65" --boot-layout` aufrufen. Das strengere Profil erwartet eine einzelne Mode-2-Datenspur. Es prüft Sync, BCD-Adresse und Subheader bei den absoluten Frames 150 und 166 sowie Form 1 und den primären ISO-9660-Deskriptor-Marker bei 166. Die Formaterkennung akzeptiert auch Mode 1, den der 2.048-Byte-Pfad des untersuchten CD-Moduls verwirft.
- Der Entwurf enthält keine CHD-Dekompression, ISO-Konvertierung, Subkanaldaten oder automatische Disc-Metadaten. Die Ausgabedatei erfordert den im Report entworfenen Loader. Es gibt keinen fertigen MEGA65-Core in diesem Verzeichnis.

## RTL-Versuche wiederholen

Getestet unter Linux mit Bash und der [OSS CAD Suite 2026-12-15](https://github.com/YosysHQ/oss-cad-suite-build/releases/tag/2026-12-15). Verwendet wurden GHDL 7.0.0-dev mit LLVM, das GHDL-Yosys-Plugin, Yosys 0.72+2 (3b0ab073e) und Icarus Verilog 14.0-devel. Die Werkzeuge müssen im Suchpfad stehen. Nur für den Quartus-Lauf ist zusätzlich Quartus Prime Lite 17.0.2 mit Cyclone-V-Unterstützung erforderlich.

Die Skripte sind auf die unten aufgeführten Quellstände zugeschnitten. Sie arbeiten in separaten temporären Verzeichnissen. Beide Repositories müssen ohne lokale RTL-Änderungen vorliegen. Die GHDL-Läufe verwenden eine native ausführbare Testbench. Der mcode-Modus würde andere Aufrufbefehle erfordern.

```bash
work=$(mktemp -d)
git clone https://github.com/MiSTer-devel/PSX_MiSTer.git "$work/psx"
git -C "$work/psx" checkout --detach 94c0dec69e6c062b0790851d1ea0e68974f80726
git clone https://github.com/sy2002/MiSTer2MEGA65.git "$work/m2m"
git -C "$work/m2m" checkout --detach 7096eea23c72f0538783e0c6087b0ca4a0f607bd
bash experiments/build_hyperram.sh "$work/m2m" "$work/hyperram"
bash experiments/build_local.sh "$work/local"
bash experiments/build_ram.sh "$work/psx" "$work/ram"
bash experiments/build_cd.sh "$work/psx" "$work/cd"
bash experiments/build_card.sh "$work/psx" "$work/card"
bash experiments/build_pad.sh "$work/psx" "$work/pad"
bash experiments/build_vga.sh "$work/m2m" "$work/vga"
bash experiments/build_audio.sh "$work/audio"
bash experiments/build_gpu.sh "$work/psx" "$work/gpu"
python3 experiments/run_gpu.py "$work/gpu"
python3 experiments/run_sdr.py "$work/gpu"
bash experiments/build_xc7.sh "$work/psx" "$work/logic" all
```

**Auswertung der Ergebnisse**

- `hyperram/hyperram-probe.csv` enthält 108 Fälle. Die unveränderten M2M-Module `hyperram_config`, `hyperram_errata` und `hyperram_ctrl` laufen mit den Latenzsignalen kurz/lang und einem idealisierten Rückweg von 0, 4 oder 8 Takten. `write=1` markiert Schreibvorgänge. `first_read_cycles=0` ist dann ohne Bedeutung. Kein Modell von Pins, Arbiter oder Taktübergängen.
- `local/local.log` und die beiden JSON-Dateien enthalten einen Test des SPU-Zusatzspeichers und des CD-Puffers. Der Leser sendet nach einem Treffer 1.176 Halbwörter. Besitzwechsel der Slots, Erstellung der Tags, DMA und FAT32 bleiben außerhalb dieser Module. Die Schreib- und Lesephasen sind im Test getrennt. Es handelt sich um Entwicklungsmuster.
- `gpu/gpu-probe.csv` erfasst 21 Zeichenversuche und drei reine Bildausgaben. `cycles` zählt 2×-Takte, `requests` zählt Leseaufträge, `read_words` und `write_words` zählen 64-Bit-Wörter, `write_bytes` berücksichtigt die Masken. `write_span` umfasst den ersten bis letzten angenommenen Schreibtransfer. Die gemessene Zeit enthält auch Kommando- und Abschlusszyklen. `gpu/gpu-latency.csv` variiert die erste Antwort für die direkte Textur. `--collect` liest vorhandene Protokolle erneut. Die vollständige Simulation kann mehr als eine Stunde dauern.
- `gpu/sdr-probe.csv` enthält fünf Texturtests und acht Versuche mit gleichzeitiger Bildausgabe. Die vollständige Reihe kann mehrere Stunden dauern. `--collect` liest bestehende Logs. Details zum Modell stehen weiter unten.
- `ram/work/ram-probe.log` vergleicht die acht aus dem RTL ermittelten Speichergeometrien mit den Upstream-Simulationsmodellen. Die erstellten Verilog-Netzlisten und das Verhalten gleichzeitiger Portkollisionen bleiben separat zu prüfen.
- `cd/cd-probe.log` prüft die TOC-Übertragung, `ReadN` und `Play` mit einem synthetischen P65CD-Image. Für den Test werden die Bereiche zwischen `synthesis translate_off` und `translate_on` entfernt und die signierte Indexposition entsprechend ihrem Typ exportiert. Der Sektorlieferant hat bereits gefüllte Slots. Die Testvektoren lassen EDC und ECC frei.
- `card/card-probe.log` prüft mit den unveränderten Modulen `memcard` und `joypad_mem` das Laden, Ändern und Auslesen einer synthetischen Karte. Ein Verhaltensmodell stellt RAM mit variablen Antwortzeiten bereit. Das Modell der Dateiseite prüft jeden Transfer am 16-Bit-Puffer. Der Versuch enthält keine FAT32- oder SD-Logik.
- `pad/pad-probe.log` prüft `joypad_pad` auf der Byteebene mit 0x42, 0x43, 0x44 und 0x4D. Verglichen werden die Antworten und ACK-Bits für zwei digitale Pads sowie Analogmodus, Achsen, Modussperre und beide Rumble-Kanäle. Der Versuch umfasst keine externe Hardware und keine serielle Bitübertragung.
- `vga/vga-probe.csv` enthält zehn Versuche mit dem M2M-Mixer nach einem verkürzten Vorlauffeld. Pro Zeile gibt es 3.413 Takte, HSync bei Takt 32…283 und aktive Daten ab 600. Die Spaltennummer steht im RGB-Muster. Für Icarus wird in einer Kopie die Deklaration von `hbo` vor ihre erste Verwendung verschoben.
- `audio/audio-64.log`, `audio/audio-112.log` und die zugehörigen Synthesen prüfen den nominalen 160/147-Wandler. Das Skript erzeugt pro Variante die ROM-Datei `audio_coeff.hex` und synthetische PCM-Vektoren neu. Die Frequenzwerte sind jeweils Minimum und Maximum der Einzelphasen in dB. Getestet werden 100 ms mit vorliegenden Eingabewerten. Externe FIFO, Taktübergang und Driftregelung sind ausgenommen.
- `logic/work/xc7-full.json`, `xc7-profile.json` und `xc7-buffers.json` entstehen aus demselben hierarchischen RTLIL. `import`, `full`, `profile` und `buffers` sind alternative Argumente zu `all`. `prepare_vhdl.py` adaptiert die Eingabe für das Synthese-Frontend. `make_tdp.py` ersetzt die von GHDL erzeugten Dual-Port-Speicher durch inferierbare Modelle mit separaten Taktprozessen. `make_profile.py` belegt alle 259 Wrapper-Ports. Bei `buffers` sind SPU- und CD-Speicher angeschlossen. Slot-Auswahl und Füllen des CD-Rings bleiben externe Eingänge. Die Yosys-Prüfung `check -assert` ist eine Strukturkontrolle. Funktionale Äquivalenz und Vivado-Timing bleiben offen.
- Für einen Vergleich mit den abgelegten Rohwerten die neuen CSV-Dateien mit `diff -u` und die JSON-Felder unter `design.num_cells_by_type` vergleichen. Die Ausgabedateien in `results/` werden durch diese Build-Skripte nicht überschrieben.

### Modell des SDRAM-Zeitverhaltens

[`sdr_service.vhd`](experiments/sdr_service.vhd) bedient die echte GPU mit variablen Antwortzeiten und konstantem Lesewert. Das Modell verarbeitet pro Auftrag bis zu acht BL4-Bursts ohne Lücken. Neue Aufträge erhalten je nach offener Zeile und Richtung zusätzliche Takte. Für Lesezugriffe werden drei, für Schreibzugriffe zwei und für Richtungswechsel ein Zusatztakt angesetzt. Es gibt keine Überlappung zwischen verschiedenen Aufträgen. Der Controller plant Refreshs mit Vorlauf und prüft das zulässige Zeitintervall. Die Quell- und Zielseite erhalten je zwei Übergangstakte.

Die CPU erzeugt zyklisch eine 16-Byte-Leseanfrage, zwei 4-Byte-Leseanfragen und zwei 4-Byte-Schreibanfragen. Bei der Variante `shared` haben die zusätzlichen Kunden an Auftragsgrenzen Vorrang. Für den Scaler wechseln je zwei 64-Byte-Schreib- und Leseabschnitte auf zwei Bildseiten. Für die SPU werden ausschließlich gepufferte 64-Byte-Lesezugriffe unterstellt. Der Modelllauf `split` schließt diese beiden Lasten am SDRAM aus. Die zugrunde gelegten Datenraten stehen im Report. Beide Varianten setzen synthetische Ankunftszeiten und dieselbe GPU ein.

`draw_cycles` zählt 2×-Takte vom ersten Zeichenkommando bis zur Leerlaufkontrolle. `core_cycles` zählt die verarbeiteten Flanken einschließlich Anfang und Ende der Messung. `fields_crossed` zählt VBlank-Ereignisse vor Zeichenende. Läuft das Zeichnen länger als ein Feld, erfasst die Messung entsprechend mehr Zeilenabrufe. `max_fetch_cycles` erfasst abgeschlossene Abrufe vom Start der Zeilenlogik bis zur letzten Antwort. Die Angaben für Einwort-Latenzen beziehen sich auf die GPU und ihre 2×-Takte. `occupied_ticks` enthält alle durch die modellierten Aufträge und Refreshs reservierten SDRAM-Takte einschließlich Wartezeiten.

### Cyclone-V-Referenz

Die Quartus-Projektkopie wird bewusst außerhalb des Quellbaums angelegt. Der lokale Lauf nutzte das Containerimage `docker.io/theypsilon/quartus-lite-c5@sha256:f638634df509786bc7507dbcb45673acd6adf32e5278c7b4e64ce67ae8ac2c70`. Bei lokal installiertem Quartus kann derselbe Ablauf so gestartet werden.

```bash
mkdir "$work/quartus"
git -C "$work/psx" archive HEAD -- PSX.qpf PSX.qsf PSX.sdc PSX.srf PSX.sv files.qip rtl sys |
  tar -x -C "$work/quartus"
(
  cd "$work/quartus"
  sed -i 's/NUM_PARALLEL_PROCESSORS ALL/NUM_PARALLEL_PROCESSORS 2/' PSX.qsf
  quartus_sh --flow compile PSX.qpf
)
python3 experiments/extract_quartus.py "$work/quartus/output_files" "$work/quartus/results"
```

Die Projektgenerierung erzeugt ein datumsabhängiges `build_id.v`. Compiler-Version, Seed und parallele Verarbeitung können die konkreten Fitter-Ergebnisse beeinflussen. Der dokumentierte Lauf verwendete Seed 1 und `BUILD_DATE="261215"`. Der [Fitter](results/quartus-fit.txt) zählt 112 DSP-Blöcke. Der [Synthesebericht](results/quartus-map.txt) enthält den Zwischenstand vor dem Packen. Die Werte der [Hierarchie](results/quartus-entities.csv) schließen die Untereinheiten ein. Die ALM-Aufteilung auf Instanzen im Quartus-Bericht weicht durch Rundung geringfügig vom Gesamtbericht ab. [TimeQuest](results/quartus-timing.txt) meldet negative Setup- und Hold-Slacks. [Nicht vollständig spezifizierte I/O-Pfade](results/quartus-constraints.csv) erfordern ebenfalls eine eigene Bewertung.

## PDF aus dem Report erzeugen

Die PDF-Erstellung ist unabhängig von den FPGA-Werkzeugen. Sie nutzt Python-Markdown 3.11.4, WeasyPrint 70.0 und die Schriften Inter, Inter Display und Fira Code. Die Abschnittsmarken im Markdown legen die Druckseiten fest. Die PDF verlinkt externe Quellen und verweist bei Begleitdateien auf den Anhang. Der Markdown-Report verlinkt die lokalen Dateien direkt.

```bash
python3 -m venv "$work/report-env"
"$work/report-env/bin/python" -m pip install Markdown==3.11.4 WeasyPrint==70.0
"$work/report-env/bin/python" tools/render_report.py
"$work/report-env/bin/python" phase-a/report.py
```
