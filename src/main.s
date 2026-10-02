; main.s -- reset, RAM wipe and the command loop.

.include "astragal.inc"

.segment "VECTORS"
    .addr interrupt         ; NMI
    .addr reset             ; RESET
    .addr interrupt         ; IRQ/BRK

.rodata
cmd_keys:
    .byte "hbcwisdx?", 0
cmd_addrs:
    .addr cmd_hex, cmd_binary, cmd_codex32, cmd_words, cmd_id
    .addr cmd_show, cmd_detail, cmd_wipe, cmd_help

.code

interrupt:
    rti

reset:
    sei
    cld
    ldx #$FF
    txs
    ; Wipe all of SRAM, so nothing from before the reset survives.
    ldx #0
@zp:
    stz $00,x
    inx
    bne @zp
    stz strptr
    lda #$01
    sta strptr+1
    ldy #0
@page:
    lda #0
@byte:
    sta (strptr),y
    iny
    bne @byte
    inc strptr+1
    lda strptr+1
    cmp #>RAM_TOP
    bne @page
    stz strptr+1

    lda #CX_V0
    sta cx_thresh
    jsr io_init
    PRINT "ASTRAGAL PAP-01 seed encoder. ? for help."
    jsr newline

main_loop:
    PRINT "> "
    jsr readline
    beq main_loop
    lda linebuf
    jsr tolower
    sta tmp
    ldx #0
@find:
    lda cmd_keys,x
    beq @unknown
    cmp tmp
    beq @run
    inx
    bra @find
@run:
    txa
    asl a
    tax
    ldy #1                  ; arguments start after the command letter
    jsr @jump
    bra main_loop
@jump:
    jmp (cmd_addrs,x)
@unknown:
    PRINT "ERR unknown command. ? for help."
    jsr newline
    bra main_loop

; ---- Commands ---------------------------------------------------------------
; Each is called with Y at the start of its arguments in linebuf.

cmd_hex:
    jsr hex_parse
    bcs @bad
    jsr buf_to_seed
    lda #CX_V0
    sta cx_thresh
    jmp cmd_show
@bad:
    PRINT "ERR need 32, 40, 48, 56 or 64 hex digits"
    jmp newline

cmd_binary:
    jsr bin_parse
    bcs @bad
    jsr buf_to_seed
    lda #CX_V0
    sta cx_thresh
    jmp cmd_show
@bad:
    PRINT "ERR need 128, 160, 192, 224 or 256 binary digits"
    jmp newline

cmd_codex32:
    jsr cx_decode
    bcs @done
    jsr buf_to_seed
    jmp cmd_show
@done:
    rts

cmd_words:
    jsr bip39_decode
    bcs @done
    jsr buf_to_seed
    lda #CX_V0
    sta cx_thresh
    jmp cmd_show
@done:
    rts

cmd_id:
    jsr cx_parse_id
    bcs @done
    PRINT "identifier set"
    jsr newline
    lda seedlen
    beq @done
    jmp cmd_show
@done:
    rts

cmd_show:
    lda seedlen
    bne @show
    PRINT "no seed loaded"
    jmp newline
@show:
    PRINT "seed    "
    lda seedlen
    jsr print_dec8
    PRINT " bytes"
    jsr newline
    PRINT "hex     "
    jsr hex_print
    jsr newline
    PRINT "bin     "
    jsr bin_print
    jsr newline
    PRINT "codex32 "
    lda have_id
    bne @codex32
    PRINT "(set an identifier: i XXXX)"
    bra @bip39
@codex32:
    jsr cx_encode
    jsr cx_print
@bip39:
    jsr newline
    PRINT "bip39"
    jsr newline
    jmp bip39_show

cmd_detail:
    lda seedlen
    bne @show
    PRINT "no seed loaded"
    jmp newline
@show:
    PRINT "codex32 payload, 5 bits per character:"
    jsr newline
    jsr cx_encode
    jmp cx_detail

cmd_wipe:
    jmp reset

cmd_help:
    PRINT "h <hex>      enter seed as hex"
    jsr newline
    PRINT "b <bits>     enter seed as binary, over several lines"
    jsr newline
    PRINT "c <codex32>  enter seed as a codex32 secret"
    jsr newline
    PRINT "w <words>    enter seed as a BIP-39 mnemonic"
    jsr newline
    PRINT "i <id>       set the 4-character codex32 identifier"
    jsr newline
    PRINT "s            show the seed in every encoding"
    jsr newline
    PRINT "d            show the codex32 payload bits"
    jsr newline
    PRINT "x            wipe memory and restart"
    jmp newline
