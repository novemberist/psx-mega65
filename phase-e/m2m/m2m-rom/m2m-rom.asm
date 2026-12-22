; ****************************************************************************
; PSX-MEGA65 (Phase E / B1) QNICE Host Firmware Top-Level
;
; Builds into CORE/m2m-rom/m2m-rom.rom and manages:
;   - 512 KiB PSX BIOS SDRAM upload + hardware IEEE-CRC-32 verification
;   - 128 KiB Memory Card 1 load & debounced SD persistence (.mcd / dual A/B)
;   - P65CD v1 TOC streaming, initial prefetch & live CD miss refill
;   - M2M On-Screen Menu callbacks for .p65 load, eject, MC save, region, reset
;
; Hardware target: e2_qnice_bridge (DEV_ID = 0x0110)
; ****************************************************************************

#define RELEASE

#include "../../M2M/rom/main.asm"
#include "../../M2M/rom/shell.asm"

START_FIRMWARE  RBRA    START_SHELL, 1

; Wait 0: default no custom submenu summary
SUBMENU_SUMMARY XOR     R8, R8
                RET

; File filter: allow directories (R9=1) and .P65 images
FILTER_FILES    RBRA    PSX_FILTER_FILES, 1

; Legacy mount hook unused (C_VDNUM = 0)
PREP_LOAD_IMAGE XOR     R8, R8
                XOR     R9, R9
                RET

; Core boot hook: loads BIOS, MC1, optional /psx/boot.p65 and releases reset
PREP_START      RBRA    PSX_PREP_START, 1

; Options menu post-selection hook (groups 8..17)
OSM_SEL_POST    RBRA    PSX_OSM_SEL_POST, 1

OSM_SEL_PRE     INCRB
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

CUSTOM_MSG      XOR     R8, R8
                RET

#define PSX_FW_CODE
#include "psx_firmware.asm"
#undef PSX_FW_CODE

END_OF_ROM      .DW 0

#ifdef RELEASE
                .ORG    0x8000
#endif

#define PSX_FW_VARS
#include "psx_firmware.asm"
#undef PSX_FW_VARS

#include "../../M2M/rom/shell_vars.asm"

MENU_HEAP_SIZE  .EQU 1280

#ifndef RELEASE
HEAP_SIZE       .EQU 6144
HEAP            .BLOCK 1
#else
HEAP_SIZE       .EQU 28416
HEAP            .BLOCK 1
                .ORG    0xFEE0
#endif

STACK_SIZE      .EQU    1536
B_STACK_SIZE    .EQU    768

#include "../../M2M/rom/main_vars.asm"
