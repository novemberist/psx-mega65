# PSX-MEGA65 (Beta)

PlayStation 1 (PSX) FPGA core for the **MEGA65 R6**, ported from [PSX_MiSTer](https://github.com/MiSTer-devel/PSX_MiSTer) (Robert Peip / FPGAzumSpass, Sorgelig) on top of [MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65) (sy2002, MJoergen).

## What Works (Beta)

- **BIOS & Disc Loading:** Boots user-supplied 512 KiB PS1 BIOS and `.p65` disc images from SD via extent-based CD streaming.
- **Video & Audio:** Direct cold boot into the Sony boot logo (`240p`/`480i` via HyperRAM `ascal` scaler with default Sharp Scaling and HDMI Triple Buffering), VGA and HDMI output, `44.1 -> 48 kHz` SPU + CD-DA audio, `HELP` for the M2M on-screen menu, and MemCard/CD activity on the drive LED.
- **Input:** Keyboard + DB9 Port 1 joystick (`Up`/`Down`/`Left`/`Right`/`Fire` -> D-Pad + `Cross`), interactive button remapping (`HELP -> Input & Mouse -> Remap Controls...`), and PlayStation Mouse (`SCPH-1030`) via DB9 Port 1 or 2 (`1351` proportional POT and `Amiga` quadrature modes, adjustable `1.0x`/`1.5x`/`2.0x` cursor speed, tested with mouSTer).
- **1351 Mouse Recovery Watchdog:** Some USB-to-DB9 adapters (such as mouSTer in `1351` mode) can stop emitting POT pulses (sticking `< 0x18`, observed at `0x07/0x00`), especially after simultaneous L+R clicks. Once armed by `250 ms` of continuous valid 1351 readings (`0x20..0xE0`), if both axes remain `< 0x18` for `0.5 s` while the OSD is closed and mouse buttons stay released for `100 ms`, the core power-cycles the shared MEGA65 R6 DB9 `+5V` rail for `400 ms` and blanks inputs during up to `3 s` of adapter recovery (capped at 3 consecutive attempts per `10 s` of healthy operation). Open/unplugged ports (`0xFF/0xFF`), joysticks, and `Amiga` mode never trigger it.
- **Memory Card 1:** `128 KiB` local BRAM store with SD persistence. Saves are copied to the SD card a few seconds after the game writes; the drive LED stays lit until the copy is complete. **Do not switch off or remove the SD card while the LED is on.** Unsaved data survives a reset, but not a power cycle or an SD card swap.

## Limitations / What Is Still Missing

- **MEGA65 R6 only:** Uses the R6 U44 SDRAM + HyperRAM split architecture; R3/R3A/R4/R5 boards are unsupported.
- **Early Beta:** Primarily tested with 2D/FMV titles over VGA (PAL timing currently runs in 60 Hz VGA-safe mode with 240 visible lines); 3D performance/compatibility, HDMI, PAL/NTSC edge cases, LibCrypt `.sbi` discs, and additional BIOS versions need community testing.
- **SD card & images:** Strongly fragmented `.p65` files (more than 128 pieces) play through a slower path and may stutter (the menu shows a notice); copy them to a freshly formatted card. Memory Card 1 is only used if its file already exists with exactly `128 KiB`. `Mode 1` data tracks are not supported.
- **Mouse:** Broken Sword 1 may show no cursor after the first start; `HELP -> Reset PSX` fixes it. The mouse is slow and jerky in its main menu.
- **Unsupported Features:** No direct `.cue`/`.bin`/`.chd` loading on the MEGA65 (PC conversion to `.p65` required), no multi-disc playlist UI yet (`Load CD (.p65)` swaps discs via automatic lid pulse), no DualShock analog sticks over DB9, and no external PMOD controller adapters yet.

## Quick Start

1. **Install the core:** Flash `psx-mega65-r6-*.cor` to a MEGA65 R6 core slot, or load the `.bit` temporarily into volatile SRAM via JTAG.
2. **Prepare the SD card & BIOS:** Copy your own 512 KiB PS1 BIOS binary to the SD card as `/psx/bios.bin` (fallbacks: `/psx/scph5501.bin` or `/psx/scph1001.bin`), or initialize the folder skeleton cleanly via:
   ```bash
   python3 tools/p65.py init-sd /path/to/sdcard
   ```
3. **Convert a disc image (PC, Python 3.10+ stdlib only):**
   ```bash
   python3 tools/p65.py pack "disc.cue" "disc.p65"
   ```
   By default `--region auto` detects the region from ISO `SYSTEM.CNF` (override with `--region jp|us|eu`; discs stamped `auto` without `SYSTEM.CNF` follow the OSD `BIOS Region` setting; pass `--sbi "disc.sbi"` for LibCrypt titles; `python3 tools/p65.py check "disc.p65"` verifies an image and `info` prints header metadata). Copy `.p65` files anywhere on the SD card, or place `/psx/boot.p65` for auto-mount.
4. **Optional SD persistence:** Pre-create an empty `128 KiB` file at `/psx/saves/card1.mcd` (or `/psx/card1.mcd`) for Memory Card 1 saves, and a `32 B` file at `/psx/keys.cfg` to keep custom key bindings across reboots (`init-sd` creates `/psx/saves/card1.mcd` only if no legacy `/psx/card1.mcd` exists, plus `/psx/keys.cfg` and `/psx/psxcfg`). `init-sd --dual-card` additionally creates `card1_a.mcd`, `card1_b.mcd` and `card1.meta`: saves then alternate between two copies, so a power loss during a save should not damage the last good one. This mode is not yet tested on hardware, so back up your saves first (an existing `card1.mcd` is copied, but no longer updated). Note when upgrading from `beta.2`: `beta.4` expands the menu to 59 entries, so delete any old 55-byte `/psx/psxcfg` and re-run `python3 tools/p65.py init-sd /path/to/sdcard` to recreate the 59-byte file so saving settings works.
5. **Menu & Controls:** Press `HELP` to mount or swap `.p65` images (`Load CD (.p65)`), toggle `HDMI: Sharp Scaling` / `CRT emulation`, switch BIOS region, or configure mouse port/mode/speed and custom keys under `Input & Mouse`.
   Default keyboard bindings: `Arrows` / `W A S D` = D-Pad, `Z` / `K` = Cross, `X` / `L` = Circle, `C` / `J` = Square, `V` / `I` = Triangle, `Q` / `E` = L1 / R1, `1` / `3` = L2 / R2, `Return` / `Space` = Start, `Right Shift` / `Tab` = Select.

## License & Documentation

Licensed under **GNU GPL v3.0** ([`LICENSE`](LICENSE)). No BIOS or game images are included.
Planned milestones: [`ROADMAP.md`](ROADMAP.md) · Technical verification report: [`results/phase-e/README.md`](results/phase-e/README.md).
