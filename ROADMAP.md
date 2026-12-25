# PSX-MEGA65 Roadmap

This document tracks the current feature set and planned milestones for **PSX-MEGA65** on the MEGA65 R6.

---

## Current Milestone: `v0.1.0-beta.4` (Core Fixes & Save Safety)

Tested on a MEGA65 R6 with Broken Sword 1: boot, disc loading, in-game saving, and loading the save after a restart.

- **Core:** SPU IRQ fix, `INDEX 01` / variable pregap support for `Play <track>`, and a faster CPU/DMA bridge.
- **SD Card & Memory Card 1:** Recovery from SD read/write errors, safer card swaps, unsaved Memory Card data survives a reset, and save errors are shown in the menu.
- **Build Sign-off:** Route status, DRC, bus skew, missing clocks, and critical CDC paths in the core stop the build; each routed checkpoint is tied to its sources by SHA-256.

---

## Included from `v0.1.0-beta.3` (Shell, UX & Tooling Polish, not released separately)

Focused quality-of-life, compatibility, and tooling improvements without modifying `d_psx_core` timing closure:

- **CD Region Translation Fix:** Maps `.p65` disc header regions (`auto` / `jp` / `us` / `eu`) cleanly to `cd_top` region codes (`00` NTSC-U, `01` NTSC-J, `10` PAL); when `.p65` is `auto` (for discs without `SYSTEM.CNF`), it follows the active OSD `BIOS Region` setting rather than inspecting the BIOS binary.
- **Adjustable Mouse Speed (`1.0x` / `1.5x` / `2.0x`):** Symmetric signed fixed-point accumulator in `e1_mouse_decoder` (`Input & Mouse -> Speed`), preserving jitter/wraparound filtering and the 1351 `+5V` watchdog.
- **Video & OSD Polish:** Replaced non-functional menu placeholder with **HDMI: Sharp Scaling** (`ascal` Sharp Bilinear enabled by default), enabled **HDMI Triple Buffering** (eliminating 50/60 Hz tearing inside the 8 MiB HyperRAM envelope), updated **Controls & Help** quick-reference screen, and added a clock-domain-local CD activity LED pulse stretcher (`drive LED`).
- **Firmware QoL:**
  - Immediate continuous CD read-ahead on hardware mount (`24`-sector lookahead window) to eliminate initial boot stalls.
  - 1-step disc swap (`Load CD (.p65)` automatically pulses lid-open when replacing an already mounted disc) and zero-sector miss guard while `Eject` lid-open is active during CD streaming.
  - SD hot-swap safety (`CONFIG_FILE` invalidated on card swap), remap loop keeps Shift Lock ignored and CD/MC service active, and held-reset `ram_ena` mask prevents stuck DMA reads.
  - Full 8-word (16-byte) `card1.meta` metadata header, reserved-field, generation, and active-copy validation on MemCard 1 startup.
  - Bounded wait-loop guard during startup initialization.
  - Conditional compile guard (`PSX_VERBOSE_CD`) on verbose CD timing UART logs for QNICE ROM headroom.
- **`tools/p65.py` Enhancements:**
  - `--sbi PATH` LibCrypt 16-bit key extraction packed into `.p65` TOC word 3 (`[15:0]`).
  - Automatic `SYSTEM.CNF` region detection when `--region auto` is selected.
  - `info` command, `init-sd TARGET_DIR` non-overwriting SD preparation helper, `--force`, `--strict`, and progress reporting.

---

## Next Milestone: `v0.1.0-beta.5`

- **Mouse Detection & Smoothness:** Find out why Broken Sword 1 shows no cursor until `Reset PSX`, and why the mouse is slow and jerky in its main menu.
- **Dual Memory Card Copies:** Test `init-sd --dual-card` on hardware and in simulation.

Planned updates requiring a coordinated `d_psx_core` OOC re-synthesis:

- **Pause Core While OSD Open:** Freeze PlayStation CPU/GPU/SPU clocks cleanly (`OPTM_PAUSE` / `pause_i` integration) when browsing `HELP` menus so gameplay and timers do not keep running behind the menu.
- **CD-DA / SPU Audio Volume & Mute Controls:** User-configurable mix scaling and OSD audio options inside `Display & Audio`.
- **LibCrypt & Multi-Region Hardware Verification:** Community testing of `.sbi`-backed PAL protected titles across EU/US/JP BIOS images.
- **HDMI / VGA Edge Cases & Soft-Reset Polish:** Address monitor-specific scaler quirks, 480i field stability, and clean warm-reset behavior across discs.
- **2-Player Joystick / Input Polishing:** Extended controller mapping options and Pad Port 2 assignment improvements.

---

## Longer-Term (`v1.0` Goals)

- **Multi-Disc Management:** Seamless multi-disc `.p65` slot / tray UX for multi-CD RPGs and adventures.
- **PMOD Controller & DualShock Adapters:** Hardware support for original PlayStation controllers (`SCPH-1080` / `SCPH-1150` / `SCPH-1200`) and external adapter boards over MEGA65 PMOD ports.
- **Memory Card 2 & MemCard Utilities:** Second card slot support and safer in-menu card slot switching/backup.
- **Native ISO / CUE Streaming Exploration:** Investigate direct `.cue`/`.bin` parsing feasibility within QNICE BRAM/ROM limits.
- **Broad 3D Game Compatibility Pass:** Systematic community compatibility matrix across 2D, FMV, and GPU-heavy 3D titles.
