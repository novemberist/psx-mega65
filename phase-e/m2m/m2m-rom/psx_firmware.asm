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

PSX$MAGIC       .EQU    0x7000
PSX$VERSION     .EQU    0x7001
PSX$CTRL        .EQU    0x7002
PSX$STAT        .EQU    0x7003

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

PSX$MC_CMD      .EQU    0x7030
PSX$MC_STAT     .EQU    0x7031

; Control bit masks (PSX$CTRL)
PSX$CTRL_INIT   .EQU    0x0784          ; boot default: reset_hold=1, EU BIOS, cd_reg=3, pad1=1
PSX$CTRL_LDR    .EQU    0x0002
PSX$CTRL_RST    .EQU    0x0004
PSX$CTRL_HASCD  .EQU    0x0008
PSX$CTRL_LID    .EQU    0x0010
PSX$CTRL_MC_MNT .EQU    0x0800
PSX$CTRL_MC_AVL .EQU    0x1000
PSX$CTRL_RPULSE .EQU    0x2000

; Status bit masks (PSX$STAT)
PSX$STAT_CINIT  .EQU    0x0001
PSX$STAT_BIDLE  .EQU    0x0002
PSX$STAT_VDRAIN .EQU    0x0004
PSX$STAT_CDCBUS .EQU    0x0040
PSX$STAT_CDTBUS .EQU    0x0080
PSX$STAT_CDMISS .EQU    0x0100
PSX$STAT_LOCKED .EQU    0x8000

; Constants
PSX$CD_WORDS    .EQU    1176
PSX$CD_BYT_SEC  .EQU    2352
PSX$CD_HDR_LEN  .EQU    4096
PSX$MC_DEBOUNCE .EQU    0x05F6          ; ~2 seconds @ 50 MHz IO$CYC_MID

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
                CMP     0, R5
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
                CMP     0, R10
                RBRA    _PSX_FRW_RET, !Z
                MOVE    R9, R4
                AND     0x00FF, R4
                SYSCALL(f32_fread, 1)
                CMP     0, R10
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
                CMP     0, R5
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
                CMP     0, R10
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

_PSX_RB_TOP     CMP     0, R12
                RBRA    _PSX_RB_OK, Z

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
                CMP     0, R5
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
                AND     0x00FF, R5
                AND     0x00FF, R6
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
                CMP     0, R10
                RBRA    _PSX_RB_RET, !Z
                MOVE    R9, @R11++
                SUB     1, R12
                RBRA    _PSX_RB_TOP, 1

_PSX_RB_OK      XOR     R10, R10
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

_PSX_WB_TOP     CMP     0, R12
                RBRA    _PSX_WB_OK, Z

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
                CMP     0, R5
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
                CMP     0, R10
                RBRA    _PSX_WB_RET, !Z
                SUB     1, R12
                RBRA    _PSX_WB_TOP, 1

_PSX_WB_OK      XOR     R10, R10
_PSX_WB_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                DECRB
                RET

; ----------------------------------------------------------------------------
; Wait while PSX_STAT has mask in R8 != 0 (e.g. cd_commit_busy, cd_toc_busy).
; ----------------------------------------------------------------------------
PSX_WAIT_ST_CLR INCRB
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$STAT, R0
_PSX_WSC_LP     MOVE    @R0, R1
                AND     R8, R1
                RBRA    _PSX_WSC_LP, !Z
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_LOAD_BIOS: Load /psx/bios.bin (or fallback) into SDRAM @ 0x100000 & CRC
; Returns R8 = 0 on OK, else ptr to error str; R9 = error code
; ----------------------------------------------------------------------------
PSX_LOAD_BIOS   INCRB
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                ; Try candidate paths into PSX_TMP_FDH
                MOVE    PSX_BIOS_TAB, R0
_PSX_LB_TRY     MOVE    @R0++, R10
                CMP     0, R10
                RBRA    _PSX_LB_NF, Z
                MOVE    HANDLE_DEV, R8
                MOVE    PSX_TMP_FDH, R9
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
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

                ; Reset hardware CRC and set target QWORD address 0x100000 (bank 0)
                MOVE    PSX$LDR_CMD, R6
                MOVE    0x0004, @R6
                MOVE    PSX$LDR_ALO, R6
                MOVE    0x0000, @R6
                MOVE    PSX$LDR_AHI, R6
                MOVE    0x0010, @R6

                ; Upload QWORD loop (count in R4:R5)
                MOVE    R4, R11                 ; hi count
                MOVE    R5, R12                 ; lo count
                MOVE    PSX_TMP_FDH, R8
_PSX_LB_WRLP    CMP     0, R11
                RBRA    _PSX_LB_WRDO, !Z
                CMP     0, R12
                RBRA    _PSX_LB_WRDN, Z
_PSX_LB_WRDO    RSUB    PSX_F32_RD_W, 1
                CMP     0, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D0, R6
                MOVE    R9, @R6
                RSUB    PSX_F32_RD_W, 1
                CMP     0, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D1, R6
                MOVE    R9, @R6
                RSUB    PSX_F32_RD_W, 1
                CMP     0, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D2, R6
                MOVE    R9, @R6
                RSUB    PSX_F32_RD_W, 1
                CMP     0, R10
                RBRA    _PSX_LB_IOERR, !Z
                MOVE    PSX$LDR_D3, R6
                MOVE    R9, @R6

                MOVE    PSX$LDR_CMD, R6
                MOVE    0x0003, @R6             ; write + auto-inc
_PSX_LB_WBUSY   MOVE    @R6, R7
                AND     0x0001, R7
                RBRA    _PSX_LB_WBUSY, !Z

                SUB     1, R12
                SUBC    0, R11
                RBRA    _PSX_LB_WRLP, 1

                ; Read back uploaded region from SDRAM 0x100000 and verify CRC-32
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
                MOVE    0x0010, @R6

                MOVE    PSX_BIOS_QW_HI, R6
                MOVE    @R6, R11
                MOVE    PSX_BIOS_QW_LO, R6
                MOVE    @R6, R12
_PSX_LB_RDLP    CMP     0, R11
                RBRA    _PSX_LB_RDDO, !Z
                CMP     0, R12
                RBRA    _PSX_LB_RDDN, Z
_PSX_LB_RDDO    MOVE    PSX$LDR_CMD, R6
                MOVE    0x0002, @R6             ; read + auto-inc
_PSX_LB_RBUSY   MOVE    @R6, R7
                AND     0x0001, R7
                RBRA    _PSX_LB_RBUSY, !Z
                SUB     1, R12
                SUBC    0, R11
                RBRA    _PSX_LB_RDLP, 1

_PSX_LB_RDDN    MOVE    PSX_CTRL_SHADOW, R6
                MOVE    PSX$CTRL_LDR, R7
                NOT     R7, R7
                AND     R7, @R6
                RSUB    PSX_WRITE_CTRL, 1

                MOVE    PSX_TMP_FDH, R8
                SYSCALL(f32_fclose, 1)

                ; Compare WR_CRC == RD_CRC
                MOVE    PSX_WR_CRC_LO, R6
                MOVE    PSX$LDR_RCRC_LO, R7
                CMP     @R6, @R7
                RBRA    _PSX_LB_CRCERR, !Z
                MOVE    PSX_WR_CRC_HI, R6
                MOVE    PSX$LDR_RCRC_HI, R7
                CMP     @R6, @R7
                RBRA    _PSX_LB_CRCERR, !Z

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
                MOVE    PSX$CTRL_LDR, R7
                NOT     R7, R7
                AND     R7, @R6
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
; Output: R10 = 0 on OK (valid 128 KiB), nonzero on miss/wrong size (auto-closed)
; ----------------------------------------------------------------------------
PSX_OPEN_MC     INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R11, @--SP
                MOVE    R9, R0                  ; save FDH in R0
                MOVE    HANDLE_DEV, R8
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _PSX_OM_RET, !Z

                ; Size must equal 131072 bytes (0x0002_0000)
                MOVE    R0, R1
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
                MOVE    0xE201, R10

_PSX_OM_RET     MOVE    @SP++, R11
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_INIT_MC: Detect card1_a/b.mcd (or card1.mcd), set MC mounted, and upload
;              128 sectors (128 KiB) into d3_memcard_store if present.
; ----------------------------------------------------------------------------
PSX_INIT_MC     INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                MOVE    PSX_MC_MODE, R0
                MOVE    0, @R0

                ; Try dual A/B first
                MOVE    PSX_MC_FDH_A, R9
                MOVE    PSX_STR_MC_A, R10
                RSUB    PSX_OPEN_MC, 1
                CMP     0, R10
                RBRA    _PSX_IM_TRY1, !Z
                MOVE    PSX_MC_FDH_B, R9
                MOVE    PSX_STR_MC_B, R10
                RSUB    PSX_OPEN_MC, 1
                CMP     0, R10
                RBRA    _PSX_IM_DUAL, Z
                MOVE    PSX_MC_FDH_A, R8
                SYSCALL(f32_fclose, 1)

_PSX_IM_TRY1    MOVE    PSX_MC_FDH_A, R9
                MOVE    PSX_STR_MC1, R10
                RSUB    PSX_OPEN_MC, 1
                CMP     0, R10
                RBRA    _PSX_IM_SING, Z
                MOVE    PSX_MC_FDH_A, R9
                MOVE    PSX_STR_MC2, R10
                RSUB    PSX_OPEN_MC, 1
                CMP     0, R10
                RBRA    _PSX_IM_CTRL, !Z
_PSX_IM_SING    MOVE    PSX_MC_MODE, R0
                MOVE    1, @R0
                RBRA    _PSX_IM_CTRL, 1

_PSX_IM_DUAL    MOVE    PSX_MC_MODE, R0
                MOVE    2, @R0

_PSX_IM_CTRL    MOVE    PSX_CTRL_SHADOW, R0
                OR      PSX$CTRL_MC_MNT, @R0
                OR      PSX$CTRL_MC_AVL, @R0
                RSUB    PSX_WRITE_CTRL, 1

                MOVE    PSX_MC_MODE, R0
                CMP     0, @R0
                RBRA    _PSX_IM_DONE, Z

                ; Issue host_load_req (bit 0) and stream 128 sectors x 512 words
                MOVE    PSX$MC_CMD, R1
                MOVE    PSX$MC_STAT, R5
                XOR     R6, R6                  ; expected mc1_lba_q << 9
                MOVE    0x0001, @R1
                MOVE    128, R11                ; 128 sectors
                MOVE    PSX_MC_FDH_A, R8
                MOVE    M2M$RAMROM_4KWIN, R2

_PSX_IM_SECLP   RSUB    PSX_SEL_WIN0, 1
_PSX_IM_WRD     MOVE    @R5, R3
                AND     0xFE01, R3              ; {mc1_lba_q[6:0], ..., mc1_rd_q}
                MOVE    R6, R7
                OR      0x0001, R7
                CMP     R3, R7
                RBRA    _PSX_IM_WRD, !Z

                MOVE    PSX$WIN_MC, @R2         ; select Window 2
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    512, R10
                RSUB    PSX_F32_RD_BLK, 1
                CMP     0, R10
                RBRA    _PSX_IM_IOERR, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    0x0010, @R1             ; xfer_start
_PSX_IM_WXF     MOVE    @R1, R3
                AND     0x0004, R3              ; mc_xfer_busy
                RBRA    _PSX_IM_WXF, !Z

                ADD     0x0200, R6
                SUB     1, R11
                RBRA    _PSX_IM_SECLP, !Z
                RBRA    _PSX_IM_DONE, 1

_PSX_IM_IOERR   MOVE    PSX_MC_MODE, R0
                MOVE    0, @R0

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
                MOVE    R12, @--SP

                MOVE    PSX_MC_MODE, R0
                CMP     0, @R0
                RBRA    _PSX_FM_DONE, Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_MC_FDH_A, R8
                CMP     2, @R0
                RBRA    _PSX_FM_SEEK, !Z
                MOVE    PSX$MC_STAT, R1
                MOVE    @R1, R1
                AND     0x0010, R1              ; active_copy == 0 -> write card1_b
                RBRA    _PSX_FM_SEEK, !Z
                MOVE    PSX_MC_FDH_B, R8

_PSX_FM_SEEK    XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _PSX_FM_DONE, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_CMD, R1
                MOVE    PSX$MC_STAT, R5
                XOR     R6, R6                  ; expected mc1_lba_q << 9
                MOVE    0x0002, @R1             ; mc_save_req

                MOVE    128, R11
                MOVE    M2M$RAMROM_4KWIN, R2

_PSX_FM_SECLP   RSUB    PSX_SEL_WIN0, 1
_PSX_FM_WWR     MOVE    @R5, R3
                AND     0xFE02, R3              ; {mc1_lba_q[6:0], ..., mc1_wr_q}
                MOVE    R6, R7
                OR      0x0002, R7
                CMP     R3, R7
                RBRA    _PSX_FM_WWR, !Z

_PSX_FM_GOTWR   MOVE    0x0010, @R1             ; xfer_start (core -> bounce RAM)
_PSX_FM_WXF     MOVE    @R1, R3
                AND     0x0004, R3              ; mc_xfer_busy
                RBRA    _PSX_FM_WXF, !Z

                MOVE    PSX$WIN_MC, @R2         ; select Window 2
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    512, R10
                RSUB    PSX_F32_WR_BLK, 1
                CMP     0, R10
                RBRA    _PSX_FM_ABORT, !Z

                ADD     0x0200, R6
                SUB     1, R11
                RBRA    _PSX_FM_SECLP, !Z

                SYSCALL(f32_fflush, 1)
                CMP     0, R9
                RBRA    _PSX_FM_ABORT, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_CMD, R1
                MOVE    0x0004, @R1             ; mc_save_commit
                RBRA    _PSX_FM_DONE, 1

_PSX_FM_ABORT   SYSCALL(f32_fflush, 1)
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$MC_CMD, R1
                MOVE    0x0008, @R1             ; mc_save_abort

_PSX_FM_DONE    MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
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

                CMP     0, R1
                RBRA    _PSX_LS_SEEK, Z
                MOVE    IO$EAE_OPERAND_0, R2
                MOVE    R1, @R2++
                MOVE    PSX$CD_BYT_SEC, @R2
                MOVE    EAE$MULU, @R3
_PSX_LS_EAE2    MOVE    @R3, R4
                AND     0x8000, R4
                RBRA    _PSX_LS_EAE2, !Z
                MOVE    IO$EAE_RESULT_LO, R4
                ADD     @R4, R6                 ; hi_16(lba_hi * 2352) folded into pos_hi

_PSX_LS_SEEK    MOVE    PSX_CD_FDH, R8
                MOVE    R8, R2
                ADD     FAT32$FDH_ACCESS_LO, R2
                CMP     @R2, R5
                RBRA    _PSX_LS_DOSEEK, !Z
                MOVE    R8, R2
                ADD     FAT32$FDH_ACCESS_HI, R2
                CMP     @R2, R6
                RBRA    _PSX_LS_SEEKOK, Z

_PSX_LS_DOSEEK  MOVE    R5, R9
                MOVE    R6, R10
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _PSX_LS_ERR, !Z
_PSX_LS_SEEKOK

                ; Wait until cd_commit_busy clears before selecting slot & filling Window 1
                MOVE    PSX$STAT_CDCBUS, R8
                RSUB    PSX_WAIT_ST_CLR, 1

                MOVE    PSX_CD_SLOT, R2
                MOVE    @R2, R3
                AND     0x001F, R3
                MOVE    PSX_CD_GEN, R4
                MOVE    @R4, R5
                SWAP    R5, R5
                AND     0x0F00, R5
                OR      R3, R5
                MOVE    PSX$CD_SLOT_SEL, R4
                MOVE    R5, @R4

                ; Stream 1176 words directly into Window 1 (PSX$WIN_CD)
                MOVE    M2M$RAMROM_4KWIN, R2
                MOVE    PSX$WIN_CD, @R2
                MOVE    PSX_CD_FDH, R8
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    PSX$CD_WORDS, R10
                RSUB    PSX_F32_RD_BLK, 1
                CMP     0, R10
                RBRA    _PSX_LS_ERR2, !Z

                ; Switch back to Window 0 and commit LBA (R0=lo, R1=hi)
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$CD_LBA_LO, R4
                MOVE    R0, @R4
                MOVE    PSX$CD_LBA_HI, R4
                MOVE    R1, @R4

                ; Wait for commit acceptance & advance rolling slot index (0..31)
                MOVE    PSX$STAT_CDCBUS, R8
                RSUB    PSX_WAIT_ST_CLR, 1
                MOVE    PSX_CD_SLOT, R2
                ADD     1, @R2
                AND     0x001F, @R2

                XOR     R8, R8
                RBRA    _PSX_LS_RET, 1

_PSX_LS_ERR2    RSUB    PSX_SEL_WIN0, 1
_PSX_LS_ERR     MOVE    1, R8
_PSX_LS_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_OPEN_CD: Open .p65 path in R10 (on HANDLE_DEV), verify P65CD1 header,
;              invalidate CD ring, stream 400 TOC words, preload LBA 150..165.
; Output: R8 = 0 on OK, nonzero on open/header failure.
; ----------------------------------------------------------------------------
PSX_OPEN_CD     INCRB
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP

                ; Close any previous disc first
                MOVE    PSX_CD_OPEN, R0
                CMP     0, @R0
                RBRA    _PSX_OC_OPEN, Z
                MOVE    0, @R0
                MOVE    PSX_CD_FDH, R8
                SYSCALL(f32_fclose, 1)

_PSX_OC_OPEN    MOVE    HANDLE_DEV, R8
                MOVE    PSX_CD_FDH, R9
                XOR     R11, R11                ; separator "/"
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _PSX_OC_FAIL, !Z

                ; Verify P65CD1\r\n magic (4 words), version=1, hdr=4096, sec=2352
                MOVE    PSX_CD_FDH, R8
                MOVE    PSX_P65_MAGIC, R0
                MOVE    4, R11
_PSX_OC_MAG     RSUB    PSX_F32_RD_W, 1
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                CMP     R9, @R0++
                RBRA    _PSX_OC_BAD, !Z
                SUB     1, R11
                RBRA    _PSX_OC_MAG, !Z

                RSUB    PSX_F32_RD_W, 1         ; version == 1
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                CMP     1, R9
                RBRA    _PSX_OC_BAD, !Z

                RSUB    PSX_F32_RD_W, 1         ; header == 4096
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                CMP     PSX$CD_HDR_LEN, R9
                RBRA    _PSX_OC_BAD, !Z

                RSUB    PSX_F32_RD_W, 1         ; sector == 2352
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                CMP     PSX$CD_BYT_SEC, R9
                RBRA    _PSX_OC_BAD, !Z

                RSUB    PSX_F32_RD_W, 1         ; track count 1..99
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                CMP     0, R9
                RBRA    _PSX_OC_BAD, Z

                RSUB    PSX_F32_RD_W, 1         ; leadout_lo
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                MOVE    PSX_CD_LEAD_LO, R0
                MOVE    R9, @R0
                RSUB    PSX_F32_RD_W, 1         ; leadout_hi
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                MOVE    PSX_CD_LEAD_HI, R0
                MOVE    R9, @R0

                ; Increment ring generation (1..15) and reset slot cursor to 0
                MOVE    PSX_CD_GEN, R0
                ADD     1, @R0
                AND     0x000F, @R0
                CMP     0, @R0
                RBRA    _PSX_OC_GENOK, !Z
                MOVE    1, @R0
_PSX_OC_GENOK   MOVE    PSX_CD_SLOT, R1
                MOVE    0, @R1

                ; Invalidate ring: wait !cd_commit_busy, set gen|inv, commit 0
                MOVE    PSX$STAT_CDCBUS, R8
                RSUB    PSX_WAIT_ST_CLR, 1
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
                MOVE    PSX$STAT_CDCBUS, R8
                RSUB    PSX_WAIT_ST_CLR, 1

                ; Seek to 0x0040 and stream 400 x 32-bit TOC words
                MOVE    PSX_CD_FDH, R8
                MOVE    0x0040, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _PSX_OC_BAD, !Z

                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$CD_TOC_ADDR, R0
                MOVE    0, @R0
                XOR     R12, R12                ; word idx 0..399
_PSX_OC_TOCLP   MOVE    PSX$STAT_CDTBUS, R8
                RSUB    PSX_WAIT_ST_CLR, 1
                MOVE    PSX_CD_FDH, R8
                RSUB    PSX_F32_RD_W, 1
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
                MOVE    R9, R1                  ; low 16b
                RSUB    PSX_F32_RD_W, 1
                CMP     0, R10
                RBRA    _PSX_OC_BAD, !Z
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
                CMP     0, R1
                RBRA    _PSX_OC_PREDN, Z
_PSX_OC_PREGO   MOVE    R11, R8
                XOR     R9, R9
                RSUB    PSX_LOAD_SECTOR, 1
                CMP     0, R8
                RBRA    _PSX_OC_BAD, !Z
                ADD     1, R11
                SUB     1, R12
                RBRA    _PSX_OC_PRELP, !Z

_PSX_OC_PREDN   MOVE    PSX_CD_OPEN, R0
                MOVE    1, @R0
                MOVE    PSX_CD_PF_REM, R0
                MOVE    0, @R0
                MOVE    PSX_CTRL_SHADOW, R0
                OR      PSX$CTRL_HASCD, @R0
                MOVE    PSX$CTRL_LID, R1
                NOT     R1, R1
                AND     R1, @R0
                RSUB    PSX_WRITE_CTRL, 1
                XOR     R8, R8
                RBRA    _PSX_OC_RET, 1

_PSX_OC_BAD     MOVE    PSX_CD_FDH, R8
                SYSCALL(f32_fclose, 1)
_PSX_OC_FAIL    MOVE    1, R8

_PSX_OC_RET     MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; PSX_SYNC_BIOS_REG: Read OSD group items 32/33/34 (M2M$CFM_DATA bank 2) and
;                    apply reg_ctrl[7:6] (EU=2, US=1, JP=0).
; ----------------------------------------------------------------------------
PSX_SYNC_REG    INCRB
                ; items 32..34 are word 2 bits 0,1,2 of M2M$CFM_DATA
                MOVE    M2M$CFM_ADDR, R0
                MOVE    2, @R0
                MOVE    M2M$CFM_DATA, R1
                MOVE    @R1, R2
                MOVE    2, R3                   ; default EU
                AND     0x0002, R2              ; bit 1 = item 33 (US)
                RBRA    _PSX_SR_US, !Z
                MOVE    @R1, R2
                AND     0x0004, R2              ; bit 2 = item 34 (JP)
                RBRA    _PSX_SR_APPLY, Z
                XOR     R3, R3                  ; JP = 0
                RBRA    _PSX_SR_APPLY, 1
_PSX_SR_US      MOVE    1, R3                   ; US = 1
_PSX_SR_APPLY   AND     0xFFFD, SR              ; clear X before SHL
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

                ; Initialize ctrl shadow (core held in reset)
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    PSX$CTRL_INIT, @R0
                MOVE    PSX_CD_OPEN, R0
                MOVE    0, @R0
                MOVE    PSX_MC_MODE, R0
                MOVE    0, @R0
                MOVE    PSX_MC_ARMED, R0
                MOVE    0, @R0
                MOVE    PSX_IN_TICK, R0
                MOVE    0, @R0
                MOVE    PSX_CD_GEN, R0
                MOVE    0, @R0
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
_PSX_PS_WSTL    MOVE    @R0, R1
                MOVE    0x8001, R2              ; b1_locked | ctrl_initialized
                AND     R2, R1
                CMP     R2, R1
                RBRA    _PSX_PS_WSTL, !Z

                ; Ensure HANDLE_DEV SD card FAT32 is mounted (unless already mounted)
                MOVE    HANDLE_DEV, R8
                CMP     0, @R8
                RBRA    _PSX_PS_SD_OK, !Z
                RSUB    WAIT_FOR_SD, 1
                MOVE    1, R9
                SYSCALL(f32_mnt_sd, 1)
                CMP     0, R9
                RBRA    _PSX_PS_SD_OK, Z
                MOVE    PSX_ERR_SDMNT, R8
                RBRA    _PSX_PS_RET, 1

                ; 1. Upload & verify PSX BIOS (mandatory!)
_PSX_PS_SD_OK   RSUB    PSX_LOAD_BIOS, 1
                CMP     0, R8
                RBRA    _PSX_PS_RET, !Z

                ; 2. Apply BIOS Region OSD selection & initialize Memory Card 1
                RSUB    PSX_SYNC_REG, 1
                RSUB    PSX_INIT_MC, 1

                ; 3. Optional /psx/boot.p65 autostart (OK if absent)
                MOVE    PSX_STR_BOOTCD, R10
                RSUB    PSX_OPEN_CD, 1

                ; 4. Wait until CPU/VRAM bridges are idle & drained before releasing reset
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX$STAT, R0
_PSX_PS_WBRI    MOVE    @R0, R1
                MOVE    0x0006, R2              ; bridges_idle | vram_drained
                AND     R2, R1
                CMP     R2, R1
                RBRA    _PSX_PS_WBRI, !Z

                ; 5. Deassert core_reset_req and emit 32-cycle clean boot pulse
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    PSX$CTRL_RST, R1
                NOT     R1, R1
                AND     R1, @R0
                MOVE    @R0, R2
                OR      PSX$CTRL_RPULSE, R2
                MOVE    PSX$CTRL, R3
                MOVE    R2, @R3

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

                MOVE    SD_CHANGED, R1
                CMP     0, @R1
                RBRA    _PSX_TK_EXIT, !Z
                MOVE    HANDLE_DEV, R1
                CMP     0, @R1
                RBRA    _PSX_TK_EXIT, Z

                RSUB    PSX_SEL_WIN0, 1

                ; 1. CD ring miss & prefetch handling
                MOVE    PSX_CD_OPEN, R2
                CMP     0, @R2
                RBRA    _PSX_TK_MC, Z
                MOVE    PSX_CTRL_SHADOW, R2
                MOVE    @R2, R2
                AND     PSX$CTRL_LID, R2
                RBRA    _PSX_TK_MC, !Z

                MOVE    PSX$STAT, R3
                MOVE    @R3, R4
                AND     PSX$STAT_CDMISS, R4
                RBRA    _PSX_TK_PF, Z

                ; Miss pending! Read miss LBA & load immediately
                MOVE    PSX$CD_MISS_LO, R5
                MOVE    @R5, R8
                MOVE    PSX$CD_MISS_HI, R5
                MOVE    @R5, R9
                ; Bounds check lba < leadout
                MOVE    PSX_CD_LEAD_LO, R5
                MOVE    @R5, R6
                MOVE    PSX_CD_LEAD_HI, R5
                MOVE    @R5, R7
                SUB     R8, R6
                SUBC    R9, R7
                RBRA    _PSX_TK_EXIT, C
                RBRA    _PSX_TK_MGO, !Z
                CMP     0, R6
                RBRA    _PSX_TK_EXIT, Z

_PSX_TK_MGO     MOVE    R8, R6                  ; save lba_lo/hi for prefetch
                MOVE    R9, R7
                RSUB    PSX_LOAD_SECTOR, 1
                ADD     1, R6
                ADDC    0, R7
                MOVE    PSX_CD_PF_LO, R5
                MOVE    R6, @R5
                MOVE    PSX_CD_PF_HI, R5
                MOVE    R7, @R5
                MOVE    PSX_CD_PF_REM, R5
                MOVE    4, @R5
                RBRA    _PSX_TK_EXIT, 1

_PSX_TK_PF      MOVE    PSX_CD_PF_REM, R5
                CMP     0, @R5
                RBRA    _PSX_TK_MC, Z
                MOVE    @R3, R4                 ; R3 == PSX$STAT
                AND     PSX$STAT_CDCBUS, R4
                RBRA    _PSX_TK_MC, !Z
                MOVE    PSX_CD_PF_LO, R6
                MOVE    @R6, R8
                MOVE    PSX_CD_PF_HI, R6
                MOVE    @R6, R9
                MOVE    PSX_CD_LEAD_LO, R6
                MOVE    @R6, R6
                MOVE    PSX_CD_LEAD_HI, R7
                MOVE    @R7, R7
                SUB     R8, R6
                SUBC    R9, R7
                RBRA    _PSX_TK_PFZ, C
                RBRA    _PSX_TK_PFGO, !Z
                CMP     0, R6
                RBRA    _PSX_TK_PFZ, Z
_PSX_TK_PFGO    RSUB    PSX_LOAD_SECTOR, 1
                MOVE    PSX_CD_PF_LO, R6
                ADD     1, @R6
                MOVE    PSX_CD_PF_HI, R7
                ADDC    0, @R7
                SUB     1, @R5
                RBRA    _PSX_TK_EXIT, 1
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
                CMP     0, R9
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
; PSX_OSM_SEL_POST: Runtime OSD action handler for groups 8..12.
; Input:  R8 = group ID, R9 = item index / flag
; Output: R8 = 0 OK, R9 = 0 OK
; ----------------------------------------------------------------------------
PSX_OSM_SEL_POST INCRB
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
                RBRA    _PSX_OP_OK, 1

_PSX_OP_LOAD    CMP     0, R9
                RBRA    _PSX_OP_OK, Z
                MOVE    HANDLE_DEV, R0
                CMP     0, @R0
                RBRA    _PSX_OP_CLEAR1, Z
                RSUB    SCR$OSM_OFF, 1
                RSUB    FRAME_FULLSCR, 1
                RSUB    SCR$OSM_M_ON, 1
                MOVE    SF_CONTEXT, R1
                MOVE    CTX_MOUNT_DISKIMG, @R1
                RSUB    SELECT_FILE, 1
                CMP     0, R9
                RBRA    _PSX_OP_LDEND, !Z
                MOVE    R8, R10
                RSUB    PSX_OPEN_CD, 1
_PSX_OP_LDEND   RSUB    SCR$OSM_OFF, 1
_PSX_OP_CLEAR1  ; Clear singlesel bit for item 29 (OPTM_SET R8=29, R9=0)
                MOVE    29, R8
                XOR     R9, R9
                RSUB    OPTM_SET, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_EJECT   CMP     0, R9
                RBRA    _PSX_OP_OK, Z
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    @R0, R1
                XOR     PSX$CTRL_LID, R1
                MOVE    R1, @R0
                RSUB    PSX_WRITE_CTRL, 1
                MOVE    30, R8
                XOR     R9, R9
                RSUB    OPTM_SET, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_SAVE    CMP     0, R9
                RBRA    _PSX_OP_OK, Z
                RSUB    PSX_FLUSH_MC, 1
                MOVE    31, R8
                XOR     R9, R9
                RSUB    OPTM_SET, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_REG     RSUB    PSX_SYNC_REG, 1
                RBRA    _PSX_OP_OK, 1

_PSX_OP_RST     CMP     0, R9
                RBRA    _PSX_OP_OK, Z
                RSUB    PSX_SEL_WIN0, 1
                MOVE    PSX_CTRL_SHADOW, R0
                MOVE    @R0, R1
                OR      PSX$CTRL_RPULSE, R1
                MOVE    PSX$CTRL, R2
                MOVE    R1, @R2
                MOVE    35, R8
                XOR     R9, R9
                RSUB    OPTM_SET, 1

_PSX_OP_OK      XOR     R8, R8
                XOR     R9, R9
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
PSX_STR_MC1     .ASCII_W "/psx/saves/card1.mcd"
PSX_STR_MC2     .ASCII_W "/psx/card1.mcd"
PSX_STR_BOOTCD  .ASCII_W "/psx/boot.p65"
PSX_STR_EXTP65  .ASCII_W ".P65"

PSX_P65_MAGIC   .DW     0x3650, 0x4335, 0x3144, 0x0A0D ; "P65CD1\r\n" LE

PSX_MSG_INIT    .ASCII_W "PSX: Initializing host firmware...\n"
PSX_MSG_BOOT    .ASCII_W "PSX: BIOS/MC/CD ready; boot released\n"

PSX_ERR_NODEV   .ASCII_W "PSX QNICE bridge (0x0110) missing"
PSX_ERR_SDMNT   .ASCII_W "SD card mount failed"
PSX_ERR_NOBIOS  .ASCII_W "Missing /psx/bios.bin"
PSX_ERR_BIOSZ   .ASCII_W "Invalid /psx/bios.bin size (need 512 KiB)"
PSX_ERR_BIOSIO  .ASCII_W "SD I/O error reading BIOS"
PSX_ERR_BIOSCRC .ASCII_W "BIOS SDRAM CRC-32 verify failed"

#endif ; PSX_FW_CODE

#ifdef PSX_FW_VARS

PSX_CTRL_SHADOW .BLOCK  1
PSX_BIOS_QW_LO  .BLOCK  1
PSX_BIOS_QW_HI  .BLOCK  1
PSX_WR_CRC_LO   .BLOCK  1
PSX_WR_CRC_HI   .BLOCK  1

PSX_CD_OPEN     .BLOCK  1
PSX_CD_GEN      .BLOCK  1
PSX_CD_SLOT     .BLOCK  1
PSX_CD_LEAD_LO  .BLOCK  1
PSX_CD_LEAD_HI  .BLOCK  1
PSX_CD_PF_REM   .BLOCK  1
PSX_CD_PF_LO    .BLOCK  1
PSX_CD_PF_HI    .BLOCK  1

PSX_MC_MODE     .BLOCK  1
PSX_MC_ARMED    .BLOCK  1
PSX_MC_TIME     .BLOCK  1
PSX_IN_TICK     .BLOCK  1

PSX_TMP_FDH     .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_CD_FDH      .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_MC_FDH_A    .BLOCK  FAT32$FDH_STRUCT_SIZE
PSX_MC_FDH_B    .BLOCK  FAT32$FDH_STRUCT_SIZE

#endif ; PSX_FW_VARS
