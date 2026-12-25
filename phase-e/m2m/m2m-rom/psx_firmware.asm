; ****************************************************************************
; PSX-MEGA65 Host Firmware Implementation (DEV_ID = 0x0110)
; Included twice by m2m-rom.asm: PSX_FW_CODE (ROM) and PSX_FW_VARS (RAM).
; ****************************************************************************

#ifdef PSX_FW_CODE

; ----------------------------------------------------------------------------
; Hardware Register Map (e2_qnice_bridge, DEV_ID = 0x0110)
; ----------------------------------------------------------------------------
PSX$DEV_ID      .EQU    0x0110
PSX$WIN_CTRL    .EQU    0x0000
PSX$WIN_CD      .EQU    0x0001
PSX$WIN_MC      .EQU    0x0002
PSX$WIN_VID     .EQU    0x0003

PSX$MAGIC       .EQU    0x7000
PSX$VERSION     .EQU    0x7001
PSX$CTRL        .EQU    0x7002
PSX$STAT        .EQU    0x7003
PSX$REF_GAP     .EQU    0x7004
PSX$VID_FCNT    .EQU    0x7000

PSX$AUD_UR_LO   .EQU    0x7006
PSX$LDR_ALO     .EQU    0x7010
PSX$LDR_AHI     .EQU    0x7011
PSX$LDR_D0      .EQU    0x7012
PSX$LDR_D1      .EQU    0x7013
PSX$LDR_D2      .EQU    0x7014
PSX$LDR_D3      .EQU    0x7015
PSX$LDR_CMD     .EQU    0x7016
PSX$LDR_WCRC_LO .EQU    0x7017
PSX$LDR_WCRC_HI .EQU    0x7018
PSX$LDR_RCRC_LO .EQU    0x7019
PSX$LDR_RCRC_HI .EQU    0x701A

PSX$CD_TOC_ADDR .EQU    0x7020
PSX$CD_TOC_LO   .EQU    0x7021
PSX$CD_TOC_HI   .EQU    0x7022
PSX$CD_SLOT_SEL .EQU    0x7023
PSX$CD_LBA_LO   .EQU    0x7024
PSX$CD_LBA_HI   .EQU    0x7025
PSX$CD_MISS_LO  .EQU    0x7026
PSX$CD_MISS_HI  .EQU    0x7027
PSX$CD_LAST_LO  .EQU    0x7028
PSX$CD_LAST_HI  .EQU    0x7029
PSX$CD_LAST_SL  .EQU    0x702A
PSX$CD_CONSUME  .EQU    0x702B
PSX$CD_MISSCNT  .EQU    0x702C

PSX$MC_CMD      .EQU    0x7030
PSX$MC_STAT     .EQU    0x7031
PSX$MC_GEN_LO   .EQU    0x7032
PSX$MC_GEN_HI   .EQU    0x7033
PSX$MC_CCRC_LO  .EQU    0x7034
PSX$MC_CCRC_HI  .EQU    0x7035
PSX$MC_ECRC_LO  .EQU    0x7036
PSX$MC_ECRC_HI  .EQU    0x7037
PSX$MC_WCNT_LO  .EQU    0x7038
PSX$MC_WCNT_HI  .EQU    0x7039

PSX$KEY_SCAN    .EQU    0x7040
PSX$KEY_IDX     .EQU    0x7041
PSX$KEY_CFG     .EQU    0x7042
PSX$MOUSE_CFG   .EQU    0x7043
PSX$MOUSE_POT   .EQU    0x7044
PSX$MOUSE_DBG   .EQU    0x7045

PSX$SD_ID_INT   .EQU    0x0300          ; M2M$CSR: SD_ACTIVE | SD_DET_INT (internal slot active)
PSX$SD_ID_EXT   .EQU    0x0500          ; M2M$CSR: SD_ACTIVE | SD_DET_EXT (external slot active)
PSX$SD_MUX_BITS .EQU    0x00C0          ; M2M$CSR: SD_MODE | SD_FORCE
PSX$SD_BAD_BITS .EQU    0xC000          ; IO$SD_CSR: SD$BIT_BUSY | SD$BIT_ERROR
PSX$SD_MAX_FAIL .EQU    3               ; failed controller resets before the mount is given up
PSX$MC_NOFILE   .EQU    0xE201          ; PSX_OPEN_MC: file absent or not 128 KiB (no I/O error)
PSX$MC_COOKIE   .EQU    0xA5C3

; Control bit masks (PSX$CTRL)
PSX$CTRL_INIT   .EQU    0x0784          ; boot default: reset_hold=1, EU BIOS, cd_reg=3, pad1=1
PSX$CTRL_LDR    .EQU    0x0002
PSX$CTRL_RST    .EQU    0x0004
PSX$CTRL_HASCD  .EQU    0x0008
PSX$CTRL_LID    .EQU    0x0010
PSX$CTRL_MC_MNT .EQU    0x0800
PSX$CTRL_MC_AVL .EQU    0x1000
PSX$CTRL_RPULSE .EQU    0x2000
PSX$CTRL_UN_LDR .EQU    0xFFFD
PSX$CTRL_UN_RST .EQU    0xFFFB
PSX$CTRL_UN_HASCD .EQU    0xFFF7
PSX$CTRL_UN_LID .EQU    0xFFEF

; Status bit masks (PSX$STAT)
PSX$STAT_CINIT  .EQU    0x0001
PSX$STAT_BIDLE  .EQU    0x0002
PSX$STAT_VDRAIN .EQU    0x0004
PSX$STAT_CDCBUS .EQU    0x0040
PSX$STAT_CDTBUS .EQU    0x0080
PSX$STAT_CDMISS .EQU    0x0100
PSX$STAT_CDRBUS .EQU    0x0200
PSX$STAT_LOCKED .EQU    0x8000

; Constants
PSX$CD_WORDS    .EQU    1176
PSX$CD_BYT_SEC  .EQU    2352
PSX$CD_HDR_LEN  .EQU    4096
PSX$MC_DEBOUNCE .EQU    0x05F6          ; ~2 seconds @ 50 MHz IO$CYC_MID
PSX$EXT_MAX     .EQU    128             ; max cached FAT32 cluster runs for O(1) CD seek
PSX$PF_AHEAD    .EQU    24              ; continuous read-ahead window (sectors)
PSX$SLOW_TICKS  .EQU    38              ; ~50 ms @ 1.31 ms/tick IO$CYC_MID

; Select Win0 of DEV_ID=0x0110 cleanly
PSX_SEL_WIN0    INCRB
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    PSX$DEV_ID, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    PSX$WIN_CTRL, @R0
                DECRB
                RET

; Write PSX_CTRL_SHADOW to hardware register
PSX_WRITE_CTRL  INCRB
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    PSX$CTRL, R1
                MOVE    @R0, @R1
                DECRB
                RET

; Invalidate QNICE FAT32 software cache owner so CONFIG_DEVH vs HANDLE_DEV never alias (H01)
PSX_INVAL_SDBUF INCRB
                MOVE    PSX_SD_MOUNTED, R0
                CMP     0, @R0
                RBRA    _PSX_ISB_DONE, Z
                MOVE    HANDLE_DEV, R0          ; HANDLE_DEV is the device struct base (0x81A7), not a pointer
                ADD     FAT32$DEV_BUFFERED_FDH, R0
                MOVE    0, @R0
                RSUB    PSX_SD_RECOVER, 1
_PSX_ISB_DONE   MOVE    PSX_CD_POS_VALID, R0
                MOVE    0, @R0
                MOVE    PSX_CD_SD_VALID, R0
                MOVE    0, @R0
                DECRB
                RET

; Active slot number plus card-detect of that slot only: the other slot may change at any time.
; Output: R8 = masked M2M$CSR bits.
PSX_SD_IDENT    INCRB
                MOVE    M2M$CSR, R0
                MOVE    @R0, R8
                MOVE    PSX$SD_ID_INT, R1
                MOVE    R8, R2
                AND     M2M$CSR_SD_ACTIVE, R2
                RBRA    _PSX_SI_MASK, Z
                MOVE    PSX$SD_ID_EXT, R1
_PSX_SI_MASK    AND     R1, R8
                DECRB
                RET

; A failed block command leaves the SD controller in a sticky error state and a timed-out one leaves it
; busy; every later access then fails until the controller is reset. Preserves R8.
PSX_SD_RECOVER  INCRB
                MOVE    IO$SD_CSR, R0
                MOVE    @R0, R1
                AND     PSX$SD_BAD_BITS, R1
                RBRA    _PSX_SR_RET, Z
                MOVE    R8, R2
                RSUB    SD$RESET, 1
                MOVE    PSX_SD_FAILS, R0
                MOVE    R8, R8
                RBRA    _PSX_SR_BAD, !Z
                MOVE    0, @R0
                RBRA    _PSX_SR_END, 1
_PSX_SR_BAD     ADD     1, @R0
_PSX_SR_END     MOVE    R2, R8
_PSX_SR_RET     DECRB
                RET

; Check whether HANDLE_DEV is still mounted and on the same SD card/slot state (C01).
; Output: R8 = 0 OK, 1 changed/unmounted.
PSX_CHECK_SD    INCRB
                MOVE    SD_CHANGED, R0
                CMP     0, @R0
                RBRA    _PSX_CSD_BAD, !Z
                MOVE    PSX_SD_MOUNTED, R0
                CMP     0, @R0
                RBRA    _PSX_CSD_BAD, Z
                MOVE    HANDLE_DEV, R0
                CMP     0, @R0
                RBRA    _PSX_CSD_BAD, Z
                RSUB    PSX_SD_IDENT, 1
                MOVE    PSX_SD_ID, R1
                CMP     @R1, R8
                RBRA    _PSX_CSD_BAD, !Z
                XOR     R8, R8
                RBRA    _PSX_CSD_RET, 1
_PSX_CSD_BAD    MOVE    1, R8
_PSX_CSD_RET    DECRB
                RET

; Invalidate all PSX SD mounts & media handles after SD removal / card swap (preserves HANDLE_DEV[0]!)
PSX_INVALIDATE_SD INCRB
                RSUB    PSX_INVAL_SDBUF, 1
                MOVE    PSX_CD_OPEN, R0         ; PSX_CD_OPEN..PSX_SD_MOUNTED
_PSX_INV_CLR    MOVE    0, @R0++
                CMP     PSX_CD_POS_VALID, R0
                RBRA    _PSX_INV_CLR, !Z
                MOVE    PSX_MC_TAG, R0          ; BRAM no longer belongs to a known card
                MOVE    0, @R0
                MOVE    CONFIG_FILE, R0         ; invalidate M2M settings handle on SD hot-swap (H1)
                MOVE    0, @R0
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    PSX$CTRL_HASCD, R1
                OR      PSX$CTRL_MC_MNT, R1
                OR      PSX$CTRL_MC_AVL, R1
                NOT     R1, R1
                AND     R1, @R0
                OR      PSX$CTRL_LID, @R0
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    PSX$DEV_ID, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    PSX$WIN_CTRL, @R1
                MOVE    PSX$CTRL, R2
                MOVE    @R0, @R2
                DECRB
                RET

; Remount active SD card & reset file-browser state after hot-swap (H02).
; Output: R8 = 0 OK, 1 failed.
PSX_REMOUNT_SD  INCRB
                MOVE    R9, @--SP
                RSUB    PSX_INVALIDATE_SD, 1
                RSUB    FB_RE_INIT, 1
                MOVE    SD_CHANGED, R0
                MOVE    0, @R0
                MOVE    HANDLE_DEV, R8
                MOVE    1, R9
                SYSCALL(f32_mnt_sd, 1)
                MOVE    R9, R9
                RBRA    _PSX_RMS_FAIL, !Z
                RSUB    PSX_SD_IDENT, 1
                MOVE    PSX_SD_ID, R1
                MOVE    R8, @R1
                MOVE    PSX_SD_FAILS, R0
                MOVE    0, @R0
                MOVE    PSX_SD_MOUNTED, R0
                MOVE    1, @R0
                RSUB    PSX_INIT_MC, 1          ; re-insert Memory Card 1 from this SD card
                XOR     R8, R8
                RBRA    _PSX_RMS_RET, 1
_PSX_RMS_FAIL   MOVE    M2M$CSR, R0             ; do not stay locked to an empty slot (F1/F3)
                AND     M2M$CSR_UN_SD_MODE, @R0
                MOVE    1, R8
_PSX_RMS_RET    MOVE    @SP++, R9
                DECRB
                RET

; Clear a singlesel/momentary OSD action item in both OPTM menu & M2M$CFM_DATA.
; Input: R8 = OPTM_GROUPS index
PSX_CLR_ACTION  INCRB
                MOVE    R9, @--SP
                MOVE    R8, R0
                XOR     R9, R9
                RSUB    OPTM_SET, 1
                MOVE    R0, R8
                XOR     R9, R9
                RSUB    M2M$SET_SETTING, 1
                MOVE    @SP++, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; Fast sector-buffered 16-bit word read from FAT32 handle in R8.
; Input:  R8 = FDH
; Output: R8 = unchanged, R9 = 16-bit word (LE), R10 = 0 ok or err
; Preserves R11, R12.
; ----------------------------------------------------------------------------
PSX_F32_RD_W    INCRB
                ; Ensure buffer owner == R8 and index <= 510 and remaining >= 2 bytes
                MOVE    R8, R0
                ADD     FAT32$FDH_DEVICE, R0
                MOVE    @R0, R0                 ; dev handle
                ADD     FAT32$DEV_BUFFERED_FDH, R0
                CMP     @R0, R8
                RBRA    _PSX_FRW_SLOW, !Z

                MOVE    R8, R1
                ADD     FAT32$FDH_INDEX, R1
                MOVE    @R1, R2                 ; R2 = FDH_INDEX
                CMP     R2, 510                 ; R2 > 510? (N=1 iff src > dst)
                RBRA    _PSX_FRW_SLOW, N

                ; Check remaining bytes (size - access >= 2)
                MOVE    R8, R3
                ADD     FAT32$FDH_SIZE_LO, R3
                MOVE    @R3, R4
                MOVE    R8, R3
                ADD     FAT32$FDH_SIZE_HI, R3
                MOVE    @R3, R5
                MOVE    R8, R3
                ADD     FAT32$FDH_ACCESS_LO, R3
                MOVE    @R3, R6
                MOVE    R8, R3
                ADD     FAT32$FDH_ACCESS_HI, R3
                MOVE    @R3, R7
                SUB     R6, R4
                SUBC    R7, R5
                RBRA    _PSX_FRW_SLOW, C        ; access > size
                MOVE    R5, R5
                RBRA    _PSX_FRW_FAST, !Z       ; >= 65536 left
                CMP     2, R4
                RBRA    _PSX_FRW_SLOW, N        ; < 2 bytes left

_PSX_FRW_FAST   MOVE    IO$SD_DATA_POS, R0
                MOVE    IO$SD_DATA, R3
                MOVE    R2, @R0
                MOVE    @R3, R4                 ; lo byte
                ADD     1, R2
                MOVE    R2, @R0
                MOVE    @R3, R5                 ; hi byte
                ADD     1, R2
                MOVE    R2, @R1                 ; update FDH_INDEX += 2
                AND     0x00FF, R4
                AND     0x00FF, R5
                SWAP    R5, R5
                OR      R4, R5
                MOVE    R5, R9                  ; return word in R9
                ; Update FDH_ACCESS += 2
                MOVE    R8, R3
                ADD     FAT32$FDH_ACCESS_LO, R3
                MOVE    R8, R4
                ADD     FAT32$FDH_ACCESS_HI, R4
                ADD     2, @R3
                ADDC    0, @R4
                XOR     R10, R10
                RBRA    _PSX_FRW_RET, 1

_PSX_FRW_SLOW   SYSCALL(f32_fread, 1)
                MOVE    R10, R10
                RBRA    _PSX_FRW_RET, !Z
                MOVE    R9, R4
                AND     0x00FF, R4
                SYSCALL(f32_fread, 1)
                MOVE    R10, R10
                RBRA    _PSX_FRW_RET, !Z
                AND     0x00FF, R9
                SWAP    R9, R9
                OR      R4, R9

_PSX_FRW_RET    DECRB
                RET

; ----------------------------------------------------------------------------
; Fast sector-buffered 16-bit word write to FAT32 handle in R8.
; Input:  R8 = FDH, R9 = 16-bit word (LE)
; Output: R8 = unchanged, R10 = 0 ok or err
; Preserves R11, R12.
; ----------------------------------------------------------------------------
PSX_F32_WR_W    INCRB
                MOVE    R9, R7                  ; save word in R7
                MOVE    R8, R0
                ADD     FAT32$FDH_DEVICE, R0
                MOVE    @R0, R0
                ADD     FAT32$DEV_BUFFERED_FDH, R0
                CMP     @R0, R8
                RBRA    _PSX_FWW_SLOW, !Z

                MOVE    R8, R0
                ADD     FAT32$FDH_FLAGS, R0
                MOVE    @R0, R0
                AND     FAT32$FDHF_DIRTY, R0
                RBRA    _PSX_FWW_SLOW, Z

                MOVE    R8, R1
                ADD     FAT32$FDH_INDEX, R1
                MOVE    @R1, R2
                CMP     R2, 510                 ; R2 > 510?
                RBRA    _PSX_FWW_SLOW, N

                MOVE    R8, R3
                ADD     FAT32$FDH_SIZE_LO, R3
                MOVE    @R3, R4
                MOVE    R8, R3
                ADD     FAT32$FDH_SIZE_HI, R3
                MOVE    @R3, R5
                MOVE    R8, R3
                ADD     FAT32$FDH_ACCESS_LO, R3
                MOVE    @R3, R6
                MOVE    R8, R3
                ADD     FAT32$FDH_ACCESS_HI, R3
                MOVE    @R3, R3
                SUB     R6, R4
                SUBC    R3, R5
                RBRA    _PSX_FWW_SLOW, C
                MOVE    R5, R5
                RBRA    _PSX_FWW_FAST, !Z
                CMP     2, R4
                RBRA    _PSX_FWW_SLOW, N

_PSX_FWW_FAST   MOVE    IO$SD_DATA_POS, R0
                MOVE    IO$SD_DATA, R3
                MOVE    R2, @R0
                MOVE    R7, R4
                AND     0x00FF, R4
                MOVE    R4, @R3
                ADD     1, R2
                MOVE    R2, @R0
                MOVE    R7, R5
                SWAP    R5, R5
                AND     0x00FF, R5
                MOVE    R5, @R3
                ADD     1, R2
                MOVE    R2, @R1                 ; FDH_INDEX += 2
                MOVE    R8, R3
                ADD     FAT32$FDH_ACCESS_LO, R3
                MOVE    R8, R4
                ADD     FAT32$FDH_ACCESS_HI, R4
                ADD     2, @R3
                ADDC    0, @R4
                XOR     R10, R10
                RBRA    _PSX_FWW_RET, 1

_PSX_FWW_SLOW   MOVE    R9, @--SP
                MOVE    R7, R9
                AND     0x00FF, R9
                SYSCALL(f32_fwrite, 1)
                MOVE    R9, R10                 ; f32_fwrite returns status in R9
                MOVE    R10, R10
                RBRA    _PSX_FWW_SLW_ER, !Z
                MOVE    R7, R9
                SWAP    R9, R9
                AND     0x00FF, R9
                SYSCALL(f32_fwrite, 1)
                MOVE    R9, R10
_PSX_FWW_SLW_ER MOVE    @SP++, R9

_PSX_FWW_RET    DECRB
                RET

; ----------------------------------------------------------------------------
; Sector-burst 16-bit word read from FAT32 handle in R8.
; Input:  R8 = FDH, R9 = dst ptr (sequential write @dst++), R10 = word count
; Output: R8 = unchanged, R10 = 0 ok or err
; Preserves R11, R12.
; ----------------------------------------------------------------------------
PSX_F32_RD_BLK  INCRB
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    R9, R11                 ; R11 = dst ptr
                MOVE    R10, R12                ; R12 = remaining word count

_PSX_RB_TOP     MOVE    R12, R12
                RBRA    _PSX_RB_OK, Z

                ; Abort read cleanly if SD card changed or unmounted mid-stream (C01)
                MOVE    R8, @--SP
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R0
                MOVE    @SP++, R8
                MOVE    R0, R0
                RBRA    _PSX_RB_SDERR, !Z

                ; Check buffer ownership, even index <= 510, and remaining >= 2 bytes
                MOVE    R8, R0
                ADD     FAT32$FDH_DEVICE, R0
                MOVE    @R0, R0
                ADD     FAT32$DEV_BUFFERED_FDH, R0
                CMP     @R0, R8
                RBRA    _PSX_RB_SLOW, !Z

                MOVE    R8, R1
                ADD     FAT32$FDH_INDEX, R1
                MOVE    @R1, R2                 ; R2 = start index
                MOVE    R2, R0
                AND     1, R0
                RBRA    _PSX_RB_SLOW, !Z
                CMP     R2, 510                 ; R2 > 510?
                RBRA    _PSX_RB_SLOW, N

                MOVE    512, R3
                SUB     R2, R3                  ; R3 = sec_bytes (even, 2..512)

                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_LO, R0
                MOVE    @R0, R4
                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_HI, R0
                MOVE    @R0, R5
                MOVE    R8, R0
                ADD     FAT32$FDH_ACCESS_LO, R0
                MOVE    @R0, R6
                MOVE    R8, R0
                ADD     FAT32$FDH_ACCESS_HI, R0
                MOVE    @R0, R7
                SUB     R6, R4
                SUBC    R7, R5
                RBRA    _PSX_RB_SLOW, C
                MOVE    R5, R5
                RBRA    _PSX_RB_GOTB, !Z
                CMP     R3, R4                  ; sec_bytes > rem_lo?
                RBRA    _PSX_RB_GOTB, !N
                MOVE    R4, R3
                AND     0xFFFE, R3
                RBRA    _PSX_RB_SLOW, Z

_PSX_RB_GOTB    MOVE    R3, R4
                AND     0xFFFB, SR              ; clear Carry before SHR
                SHR     1, R4                   ; R4 = words available in sector
                CMP     R4, R12                 ; avail > remaining?
                RBRA    _PSX_RB_DOCNT, !N
                MOVE    R12, R4

_PSX_RB_DOCNT   MOVE    R4, R3
                ADD     R4, R3                  ; R3 = bytes in burst
                ADD     R3, @R1                 ; FDH_INDEX += R3
                MOVE    R8, R0
                ADD     FAT32$FDH_ACCESS_LO, R0
                MOVE    R8, R5
                ADD     FAT32$FDH_ACCESS_HI, R5
                ADD     R3, @R0
                ADDC    0, @R5
                SUB     R4, R12                 ; remaining word_cnt -= R4

                MOVE    IO$SD_DATA_POS, R0
                MOVE    IO$SD_DATA, R1
_PSX_RB_LP      MOVE    R2, @R0
                MOVE    @R1, R5
                ADD     1, R2
                MOVE    R2, @R0
                MOVE    @R1, R6
                ADD     1, R2
                SWAP    R6, R6
                OR      R5, R6
                MOVE    R6, @R11++
                SUB     1, R4
                RBRA    _PSX_RB_LP, !Z
                RBRA    _PSX_RB_TOP, 1

_PSX_RB_SLOW    MOVE    R11, @--SP
                MOVE    R12, @--SP
                RSUB    PSX_F32_RD_W, 1
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    R10, R10
                RBRA    _PSX_RB_RET, !Z
                MOVE    R9, @R11++
                SUB     1, R12
                RBRA    _PSX_RB_TOP, 1

_PSX_RB_OK      XOR     R10, R10
                RBRA    _PSX_RB_RET, 1
_PSX_RB_SDERR   MOVE    0xEE01, R10
_PSX_RB_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                DECRB
                RET

; ----------------------------------------------------------------------------
; Sector-burst 16-bit word write to FAT32 handle in R8.
; Input:  R8 = FDH, R9 = src ptr (sequential read @src++), R10 = word count
; Output: R8 = unchanged, R10 = 0 ok or err
; Preserves R11, R12.
; ----------------------------------------------------------------------------
PSX_F32_WR_BLK  INCRB
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    R9, R11                 ; R11 = src ptr
                MOVE    R10, R12                ; R12 = remaining word count

_PSX_WB_TOP     MOVE    R12, R12
                RBRA    _PSX_WB_OK, Z

                ; Hard guard before every sector write so swapped card cannot be overwritten (C01)
                MOVE    R8, @--SP
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R0
                MOVE    @SP++, R8
                MOVE    R0, R0
                RBRA    _PSX_WB_SDERR, !Z

                ; Check buffer ownership, dirty flag, even index <= 510, remaining >= 2
                MOVE    R8, R0
                ADD     FAT32$FDH_DEVICE, R0
                MOVE    @R0, R0
                ADD     FAT32$DEV_BUFFERED_FDH, R0
                CMP     @R0, R8
                RBRA    _PSX_WB_SLOW, !Z

                MOVE    R8, R0
                ADD     FAT32$FDH_FLAGS, R0
                MOVE    @R0, R0
                AND     FAT32$FDHF_DIRTY, R0
                RBRA    _PSX_WB_SLOW, Z

                MOVE    R8, R1
                ADD     FAT32$FDH_INDEX, R1
                MOVE    @R1, R2                 ; R2 = start index
                MOVE    R2, R0
                AND     1, R0
                RBRA    _PSX_WB_SLOW, !Z
                CMP     R2, 510                 ; R2 > 510?
                RBRA    _PSX_WB_SLOW, N

                MOVE    512, R3
                SUB     R2, R3

                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_LO, R0
                MOVE    @R0, R4
                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_HI, R0
                MOVE    @R0, R5
                MOVE    R8, R0
                ADD     FAT32$FDH_ACCESS_LO, R0
                MOVE    @R0, R6
                MOVE    R8, R0
                ADD     FAT32$FDH_ACCESS_HI, R0
                MOVE    @R0, R7
                SUB     R6, R4
                SUBC    R7, R5
                RBRA    _PSX_WB_SLOW, C
                MOVE    R5, R5
                RBRA    _PSX_WB_GOTB, !Z
                CMP     R3, R4
                RBRA    _PSX_WB_GOTB, !N
                MOVE    R4, R3
                AND     0xFFFE, R3
                RBRA    _PSX_WB_SLOW, Z

_PSX_WB_GOTB    MOVE    R3, R4
                AND     0xFFFB, SR              ; clear Carry before SHR
                SHR     1, R4
                CMP     R4, R12
                RBRA    _PSX_WB_DOCNT, !N
                MOVE    R12, R4

_PSX_WB_DOCNT   MOVE    R4, R3
                ADD     R4, R3
                ADD     R3, @R1                 ; FDH_INDEX += R3
                MOVE    R8, R0
                ADD     FAT32$FDH_ACCESS_LO, R0
                MOVE    R8, R5
                ADD     FAT32$FDH_ACCESS_HI, R5
                ADD     R3, @R0
                ADDC    0, @R5
                SUB     R4, R12

                MOVE    IO$SD_DATA_POS, R0
                MOVE    IO$SD_DATA, R1
_PSX_WB_LP      MOVE    @R11++, R5
                MOVE    R2, @R0
                MOVE    R5, R6
                AND     0x00FF, R6
                MOVE    R6, @R1
                ADD     1, R2
                MOVE    R2, @R0
                SWAP    R5, R6
                AND     0x00FF, R6
                MOVE    R6, @R1
                ADD     1, R2
                SUB     1, R4
                RBRA    _PSX_WB_LP, !Z
                RBRA    _PSX_WB_TOP, 1

_PSX_WB_SLOW    MOVE    @R11++, R9
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                RSUB    PSX_F32_WR_W, 1
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    R10, R10
                RBRA    _PSX_WB_RET, !Z
                SUB     1, R12
                RBRA    _PSX_WB_TOP, 1

_PSX_WB_OK      XOR     R10, R10
                RBRA    _PSX_WB_RET, 1
_PSX_WB_SDERR   MOVE    0xEE01, R10
_PSX_WB_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                DECRB
                RET

; ----------------------------------------------------------------------------
; Wait while PSX_STAT has mask in R8 != 0 (bounded timeout).
; Output: R8 = 0 cleared, 1 timeout.
PSX_WAIT_CDC    MOVE    PSX$STAT_CDCBUS, R8     ; ring commit accepted
                RBRA    PSX_WAIT_ST_CLR, 1
PSX_WAIT_TOC    MOVE    PSX$STAT_CDTBUS, R8     ; TOC word accepted
PSX_WAIT_ST_CLR INCRB
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$STAT, R0
                MOVE    0xFFFF, R2
_PSX_WSC_LP     MOVE    @R0, R1
                AND     R8, R1
                RBRA    _PSX_WSC_OK, Z
                SUB     1, R2
                RBRA    _PSX_WSC_LP, !Z
                MOVE    1, R8
                RBRA    _PSX_WSC_RET, 1
_PSX_WSC_OK     XOR     R8, R8
_PSX_WSC_RET    DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_LOAD_BIOS: Load /psx/bios.bin (or fallback) into active region slot & CRC
; Uses PSX_CTRL_SHADOW[7:6] (JP=0 -> 0x100000, US=1 -> 0x110000, EU=2 -> 0x120000).
; Returns R8 = 0 on OK, else ptr to error str; R9 = error code
; ----------------------------------------------------------------------------
PSX_LOAD_BIOS   INCRB
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                ; Compute active region & SDRAM base QWORD AHI = 0x0010 + region
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    @R0, R0
                AND     0xFFFB, SR              ; clear C before SHR
                SHR     6, R0
                AND     0x0003, R0
                CMP     3, R0
                RBRA    _PSX_LB_RGOK, !Z
                MOVE    2, R0                   ; clamp invalid 3 -> EU (2)
_PSX_LB_RGOK    MOVE    R0, R1
                ADD     0x0010, R1
                MOVE    PSX_BIOS_AHI, R2
                MOVE    R1, @R2

                ; Try candidate paths into PSX_TMP_FDH
                MOVE    PSX_BIOS_TAB, R0
_PSX_LB_TRY     MOVE    @R0++, R10
                MOVE    R10, R10
                RBRA    _PSX_LB_NF, Z
                MOVE    HANDLE_DEV, R8
                MOVE    PSX_TMP_FDH, R9
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    R10, R10
                RBRA    _PSX_LB_TRY, !Z

                ; Verify BIOS size: exact 512 KiB (hi=8, lo=0) or fast-sim 4 KiB (hi=0, lo=0x1000)
                MOVE    PSX_TMP_FDH, R0
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R2                 ; R2 = size_hi
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R3                 ; R3 = size_lo

                CMP     0x0008, R2
                RBRA    _PSX_LB_CHK4K, !Z
                CMP     0x0000, R3
                RBRA    _PSX_LB_SZBAD, !Z
                MOVE    0x0001, R4              ; R4|R5 = 0x10000 = 65536 QWORDs
                MOVE    0x0000, R5
                RBRA    _PSX_LB_SZOK, 1

_PSX_LB_CHK4K   MOVE    M2M$GENERAL, R6
                MOVE    @R6, R6
                AND     1, R6
                RBRA    _PSX_LB_SZBAD, Z
                CMP     0x0000, R2
                RBRA    _PSX_LB_SZBAD, !Z
                CMP     0x1000, R3
                RBRA    _PSX_LB_SZBAD, !Z
                MOVE    0x0000, R4
                MOVE    512, R5                 ; 512 QWORDs (4 KiB fast-sim)

_PSX_LB_SZOK    MOVE    PSX_BIOS_QW_HI, R6
                MOVE    R4, @R6
                MOVE    PSX_BIOS_QW_LO, R6
                MOVE    R5, @R6

                ; Assert loader_active = 1 while keeping core_reset_req = 1
                MOVE    PSX_CTRL_SHADOW, R6
                OR      PSX$CTRL_LDR, @R6
                RSUB    PSX_WRITE_CTRL, 1

                ; Reset hardware CRC and set target QWORD address (0x10/0x11/0x12 << 16)
                MOVE    PSX$LDR_CMD, R6
                MOVE    0x0004, @R6
                MOVE    PSX$LDR_ALO, R6
                MOVE    0x0000, @R6
                MOVE    PSX$LDR_AHI, R6
                MOVE    PSX_BIOS_AHI, R7
                MOVE    @R7, @R6

                ; Upload QWORD loop (count in R4:R5)
                MOVE    R4, R11                 ; hi count
                MOVE    R5, R12                 ; lo count
                MOVE    PSX_TMP_FDH, R8
_PSX_LB_WRLP    MOVE    R11, R11
                RBRA    _PSX_LB_WRDO, !Z
                MOVE    R12, R12
                RBRA    _PSX_LB_WRDN, Z
_PSX_LB_WRDO    RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D0, R6
                MOVE    R9, @R6
                RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D1, R6
                MOVE    R9, @R6
                RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D2, R6
                MOVE    R9, @R6
                RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D3, R6
                MOVE    R9, @R6

                MOVE    PSX$LDR_CMD, R6
                MOVE    0x0003, @R6             ; write + auto-inc
                MOVE    0xFFFF, R0
_PSX_LB_WBUSY   MOVE    @R6, R7
                AND     0x0001, R7
                RBRA    _PSX_LB_WNEXT, Z
                SUB     1, R0
                RBRA    _PSX_LB_WBUSY, !Z
                MOVE    0xE104, R10
                RBRA    _PSX_LB_IOERR, 1

_PSX_LB_WNEXT   SUB     1, R12
                SUBC    0, R11
                RBRA    _PSX_LB_WRLP, 1

                ; Read back uploaded region from active BIOS slot and verify CRC-32
_PSX_LB_WRDN    MOVE    PSX$LDR_WCRC_LO, R6
                MOVE    @R6, R0
                MOVE    PSX$LDR_WCRC_HI, R6
                MOVE    @R6, R1
                MOVE    PSX_WR_CRC_LO, R6
                MOVE    R0, @R6
                MOVE    PSX_WR_CRC_HI, R6
                MOVE    R1, @R6

                MOVE    PSX$LDR_ALO, R6
                MOVE    0x0000, @R6
                MOVE    PSX$LDR_AHI, R6
                MOVE    PSX_BIOS_AHI, R7
                MOVE    @R7, @R6

                MOVE    PSX_BIOS_QW_HI, R6
                MOVE    @R6, R11
                MOVE    PSX_BIOS_QW_LO, R6
                MOVE    @R6, R12
_PSX_LB_RDLP    MOVE    R11, R11
                RBRA    _PSX_LB_RDDO, !Z
                MOVE    R12, R12
                RBRA    _PSX_LB_RDDN, Z
_PSX_LB_RDDO    MOVE    PSX$LDR_CMD, R6
                MOVE    0x0002, @R6             ; read + auto-inc
                MOVE    0xFFFF, R0
_PSX_LB_RBUSY   MOVE    @R6, R7
                AND     0x0001, R7
                RBRA    _PSX_LB_RNEXT, Z
                SUB     1, R0
                RBRA    _PSX_LB_RBUSY, !Z
                MOVE    0xE105, R10
                RBRA    _PSX_LB_IOERR, 1
_PSX_LB_RNEXT   SUB     1, R12
                SUBC    0, R11
                RBRA    _PSX_LB_RDLP, 1

_PSX_LB_RDDN    MOVE    PSX_CTRL_SHADOW, R6
                AND     PSX$CTRL_UN_LDR, @R6
                RSUB    PSX_WRITE_CTRL, 1

                MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)
                RSUB    PSX_INVAL_SDBUF, 1

                ; Compare WR_CRC == RD_CRC
                MOVE    PSX_WR_CRC_LO, R6
                MOVE    PSX$LDR_RCRC_LO, R7
                CMP     @R6, @R7
                RBRA    _PSX_LB_CRCERR, !Z
                MOVE    PSX_WR_CRC_HI, R6
                MOVE    PSX$LDR_RCRC_HI, R7
                CMP     @R6, @R7
                RBRA    _PSX_LB_CRCERR, !Z

                ; Record last successfully verified BIOS region
                MOVE    PSX_BIOS_AHI, R6
                MOVE    @R6, R6
                SUB     0x0010, R6
                MOVE    PSX_BIOS_REG, R7
                MOVE    R6, @R7

                XOR     R8, R8
                XOR     R9, R9
                RBRA    _PSX_LB_RET, 1

_PSX_LB_NF      MOVE    PSX_ERR_NOBIOS, R8
                MOVE    0xE101, R9
                RBRA    _PSX_LB_RET, 1

_PSX_LB_SZBAD   MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)
                MOVE    PSX_ERR_BIOSZ, R8
                MOVE    0xE102, R9
                RBRA    _PSX_LB_RET, 1

_PSX_LB_IOERR   MOVE    PSX_CTRL_SHADOW, R6
                AND     PSX$CTRL_UN_LDR, @R6
                RSUB    PSX_WRITE_CTRL, 1
                MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)
                MOVE    PSX_ERR_BIOSIO, R8
                MOVE    R10, R9
                RBRA    _PSX_LB_RET, 1

_PSX_LB_CRCERR  MOVE    PSX_ERR_BIOSCRC, R8
                MOVE    0xE103, R9

_PSX_LB_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_OPEN_MC_128K: open path in R10 into FDH in R9; verify exact 128 KiB size.
; Output: R10 = 0 on OK (valid 128 KiB), PSX$MC_NOFILE on miss/wrong size, else SD I/O error
; ----------------------------------------------------------------------------
PSX_OPEN_MC     INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R11, @--SP
                MOVE    R9, R0                  ; save FDH in R0
                MOVE    HANDLE_DEV, R8
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    R10, R10
                RBRA    _PSX_OM_SIZE, Z
                CMP     FAT32$ERR_FILENOTFOUND, R10
                RBRA    _PSX_OM_NONE, Z
                CMP     FAT32$ERR_DIRNOTFOUND, R10
                RBRA    _PSX_OM_NONE, Z
                RBRA    _PSX_OM_RET, 1

                ; Size must equal 131072 bytes (0x0002_0000)
_PSX_OM_SIZE    MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                CMP     0x0002, @R1
                RBRA    _PSX_OM_BAD, !Z
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                CMP     0x0000, @R1
                RBRA    _PSX_OM_BAD, !Z
                XOR     R10, R10
                RBRA    _PSX_OM_RET, 1

_PSX_OM_BAD     MOVE    R0, R8
                SYSCALL(f32_fclose, 1)
_PSX_OM_NONE    MOVE    PSX$MC_NOFILE, R10

_PSX_OM_RET     MOVE    @SP++, R11
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_INIT_MC: Detect card1_a/b.mcd + card1.meta (or card1.mcd), preload 128 KiB
;              directly into d3_memcard_store BRAM (safe while core is in reset!),
;              and only then set mc1_mounted & mc1_available.
; ----------------------------------------------------------------------------
PSX_INIT_MC     INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                MOVE    PSX_MC_MODE, R0         ; mode, has_meta, active
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0

                ; Ensure MC_MNT and MC_AVL start cleared until load completes
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    PSX$CTRL_MC_MNT, R1
                OR      PSX$CTRL_MC_AVL, R1
                NOT     R1, R1
                AND     R1, @R0
                RSUB    PSX_WRITE_CTRL, 1

                ; Try dual A/B first (requires valid card1.meta to persist active copy)
                MOVE    PSX_MC_FDH_A, R9
                MOVE    PSX_STR_MC_A, R10
                RSUB    PSX_OPEN_MC, 1
                CMP     PSX$MC_NOFILE, R10
                RBRA    _PSX_IM_TRY1, Z
                MOVE    R10, R10
                RBRA    _PSX_IM_IOERR, !Z       ; unreadable is not absent: never fall back to an older copy
                MOVE    PSX_MC_FDH_B, R9
                MOVE    PSX_STR_MC_B, R10
                RSUB    PSX_OPEN_MC, 1
                MOVE    R10, R10
                RBRA    _PSX_IM_DUALMETA, Z
                CMP     PSX$MC_NOFILE, R10
                RBRA    _PSX_IM_IOERR, !Z
                MOVE    PSX_MC_FDH_A, R8
                SYSCALL(f32_fclose, 1)
                RBRA    _PSX_IM_TRY1, 1

_PSX_IM_DUALMETA MOVE   HANDLE_DEV, R8
                MOVE    PSX_MC_META_FDH, R9
                MOVE    PSX_STR_MC_META, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     FAT32$ERR_FILENOTFOUND, R10
                RBRA    _PSX_IM_NOMETA, Z
                MOVE    R10, R10
                RBRA    _PSX_IM_IOERR, !Z
                MOVE    PSX_MC_META_FDH, R0
                ADD     FAT32$FDH_SIZE_HI, R0
                CMP     0, @R0
                RBRA    _PSX_IM_METAOK, !Z
                MOVE    PSX_MC_META_FDH, R0
                ADD     FAT32$FDH_SIZE_LO, R0
                CMP     @R0, 15                 ; >= 16 bytes? (15 < @R0)
                RBRA    _PSX_IM_METAOK, N
_PSX_IM_BADMETA MOVE    PSX_MC_META_FDH, R8
                SYSCALL(f32_fclose, 1)
_PSX_IM_NOMETA  ; Without valid card1.meta, close B and use A in Single mode so reboots never lose saves
                MOVE    PSX_MC_FDH_B, R8
                SYSCALL(f32_fclose, 1)
                RBRA    _PSX_IM_SING, 1

                ; Unreadable metadata says nothing about which copy is newer: retry, then leave the card out
_PSX_IM_METAOK  MOVE    2, R7
_PSX_IM_METARD  MOVE    PSX_MC_META_FDH, R8
                XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R9, R9
                RBRA    _PSX_IM_METARE, !Z
                MOVE    PSX_MC_META_BUF, R9
                MOVE    8, R10
                RSUB    PSX_F32_RD_BLK, 1
                MOVE    R10, R10
                RBRA    _PSX_IM_METACK, Z
_PSX_IM_METARE  RSUB    PSX_INVAL_SDBUF, 1
                SUB     1, R7
                RBRA    _PSX_IM_METARD, !Z
                RBRA    _PSX_IM_IOERR, 1
_PSX_IM_METACK  MOVE    PSX_MC_META_BUF, R0
                CMP     0x3650, @R0++           ; "P6"
                RBRA    _PSX_IM_BADMETA, !Z
                CMP     0x4D35, @R0++           ; "5M"
                RBRA    _PSX_IM_BADMETA, !Z
                MOVE    @R0++, R1               ; copy 0 (A) or 1 (B)
                CMP     0, @R0++                ; reserved high word must be 0
                RBRA    _PSX_IM_BADMETA, !Z
                MOVE    @R0++, R2               ; gen_lo
                OR      @R0++, R2               ; gen_hi (must be nonzero)
                MOVE    R2, R2
                RBRA    _PSX_IM_BADMETA, Z
                MOVE    R1, R1                   ; only 0 (A) or 1 (B) allowed (H04)
                RBRA    _PSX_IM_DUALSET, Z
                CMP     1, R1
                RBRA    _PSX_IM_ACT1, Z
                RBRA    _PSX_IM_BADMETA, 1
_PSX_IM_ACT1    MOVE    PSX_MC_ACTIVE, R2
                MOVE    1, @R2
_PSX_IM_DUALSET MOVE    PSX_MC_HAS_META, R0
                MOVE    1, @R0
                MOVE    PSX_MC_MODE, R0
                MOVE    2, @R0
                RBRA    _PSX_IM_LOAD, 1

_PSX_IM_TRY1    MOVE    PSX_MC_FDH_A, R9
                MOVE    PSX_STR_MC1, R10
                RSUB    PSX_OPEN_MC, 1
                MOVE    R10, R10
                RBRA    _PSX_IM_SING, Z
                CMP     PSX$MC_NOFILE, R10
                RBRA    _PSX_IM_IOERR, !Z
                MOVE    PSX_MC_FDH_A, R9
                MOVE    PSX_STR_MC2, R10
                RSUB    PSX_OPEN_MC, 1
                MOVE    R10, R10
                RBRA    _PSX_IM_IOERR, !Z
_PSX_IM_SING    MOVE    PSX_MC_MODE, R0
                MOVE    1, @R0

                ; After a reset with unsaved writes the BRAM is newer than the SD card. It is kept if it was
                ; mounted from this very file; PSX_INVALIDATE_SD drops the tag when the SD card goes away.
_PSX_IM_LOAD    MOVE    PSX_MC_FDH_A, R0
                ADD     FAT32$FDH_START_CLUS_LO, R0
                MOVE    @R0, R7
                XOR     PSX$MC_COOKIE, R7
                MOVE    PSX_SD_ID, R0
                XOR     @R0, R7                 ; R7 = tag of this card file
                MOVE    PSX_MC_TAG, R0
                MOVE    @R0, R1
                MOVE    0, @R0
                CMP     R1, R7
                RBRA    _PSX_IM_PICK, !Z
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_STAT, R0
                MOVE    @R0, R1
                AND     0x0004, R1              ; mc1_dirty
                RBRA    _PSX_IM_MOUNT, !Z

_PSX_IM_PICK    MOVE    PSX_MC_FDH_A, R8
                MOVE    PSX_MC_MODE, R0
                CMP     2, @R0
                RBRA    _PSX_IM_SEEK, !Z
                MOVE    PSX_MC_ACTIVE, R0
                CMP     1, @R0
                RBRA    _PSX_IM_SEEK, !Z
                MOVE    PSX_MC_FDH_B, R8

_PSX_IM_SEEK    XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R9, R9
                RBRA    _PSX_IM_IOERR, !Z

                ; Stream 128 sectors x 512 words straight into d3_memcard_store BRAM (direct port)
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_CMD, R1
                XOR     R6, R6                  ; LBA << 9
                MOVE    128, R11
                MOVE    M2M$RAMROM_4KWIN, R2

_PSX_IM_SECLP   MOVE    PSX$WIN_MC, @R2         ; select Window 2
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    512, R10
                RSUB    PSX_F32_RD_BLK, 1
                MOVE    R10, R10
                RBRA    _PSX_IM_IOERR, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    R6, R3
                OR      0x0020, R3              ; direct sector preload bit[5] + lba[15:9]
                MOVE    R3, @R1
                MOVE    0xFFFF, R4
_PSX_IM_WXF     MOVE    @R1, R3
                AND     0x0004, R3              ; mc_xfer_busy
                RBRA    _PSX_IM_NEXT, Z
                SUB     1, R4
                RBRA    _PSX_IM_WXF, !Z
                RBRA    _PSX_IM_IOERR, 1

_PSX_IM_NEXT    ADD     0x0200, R6
                SUB     1, R11
                RBRA    _PSX_IM_SECLP, !Z

                ; Finalize direct preload: sync active_copy & clear dirty_latched
                MOVE    PSX_MC_ACTIVE, R0
                MOVE    @R0, R3
                AND     0x0001, R3
                SWAP    R3, R3                  ; bit 8 = host_direct_copy
                OR      0x0040, R3              ; bit 6 = host_direct_done
                MOVE    R3, @R1

_PSX_IM_MOUNT   MOVE    PSX_MC_TAG, R0
                MOVE    R7, @R0
                RSUB    PSX_INVAL_SDBUF, 1
                MOVE    PSX_CTRL_SHADOW, R0
                OR      PSX$CTRL_MC_MNT, @R0
                OR      PSX$CTRL_MC_AVL, @R0
                RSUB    PSX_WRITE_CTRL, 1
                RBRA    _PSX_IM_DONE, 1

_PSX_IM_IOERR   MOVE    PSX_MC_FDH_A, R8
                SYSCALL(f32_fclose, 1)
                MOVE    PSX_MC_MODE, R0
                CMP     2, @R0
                RBRA    _PSX_IM_IOERR2, !Z
                MOVE    PSX_MC_FDH_B, R8
                SYSCALL(f32_fclose, 1)
_PSX_IM_IOERR2  MOVE    PSX_MC_HAS_META, R0
                CMP     0, @R0
                RBRA    _PSX_IM_IOERR3, Z
                MOVE    PSX_MC_META_FDH, R8
                SYSCALL(f32_fclose, 1)
_PSX_IM_IOERR3  MOVE    PSX_MC_MODE, R0         ; mode, has_meta, active
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0
                RSUB    PSX_INVAL_SDBUF, 1

_PSX_IM_DONE    MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_FLUSH_MC: Export 128 sectors (128 KiB) from d3_memcard_store -> SD file
; ----------------------------------------------------------------------------
PSX_FLUSH_MC    INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP

                MOVE    PSX_CD_SD_VALID, R0
                MOVE    0, @R0

                MOVE    M2M$CSR, R0             ; remember the user's F1/F3 slot selection
                MOVE    @R0, R0
                AND     PSX$SD_MUX_BITS, R0
                MOVE    PSX_SD_MUX, R1
                MOVE    R0, @R1

                MOVE    M2M$GENERAL, R0
                MOVE    @R0, R0
                AND     1, R0
                RBRA    _PSX_FM_NOLOG, !Z
                MOVE    PSX_MSG_MCFL, R8
                SYSCALL(puts, 1)
_PSX_FM_NOLOG
                MOVE    R12, @--SP

                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_FM_SDERR, !Z

                MOVE    PSX_MC_MODE, R0
                CMP     0, @R0
                RBRA    _PSX_FM_DONE, Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_STAT, R1
                MOVE    @R1, R2
                AND     0x0008, R2              ; export left over from a reset: abort it, retry later
                RBRA    _PSX_FM_ABORT, !Z
                MOVE    @R1, R2
                AND     0x0004, R2              ; mc1_dirty?
                RBRA    _PSX_FM_DONE, Z         ; clean card -> return OK immediately!

                ; Capture pre-save generation for commit verification
                MOVE    PSX$MC_GEN_LO, R1
                MOVE    PSX_TMP_GEN, R2
                MOVE    @R1, @R2

                ; Lock sdmux to validated card slot during multi-sector flush (C01)
                MOVE    M2M$CSR, R0
                MOVE    PSX_SD_ID, R1
                MOVE    @R1, R1
                AND     M2M$CSR_SD_ACTIVE, R1
                RBRA    _PSX_FM_FINT, Z
                OR      M2M$CSR_SD_FORCE, @R0
                RBRA    _PSX_FM_FLCK, 1
_PSX_FM_FINT    AND     M2M$CSR_UN_SD_FORCE, @R0
_PSX_FM_FLCK    OR      M2M$CSR_SD_MODE, @R0

                ; Select target FDH (inactive copy in dual A/B mode)
                MOVE    PSX_MC_FDH_A, R8
                MOVE    PSX_MC_MODE, R0
                CMP     2, @R0
                RBRA    _PSX_FM_SEEK, !Z
                MOVE    PSX_MC_ACTIVE, R1
                CMP     0, @R1                  ; active == 0 -> write card1_b
                RBRA    _PSX_FM_SEEK, !Z
                MOVE    PSX_MC_FDH_B, R8

_PSX_FM_SEEK    XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R9, R9
                RBRA    _PSX_FM_DONE_INV, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_CMD, R1
                MOVE    PSX$MC_STAT, R5
                XOR     R6, R6                  ; expected mc1_lba_q << 9
                MOVE    0x0002, @R1             ; mc_save_req

                MOVE    128, R11
                MOVE    M2M$RAMROM_4KWIN, R2

_PSX_FM_SECLP   RSUB    PSX_SEL_WIN0, 1
                MOVE    32, R4                  ; ~640 ms nested timeout waiting for memcard.vhd
_PSX_FM_WWR_O   MOVE    0xFFFF, R0
_PSX_FM_WWR     MOVE    @R5, R3
                AND     0xFE02, R3              ; {mc1_lba_q[6:0], ..., mc1_wr_q}
                MOVE    R6, R7
                OR      0x0002, R7
                CMP     R3, R7
                RBRA    _PSX_FM_GOTWR, Z
                SUB     1, R0
                RBRA    _PSX_FM_WWR, !Z
                SUB     1, R4
                RBRA    _PSX_FM_WWR_O, !Z
                RBRA    _PSX_FM_ABORT, 1

_PSX_FM_GOTWR   MOVE    0x0010, @R1             ; xfer_start (core -> bounce RAM)
                MOVE    0xFFFF, R0
_PSX_FM_WXF     MOVE    @R1, R3
                AND     0x0004, R3              ; mc_xfer_busy
                RBRA    _PSX_FM_WXERR, Z
                SUB     1, R0
                RBRA    _PSX_FM_WXF, !Z
                RBRA    _PSX_FM_ABORT, 1

_PSX_FM_WXERR   MOVE    @R1, R3
                AND     0x0008, R3              ; mc_xfer_err: the core never delivered this sector
                RBRA    _PSX_FM_ABORT, !Z
                MOVE    PSX$WIN_MC, @R2         ; select Window 2
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    512, R10
                RSUB    PSX_F32_WR_BLK, 1
                MOVE    R10, R10
                RBRA    _PSX_FM_ABORT, !Z

                ADD     0x0200, R6
                SUB     1, R11
                RBRA    _PSX_FM_SECLP, !Z

                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_FM_ABORT, !Z
                ; Restore R8 = active target FDH for payload f32_fflush
                MOVE    PSX_MC_FDH_A, R8
                MOVE    PSX_MC_MODE, R0
                CMP     2, @R0
                RBRA    _PSX_FM_PFL, !Z
                MOVE    PSX_MC_ACTIVE, R1
                CMP     0, @R1
                RBRA    _PSX_FM_PFL, !Z
                MOVE    PSX_MC_FDH_B, R8
_PSX_FM_PFL     SYSCALL(f32_fflush, 1)
                MOVE    R9, R9
                RBRA    _PSX_FM_ABORT, !Z

                ; Verify exact 65,536 words exported before touching metadata or committing
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_WCNT_HI, R0
                CMP     1, @R0
                RBRA    _PSX_FM_ABORT, !Z
                MOVE    PSX$MC_WCNT_LO, R0
                CMP     0, @R0
                RBRA    _PSX_FM_ABORT, !Z

                ; Dual-copy transaction safety (H04): persist card1.meta BEFORE mc_save_commit!
                MOVE    PSX_MC_MODE, R0
                CMP     2, @R0
                RBRA    _PSX_FM_DOCOM, !Z
                MOVE    PSX_MC_HAS_META, R1
                CMP     0, @R1
                RBRA    _PSX_FM_DOCOM, Z

                MOVE    PSX_MC_ACTIVE, R0
                MOVE    @R0, R3
                XOR     1, R3                   ; next active copy (do not mutate PSX_MC_ACTIVE yet)
                MOVE    PSX$MC_GEN_LO, R4
                MOVE    @R4, R6
                MOVE    PSX$MC_GEN_HI, R4
                MOVE    @R4, R7
                ADD     1, R6
                ADDC    0, R7

                MOVE    PSX_MC_META_BUF, R2
                MOVE    0x3650, @R2++
                MOVE    0x4D35, @R2++
                MOVE    R3, @R2++
                MOVE    0, @R2++
                MOVE    R6, @R2++
                MOVE    R7, @R2++
                MOVE    PSX$MC_ECRC_LO, R4
                MOVE    @R4, @R2++
                MOVE    PSX$MC_ECRC_HI, R4
                MOVE    @R4, @R2++

                MOVE    PSX_MC_META_FDH, R8
                XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R9, R9
                RBRA    _PSX_FM_ABORT, !Z
                MOVE    PSX_MC_META_FDH, R8
                MOVE    PSX_MC_META_BUF, R9
                MOVE    8, R10
                RSUB    PSX_F32_WR_BLK, 1
                MOVE    R10, R10
                RBRA    _PSX_FM_ABORT, !Z
                MOVE    R8, R4
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_FM_ABORT, !Z
                MOVE    R4, R8
                SYSCALL(f32_fflush, 1)
                MOVE    R9, R9
                RBRA    _PSX_FM_ABORT, !Z

_PSX_FM_DOCOM   RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_FM_ABORT, !Z
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_CMD, R1
                MOVE    PSX$MC_STAT, R5
                MOVE    0x0004, @R1             ; mc_save_commit

                ; Wait until generation increments & saving clears
                MOVE    PSX_TMP_GEN, R2
                MOVE    @R2, R2
                MOVE    0xFFFF, R0
_PSX_FM_WCOM    MOVE    @R5, R3
                AND     0x0008, R3
                RBRA    _PSX_FM_WCNEXT, !Z
                MOVE    PSX$MC_GEN_LO, R3
                CMP     @R3, R2
                RBRA    _PSX_FM_COMMITOK, !Z
_PSX_FM_WCNEXT  SUB     1, R0
                RBRA    _PSX_FM_WCOM, !Z
                RBRA    _PSX_FM_DONE_INV, 1

_PSX_FM_COMMITOK MOVE   PSX_MC_MODE, R0
                CMP     2, @R0
                RBRA    _PSX_FM_DONE_INV, !Z
                MOVE    PSX_MC_ACTIVE, R0
                XOR     1, @R0
                RBRA    _PSX_FM_DONE_INV, 1

_PSX_FM_ABORT   RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_CMD, R1
                MOVE    0x0008, @R1             ; mc_save_abort (skip f32_fflush on aborted write)
                MOVE    PSX$MC_STAT, R5
                MOVE    32, R4
_PSX_FM_WAB_O   MOVE    0xFFFF, R0
_PSX_FM_WAB     MOVE    @R5, R3
                AND     0x0008, R3              ; wait for memcard.vhd + drain finish
                RBRA    _PSX_FM_ABCHK, Z
                SUB     1, R0
                RBRA    _PSX_FM_WAB, !Z
                SUB     1, R4
                RBRA    _PSX_FM_WAB_O, !Z
                ; Forget unwritten data: the SD buffer gets reused, a late flush would write foreign bytes
_PSX_FM_ABCHK   MOVE    PSX_MC_FDH_A, R0
                ADD     FAT32$FDH_FLAGS, R0
                MOVE    3, R1                   ; PSX_MC_FDH_A, PSX_MC_FDH_B, PSX_MC_META_FDH
_PSX_FM_ABFLG   MOVE    0, @R0
                ADD     FAT32$FDH_STRUCT_SIZE, R0
                SUB     1, R1
                RBRA    _PSX_FM_ABFLG, !Z
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_FM_DONE_INV, Z

_PSX_FM_SDERR   RSUB    PSX_INVALIDATE_SD, 1
                RBRA    _PSX_FM_DONE, 1

_PSX_FM_DONE_INV RSUB   PSX_INVAL_SDBUF, 1
_PSX_FM_DONE    MOVE    M2M$CSR, R0             ; unlock sdmux: back to the mode found at entry
                AND     M2M$CSR_UN_SD_MODE, @R0
                AND     M2M$CSR_UN_SD_FORCE, @R0
                MOVE    PSX_SD_MUX, R1
                OR      @R1, @R0
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_CD_BUILD_EXTENTS: Cache FAT32 cluster-run extent table for PSX_CD_FDH.
; Preserves all registers; sets PSX_CD_EXT_CNT (0 triggers safe f32_fseek fallback).
; ----------------------------------------------------------------------------
PSX_CD_BUILD_EXTENTS INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                MOVE    PSX_CD_EXT_CNT, R0
                MOVE    0, @R0

                ; Flush any dirty SD buffer owner and invalidate cache before direct FAT reads
                MOVE    HANDLE_DEV, R0
                ADD     FAT32$DEV_BUFFERED_FDH, R0
                MOVE    @R0, R8
                MOVE    R8, R8
                RBRA    _PSX_BE_BUFCLR, Z
                SYSCALL(f32_fflush, 1)
                MOVE    R9, R9
                RBRA    _PSX_BE_RET, !Z
                MOVE    HANDLE_DEV, R0
                ADD     FAT32$DEV_BUFFERED_FDH, R0
_PSX_BE_BUFCLR  MOVE    0, @R0
                MOVE    PSX_CD_POS_VALID, R0
                MOVE    0, @R0

                ; Verify sectors_per_cluster is power-of-2 in 1..128
                MOVE    HANDLE_DEV, R0
                ADD     FAT32$DEV_SECT_PER_CLUS, R0
                MOVE    @R0, R1                 ; spc
                MOVE    R1, R1
                RBRA    _PSX_BE_RET, Z
                MOVE    R1, R2
                AND     0xFF00, R2
                RBRA    _PSX_BE_RET, !Z
                MOVE    R1, R2
                SUB     1, R2
                MOVE    PSX_CD_SPC_MSK, R0
                MOVE    R2, @R0
                AND     R1, R2
                RBRA    _PSX_BE_RET, !Z

                XOR     R2, R2
_PSX_BE_SHLP    CMP     1, R1
                RBRA    _PSX_BE_SHDN, Z
                AND     0xFFFB, SR
                SHR     1, R1
                ADD     1, R2
                RBRA    _PSX_BE_SHLP, 1
_PSX_BE_SHDN    CMP     R2, 7                   ; sh > 7 => spc > 128
                RBRA    _PSX_BE_RET, N
                MOVE    PSX_CD_SPC_SH, R0
                MOVE    R2, @R0

                ; Load start cluster of PSX_CD_FDH into R7:R6
                MOVE    PSX_CD_FDH, R0
                MOVE    R0, R1
                ADD     FAT32$FDH_START_CLUS_LO, R1
                MOVE    @R1, R6
                MOVE    R0, R1
                ADD     FAT32$FDH_START_CLUS_HI, R1
                MOVE    @R1, R7
                AND     0x0FFF, R7

                MOVE    R7, R7
                RBRA    _PSX_BE_STOK1, !Z
                MOVE    R6, R6
                RBRA    _PSX_BE_RET, Z
                CMP     1, R6
                RBRA    _PSX_BE_RET, Z
_PSX_BE_STOK1   CMP     0x0FFF, R7
                RBRA    _PSX_BE_STOK2, !Z
                MOVE    R6, R0
                AND     0xFFF8, R0
                CMP     0xFFF8, R0
                RBRA    _PSX_BE_RET, Z
                MOVE    0xFFF7, R0
                CMP     R0, R6
                RBRA    _PSX_BE_RET, Z

_PSX_BE_STOK2   MOVE    PSX_CD_EXT_TBL, R0
                MOVE    R0, R1
                MOVE    R6, @R0++
                MOVE    R7, @R0++
                MOVE    1, @R0++
                MOVE    0, @R0++
                MOVE    PSX_CD_EXT_PTR, R2
                MOVE    R1, @R2
                MOVE    1, R5                   ; ext_cnt

                MOVE    PSX_CD_FSEC_LO, R0
                MOVE    0xFFFF, @R0
                MOVE    PSX_CD_FSEC_HI, R0
                MOVE    0xFFFF, @R0

                XOR     R3, R3
                XOR     R4, R4

_PSX_BE_LOOP    ; fat_sec = cur_clus >> 7 (128 FAT32 entries per 512B sector)
                MOVE    R6, R8
                AND     0xFFFB, SR
                SHR     7, R8
                AND     0x01FF, R8
                MOVE    R7, R0
                AND     0xFFFD, SR
                SHL     9, R0
                AND     0xFE00, R0
                OR      R0, R8
                MOVE    R7, R9
                AND     0xFFFB, SR
                SHR     7, R9
                AND     0x01FF, R9

                MOVE    HANDLE_DEV, R1
                ADD     FAT32$DEV_FAT_LO, R1
                ADD     @R1++, R8
                ADDC    @R1, R9

                MOVE    PSX_CD_FSEC_LO, R0
                CMP     @R0, R8
                RBRA    _PSX_BE_RDFAT, !Z
                MOVE    PSX_CD_FSEC_HI, R1
                CMP     @R1, R9
                RBRA    _PSX_BE_FATOK, Z

_PSX_BE_RDFAT   MOVE    PSX_CD_FSEC_LO, R0
                MOVE    R8, @R0
                MOVE    PSX_CD_FSEC_HI, R1
                MOVE    R9, @R1
                MOVE    R8, R10
                MOVE    R9, R11
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_BE_RET, !Z
                MOVE    R10, R8
                MOVE    R11, R9
                MOVE    HANDLE_DEV, R0
                ADD     FAT32$DEV_BLOCK_READ, R0
                ASUB    @R0, 1
                MOVE    R8, R8
                RBRA    _PSX_BE_RET, !Z

_PSX_BE_FATOK   MOVE    R6, R0
                AND     0x007F, R0
                AND     0xFFFD, SR
                SHL     2, R0
                MOVE    IO$SD_DATA_POS, R1
                MOVE    IO$SD_DATA, R2

                MOVE    R0, @R1
                MOVE    @R2, R8
                AND     0x00FF, R8
                ADD     1, R0
                MOVE    R0, @R1
                MOVE    @R2, R9
                AND     0x00FF, R9
                SWAP    R9, R9
                OR      R8, R9                  ; next_lo

                ADD     1, R0
                MOVE    R0, @R1
                MOVE    @R2, R10
                AND     0x00FF, R10
                ADD     1, R0
                MOVE    R0, @R1
                MOVE    @R2, R11
                AND     0x000F, R11
                SWAP    R11, R11
                OR      R10, R11                ; next_hi (28-bit masked)

                CMP     0x0FFF, R11
                RBRA    _PSX_BE_NOTEC, !Z
                MOVE    R9, R0
                AND     0xFFF8, R0
                CMP     0xFFF8, R0
                RBRA    _PSX_BE_EOC, Z
                MOVE    0xFFF7, R0
                CMP     R0, R9
                RBRA    _PSX_BE_RET, Z

_PSX_BE_NOTEC   MOVE    R11, R11
                RBRA    _PSX_BE_CLOK, !Z
                MOVE    R9, R9
                RBRA    _PSX_BE_RET, Z
                CMP     1, R9
                RBRA    _PSX_BE_RET, Z

_PSX_BE_CLOK    MOVE    R6, R0
                MOVE    R7, R1
                ADD     1, R0
                ADDC    0, R1
                CMP     R0, R9
                RBRA    _PSX_BE_NEWEX, !Z
                CMP     R1, R11
                RBRA    _PSX_BE_NEWEX, !Z

                MOVE    PSX_CD_EXT_PTR, R0
                MOVE    @R0, R0
                ADD     2, R0
                MOVE    R0, R1
                ADD     1, R1
                ADD     1, @R0
                ADDC    0, @R1
                RBRA    _PSX_BE_NEXT, 1

_PSX_BE_NEWEX   CMP     PSX$EXT_MAX, R5
                RBRA    _PSX_BE_RET, Z
                ADD     1, R5
                MOVE    PSX_CD_EXT_PTR, R0
                MOVE    @R0, R1
                ADD     4, R1
                MOVE    R1, @R0
                MOVE    R9, @R1++
                MOVE    R11, @R1++
                MOVE    1, @R1++
                MOVE    0, @R1++

_PSX_BE_NEXT    MOVE    R9, R6
                MOVE    R11, R7
                ADD     1, R3
                ADDC    0, R4
                CMP     0x0080, R4              ; guard > 8M clusters
                RBRA    _PSX_BE_RET, Z
                RBRA    _PSX_BE_LOOP, 1

_PSX_BE_EOC     MOVE    PSX_CD_EXT_CNT, R0
                MOVE    R5, @R0
_PSX_BE_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_CD_MAP_FSEC: Map 32-bit file sector offset (512B units) via extent table.
; Input:  R8 = fsec_lo, R9 = fsec_hi
; Output: R8 = sd_lba_lo, R9 = sd_lba_hi, R10 = 0 on OK or nonzero err
; Preserves R11, R12.
; ----------------------------------------------------------------------------
PSX_CD_MAP_FSEC INCRB
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                MOVE    R8, R2
                MOVE    R9, R3
                MOVE    PSX_CD_SPC_MSK, R0
                MOVE    R2, R11
                AND     @R0, R11                ; sec_in_clus

                MOVE    PSX_CD_SPC_SH, R0
                MOVE    @R0, R4
                MOVE    R4, R4
                RBRA    _PSX_MF_EXINI, Z
                MOVE    16, R5
                SUB     R4, R5
                AND     0xFFFB, SR
                SHR     R4, R2
                MOVE    R3, R0
                AND     0xFFFD, SR
                SHL     R5, R0
                OR      R0, R2
                AND     0xFFFB, SR
                SHR     R4, R3                  ; R3:R2 = clus_idx

_PSX_MF_EXINI   MOVE    PSX_CD_EXT_CNT, R0
                MOVE    @R0, R5
                MOVE    R5, R5
                RBRA    _PSX_MF_BADCL, Z
                MOVE    PSX_CD_EXT_TBL, R0

_PSX_MF_EXLP    MOVE    R0, R1
                ADD     2, R1
                MOVE    @R1++, R8
                MOVE    @R1, R9
                MOVE    R2, R10
                MOVE    R3, R1
                SUB     R8, R10
                SUBC    R9, R1
                RBRA    _PSX_MF_EXHIT, C
                MOVE    R10, R2
                MOVE    R1, R3
                ADD     4, R0
                SUB     1, R5
                RBRA    _PSX_MF_EXLP, !Z
_PSX_MF_BADCL   MOVE    FAT32$ERR_ILLEGAL_CLUS, R10
                RBRA    _PSX_MF_RET, 1

_PSX_MF_EXHIT   MOVE    @R0++, R8
                MOVE    @R0, R9
                ADD     R8, R2
                ADDC    R9, R3                  ; R3:R2 = target_clus
                MOVE    R2, R8
                MOVE    R3, R9

                SUB     2, R8
                SUBC    0, R9
                RBRA    _PSX_MF_BADCL, C
                MOVE    R4, R4
                RBRA    _PSX_MF_LBAADD, Z
                MOVE    16, R5
                SUB     R4, R5
                MOVE    R8, R0
                AND     0xFFFB, SR
                SHR     R5, R0
                AND     0xFFFD, SR
                SHL     R4, R8
                AND     0xFFFD, SR
                SHL     R4, R9
                OR      R0, R9

_PSX_MF_LBAADD  MOVE    HANDLE_DEV, R1
                ADD     FAT32$DEV_CLUSTER_LO, R1
                ADD     @R1++, R8
                ADDC    @R1, R9
                ADD     R11, R8
                ADDC    0, R9
                XOR     R10, R10

_PSX_MF_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_CD_STREAM_EXT: Stream PSX$CD_WORDS words directly from extent-mapped SD
;                    blocks into Window 1 (PSX$WIN_CD), with 512B block cache.
; Input:  R8 = pos_lo, R9 = pos_hi
; Output: R10 = 0 on OK, nonzero on error (restores Win0; R8,R9,R11,R12 preserved)
; ----------------------------------------------------------------------------
PSX_CD_STREAM_EXT INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                MOVE    R8, R0                  ; pos_lo
                MOVE    R9, R1                  ; pos_hi

                ; If another FDH owns the SD sector buffer, invalidate block cache & flush if dirty
                MOVE    HANDLE_DEV, R3
                ADD     FAT32$DEV_BUFFERED_FDH, R3
                MOVE    @R3, R4
                MOVE    R4, R4
                RBRA    _PSX_SE_CALC, Z
                MOVE    PSX_CD_SD_VALID, R5
                MOVE    0, @R5
                MOVE    R4, R5
                ADD     FAT32$FDH_FLAGS, R5
                MOVE    @R5, R5
                AND     FAT32$FDHF_DIRTY, R5
                RBRA    _PSX_SE_CALC, Z
                MOVE    R4, R8
                SYSCALL(f32_fflush, 1)
                MOVE    R9, R9
                RBRA    _PSX_SE_CALC, Z
                MOVE    R9, R10
                RBRA    _PSX_SE_RET, 1

_PSX_SE_CALC    MOVE    R0, R2
                AND     0x01FF, R2              ; R2 = byte offset in 512B SD block (even)
                MOVE    R0, R3
                AND     0xFFFB, SR
                SHR     9, R3
                AND     0x007F, R3
                MOVE    R1, R4
                AND     0xFFFD, SR
                SHL     7, R4
                AND     0xFF80, R4
                OR      R4, R3
                MOVE    PSX_CD_FSEC_CUR_L, R5
                MOVE    R3, @R5
                MOVE    R1, R4
                AND     0xFFFB, SR
                SHR     9, R4
                AND     0x007F, R4
                MOVE    PSX_CD_FSEC_CUR_H, R5
                MOVE    R4, @R5

                ; Switch to Window 1 (PSX$WIN_CD) once and stream 1176 words directly
                MOVE    M2M$RAMROM_4KWIN, R5
                MOVE    PSX$WIN_CD, @R5
                MOVE    M2M$RAMROM_DATA, R11
                MOVE    PSX$CD_WORDS, R12

_PSX_SE_LOOP    MOVE    R12, R12
                RBRA    _PSX_SE_OK, Z

                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_SE_MAP, Z
                MOVE    1, R10
                RBRA    _PSX_SE_WIN0ER, 1

_PSX_SE_MAP     MOVE    PSX_CD_FSEC_CUR_L, R5
                MOVE    @R5, R8
                MOVE    PSX_CD_FSEC_CUR_H, R5
                MOVE    @R5, R9
                RSUB    PSX_CD_MAP_FSEC, 1      ; R8/R9 = sd_lba, R10 = err
                MOVE    R10, R10
                RBRA    _PSX_SE_WIN0ER, !Z

                ; Hit check against 512B cached SD block
                MOVE    PSX_CD_SD_VALID, R5
                CMP     0, @R5
                RBRA    _PSX_SE_RD, Z
                MOVE    PSX_CD_SD_LBA_L, R6
                CMP     @R6, R8
                RBRA    _PSX_SE_RD, !Z
                MOVE    PSX_CD_SD_LBA_H, R6
                CMP     @R6, R9
                RBRA    _PSX_SE_COPY, Z

_PSX_SE_RD      MOVE    0, @R5                  ; PSX_CD_SD_VALID = 0
                MOVE    HANDLE_DEV, R6
                ADD     FAT32$DEV_BUFFERED_FDH, R6
                MOVE    0, @R6
                MOVE    R8, R3                  ; save sd_lba_lo
                MOVE    R9, R4                  ; save sd_lba_hi
#ifdef PSX_VERBOSE_CD
                MOVE    IO$CYC_MID, R6
                MOVE    @R6, R6
                MOVE    PSX_CD_SD_T0, R7
                MOVE    R6, @R7
#endif
                MOVE    HANDLE_DEV, R6
                ADD     FAT32$DEV_BLOCK_READ, R6
                ASUB    @R6, 1
                MOVE    R8, R8
                RBRA    _PSX_SE_RDOK, Z
                MOVE    R8, R10
                RBRA    _PSX_SE_WIN0ER, 1

_PSX_SE_RDOK
#ifdef PSX_VERBOSE_CD
                MOVE    IO$CYC_MID, R6
                MOVE    @R6, R6
                MOVE    PSX_CD_SD_T0, R7
                SUB     @R7, R6                 ; R6 = dt_sd (mod 65536)
                MOVE    PSX_CD_SEC_SDMX, R7
                CMP     R6, @R7                 ; N=1 iff R6 > @R7
                RBRA    _PSX_SE_SD1, !N
                MOVE    R6, @R7
_PSX_SE_SD1     MOVE    PSX_CD_SD_MAX, R7
                CMP     R6, @R7
                RBRA    _PSX_SE_SD2, !N
                MOVE    R6, @R7
_PSX_SE_SD2
#endif
                MOVE    PSX_CD_SD_LBA_L, R6
                MOVE    R3, @R6
                MOVE    PSX_CD_SD_LBA_H, R6
                MOVE    R4, @R6
                MOVE    PSX_CD_SD_VALID, R7
                MOVE    1, @R7

_PSX_SE_COPY    MOVE    512, R3
                SUB     R2, R3                  ; avail bytes (>= 2)
                AND     0xFFFB, SR
                SHR     1, R3                   ; avail words (1..256)
                CMP     R3, R12                 ; N=1 iff R3 > R12
                RBRA    _PSX_SE_DO, !N
                MOVE    R12, R3                 ; R3 = burst words

_PSX_SE_DO      SUB     R3, R12
                MOVE    IO$SD_DATA_POS, R0
                MOVE    IO$SD_DATA, R1
_PSX_SE_WLP     MOVE    R2, @R0
                MOVE    @R1, R5
                ADD     1, R2
                MOVE    R2, @R0
                MOVE    @R1, R6
                ADD     1, R2
                SWAP    R6, R6
                OR      R5, R6
                MOVE    R6, @R11++
                SUB     1, R3
                RBRA    _PSX_SE_WLP, !Z

                CMP     512, R2
                RBRA    _PSX_SE_LOOP, !Z
                XOR     R2, R2
                MOVE    PSX_CD_FSEC_CUR_L, R0
                MOVE    PSX_CD_FSEC_CUR_H, R1
                ADD     1, @R0
                ADDC    0, @R1
                RBRA    _PSX_SE_LOOP, 1

_PSX_SE_OK      XOR     R10, R10
_PSX_SE_WIN0ER  RSUB    PSX_SEL_WIN0, 1
_PSX_SE_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_SEL_SLOT: Wait for the previous commit, then select ring slot PSX_CD_SLOT with the current
;               generation. Output: R8 = 0 OK, 1 timeout.
; ----------------------------------------------------------------------------
PSX_SEL_SLOT    INCRB
                RSUB    PSX_WAIT_CDC, 1
                MOVE    R8, R8
                RBRA    _PSX_SL_RET, !Z
                MOVE    PSX_CD_SLOT, R0
                MOVE    @R0, R1
                AND     0x001F, R1
                MOVE    PSX_CD_GEN, R0
                MOVE    @R0, R2
                SWAP    R2, R2
                AND     0x0F00, R2
                OR      R1, R2
                MOVE    PSX$CD_SLOT_SEL, R0
                MOVE    R2, @R0
_PSX_SL_RET     DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_LOAD_SECTOR: Stream 1 sector (2352B = 1176 halfwords) at LBA (R8=lo, R9=hi)
; Returns R8 = 0 on OK, nonzero on IO error. Updates PSX_CD_SLOT modulo 32.
; ----------------------------------------------------------------------------
PSX_LOAD_SECTOR INCRB
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

#ifdef PSX_VERBOSE_CD
                MOVE    IO$CYC_MID, R2
                MOVE    @R2, R2
                MOVE    PSX_CD_SEC_T0, R3
                MOVE    R2, @R3
                MOVE    PSX_CD_SEC_SDMX, R3
                MOVE    0, @R3
#endif

                MOVE    R8, R0                  ; lba_lo
                MOVE    R9, R1                  ; lba_hi

                ; 32-bit offset = 4096 + (lba_hi:lba_lo) * 2352 via IO$EAE
                MOVE    IO$EAE_OPERAND_0, R2
                MOVE    R0, @R2++
                MOVE    PSX$CD_BYT_SEC, @R2
                MOVE    IO$EAE_CSR, R3
                MOVE    EAE$MULU, @R3
_PSX_LS_EAE1    MOVE    @R3, R4
                AND     0x8000, R4
                RBRA    _PSX_LS_EAE1, !Z
                MOVE    IO$EAE_RESULT_LO, R4
                MOVE    @R4++, R5               ; pos_lo
                MOVE    @R4, R6                 ; pos_hi
                ADD     PSX$CD_HDR_LEN, R5
                ADDC    0, R6

                MOVE    R1, R1
                RBRA    _PSX_LS_PATH, Z
                MOVE    IO$EAE_OPERAND_0, R2
                MOVE    R1, @R2++
                MOVE    PSX$CD_BYT_SEC, @R2
                MOVE    EAE$MULU, @R3
_PSX_LS_EAE2    MOVE    @R3, R4
                AND     0x8000, R4
                RBRA    _PSX_LS_EAE2, !Z
                MOVE    IO$EAE_RESULT_LO, R4
                ADD     @R4, R6                 ; hi_16(lba_hi * 2352) folded into pos_hi

_PSX_LS_PATH    MOVE    PSX_CD_EXT_CNT, R2
                CMP     0, @R2
                RBRA    _PSX_LS_SLOWPATH, Z

                ; Direct extent streaming path (bypasses FAT32$READ_FDH & FAT table reads)
                MOVE    PSX_CD_POS_VALID, R2
                MOVE    0, @R2

                RSUB    PSX_SEL_SLOT, 1
                MOVE    R8, R8
                RBRA    _PSX_LS_ERR, !Z

                MOVE    R5, R8
                MOVE    R6, R9
                RSUB    PSX_CD_STREAM_EXT, 1
                MOVE    R10, R10
                RBRA    _PSX_LS_ERR, !Z
                RBRA    _PSX_LS_DOCMT, 1

_PSX_LS_SLOWPATH MOVE   PSX_CD_POS_VALID, R2
                CMP     0, @R2
                RBRA    _PSX_LS_DOSEEK, Z
                MOVE    PSX_CD_FDH, R8
                MOVE    R8, R2
                ADD     FAT32$FDH_ACCESS_LO, R2
                CMP     @R2, R5
                RBRA    _PSX_LS_DOSEEK, !Z
                MOVE    R8, R2
                ADD     FAT32$FDH_ACCESS_HI, R2
                CMP     @R2, R6
                RBRA    _PSX_LS_SEEKOK, Z

_PSX_LS_DOSEEK  MOVE    PSX_CD_POS_VALID, R2
                MOVE    0, @R2
                MOVE    PSX_CD_FDH, R8
                MOVE    R5, R9
                MOVE    R6, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R9, R9
                RBRA    _PSX_LS_ERR, !Z
_PSX_LS_SEEKOK
                ; Wait until cd_commit_busy clears before selecting slot & filling Window 1
                RSUB    PSX_SEL_SLOT, 1
                MOVE    R8, R8
                RBRA    _PSX_LS_ERR, !Z

                ; Stream 1176 words directly into Window 1 (PSX$WIN_CD)
                MOVE    M2M$RAMROM_4KWIN, R2
                MOVE    PSX$WIN_CD, @R2
                MOVE    PSX_CD_FDH, R8
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    PSX$CD_WORDS, R10
                RSUB    PSX_F32_RD_BLK, 1
                MOVE    R10, R10
                RBRA    _PSX_LS_ERR2, !Z

                MOVE    PSX_CD_POS_VALID, R2
                MOVE    1, @R2

_PSX_LS_DOCMT   ; Verify SD stability before committing CD sector to ring (C01)
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_LS_ERR2, !Z

                ; Switch back to Window 0 and commit LBA (R0=lo, R1=hi)
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$CD_LBA_LO, R4
                MOVE    R0, @R4
                MOVE    PSX$CD_LBA_HI, R4
                MOVE    R1, @R4

                ; Wait for commit acceptance & advance rolling slot index (0..31)
                RSUB    PSX_WAIT_CDC, 1
                MOVE    R8, R8
                RBRA    _PSX_LS_ERR, !Z
                MOVE    PSX_CD_SLOT, R2
                ADD     1, @R2
                AND     0x001F, @R2

#ifdef PSX_VERBOSE_CD
                ; Live hardware telemetry (suppressed under simulation M2M$GENERAL[0]=1)
                MOVE    M2M$GENERAL, R2
                MOVE    @R2, R2
                AND     1, R2
                RBRA    _PSX_LS_OKDONE, !Z

                MOVE    IO$CYC_MID, R2
                MOVE    @R2, R2
                MOVE    PSX_CD_SEC_T0, R3
                SUB     @R3, R2                 ; dt in 1.31 ms ticks
                MOVE    PSX_CD_STAT_SUM, R3
                ADD     R2, @R3
                MOVE    PSX_CD_STAT_MAX, R3
                CMP     R2, @R3
                RBRA    _PSX_LS_NOSECX, !N
                MOVE    R2, @R3

_PSX_LS_NOSECX  CMP     PSX$SLOW_TICKS, R2
                RBRA    _PSX_LS_C256, N
                MOVE    PSX_MSG_SLOW, R8
                SYSCALL(puts, 1)
                MOVE    R2, R8
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_SD, R8
                SYSCALL(puts, 1)
                MOVE    PSX_CD_SEC_SDMX, R3
                MOVE    @R3, R8
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_LBA, R8
                SYSCALL(puts, 1)
                MOVE    PSX$CD_LBA_LO, R3
                MOVE    @R3, R8
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_NL, R8
                SYSCALL(puts, 1)

_PSX_LS_C256    MOVE    PSX_CD_STAT_CNT, R3
                ADD     1, @R3
                CMP     256, @R3
                RBRA    _PSX_LS_OKDONE, !Z
                MOVE    0, @R3
                MOVE    PSX_MSG_CD256, R8
                SYSCALL(puts, 1)
                MOVE    PSX_CD_STAT_SUM, R3
                MOVE    @R3, R8
                MOVE    0, @R3
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_MAX, R8
                SYSCALL(puts, 1)
                MOVE    PSX_CD_STAT_MAX, R3
                MOVE    @R3, R8
                MOVE    0, @R3
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_SDMX, R8
                SYSCALL(puts, 1)
                MOVE    PSX_CD_SD_MAX, R3
                MOVE    @R3, R8
                MOVE    0, @R3
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_MISS, R8
                SYSCALL(puts, 1)
                MOVE    PSX$CD_MISSCNT, R3
                MOVE    @R3, R8
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_UR, R8
                SYSCALL(puts, 1)
                MOVE    PSX$AUD_UR_LO, R3
                MOVE    @R3, R8
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_NL, R8
                SYSCALL(puts, 1)
#endif

_PSX_LS_OKDONE  XOR     R8, R8
                RBRA    _PSX_LS_RET, 1

_PSX_LS_ERR2    RSUB    PSX_SEL_WIN0, 1
_PSX_LS_ERR     MOVE    PSX_CD_POS_VALID, R2
                MOVE    0, @R2
                MOVE    1, R8
_PSX_LS_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_COMMIT_ZERO_SEC: Commit an all-zero 2352-byte CD sector for LBA >= leadout
;                      so cd_miss clears cleanly without freezing pauseOnCDSlow.
; Input: R8 = lba_lo, R9 = lba_hi (both preserved)
; ----------------------------------------------------------------------------
PSX_COMMIT_ZERO_SEC INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R8, R0
                MOVE    R9, R1

                RSUB    PSX_SEL_SLOT, 1
                MOVE    R8, R8
                RBRA    _PSX_CZ_RET, !Z

                MOVE    M2M$RAMROM_4KWIN, R2
                MOVE    PSX$WIN_CD, @R2
                MOVE    M2M$RAMROM_DATA, R3
                MOVE    PSX$CD_WORDS, R4
_PSX_CZ_LP      MOVE    0, @R3++
                SUB     1, R4
                RBRA    _PSX_CZ_LP, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$CD_LBA_LO, R4
                MOVE    R0, @R4
                MOVE    PSX$CD_LBA_HI, R4
                MOVE    R1, @R4

                RSUB    PSX_WAIT_CDC, 1
                MOVE    R8, R8
                RBRA    _PSX_CZ_RET, !Z
                MOVE    PSX_CD_SLOT, R2
                ADD     1, @R2
                AND     0x001F, @R2

_PSX_CZ_RET     MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_INVAL_CD_RING: Quiesce cd_top (HASCD=0 on HW + drain replay + ~10 us settle),
;                    bump ring generation (1..15), clear slot/prefetch cursor,
;                    and invalidate all 32 ring slots + pending miss in Win0.
; Note: Leaves HW PSX$CTRL with HASCD=0 so caller's TOC writes run before HASCD=1.
; Output: R8 = 0 on OK, nonzero on cd_commit_busy timeout.
; ----------------------------------------------------------------------------
PSX_INVAL_CD_RING INCRB
                RSUB    PSX_SEL_WIN0, 1
                ; Drop HASCD=0 on HW first (preserving LID and shadow) so cd_top_abort_fix
                ; exits SFETCH_HPSACK and unfreezes ce before ring/TOC updates.
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    @R0, R1
                MOVE    PSX$CTRL_HASCD, R2
                NOT     R2, R2
                AND     R2, R1
                MOVE    PSX$CTRL, R3
                MOVE    R1, @R3

                ; Wait any active replay burst (~35 us) + >10 us settle (>340 clk1x cycles),
                ; then verify CDCBUS idle BEFORE bumping SW generation so timeouts never desync.
                MOVE    PSX$STAT_CDRBUS, R8
                RSUB    PSX_WAIT_ST_CLR, 1
                MOVE    R8, R8
                RBRA    _PSX_IR_RET, !Z
                MOVE    128, R2
_PSX_IR_QW      SUB     1, R2
                RBRA    _PSX_IR_QW, !Z

                RSUB    PSX_WAIT_CDC, 1
                MOVE    R8, R8
                RBRA    _PSX_IR_RET, !Z

                MOVE    PSX_CD_GEN, R0
                ADD     1, @R0
                AND     0x000F, @R0
                CMP     0, @R0
                RBRA    _PSX_IR_GENOK, !Z
                MOVE    1, @R0
_PSX_IR_GENOK   MOVE    PSX_CD_SLOT, R1
                MOVE    0, @R1
                MOVE    PSX_CD_PF_REM, R1
                MOVE    0, @R1

                MOVE    @R0, R2
                SWAP    R2, R2
                AND     0x0F00, R2
                OR      0x1000, R2
                MOVE    PSX$CD_SLOT_SEL, R3
                MOVE    R2, @R3
                MOVE    PSX$CD_LBA_LO, R3
                MOVE    0, @R3
                MOVE    PSX$CD_LBA_HI, R3
                MOVE    0, @R3

                RSUB    PSX_WAIT_CDC, 1
_PSX_IR_RET     DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_OPEN_CD: Validate candidate .p65 header/size into PSX_TMP_FDH first, then
;              replace previous disc cleanly, invalidate CD ring, stream 400 TOC
;              words, and preload LBA 150..165.
; Output: R8 = 0 on OK, nonzero on open/header failure (old disc kept if header bad).
; ----------------------------------------------------------------------------
PSX_OPEN_CD     INCRB
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                MOVE    HANDLE_DEV, R8
                MOVE    PSX_TMP_FDH, R9
                XOR     R11, R11                ; separator "/"
                SYSCALL(f32_fopen, 1)
                MOVE    R10, R10
                RBRA    _PSX_OC_FAIL, !Z

                ; Verify P65CD1\r\n magic (4 words), version=1, hdr=4096, sec=2352
                MOVE    PSX_TMP_FDH, R8
                MOVE    PSX_P65_MAGIC, R0
                MOVE    7, R11
_PSX_OC_MAG     RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_OC_BADTMP, !Z
                CMP     R9, @R0++
                RBRA    _PSX_OC_BADTMP, !Z
                SUB     1, R11
                RBRA    _PSX_OC_MAG, !Z

                RSUB    PSX_F32_RD_W, 1         ; track count 1..99
                MOVE    R10, R10
                RBRA    _PSX_OC_BADTMP, !Z
                MOVE    R9, R9
                RBRA    _PSX_OC_BADTMP, Z
                CMP     R9, 99                  ; R9 > 99?
                RBRA    _PSX_OC_BADTMP, N

                RSUB    PSX_F32_RD_W, 1         ; leadout_lo -> R6
                MOVE    R10, R10
                RBRA    _PSX_OC_BADTMP, !Z
                MOVE    R9, R6
                RSUB    PSX_F32_RD_W, 1         ; leadout_hi -> R7
                MOVE    R10, R10
                RBRA    _PSX_OC_BADTMP, !Z
                MOVE    R9, R7
                MOVE    R7, R7                   ; leadout >= 151
                RBRA    _PSX_OC_LEADO, !Z
                CMP     151, R6
                RBRA    _PSX_OC_BADTMP, N

_PSX_OC_LEADO   ; Discard header_crc (2w) & payload_crc (2w), verify flags_lo[15:1]==0 & flags_hi==0
                MOVE    4, R11
_PSX_OC_SKPCRC  RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_OC_BADTMP, !Z
                SUB     1, R11
                RBRA    _PSX_OC_SKPCRC, !Z

                RSUB    PSX_F32_RD_W, 1         ; flags_lo (only bit 0 used for pregap != 150)
                MOVE    R10, R10
                RBRA    _PSX_OC_BADTMP, !Z
                AND     0xFFFE, R9
                RBRA    _PSX_OC_BADTMP, !Z
                RSUB    PSX_F32_RD_W, 1         ; flags_hi == 0
                MOVE    R10, R10
                RBRA    _PSX_OC_BADTMP, !Z
                MOVE    R9, R9
                RBRA    _PSX_OC_BADTMP, !Z

                ; Required file size = 4096 + (R7:R6) * 2352 via IO$EAE
                MOVE    IO$EAE_OPERAND_0, R2
                MOVE    R6, @R2++
                MOVE    PSX$CD_BYT_SEC, @R2
                MOVE    IO$EAE_CSR, R3
                MOVE    EAE$MULU, @R3
_PSX_OC_EAE1    MOVE    @R3, R4
                AND     0x8000, R4
                RBRA    _PSX_OC_EAE1, !Z
                MOVE    IO$EAE_RESULT_LO, R4
                MOVE    @R4++, R0               ; req_lo
                MOVE    @R4, R1                 ; req_hi
                ADD     PSX$CD_HDR_LEN, R0
                ADDC    0, R1
                RBRA    _PSX_OC_BADTMP, C

                MOVE    R7, R7
                RBRA    _PSX_OC_SZCHK, Z
                MOVE    IO$EAE_OPERAND_0, R2
                MOVE    R7, @R2++
                MOVE    PSX$CD_BYT_SEC, @R2
                MOVE    EAE$MULU, @R3
_PSX_OC_EAE2    MOVE    @R3, R4
                AND     0x8000, R4
                RBRA    _PSX_OC_EAE2, !Z
                MOVE    IO$EAE_RESULT_LO, R4
                ADD     @R4++, R1
                RBRA    _PSX_OC_BADTMP, C
                CMP     0, @R4                  ; overflow > 4 GiB
                RBRA    _PSX_OC_BADTMP, !Z

_PSX_OC_SZCHK   MOVE    PSX_TMP_FDH, R2
                MOVE    R2, R3
                ADD     FAT32$FDH_SIZE_LO, R3
                MOVE    @R3, R4
                MOVE    R2, R3
                ADD     FAT32$FDH_SIZE_HI, R3
                MOVE    @R3, R5
                SUB     R0, R4
                SUBC    R1, R5
                RBRA    _PSX_OC_BADTMP, C       ; file truncated (< 4096 + leadout*2352)

                ; Candidate header & size are valid! Commit switch to PSX_CD_FDH
                MOVE    PSX_CD_OPEN, R0
                CMP     0, @R0
                RBRA    _PSX_OC_CPFDH, Z
                MOVE    0, @R0
                ; Replacing an already-mounted disc: drop HASCD=0 and set LID=1, then abort any
                ; active fetch and pulse unused TOC word 1 (newCD -> DRIVE_OPENING) BEFORE WAIT333MS
                ; so an active ReadN never reports stale buffer sectors during spin-down.
                MOVE    PSX_CTRL_SHADOW, R1
                AND     PSX$CTRL_UN_HASCD, @R1
                OR      PSX$CTRL_LID, @R1
                RSUB    PSX_WRITE_CTRL, 1
                RSUB    PSX_INVAL_CD_RING, 1
                MOVE    R8, R8
                RBRA    _PSX_OC_BADSWP, !Z
                RSUB    PSX_WAIT_TOC, 1
                MOVE    R8, R8
                RBRA    _PSX_OC_BADSWP, !Z
                MOVE    PSX$CD_TOC_ADDR, R2
                MOVE    1, @R2
                MOVE    PSX$CD_TOC_LO, R2
                MOVE    0, @R2
                MOVE    PSX$CD_TOC_HI, R2
                MOVE    0, @R2
                RSUB    PSX_WAIT_TOC, 1
                MOVE    R8, R8
                RBRA    _PSX_OC_BADSWP, !Z
                RSUB    PSX_CDC_WAIT, 1
                RSUB    WAIT333MS, 1            ; skipped in sim (M2M$GENERAL[0]=1)
                MOVE    PSX_CD_FDH, R8
                SYSCALL(f32_fclose, 1)
                RBRA    _PSX_OC_CPFDH, 1
_PSX_OC_BADSWP  MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)
                RBRA    _PSX_OC_BADCD, 1

_PSX_OC_CPFDH   MOVE    PSX_CD_EXT_CNT, R0
                MOVE    0, @R0
                MOVE    PSX_CD_LEAD_LO, R0
                MOVE    R6, @R0
                MOVE    PSX_CD_LEAD_HI, R0
                MOVE    R7, @R0
                MOVE    PSX_TMP_FDH, R0
                MOVE    PSX_CD_FDH, R1
                MOVE    FAT32$FDH_STRUCT_SIZE, R2
_PSX_OC_CPLP    MOVE    @R0++, @R1++
                SUB     1, R2
                RBRA    _PSX_OC_CPLP, !Z
                RSUB    PSX_INVAL_SDBUF, 1
                RSUB    PSX_CD_BUILD_EXTENTS, 1
                MOVE    PSX_MSG_CDEXT, R8
                SYSCALL(puts, 1)
                MOVE    PSX_CD_EXT_CNT, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    PSX_MSG_NL, R8
                SYSCALL(puts, 1)

                ; Bump ring generation (1..15), reset cursors, and invalidate ring
                RSUB    PSX_INVAL_CD_RING, 1
                MOVE    R8, R8
                RBRA    _PSX_OC_BADCD, !Z

                ; Seek to 0x0040 and stream 400 x 32-bit TOC words
                MOVE    PSX_CD_FDH, R8
                MOVE    0x0040, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R9, R9
                RBRA    _PSX_OC_BADCD, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$CD_TOC_ADDR, R0
                MOVE    0, @R0
                XOR     R12, R12                ; word idx 0..399
_PSX_OC_TOCLP   RSUB    PSX_WAIT_TOC, 1
                MOVE    R8, R8
                RBRA    _PSX_OC_BADCD, !Z
                MOVE    PSX_CD_FDH, R8
                RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_OC_BADCD, !Z
                MOVE    R9, R1                  ; low 16b
                RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_OC_BADCD, !Z
                MOVE    R9, R2                  ; high 16b

                CMP     3, R12                  ; word 3 contains region << 16
                RBRA    _PSX_OC_TOCW, !Z
                MOVE    R2, R3
                AND     0x0003, R3
                SWAP    R3, R3                  ; reg_ctrl[9:8] (cd_region_in)
                MOVE    PSX_CTRL_SHADOW, R4
                AND     0xFCFF, @R4
                OR      R3, @R4
                RSUB    PSX_WRITE_CTRL, 1

_PSX_OC_TOCW    MOVE    PSX$CD_TOC_LO, R3
                MOVE    R1, @R3
                MOVE    PSX$CD_TOC_HI, R3
                MOVE    R2, @R3
                ADD     1, R12
                CMP     400, R12
                RBRA    _PSX_OC_TOCLP, !Z

                ; INDEX 01 of tracks 1..99: first DWORD of each 16-byte entry at 0x0800 -> TOC word 3
                MOVE    PSX_CD_FDH, R8
                MOVE    0x0800, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R9, R9
                RBRA    _PSX_OC_BADCD, !Z
                MOVE    7, R12
_PSX_OC_IX1LP   RSUB    PSX_WAIT_TOC, 1
                MOVE    R8, R8
                RBRA    _PSX_OC_BADCD, !Z
                MOVE    PSX$CD_TOC_ADDR, R3
                MOVE    R12, @R3
                MOVE    PSX_CD_FDH, R8
                MOVE    8, R11
_PSX_OC_IX1RD   RSUB    PSX_F32_RD_W, 1
                MOVE    R10, R10
                RBRA    _PSX_OC_BADCD, !Z
                CMP     8, R11
                RBRA    _PSX_OC_IX1HI, !Z
                MOVE    PSX$CD_TOC_LO, R3
                MOVE    R9, @R3
_PSX_OC_IX1HI   CMP     7, R11
                RBRA    _PSX_OC_IX1NX, !Z
                MOVE    PSX$CD_TOC_HI, R3       ; triggers the write
                MOVE    R9, @R3
_PSX_OC_IX1NX   SUB     1, R11
                RBRA    _PSX_OC_IX1RD, !Z
                ADD     4, R12
                CMP     403, R12
                RBRA    _PSX_OC_IX1LP, !Z

                ; Preload 16 sectors starting at LBA 150 (clamped < leadout)
                MOVE    150, R11                ; lba_lo
                MOVE    16, R12
_PSX_OC_PRELP   MOVE    PSX_CD_LEAD_LO, R0
                MOVE    @R0, R1
                MOVE    PSX_CD_LEAD_HI, R0
                MOVE    @R0, R2
                SUB     R11, R1
                SUBC    0, R2
                RBRA    _PSX_OC_PREDN, C        ; lba > leadout
                RBRA    _PSX_OC_PREGO, !Z       ; lba == leadout? check R1!=0
                MOVE    R1, R1
                RBRA    _PSX_OC_PREDN, Z
_PSX_OC_PREGO   MOVE    R11, R8
                XOR     R9, R9
                RSUB    PSX_LOAD_SECTOR, 1
                MOVE    R8, R8
                RBRA    _PSX_OC_BADCD, !Z
                ADD     1, R11
                SUB     1, R12
                RBRA    _PSX_OC_PRELP, !Z

_PSX_OC_PREDN   MOVE    PSX_CD_OPEN, R0
                MOVE    1, @R0
                MOVE    PSX_CD_ANCH_LO, R0
                MOVE    150, @R0
                MOVE    PSX_CD_ANCH_HI, R0
                MOVE    0, @R0
                MOVE    PSX_CD_PF_LO, R0
                MOVE    R11, @R0
                MOVE    PSX_CD_PF_HI, R0
                MOVE    0, @R0
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$CD_CONSUME, R0
                MOVE    @R0, R1
                MOVE    PSX_CD_LAST_CON, R0
                MOVE    R1, @R0
                ; Keep sim initial state PF_REM=0 (M2M$GENERAL[0]=1) for Frame 166 coverage;
                ; arm continuous read-ahead immediately on real hardware.
                MOVE    M2M$GENERAL, R0
                MOVE    @R0, R1
                AND     1, R1
                RBRA    _PSX_OC_PFSIM, !Z
                MOVE    PSX_CD_PF_REM, R0
                MOVE    1, @R0
                RBRA    _PSX_OC_CTRL, 1
_PSX_OC_PFSIM   MOVE    PSX_CD_PF_REM, R0
                MOVE    0, @R0
_PSX_OC_CTRL    MOVE    PSX_CTRL_SHADOW, R0
                OR      PSX$CTRL_HASCD, @R0
                AND     PSX$CTRL_UN_LID, @R0
                RSUB    PSX_WRITE_CTRL, 1
                XOR     R8, R8
                RBRA    _PSX_OC_RET, 1

_PSX_OC_BADTMP  MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)
                RSUB    PSX_INVAL_SDBUF, 1
                RBRA    _PSX_OC_FAIL, 1

_PSX_OC_BADCD   MOVE    PSX_CD_OPEN, R0
                MOVE    0, @R0
                MOVE    PSX_CD_EXT_CNT, R0
                MOVE    0, @R0
                MOVE    PSX_CD_POS_VALID, R0
                MOVE    0, @R0
                MOVE    PSX_CD_FDH, R8
                SYSCALL(f32_fclose, 1)
                RSUB    PSX_INVAL_SDBUF, 1
                MOVE    PSX_CTRL_SHADOW, R0
                AND     PSX$CTRL_UN_HASCD, @R0
                OR      PSX$CTRL_LID, @R0
                RSUB    PSX_WRITE_CTRL, 1
_PSX_OC_FAIL    MOVE    1, R8

_PSX_OC_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_READ_OSD_REG: Read OSD group items 32/33/34 without touching CTRL or shadow.
; Output: R8 = 0 (JP), 1 (US), or 2 (EU default).
; ----------------------------------------------------------------------------
PSX_READ_OSD_REG INCRB
                ; items 32..34 are word 2 bits 0,1,2 of M2M$CFM_DATA
                MOVE    M2M$CFM_ADDR, R0
                MOVE    2, @R0
                MOVE    M2M$CFM_DATA, R1
                MOVE    @R1, R2
                MOVE    2, R8                   ; default EU
                AND     0x0002, R2              ; bit 1 = item 33 (US)
                RBRA    _PSX_ROR_US, !Z
                MOVE    @R1, R2
                AND     0x0004, R2              ; bit 2 = item 34 (JP)
                RBRA    _PSX_ROR_RET, Z
                XOR     R8, R8                  ; JP = 0
                RBRA    _PSX_ROR_RET, 1
_PSX_ROR_US     MOVE    1, R8                   ; US = 1
_PSX_ROR_RET    DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_SYNC_BIOS_REG: Sync OSD BIOS region into reg_ctrl[7:6] during boot init.
; ----------------------------------------------------------------------------
PSX_SYNC_REG    INCRB
                RSUB    PSX_READ_OSD_REG, 1
                MOVE    R8, R3
                AND     0xFFFD, SR              ; clear X before SHL
                SHL     6, R3                   ; bits [7:6]
                AND     0x00C0, R3
                MOVE    PSX_CTRL_SHADOW, R4
                AND     0xFF3F, @R4
                OR      R3, @R4
                RSUB    PSX_WRITE_CTRL, 1
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_PREP_START: Called by M2M shell before releasing core reset.
; Output: R8 = 0 OK (or ptr to fatal string), R9 = 0 OK (or err code).
; ----------------------------------------------------------------------------
PSX_PREP_START  INCRB
                MOVE    PSX_MSG_INIT, R8
                SYSCALL(puts, 1)

                ; Ensure 48B cycle counter is running for live CD/SD telemetry
                MOVE    IO$CYC_STATE, R0
                OR      CYC$RUN, @R0

                ; Initialize ctrl shadow (core held in reset)
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    PSX$CTRL_INIT, @R0
                MOVE    PSX_CD_OPEN, R0         ; clear PSX_CD_OPEN..PSX_MC_META_FDH (not PSX_MC_TAG)
_PSX_PS_CLR     MOVE    0, @R0++
                CMP     PSX_MC_TAG, R0
                RBRA    _PSX_PS_CLR, !Z
                MOVE    PSX_BIOS_REG, R0
                MOVE    2, @R0
                MOVE    PSX_BIOS_AHI, R0
                MOVE    0x0012, @R0
                RSUB    PSX_WRITE_CTRL, 1

                ; Verify e2_qnice_bridge MAGIC & wait for clock/SDRAM init
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MAGIC, R0
                CMP     0x5053, @R0
                RBRA    _PSX_PS_WST, Z
                MOVE    PSX_ERR_NODEV, R8
                MOVE    0xE0FF, R9
                RBRA    _PSX_PS_RET, 1

_PSX_PS_WST     MOVE    PSX$STAT, R0
                MOVE    32, R4
_PSX_PS_WSTO    MOVE    0xFFFF, R3
_PSX_PS_WSTL    MOVE    @R0, R1
                MOVE    0x8001, R2              ; b1_locked | ctrl_initialized
                AND     R2, R1
                CMP     R2, R1
                RBRA    _PSX_PS_WSTOK, Z
                SUB     1, R3
                RBRA    _PSX_PS_WSTL, !Z
                SUB     1, R4
                RBRA    _PSX_PS_WSTO, !Z
                MOVE    PSX_ERR_BRIDGE, R8
                MOVE    0xE0F1, R9
                RBRA    _PSX_PS_RET, 1
_PSX_PS_WSTOK

                ; Ensure HANDLE_DEV SD card FAT32 is mounted (unless already mounted)
                MOVE    HANDLE_DEV, R8
                CMP     0, @R8
                RBRA    _PSX_PS_SD_OK, !Z
                RSUB    WAIT_FOR_SD, 1
                MOVE    1, R9
                SYSCALL(f32_mnt_sd, 1)
                MOVE    R9, R9
                RBRA    _PSX_PS_SD_OK, Z
                MOVE    PSX_ERR_SDMNT, R8
                RBRA    _PSX_PS_RET, 1

                ; Record active SD slot + card-detect mask to catch hot-swaps
_PSX_PS_SD_OK   RSUB    PSX_SD_IDENT, 1
                MOVE    PSX_SD_ID, R1
                MOVE    R8, @R1
                MOVE    PSX_SD_MOUNTED, R0
                MOVE    1, @R0

                ; 1. Sync OSD BIOS region, mouse config, and optional /psx/keys.cfg before boot
                RSUB    PSX_SYNC_REG, 1
                RSUB    PSX_SYNC_MOUSE, 1
                RSUB    PSX_LOAD_KEYS, 1

                ; 2. Upload & verify PSX BIOS (mandatory!)
                RSUB    PSX_LOAD_BIOS, 1
                MOVE    R8, R8
                RBRA    _PSX_PS_RET, !Z

                ; 3. Initialize Memory Card 1 via direct BRAM preload (safe while in reset)
                RSUB    PSX_INIT_MC, 1

                ; 4. Optional /psx/boot.p65 autostart (OK if absent)
                MOVE    PSX_STR_BOOTCD, R10
                RSUB    PSX_OPEN_CD, 1

                ; 5. Wait until CPU/VRAM bridges are idle & drained before releasing reset (bounded)
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$STAT, R0
                MOVE    0xFFFF, R3
_PSX_PS_WBRI    MOVE    @R0, R1
                MOVE    0x0006, R2              ; bridges_idle | vram_drained
                AND     R2, R1
                CMP     R2, R1
                RBRA    _PSX_PS_WARM, Z
                SUB     1, R3
                RBRA    _PSX_PS_WBRI, !Z
                MOVE    PSX_ERR_BRIDGE, R8
                MOVE    0xE0F2, R9
                RBRA    _PSX_PS_RET, 1

                ; 6. Brief VGA lock warmup (~1 s on hardware, skipped in sim), then release reset
_PSX_PS_WARM    MOVE    3, R0
_PSX_PS_DLY     RSUB    WAIT333MS, 1
                SUB     1, R0
                RBRA    _PSX_PS_DLY, !Z

                RSUB    PSX_RELEASE_RST, 1

                MOVE    PSX_MSG_BOOT, R8
                SYSCALL(puts, 1)

                XOR     R8, R8
                XOR     R9, R9
_PSX_PS_RET     DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_SERVICE_TICK: Non-blocking runtime poller called from shell HANDLE_IO.
; Serves CD ring misses, sequential prefetch, and debounced MC1 SD flushing.
; ----------------------------------------------------------------------------
PSX_SERVICE_TICK INCRB
                MOVE    PSX_IN_TICK, R0
                CMP     0, @R0
                RBRA    _PSX_TK_EXIT0, !Z
                MOVE    1, @R0

                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_TK_SDVALID, Z
                ; If PSX previously had an SD mount, invalidate stale handles on hot-swap
                MOVE    PSX_SD_MOUNTED, R1
                CMP     0, @R1
                RBRA    _PSX_TK_INVSD, !Z
                MOVE    PSX_CD_OPEN, R1
                CMP     0, @R1
                RBRA    _PSX_TK_INVSD, !Z
                MOVE    PSX_MC_MODE, R1
                CMP     0, @R1
                RBRA    _PSX_TK_EXIT, Z
_PSX_TK_INVSD   RSUB    PSX_INVALIDATE_SD, 1
                RBRA    _PSX_TK_EXIT, 1

_PSX_TK_SDVALID ; No SD command is in flight here: busy or error means the last one failed
                MOVE    IO$SD_CSR, R1
                MOVE    @R1, R1
                AND     PSX$SD_BAD_BITS, R1
                RBRA    _PSX_TK_SDOK, Z
                RSUB    PSX_INVAL_SDBUF, 1
                MOVE    PSX_SD_FAILS, R1
                CMP     PSX$SD_MAX_FAIL, @R1
                RBRA    _PSX_TK_INVSD, Z

_PSX_TK_SDOK    ; Coherency guard: if OSD closed since last tick, invalidate shared SD buffer
                MOVE    M2M$CSR, R1
                MOVE    @R1, R1
                AND     M2M$CSR_OSM, R1
                RBRA    _PSX_TK_OSMCL, Z
                MOVE    PSX_OSM_WAS_OPEN, R1
                CMP     0, @R1
                RBRA    _PSX_TK_GO, !Z
                MOVE    1, @R1
                MOVE    M2M$GENERAL, R1
                MOVE    @R1, R1
                AND     1, R1
                RBRA    _PSX_TK_GO, !Z
                RSUB    PSX_DUMP_DBG, 1
                RBRA    _PSX_TK_GO, 1
_PSX_TK_OSMCL   MOVE    PSX_OSM_WAS_OPEN, R1
                CMP     0, @R1
                RBRA    _PSX_TK_GO, Z
                MOVE    0, @R1
                RSUB    PSX_INVAL_SDBUF, 1

_PSX_TK_GO      RSUB    PSX_SEL_WIN0, 1

                ; 1. CD ring miss & prefetch handling
                MOVE    PSX_CD_OPEN, R2
                CMP     0, @R2
                RBRA    _PSX_TK_MC, Z

                MOVE    PSX$STAT, R3
                MOVE    @R3, R4
                AND     PSX$STAT_CDMISS, R4
                RBRA    _PSX_TK_PF_CHK, Z

                ; Miss pending! Read miss LBA; if lid is open (Eject), commit zero-sector so
                ; pauseOnCDSlow never freezes the core while waiting for disc swap (M1).
                MOVE    PSX$CD_MISS_LO, R5
                MOVE    @R5, R8
                MOVE    PSX$CD_MISS_HI, R5
                MOVE    @R5, R9
                MOVE    PSX_CTRL_SHADOW, R2
                MOVE    @R2, R2
                AND     PSX$CTRL_LID, R2
                RBRA    _PSX_TK_MZERO, !Z
                ; Bounds check lba < leadout (commit zero-sector on out-of-range miss so pauseOnCDSlow never freezes)
                MOVE    PSX_CD_LEAD_LO, R5
                MOVE    @R5, R6
                MOVE    PSX_CD_LEAD_HI, R5
                MOVE    @R5, R7
                SUB     R8, R6
                SUBC    R9, R7
                RBRA    _PSX_TK_MZERO, C
                RBRA    _PSX_TK_MGO, !Z
                MOVE    R6, R6
                RBRA    _PSX_TK_MZERO, Z

_PSX_TK_MGO     MOVE    R8, R6                  ; save lba_lo/hi for prefetch
                MOVE    R9, R7
                RSUB    PSX_LOAD_SECTOR, 1
                MOVE    R8, R8
                RBRA    _PSX_TK_MOK, Z
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_TK_MC, Z
                RSUB    PSX_INVALIDATE_SD, 1
                RBRA    _PSX_TK_MC, 1
_PSX_TK_MOK     MOVE    PSX_CD_ANCH_LO, R5
                MOVE    R6, @R5
                MOVE    PSX_CD_ANCH_HI, R5
                MOVE    R7, @R5
                MOVE    PSX$CD_CONSUME, R5
                MOVE    @R5, R4
                MOVE    PSX_CD_LAST_CON, R5
                MOVE    R4, @R5
                ADD     1, R6
                ADDC    0, R7
                MOVE    PSX_CD_PF_LO, R5
                MOVE    R6, @R5
                MOVE    PSX_CD_PF_HI, R5
                MOVE    R7, @R5
                MOVE    PSX_CD_PF_REM, R5
                MOVE    1, @R5
                RBRA    _PSX_TK_EXIT, 1

_PSX_TK_MZERO   RSUB    PSX_COMMIT_ZERO_SEC, 1
                MOVE    PSX_CD_PF_REM, R5
                MOVE    0, @R5
                RBRA    _PSX_TK_MC, 1

_PSX_TK_PF_CHK  MOVE    PSX_CTRL_SHADOW, R2
                MOVE    @R2, R2
                AND     PSX$CTRL_LID, R2
                RBRA    _PSX_TK_MC, !Z

_PSX_TK_PF      MOVE    PSX_CD_PF_REM, R5
                CMP     0, @R5
                RBRA    _PSX_TK_MC, Z
                MOVE    @R3, R4                 ; R3 == PSX$STAT
                AND     PSX$STAT_CDCBUS, R4
                RBRA    _PSX_TK_MC, !Z

                ; Update anchor whenever PSX consumes another sector from the ring
                MOVE    PSX$CD_CONSUME, R6
                MOVE    @R6, R6
                MOVE    PSX_CD_LAST_CON, R7
                CMP     @R7, R6
                RBRA    _PSX_TK_CHKPF, Z
                MOVE    R6, @R7
                MOVE    PSX$CD_LAST_LO, R6
                MOVE    @R6, R6
                MOVE    PSX$CD_LAST_HI, R7
                MOVE    @R7, R7
                MOVE    PSX_CD_ANCH_LO, R0
                MOVE    R6, @R0
                MOVE    PSX_CD_ANCH_HI, R0
                MOVE    R7, @R0

_PSX_TK_CHKPF   MOVE    PSX_CD_PF_LO, R6
                MOVE    @R6, R8
                MOVE    PSX_CD_PF_HI, R6
                MOVE    @R6, R9
                MOVE    PSX_CD_ANCH_LO, R6
                MOVE    @R6, R0
                MOVE    PSX_CD_ANCH_HI, R6
                MOVE    @R6, R1
                MOVE    R8, R2
                MOVE    R9, R4
                SUB     R0, R2
                SUBC    R1, R4                  ; pf_lba - anch_lba
                RBRA    _PSX_TK_PFBEH, C
                MOVE    R4, R4
                RBRA    _PSX_TK_MC, !Z
                CMP     PSX$PF_AHEAD, R2        ; N=1 iff ahead < PSX$PF_AHEAD (24)
                RBRA    _PSX_TK_MC, !N
                RBRA    _PSX_TK_PFLCHK, 1

_PSX_TK_PFBEH   MOVE    R0, R8
                MOVE    R1, R9
                ADD     1, R8
                ADDC    0, R9
                MOVE    PSX_CD_PF_LO, R6
                MOVE    R8, @R6
                MOVE    PSX_CD_PF_HI, R6
                MOVE    R9, @R6

_PSX_TK_PFLCHK  MOVE    PSX_CD_LEAD_LO, R6
                MOVE    @R6, R6
                MOVE    PSX_CD_LEAD_HI, R7
                MOVE    @R7, R7
                SUB     R8, R6
                SUBC    R9, R7
                RBRA    _PSX_TK_PFZ, C
                RBRA    _PSX_TK_PFGO, !Z
                MOVE    R6, R6
                RBRA    _PSX_TK_PFZ, Z
_PSX_TK_PFGO    RSUB    PSX_LOAD_SECTOR, 1
                MOVE    R8, R8
                RBRA    _PSX_TK_PFOK, Z
                MOVE    0, @R5
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_TK_MC, Z
                RSUB    PSX_INVALIDATE_SD, 1
                RBRA    _PSX_TK_MC, 1
_PSX_TK_PFOK    MOVE    PSX_CD_PF_LO, R6
                MOVE    PSX_CD_PF_HI, R7
                ADD     1, @R6
                ADDC    0, @R7
                RBRA    _PSX_TK_MC, 1
_PSX_TK_PFZ     MOVE    0, @R5

                ; 2. Debounced Memory Card 1 SD persistence
_PSX_TK_MC      MOVE    PSX_MC_MODE, R2
                CMP     0, @R2
                RBRA    _PSX_TK_EXIT, Z

                MOVE    PSX$MC_STAT, R3
                MOVE    @R3, R4
                AND     0x0004, R4              ; bit 2 = mc1_dirty
                RBRA    _PSX_TK_MCDIRTY, !Z
                MOVE    PSX_MC_ARMED, R5
                MOVE    0, @R5
                RBRA    _PSX_TK_EXIT, 1

_PSX_TK_MCDIRTY MOVE    M2M$GENERAL, R6         ; sim fast-path flushes immediately
                MOVE    @R6, R6
                AND     1, R6
                RBRA    _PSX_TK_FLUSH, !Z

                MOVE    PSX_MC_ARMED, R5
                MOVE    IO$CYC_MID, R6
                MOVE    @R6, R6
                CMP     0, @R5
                RBRA    _PSX_TK_ARMCHK, !Z
                MOVE    PSX_MC_TIME, R7
                MOVE    R6, @R7
                MOVE    1, @R5
                RBRA    _PSX_TK_EXIT, 1

_PSX_TK_ARMCHK  MOVE    PSX_MC_TIME, R7
                SUB     @R7, R6                 ; elapsed IO$CYC_MID (unsigned mod 65536)
                SUB     PSX$MC_DEBOUNCE, R6
                RBRA    _PSX_TK_EXIT, C

_PSX_TK_FLUSH   MOVE    PSX_MC_ARMED, R5
                MOVE    0, @R5
                RSUB    PSX_FLUSH_MC, 1

_PSX_TK_EXIT    MOVE    PSX_IN_TICK, R0
                MOVE    0, @R0
_PSX_TK_EXIT0   DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_FILTER_FILES: Filter browser entries to directories + *.P65 files.
; Input:  R8 = uppercase name ptr, R9 = 0 file / 1 dir
; Output: R8 = 0 show, 1 hide
; ----------------------------------------------------------------------------
PSX_FILTER_FILES INCRB
                MOVE    R9, R9
                RBRA    _PSX_FF_SHOW, !Z
                MOVE    R8, R0
                SYSCALL(strlen, 1)              ; R9 = length
                MOVE    R9, R1
                SUB     4, R1
                RBRA    _PSX_FF_HIDE, C

                ADD     R0, R9
                SUB     4, R9                   ; point at last 4 chars
                MOVE    PSX_STR_EXTP65, R2
                MOVE    4, R3
_PSX_FF_CMP     CMP     @R9++, @R2++
                RBRA    _PSX_FF_HIDE, !Z
                SUB     1, R3
                RBRA    _PSX_FF_CMP, !Z

_PSX_FF_SHOW    XOR     R8, R8
                RBRA    _PSX_FF_RET, 1
_PSX_FF_HIDE    MOVE    1, R8
_PSX_FF_RET     DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_OSM_SEL_POST: Runtime OSD action handler for groups 8..17.
; Input:  R8 = group ID, R9 = item index / flag
; Output: R8 = 0 OK, R9 = 0 OK
; ----------------------------------------------------------------------------
PSX_OSM_SEL_POST INCRB
                MOVE    PSX_OSM_WAS_OPEN, R0
                MOVE    1, @R0
                CMP     8, R8                   ; Load CD (.p65)
                RBRA    _PSX_OP_LOAD, Z
                CMP     9, R8                   ; Eject / Swap Disc
                RBRA    _PSX_OP_EJECT, Z
                CMP     10, R8                  ; Save MemCard 1
                RBRA    _PSX_OP_SAVE, Z
                CMP     11, R8                  ; BIOS Region
                RBRA    _PSX_OP_REG, Z
                CMP     12, R8                  ; Reset PSX
                RBRA    _PSX_OP_RST, Z
                CMP     13, R8                  ; PSX Mouse Target (Off / P1 / P2)
                RBRA    _PSX_OP_MOUSE, Z
                CMP     14, R8                  ; Mouse Type (1351 / Amiga)
                RBRA    _PSX_OP_MOUSE, Z
                CMP     15, R8                  ; DB9 Mouse Port (P1 / P2)
                RBRA    _PSX_OP_MOUSE, Z
                CMP     16, R8                  ; Remap Controls...
                RBRA    _PSX_OP_REMAP, Z
                CMP     17, R8                  ; Reset Default Keys
                RBRA    _PSX_OP_KRST, Z
                RBRA    _PSX_OP_OK, 1

_PSX_OP_LOAD    MOVE    R9, R9
                RBRA    _PSX_OP_OK, Z
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_OP_LDBRS, Z
_PSX_OP_LDMNT   RSUB    PSX_REMOUNT_SD, 1
                MOVE    PSX_ERR_SDMNT, R7
                MOVE    R8, R8
                RBRA    _PSX_OP_LDMSG, !Z
_PSX_OP_LDBRS   RSUB    SCR$OSM_OFF, 1
                RSUB    FRAME_FULLSCR, 1
                RSUB    SCR$OSM_M_ON, 1
                MOVE    SF_CONTEXT, R1
                MOVE    CTX_MOUNT_DISKIMG, @R1
                RSUB    SELECT_FILE, 1
                MOVE    R9, R9
                RBRA    _PSX_OP_LDSWAP, !Z
                MOVE    R8, R7
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_OP_LDMNT, !Z
                MOVE    R7, R10
                RSUB    PSX_OPEN_CD, 1
                MOVE    PSX_ERR_P65, R7
                MOVE    R8, R8
                RBRA    _PSX_OP_LDMSG, !Z
                MOVE    PSX_CD_EXT_CNT, R0
                CMP     0, @R0
                RBRA    _PSX_OP_LDEND, !Z
                MOVE    PSX_ERR_FRAG, R7        ; plays through the slow FAT path
_PSX_OP_LDMSG   MOVE    R7, R8
                RSUB    PSX_MSG_BOX, 1
                RBRA    _PSX_OP_LDEND, 1
_PSX_OP_LDSWAP  CMP     1, R9                   ; SD card changed or F1/F3: mount it and browse again
                RBRA    _PSX_OP_LDMNT, Z
                CMP     3, R9                   ; nothing to browse: leave the F1/F3 slot lock
                RBRA    _PSX_OP_LDEND, !Z
                MOVE    M2M$CSR, R0
                AND     M2M$CSR_UN_SD_MODE, @R0
                RSUB    FB_RE_INIT, 1
_PSX_OP_LDEND   MOVE    29, R8
                RSUB    PSX_CLR_ACTION, 1
                RSUB    OPTM_SHOW, 1            ; restore OSD menu cleanly
                RSUB    SCR$OSM_O_ON, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_EJECT   MOVE    R9, R9
                RBRA    _PSX_OP_OK, Z
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    @R0, R1
                AND     PSX$CTRL_LID, R1
                RBRA    _PSX_OP_EJCLS, !Z
                ; Opening lid
                OR      PSX$CTRL_LID, @R0
                RBRA    _PSX_OP_EJW, 1

_PSX_OP_EJCLS   ; Closing lid: quiesce cd_top (HASCD=0 -> clears cd_hps_lba) and purge zero-sectors
                ; from the ring. On timeout, keep LID=1 / HASCD=0 rather than closing over stale ring.
                MOVE    PSX_CD_OPEN, R2
                CMP     0, @R2
                RBRA    _PSX_OP_EJCLR, Z
                RSUB    PSX_INVAL_CD_RING, 1
                MOVE    R8, R8
                RBRA    _PSX_OP_EJFAIL, !Z
                MOVE    PSX_CTRL_SHADOW, R0
                OR      PSX$CTRL_HASCD, @R0
_PSX_OP_EJCLR   MOVE    PSX_CTRL_SHADOW, R0
                AND     PSX$CTRL_UN_LID, @R0
_PSX_OP_EJW     RSUB    PSX_WRITE_CTRL, 1
                RBRA    _PSX_OP_EJACT, 1
_PSX_OP_EJFAIL  MOVE    PSX_CTRL_SHADOW, R0
                AND     PSX$CTRL_UN_HASCD, @R0
                RSUB    PSX_WRITE_CTRL, 1
_PSX_OP_EJACT   MOVE    30, R8
                RSUB    PSX_CLR_ACTION, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_SAVE    MOVE    R9, R9
                RBRA    _PSX_OP_OK, Z
                RSUB    PSX_FLUSH_MC, 1
                MOVE    PSX_MC_MODE, R0
                CMP     0, @R0
                RBRA    _PSX_OP_SVBAD, Z
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_STAT, R0
                MOVE    @R0, R1
                AND     0x0004, R1
                RBRA    _PSX_OP_SVOK, Z
_PSX_OP_SVBAD   MOVE    PSX_ERR_MCSAVE, R8
                RSUB    PSX_MSG_BOX, 1
_PSX_OP_SVOK    MOVE    31, R8
                RSUB    PSX_CLR_ACTION, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_REG     RSUB    PSX_READ_OSD_REG, 1
                MOVE    R8, R7                  ; R7 = target region (0/1/2)
                MOVE    PSX_BIOS_REG, R2
                CMP     @R2, R7
                RBRA    _PSX_OP_OK, Z           ; region unchanged (validated)
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_OP_RGSD, Z
                RSUB    PSX_REMOUNT_SD, 1
                MOVE    PSX_ERR_SDMNT, R5
                MOVE    R8, R8
                RBRA    _PSX_OP_RGUNDO, !Z      ; abort cleanly without changing shadow/CTRL (H05)

                ; Save prior CTRL shadow in R6; hold reset & wait for bridges before switching region
_PSX_OP_RGSD    MOVE    PSX_CTRL_SHADOW, R0
                MOVE    @R0, R6                 ; preserve old region bits
                OR      PSX$CTRL_RST, @R0
                RSUB    PSX_WRITE_CTRL, 1
                MOVE    PSX$STAT, R2
                MOVE    0xFFFF, R3
_PSX_OP_RWBR    MOVE    @R2, R4
                MOVE    0x0006, R5
                AND     R5, R4
                CMP     R5, R4
                RBRA    _PSX_OP_RDO, Z
                SUB     1, R3
                RBRA    _PSX_OP_RWBR, !Z
                MOVE    PSX_ERR_BRIDGE, R8
                RBRA    _PSX_OP_RFAIL, 1

_PSX_OP_RDO     MOVE    R7, R3
                AND     0xFFFD, SR
                SHL     6, R3
                AND     0x00C0, R3
                MOVE    PSX_CTRL_SHADOW, R0
                AND     0xFF3F, @R0
                OR      R3, @R0
                RSUB    PSX_WRITE_CTRL, 1
                RSUB    PSX_LOAD_BIOS, 1
                MOVE    R8, R8
                RBRA    _PSX_OP_RFAIL, !Z
                RSUB    PSX_RELEASE_RST, 1
                RBRA    _PSX_OP_OK, 1

                ; Every region has its own SDRAM slot, so the previous BIOS is still intact: go back to it
_PSX_OP_RFAIL   MOVE    R8, R5
                AND     0x00C0, R6
                MOVE    PSX_CTRL_SHADOW, R0
                AND     0xFF3F, @R0
                OR      R6, @R0
                RSUB    PSX_RELEASE_RST, 1
_PSX_OP_RGUNDO  MOVE    34, R8                  ; items 34/33/32 = region 0/1/2
                SUB     R7, R8
                XOR     R9, R9
                RSUB    M2M$SET_SETTING, 1
                MOVE    PSX_BIOS_REG, R2
                MOVE    34, R8
                SUB     @R2, R8
                MOVE    1, R9
                RSUB    OPTM_SET, 1
                RSUB    M2M$SET_SETTING, 1
                MOVE    R5, R8
                RSUB    PSX_MSG_BOX, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_RST     MOVE    R9, R9
                RBRA    _PSX_OP_OK, Z
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_OP_RSTGO, Z
                RSUB    PSX_REMOUNT_SD, 1
_PSX_OP_RSTGO   RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    @R0, R1
                OR      PSX$CTRL_RPULSE, R1
                MOVE    PSX$CTRL, R2
                MOVE    R1, @R2
                MOVE    35, R8
                RSUB    PSX_CLR_ACTION, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_MOUSE   RSUB    PSX_SYNC_MOUSE, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_REMAP   MOVE    R9, R9
                RBRA    _PSX_OP_OK, Z
                RSUB    PSX_REMAP_UI, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_KRST    MOVE    R9, R9
                RBRA    _PSX_OP_OK, Z
                RSUB    PSX_INIT_KEYMAP_DEF, 1
                RSUB    PSX_SAVE_KEYS, 1
                MOVE    50, R8
                RSUB    PSX_CLR_ACTION, 1

_PSX_OP_OK      RSUB    PSX_INVAL_SDBUF, 1
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_RELEASE_RST: Drop the held core reset and pulse a clean restart.
; ----------------------------------------------------------------------------
PSX_RELEASE_RST INCRB
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_CTRL_SHADOW, R0
                AND     PSX$CTRL_UN_RST, @R0
                MOVE    @R0, R2
                OR      PSX$CTRL_RPULSE, R2
                MOVE    PSX$CTRL, R3
                MOVE    R2, @R3
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_MSG_BOX: Show the string in R8 full screen until a key is pressed, then go back to the menu.
; ----------------------------------------------------------------------------
PSX_MSG_BOX     INCRB
                MOVE    R8, R0
                RSUB    SCR$OSM_OFF, 1
                RSUB    FRAME_FULLSCR, 1
                RSUB    SCR$CLRINNER, 1
                RSUB    SCR$OSM_M_ON, 1
                MOVE    R0, R8
                MOVE    2, R9
                MOVE    4, R10
                RSUB    SCR$PRINTSTRXY, 1
                MOVE    PSX_STR_ANYKEY, R8
                MOVE    2, R9
                MOVE    6, R10
                RSUB    SCR$PRINTSTRXY, 1
_PSX_MB_WAIT    RSUB    PSX_SERVICE_TICK, 1
                RSUB    KEYB$SCAN, 1
                RSUB    KEYB$GETKEY, 1
                MOVE    R8, R8
                RBRA    _PSX_MB_WAIT, Z
                RSUB    OPTM_SHOW, 1
                RSUB    SCR$OSM_O_ON, 1
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_SETTLE: ~335 ms pause that keeps CD streaming and MemCard service alive (skipped in sim).
; ----------------------------------------------------------------------------
PSX_SETTLE      INCRB
                MOVE    M2M$GENERAL, R0
                MOVE    @R0, R0
                AND     1, R0
                RBRA    _PSX_ST_RET, !Z
                MOVE    IO$CYC_MID, R1
                MOVE    @R1, R2
_PSX_ST_LP      RSUB    PSX_SERVICE_TICK, 1
                MOVE    @R1, R3
                SUB     R2, R3
                SUB     0x0100, R3
                RBRA    _PSX_ST_LP, C
_PSX_ST_RET     DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_DUMP_DBG: Print single-line hardware telemetry snapshot on HELP open.
; Suppressed under simulation (M2M$GENERAL[0] == 1). Preserves Win0 and R8.
; ----------------------------------------------------------------------------
PSX_DUMP_DBG    INCRB
                MOVE    R8, @--SP
                MOVE    PSX_DBG_TAB, R0
                MOVE    M2M$RAMROM_4KWIN, R2
_PSX_DD_LP      MOVE    @R0++, R8               ; label, 0 = end
                RBRA    _PSX_DD_END, Z
                SYSCALL(puts, 1)
                RSUB    PSX_SEL_WIN0, 1
                MOVE    @R0++, @R2              ; window
                MOVE    @R0++, R1               ; register
                MOVE    @R1, R8
                SYSCALL(puthex, 1)
                RBRA    _PSX_DD_LP, 1
_PSX_DD_END     RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_MSG_NL, R8
                SYSCALL(puts, 1)
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_CDC_WAIT: Brief delay (~2 us) so single toggle writes cross 50->33.87 MHz.
; ----------------------------------------------------------------------------
PSX_CDC_WAIT    INCRB
                MOVE    32, R0
_PSX_CW_L       SUB     1, R0
                RBRA    _PSX_CW_L, !Z
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_SYNC_MOUSE: Decode M2M$CFM_ADDR=2 mouse bits -> PSX$MOUSE_CFG [4:0].
; ----------------------------------------------------------------------------
PSX_SYNC_MOUSE  INCRB
                MOVE    M2M$CFM_ADDR, R0
                MOVE    2, @R0
                MOVE    M2M$CFM_DATA, R1
                MOVE    @R1, R1                 ; Word 2: items 32..47

                XOR     R2, R2                  ; psx_port = 0 (Off)
                MOVE    R1, R0
                AND     0x0100, R0              ; item 40: Mouse PSX Port 1
                RBRA    _PSX_SM_P2, Z
                MOVE    1, R2
                RBRA    _PSX_SM_TY, 1
_PSX_SM_P2      MOVE    R1, R0
                AND     0x0200, R0              ; item 41: Mouse PSX Port 2
                RBRA    _PSX_SM_TY, Z
                MOVE    2, R2

_PSX_SM_TY      XOR     R3, R3                  ; hw_mode = 0 when psx_port == 0
                MOVE    R2, R2
                RBRA    _PSX_SM_DB9, Z
                MOVE    1, R3                   ; 1351 POT
                MOVE    R1, R0
                AND     0x1000, R0              ; item 44: Amiga (Quad)
                RBRA    _PSX_SM_DB9, Z
                MOVE    2, R3

_PSX_SM_DB9     AND     0xFFFD, SR
                SHL     2, R2
                OR      R3, R2
                MOVE    R1, R0
                AND     0x8000, R0              ; item 47: DB9 Port 2
                RBRA    _PSX_SM_WR, Z
                OR      0x0010, R2

_PSX_SM_WR      MOVE    PSX_MOUSE_SHAD, R0
                MOVE    R2, @R0
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MOUSE_CFG, R0
                MOVE    R2, @R0
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_PUSH_KEYMAP: Push all 14 (pri, sec) key entries from RAM to e1_pad_mapper.
; ----------------------------------------------------------------------------
PSX_PUSH_KEYMAP INCRB
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_KM_PRI, R0
                MOVE    PSX_KM_SEC, R1
                MOVE    PSX$KEY_IDX, R2
                MOVE    PSX$KEY_CFG, R3
                XOR     R4, R4
_PSX_PK_L       MOVE    R4, @R2
                MOVE    @R1++, R5
                AND     0xFFFD, SR
                SWAP    R5, R5
                AND     0xFF00, R5
                MOVE    @R0++, R6
                AND     0x007F, R6
                OR      R6, R5
                MOVE    R5, @R3
                RSUB    PSX_CDC_WAIT, 1
                ADD     1, R4
                CMP     14, R4
                RBRA    _PSX_PK_L, !Z
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_INIT_KEYMAP_DEF: Reset RAM & HW LUT to built-in default bindings.
; ----------------------------------------------------------------------------
PSX_INIT_KEYMAP_DEF INCRB
                MOVE    PSX_DEF_KM, R0
                MOVE    PSX_KM_PRI, R1
                MOVE    PSX_KM_SEC, R2
                MOVE    14, R3
_PSX_IKD_L      MOVE    @R0++, R4
                MOVE    R4, R5
                AND     0x007F, R5
                MOVE    R5, @R1++
                AND     0xFFFD, SR
                SWAP    R4, R4
                AND     0x007F, R4
                MOVE    R4, @R2++
                SUB     1, R3
                RBRA    _PSX_IKD_L, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$KEY_IDX, R0
                MOVE    0x8000, @R0             ; hardware keymap_reset pulse
                RSUB    PSX_CDC_WAIT, 1
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_LOAD_KEYS: Load optional 32-byte /psx/keys.cfg if present on SD card.
; ----------------------------------------------------------------------------
PSX_LOAD_KEYS   INCRB
                RSUB    PSX_INIT_KEYMAP_DEF, 1
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_LK_RET, !Z

                MOVE    HANDLE_DEV, R8
                MOVE    PSX_TMP_FDH, R9
                MOVE    PSX_STR_KEYCFG, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    R10, R10
                RBRA    _PSX_LK_RET, !Z

                MOVE    PSX_TMP_FDH, R8
                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_HI, R0
                CMP     0, @R0
                RBRA    _PSX_LK_BAD, !Z
                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_LO, R0
                MOVE    @R0, R1
                SUB     32, R1
                RBRA    _PSX_LK_BAD, C

                ; Check 4-byte magic "P65K"
                MOVE    PSX_CFG_MAG, R0
                MOVE    4, R1
_PSX_LK_MAG     SYSCALL(f32_fread, 1)
                MOVE    R10, R10
                RBRA    _PSX_LK_BAD, !Z
                CMP     @R0++, R9
                RBRA    _PSX_LK_BAD, !Z
                SUB     1, R1
                RBRA    _PSX_LK_MAG, !Z

                ; Read 14 primary + 14 secondary validated key codes into RAM
                MOVE    PSX_KM_PRI, R0
                MOVE    28, R1
_PSX_LK_RD      SYSCALL(f32_fread, 1)
                MOVE    R10, R10
                RBRA    _PSX_LK_BAD, !Z
                CMP     127, R9
                RBRA    _PSX_LK_ST, Z
                MOVE    R9, R2
                SUB     80, R2
                RBRA    _PSX_LK_BAD, !C         ; invalid code in [80..255] != 127
_PSX_LK_ST      MOVE    R9, @R0++
                SUB     1, R1
                RBRA    _PSX_LK_RD, !Z

                SYSCALL(f32_fclose, 1)
                RSUB    PSX_INVAL_SDBUF, 1
                RSUB    PSX_PUSH_KEYMAP, 1
                RBRA    _PSX_LK_RET, 1

_PSX_LK_BAD     MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)
                RSUB    PSX_INVAL_SDBUF, 1
                RSUB    PSX_INIT_KEYMAP_DEF, 1
_PSX_LK_RET     DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_SAVE_KEYS: Overwrite existing 32-byte /psx/keys.cfg if present on SD.
; Output: R8 = 0 written & flushed, 1 file absent or SD error
; ----------------------------------------------------------------------------
PSX_SAVE_KEYS   INCRB
                RSUB    PSX_CHECK_SD, 1
                MOVE    R8, R8
                RBRA    _PSX_SK_FAIL, !Z

                MOVE    HANDLE_DEV, R8
                MOVE    PSX_TMP_FDH, R9
                MOVE    PSX_STR_KEYCFG, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    R10, R10
                RBRA    _PSX_SK_FAIL, !Z

                MOVE    PSX_TMP_FDH, R8
                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_HI, R0
                CMP     0, @R0
                RBRA    _PSX_SK_FCL, !Z
                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_LO, R0
                MOVE    @R0, R1
                SUB     32, R1
                RBRA    _PSX_SK_FCL, C

                MOVE    PSX_CFG_MAG, R0
                MOVE    4, R1
_PSX_SK_WM      MOVE    @R0++, R9
                SYSCALL(f32_fwrite, 1)
                MOVE    R9, R9
                RBRA    _PSX_SK_FCL, !Z
                SUB     1, R1
                RBRA    _PSX_SK_WM, !Z

                MOVE    PSX_KM_PRI, R0
                MOVE    28, R1
_PSX_SK_WD      MOVE    @R0++, R9
                SYSCALL(f32_fwrite, 1)
                MOVE    R9, R9
                RBRA    _PSX_SK_FCL, !Z
                SUB     1, R1
                RBRA    _PSX_SK_WD, !Z

                SYSCALL(f32_fflush, 1)
                MOVE    R9, R9
                RBRA    _PSX_SK_FCL, !Z
                SYSCALL(f32_fclose, 1)
                RSUB    PSX_INVAL_SDBUF, 1
                XOR     R8, R8
                RBRA    _PSX_SK_RET, 1

_PSX_SK_FCL     MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)
                RSUB    PSX_INVAL_SDBUF, 1
_PSX_SK_FAIL    MOVE    1, R8
_PSX_SK_RET     DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_FMT_KEY: Unpack 4-char key name into PSX_KEY_STR for code in R8.
; ----------------------------------------------------------------------------
PSX_FMT_KEY     INCRB
                MOVE    PSX_KEY_STR, R0
                MOVE    R8, R1
                SUB     80, R1
                RBRA    _PSX_FK_V, C
                MOVE    0x002D, R2              ; '-'
                MOVE    R2, @R0++
                MOVE    R2, @R0++
                MOVE    R2, @R0++
                MOVE    R2, @R0++
                RBRA    _PSX_FK_NUL, 1
_PSX_FK_V       MOVE    R8, R1
                AND     0xFFFD, SR
                SHL     1, R1
                ADD     PSX_KEY_TBL, R1
                MOVE    2, R2
_PSX_FK_W       MOVE    @R1++, R3
                MOVE    R3, R4
                AND     0xFFFD, SR
                SWAP    R4, R4
                AND     0x00FF, R4
                MOVE    R4, @R0++
                AND     0x00FF, R3
                MOVE    R3, @R0++
                SUB     1, R2
                RBRA    _PSX_FK_W, !Z
_PSX_FK_NUL     MOVE    0, @R0
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_DRAW_KROW: Draw one PSX button binding row R8 (0..13) on Y = 4 + R8.
; Preserves R8..R10.
; ----------------------------------------------------------------------------
PSX_DRAW_KROW   INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R8, R0                  ; R0 = row
                MOVE    4, R10
                ADD     R0, R10                 ; R10 = Y

                ; Cursor at X=2
                MOVE    PSX_REMAP_SEL, R1
                MOVE    PSX_STR_SPC2, R8
                CMP     R0, @R1
                RBRA    _PSX_DK_CUR, !Z
                MOVE    PSX_STR_CUR, R8
_PSX_DK_CUR     MOVE    2, R9
                RSUB    SCR$PRINTSTRXY, 1

                ; Clear & draw PSX button name at X=4
                MOVE    PSX_STR_CLR8, R8
                MOVE    4, R9
                RSUB    SCR$PRINTSTRXY, 1
                MOVE    PSX_BTN_NAMES, R1
                ADD     R0, R1
                MOVE    @R1, R8
                MOVE    4, R9
                RSUB    SCR$PRINTSTRXY, 1

                ; ": " at X=12, primary at X=14, " / " at X=18, secondary at X=21
                MOVE    PSX_STR_COL, R8
                MOVE    12, R9
                RSUB    SCR$PRINTSTRXY, 1

                MOVE    PSX_KM_PRI, R1
                ADD     R0, R1
                MOVE    @R1, R8
                RSUB    PSX_FMT_KEY, 1
                MOVE    PSX_KEY_STR, R8
                MOVE    14, R9
                RSUB    SCR$PRINTSTRXY, 1

                MOVE    PSX_STR_SLS, R8
                MOVE    18, R9
                RSUB    SCR$PRINTSTRXY, 1

                MOVE    PSX_KM_SEC, R1
                ADD     R0, R1
                MOVE    @R1, R8
                RSUB    PSX_FMT_KEY, 1
                MOVE    PSX_KEY_STR, R8
                MOVE    21, R9
                RSUB    SCR$PRINTSTRXY, 1
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_RM_STATUS: Clear status row (2, 19) and print string in R8.
; ----------------------------------------------------------------------------
PSX_RM_STATUS   INCRB
                MOVE    R8, @--SP
                MOVE    PSX_STR_RM_CLR, R8
                MOVE    2, R9
                MOVE    19, R10
                RSUB    SCR$PRINTSTRXY, 1
                MOVE    @SP++, R8
                MOVE    2, R9
                MOVE    19, R10
                RSUB    SCR$PRINTSTRXY, 1
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_REMAP_UI: Interactive full-screen PSX Pad 1 keybinding editor.
; ----------------------------------------------------------------------------
PSX_REMAP_UI    INCRB
                RSUB    SCR$OSM_OFF, 1
                RSUB    FRAME_FULLSCR, 1
                RSUB    SCR$OSM_M_ON, 1

                MOVE    PSX_REMAP_SEL, R0
                MOVE    0, @R0

                MOVE    PSX_STR_RM_TTL, R8
                MOVE    2, R9
                MOVE    1, R10
                RSUB    SCR$PRINTSTRXY, 1
                MOVE    PSX_STR_RM_HDR, R8
                MOVE    4, R9
                MOVE    2, R10
                RSUB    SCR$PRINTSTRXY, 1
                MOVE    PSX_STR_RM_FTR, R8
                MOVE    2, R9
                MOVE    21, R10
                RSUB    SCR$PRINTSTRXY, 1

                XOR     R8, R8
_PSX_RM_ALL     RSUB    PSX_DRAW_KROW, 1
                ADD     1, R8
                CMP     14, R8
                RBRA    _PSX_RM_ALL, !Z

_PSX_RM_LOOP    RSUB    PSX_SERVICE_TICK, 1
                RSUB    KEYB$SCAN, 1
                RSUB    KEYB$GETKEY, 1
                MOVE    R8, R8
                RBRA    _PSX_RM_LOOP, Z

                CMP     M2M$KEY_UP, R8
                RBRA    _PSX_RM_UP, Z
                CMP     M2M$KEY_DOWN, R8
                RBRA    _PSX_RM_DN, Z
                CMP     M2M$KEY_RETURN, R8
                RBRA    _PSX_RM_BIND, Z
                CMP     M2M$KEY_F1, R8
                RBRA    _PSX_RM_DEF, Z
                CMP     M2M$KEY_SPACE, R8
                RBRA    _PSX_RM_EXIT, Z
                CMP     M2M$KEY_RUNSTOP, R8
                RBRA    _PSX_RM_EXIT, Z
                RBRA    _PSX_RM_LOOP, 1

_PSX_RM_UP      MOVE    PSX_REMAP_SEL, R0
                CMP     0, @R0
                RBRA    _PSX_RM_LOOP, Z
                MOVE    @R0, R8
                SUB     1, @R0
                RSUB    PSX_DRAW_KROW, 1
                MOVE    @R0, R8
                RSUB    PSX_DRAW_KROW, 1
                RBRA    _PSX_RM_LOOP, 1

_PSX_RM_DN      MOVE    PSX_REMAP_SEL, R0
                CMP     13, @R0
                RBRA    _PSX_RM_LOOP, Z
                MOVE    @R0, R8
                ADD     1, @R0
                RSUB    PSX_DRAW_KROW, 1
                MOVE    @R0, R8
                RSUB    PSX_DRAW_KROW, 1
                RBRA    _PSX_RM_LOOP, 1

_PSX_RM_DEF     RSUB    PSX_INIT_KEYMAP_DEF, 1
                XOR     R8, R8
_PSX_RM_DRL     RSUB    PSX_DRAW_KROW, 1
                ADD     1, R8
                CMP     14, R8
                RBRA    _PSX_RM_DRL, !Z
                MOVE    PSX_STR_RM_DEF, R8
                RSUB    PSX_RM_STATUS, 1
                RBRA    _PSX_RM_LOOP, 1

                ; Live 80-key capture: remap_capture_en=1 FIRST, then M2M$CSR_KBD=1
_PSX_RM_BIND    MOVE    PSX_STR_RM_PRS, R8
                RSUB    PSX_RM_STATUS, 1

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_MOUSE_SHAD, R0
                MOVE    @R0, R1
                OR      0x0020, R1              ; remap_capture_en = 1 (forces pad_menu_lock=1)
                MOVE    PSX$MOUSE_CFG, R2
                MOVE    R1, @R2
                RSUB    PSX_CDC_WAIT, 1
                MOVE    M2M$CSR, R3
                OR      M2M$CSR_KBD, @R3
                MOVE    IO$CYC_MID, R1
                RSUB    PSX_SETTLE, 1           ; let M2M$CSR_KBD unmask the lock keys
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$KEY_SCAN, R4
                MOVE    @R1, R6
_PSX_RM_W0      RSUB    PSX_SERVICE_TICK, 1     ; keep CD/MC service alive during remap (A4)
                RSUB    PSX_SEL_WIN0, 1
                MOVE    @R4, R5
                AND     0x8000, R5              ; ensure previous key released (~2s timeout)
                RBRA    _PSX_RM_W1S, Z
                MOVE    @R1, R5
                SUB     R6, R5
                SUB     PSX$MC_DEBOUNCE, R5
                RBRA    _PSX_RM_TMO, !C
                RBRA    _PSX_RM_W0, 1

_PSX_RM_W1S     MOVE    @R1, R6
_PSX_RM_W1      RSUB    PSX_SERVICE_TICK, 1
                RSUB    PSX_SEL_WIN0, 1
                MOVE    @R4, R5
                MOVE    R5, R7
                AND     0x8000, R5              ; wait for next pressed key (~6s timeout)
                RBRA    _PSX_RM_GOT, !Z
                MOVE    @R1, R5
                SUB     R6, R5
                SUB     0x11E0, R5
                RBRA    _PSX_RM_TMO, !C
                RBRA    _PSX_RM_W1, 1

_PSX_RM_GOT     AND     0x007F, R7              ; R7 = captured key code (0..79)
                MOVE    @R1, R6
_PSX_RM_W2      RSUB    PSX_SERVICE_TICK, 1
                RSUB    PSX_SEL_WIN0, 1
                MOVE    @R4, R5
                AND     0x8000, R5              ; wait for release (~2s timeout)
                RBRA    _PSX_RM_TD, Z
                MOVE    @R1, R5
                SUB     R6, R5
                SUB     PSX$MC_DEBOUNCE, R5
                RBRA    _PSX_RM_TD, !C
                RBRA    _PSX_RM_W2, 1

_PSX_RM_TMO     MOVE    67, R7                  ; timeout -> treat as HELP cancel

                ; Safe teardown: clear M2M$CSR_KBD FIRST, wait CDC, then remap_capture_en=0
_PSX_RM_TD      AND     M2M$CSR_UN_KBD, @R3
                RSUB    PSX_CDC_WAIT, 1
                MOVE    @R0, @R2
                RSUB    KEYB$INIT, 1

                CMP     67, R7                  ; HELP cancels rebind
                RBRA    _PSX_RM_CAN, Z
                MOVE    R7, R5
                SUB     80, R5
                RBRA    _PSX_RM_CAN, !C

                MOVE    PSX_REMAP_SEL, R0
                MOVE    @R0, R6                 ; R6 = sel (0..13)
                MOVE    PSX_KM_PRI, R1
                ADD     R6, R1
                MOVE    R7, @R1
                MOVE    PSX_KM_SEC, R1
                ADD     R6, R1
                MOVE    127, @R1

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$KEY_IDX, R1
                MOVE    R6, @R1
                MOVE    0x7F00, R5
                OR      R7, R5
                MOVE    PSX$KEY_CFG, R1
                MOVE    R5, @R1
                RSUB    PSX_CDC_WAIT, 1

                MOVE    R6, R8
                RSUB    PSX_DRAW_KROW, 1
                MOVE    PSX_STR_RM_CLR, R8
                MOVE    2, R9
                MOVE    19, R10
                RSUB    SCR$PRINTSTRXY, 1
                RBRA    _PSX_RM_LOOP, 1

_PSX_RM_CAN     MOVE    PSX_STR_RM_CAN, R8
                RSUB    PSX_RM_STATUS, 1
                RBRA    _PSX_RM_LOOP, 1

_PSX_RM_EXIT    RSUB    PSX_SAVE_KEYS, 1
                MOVE    49, R8
                RSUB    PSX_CLR_ACTION, 1
                RSUB    OPTM_SHOW, 1
                RSUB    SCR$OSM_O_ON, 1
                DECRB
                RET

; ----------------------------------------------------------------------------
; Read-only strings and tables
; ----------------------------------------------------------------------------
PSX_STR_BIOS0   .ASCII_W "/psx/bios.bin"
PSX_STR_BIOS1   .ASCII_W "/psx/scph5501.bin"
PSX_STR_BIOS2   .ASCII_W "/psx/scph1001.bin"
PSX_BIOS_TAB    .DW     PSX_STR_BIOS0, PSX_STR_BIOS1, PSX_STR_BIOS2, 0

PSX_STR_MC_A    .ASCII_W "/psx/saves/card1_a.mcd"
PSX_STR_MC_B    .ASCII_W "/psx/saves/card1_b.mcd"
PSX_STR_MC_META .ASCII_W "/psx/saves/card1.meta"
PSX_STR_MC1     .ASCII_W "/psx/saves/card1.mcd"
PSX_STR_MC2     .ASCII_W "/psx/card1.mcd"
PSX_STR_BOOTCD  .ASCII_W "/psx/boot.p65"
PSX_STR_EXTP65  .ASCII_W ".P65"
PSX_STR_KEYCFG  .ASCII_W "/psx/keys.cfg"
PSX_CFG_MAG     .DW     0x0050, 0x0036, 0x0035, 0x004B ; "P65K"

; Default 14 (sec[14:8] | pri[6:0]) pairs matching e1_pad_mapper defaults
PSX_DEF_KM      .DW     0x0949, 0x0D07, 0x0A4A, 0x1202 ; Up(73/9), Dn(7/13), L(74/10), R(2/18)
                .DW     0x250C, 0x2A17, 0x2214, 0x211F ; Cross(12/37), Cir(23/42), Sq(20/34), Tri(31/33)
                .DW     0x7F3E, 0x7F0E, 0x7F38, 0x7F08 ; L1(62/-), R1(14/-), L2(56/-), R2(8/-)
                .DW     0x3C01, 0x4134                 ; Start(1/60), Select(52/65)

; Packed 80-key 4-char labels (2 ASCII chars/word, keys 0..79)
PSX_KEY_TBL     .DW     0x4445, 0x4C20, 0x5245, 0x5420, 0x5247, 0x4854, 0x4637, 0x2020 ; 0..3:  DEL  RET  RGHT F7
                .DW     0x4631, 0x2020, 0x4633, 0x2020, 0x4635, 0x2020, 0x444F, 0x574E ; 4..7:  F1   F3   F5   DOWN
                .DW     0x3320, 0x2020, 0x5720, 0x2020, 0x4120, 0x2020, 0x3420, 0x2020 ; 8..11: 3    W    A    4
                .DW     0x5A20, 0x2020, 0x5320, 0x2020, 0x4520, 0x2020, 0x4C53, 0x4846 ; 12..15: Z   S    E    LSHF
                .DW     0x3520, 0x2020, 0x5220, 0x2020, 0x4420, 0x2020, 0x3620, 0x2020 ; 16..19: 5   R    D    6
                .DW     0x4320, 0x2020, 0x4620, 0x2020, 0x5420, 0x2020, 0x5820, 0x2020 ; 20..23: C   F    T    X
                .DW     0x3720, 0x2020, 0x5920, 0x2020, 0x4720, 0x2020, 0x3820, 0x2020 ; 24..27: 7   Y    G    8
                .DW     0x4220, 0x2020, 0x4820, 0x2020, 0x5520, 0x2020, 0x5620, 0x2020 ; 28..31: B   H    U    V
                .DW     0x3920, 0x2020, 0x4920, 0x2020, 0x4A20, 0x2020, 0x3020, 0x2020 ; 32..35: 9   I    J    0
                .DW     0x4D20, 0x2020, 0x4B20, 0x2020, 0x4F20, 0x2020, 0x4E20, 0x2020 ; 36..39: M   K    O    N
                .DW     0x2B20, 0x2020, 0x5020, 0x2020, 0x4C20, 0x2020, 0x2D20, 0x2020 ; 40..43: +   P    L    -
                .DW     0x2E20, 0x2020, 0x3A20, 0x2020, 0x4020, 0x2020, 0x2C20, 0x2020 ; 44..47: .   :    @    ,
                .DW     0x4742, 0x5020, 0x2A20, 0x2020, 0x3B20, 0x2020, 0x484F, 0x4D45 ; 48..51: GBP *    ;    HOME
                .DW     0x5253, 0x4846, 0x3D20, 0x2020, 0x5550, 0x4152, 0x2F20, 0x2020 ; 52..55: RSHF =   UPAR /
                .DW     0x3120, 0x2020, 0x4C46, 0x4152, 0x4354, 0x524C, 0x3220, 0x2020 ; 56..59: 1   LFAR CTRL 2
                .DW     0x5350, 0x4320, 0x433D, 0x2020, 0x5120, 0x2020, 0x5354, 0x4F50 ; 60..63: SPC C=   Q    STOP
                .DW     0x4E4F, 0x5343, 0x5441, 0x4220, 0x414C, 0x5420, 0x4845, 0x4C50 ; 64..67: NOSC TAB ALT  HELP
                .DW     0x4639, 0x2020, 0x4631, 0x3120, 0x4631, 0x3320, 0x4553, 0x4320 ; 68..71: F9  F11  F13  ESC
                .DW     0x4341, 0x5053, 0x5550, 0x2020, 0x4C45, 0x4654, 0x4B37, 0x3520 ; 72..75: CAPS UP  LEFT K75
                .DW     0x4B37, 0x3620, 0x4B37, 0x3720, 0x4B37, 0x3820, 0x4B37, 0x3920 ; 76..79: K76 K77  K78  K79

PSX_BN_0        .ASCII_W "Up"
PSX_BN_1        .ASCII_W "Down"
PSX_BN_2        .ASCII_W "Left"
PSX_BN_3        .ASCII_W "Right"
PSX_BN_4        .ASCII_W "Cross"
PSX_BN_5        .ASCII_W "Circle"
PSX_BN_6        .ASCII_W "Square"
PSX_BN_7        .ASCII_W "Triangle"
PSX_BN_8        .ASCII_W "L1"
PSX_BN_9        .ASCII_W "R1"
PSX_BN_10       .ASCII_W "L2"
PSX_BN_11       .ASCII_W "R2"
PSX_BN_12       .ASCII_W "Start"
PSX_BN_13       .ASCII_W "Select"
PSX_BTN_NAMES   .DW     PSX_BN_0, PSX_BN_1, PSX_BN_2, PSX_BN_3, PSX_BN_4, PSX_BN_5, PSX_BN_6
                .DW     PSX_BN_7, PSX_BN_8, PSX_BN_9, PSX_BN_10, PSX_BN_11, PSX_BN_12, PSX_BN_13

PSX_STR_RM_TTL  .ASCII_W "PSX Pad 1 Key Remapping"
PSX_STR_RM_HDR  .ASCII_W "Button     Pri  / Sec"
PSX_STR_RM_FTR  .ASCII_W "Up/Dn:Sel Ret:Bind F1:Def Spc:Exit"
PSX_STR_RM_PRS  .ASCII_W "Press key (HELP=cancel)"
PSX_STR_RM_DEF  .ASCII_W "Defaults restored"
PSX_STR_RM_CAN  .ASCII_W "Cancelled"
PSX_STR_RM_CLR  .ASCII_W "                        "
PSX_STR_CUR     .ASCII_W "> "
PSX_STR_SPC2    .ASCII_W "  "
PSX_STR_CLR8    .ASCII_W "        "
PSX_STR_COL     .ASCII_W ": "
PSX_STR_SLS     .ASCII_W " / "

PSX_P65_MAGIC   .DW     0x3650, 0x4335, 0x3144, 0x0A0D ; "P65CD1\r\n" LE
                .DW     1, PSX$CD_HDR_LEN, PSX$CD_BYT_SEC

PSX_MSG_INIT    .ASCII_W "PSX: Initializing host firmware...\n"
PSX_MSG_BOOT    .ASCII_W "PSX: BIOS/MC/CD ready; boot released\n"
PSX_MSG_CDEXT   .ASCII_W "PSX: CD extents=0x"
PSX_MSG_MCFL    .ASCII_W "PSX: MC flush\n"
#ifdef PSX_VERBOSE_CD
PSX_MSG_SLOW    .ASCII_W "PSX: SLOW dt=0x"
PSX_MSG_SD      .ASCII_W " sd=0x"
PSX_MSG_LBA     .ASCII_W " lba=0x"
PSX_MSG_CD256   .ASCII_W "PSX: CD256 sum=0x"
PSX_MSG_MAX     .ASCII_W " max=0x"
PSX_MSG_SDMX    .ASCII_W " sdmx=0x"
PSX_MSG_MISS    .ASCII_W " miss=0x"
#endif
PSX_MSG_UR      .ASCII_W " ur=0x"
PSX_MSG_DBG     .ASCII_W "PSX: DBG st=0x"
PSX_MSG_FR      .ASCII_W " fr=0x"
PSX_MSG_RG      .ASCII_W " rg=0x"
PSX_MSG_M       .ASCII_W " m=0x"
PSX_MSG_CON     .ASCII_W " c=0x"
PSX_MSG_MP      .ASCII_W " p="
PSX_MSG_MS      .ASCII_W " s="
PSX_MSG_NL      .ASCII_W "\n"
PSX_DBG_TAB     .DW     PSX_MSG_DBG, PSX$WIN_CTRL, PSX$STAT
                .DW     PSX_MSG_FR, PSX$WIN_VID, PSX$VID_FCNT
                .DW     PSX_MSG_RG, PSX$WIN_CTRL, PSX$REF_GAP
                .DW     PSX_MSG_M, PSX$WIN_CTRL, PSX$CD_MISSCNT
                .DW     PSX_MSG_CON, PSX$WIN_CTRL, PSX$CD_CONSUME
                .DW     PSX_MSG_UR, PSX$WIN_CTRL, PSX$AUD_UR_LO
                .DW     PSX_MSG_MP, PSX$WIN_CTRL, PSX$MOUSE_POT
                .DW     PSX_MSG_MS, PSX$WIN_CTRL, PSX$MOUSE_DBG, 0

PSX_ERR_NODEV   .ASCII_W "PSX QNICE bridge (0x0110) missing"
PSX_ERR_SDMNT   .ASCII_W "SD card mount failed"
PSX_ERR_NOBIOS  .ASCII_W "Missing /psx/bios.bin"
PSX_ERR_BIOSZ   .ASCII_W "Invalid /psx/bios.bin size (need 512 KiB)"
PSX_ERR_BIOSIO  .ASCII_W "SD I/O error reading BIOS"
PSX_ERR_BIOSCRC .ASCII_W "BIOS SDRAM CRC-32 verify failed"
PSX_ERR_BRIDGE  .ASCII_W "PSX bridges did not drain"
PSX_ERR_P65     .ASCII_W "Invalid or unreadable .p65"
PSX_ERR_FRAG    .ASCII_W "Fragmented image, may stutter"
PSX_ERR_MCSAVE  .ASCII_W "MemCard 1 not saved"
PSX_STR_ANYKEY  .ASCII_W "Press any key"

#endif ; PSX_FW_CODE

#ifdef PSX_FW_VARS

PSX_CTRL_SHADOW .BLOCK  1
PSX_BIOS_AHI    .BLOCK  1
PSX_BIOS_REG    .BLOCK  1
PSX_BIOS_QW_LO  .BLOCK  1
PSX_BIOS_QW_HI  .BLOCK  1
PSX_WR_CRC_LO   .BLOCK  1
PSX_WR_CRC_HI   .BLOCK  1

; PSX_CD_OPEN..PSX_SD_MOUNTED: cleared together by PSX_INVALIDATE_SD
PSX_CD_OPEN     .BLOCK  1
PSX_CD_EXT_CNT  .BLOCK  1
PSX_CD_PF_REM   .BLOCK  1
PSX_MC_MODE     .BLOCK  1
PSX_MC_HAS_META .BLOCK  1
PSX_MC_ACTIVE   .BLOCK  1
PSX_MC_ARMED    .BLOCK  1
PSX_SD_MOUNTED  .BLOCK  1
PSX_CD_POS_VALID .BLOCK 1
PSX_CD_GEN      .BLOCK  1
PSX_CD_SLOT     .BLOCK  1
PSX_CD_LEAD_LO  .BLOCK  1
PSX_CD_LEAD_HI  .BLOCK  1
PSX_CD_PF_LO    .BLOCK  1
PSX_CD_PF_HI    .BLOCK  1
PSX_CD_ANCH_LO  .BLOCK  1
PSX_CD_ANCH_HI  .BLOCK  1
PSX_CD_LAST_CON .BLOCK  1
PSX_CD_SD_VALID .BLOCK  1
PSX_CD_SD_LBA_L .BLOCK  1
PSX_CD_SD_LBA_H .BLOCK  1
PSX_CD_FSEC_CUR_L .BLOCK 1
PSX_CD_FSEC_CUR_H .BLOCK 1
#ifdef PSX_VERBOSE_CD
PSX_CD_SEC_T0   .BLOCK  1
PSX_CD_SD_T0    .BLOCK  1
PSX_CD_SEC_SDMX .BLOCK  1
PSX_CD_STAT_CNT .BLOCK  1
PSX_CD_STAT_SUM .BLOCK  1
PSX_CD_STAT_MAX .BLOCK  1
PSX_CD_SD_MAX   .BLOCK  1
#endif
PSX_CD_SPC_SH   .BLOCK  1
PSX_CD_SPC_MSK  .BLOCK  1
PSX_CD_FSEC_LO  .BLOCK  1
PSX_CD_FSEC_HI  .BLOCK  1
PSX_CD_EXT_PTR  .BLOCK  1
PSX_CD_EXT_TBL  .BLOCK  512

PSX_MC_TIME     .BLOCK  1
PSX_TMP_GEN     .BLOCK  1
PSX_IN_TICK     .BLOCK  1
PSX_OSM_WAS_OPEN .BLOCK 1
PSX_SD_ID       .BLOCK  1
PSX_SD_FAILS    .BLOCK  1
PSX_SD_MUX      .BLOCK  1
PSX_MOUSE_SHAD  .BLOCK  1
PSX_REMAP_SEL   .BLOCK  1
PSX_KM_PRI      .BLOCK  14
PSX_KM_SEC      .BLOCK  14
PSX_KEY_STR     .BLOCK  5

PSX_MC_META_BUF .BLOCK  8
PSX_TMP_FDH     .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_CD_FDH      .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_MC_FDH_A    .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_MC_FDH_B    .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_MC_META_FDH .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_MC_TAG      .BLOCK  1               ; survives a reset, see _PSX_IM_LOAD

#endif ; PSX_FW_VARS
