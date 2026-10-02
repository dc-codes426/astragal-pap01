; codex32.s -- BIP-93 codex32 strings.
;
; A codex32 string is "MS1" followed by the data part: threshold (1 char),
; identifier (4), share index (1), payload, and a 13-character BCH checksum.
; This module supports the regular checksum only, which covers seeds of
; 16-32 bytes. The data part is held in cx_data as 5-bit character values.

.include "astragal.inc"

.bss
cx_data:  .res CX_DATA_MAX  ; data part, one 5-bit value per character
cx_len:   .res 1            ; number of values in cx_data
cx_pos:   .res 1            ; loop position or limit
res:      .res 9            ; checksum residue, 65 bits, big-endian:
                            ; bit 64 is bit 0 of res+0
top:      .res 1            ; top 5 bits of the residue, during cx_step
value:    .res 1            ; value being fed in, during cx_step
start:    .res 1            ; offset of the string in linebuf
cases:    .res 1            ; bit 0: saw lowercase, bit 1: saw uppercase
sizeidx:  .res 1            ; seed size index (see seed_sizes)

.rodata
charset:  .byte "qpzry9x8gf2tvdw0s3jn54khce6mua7l"

; BIP-93 ms32_polymod constants, as 9-byte big-endian numbers.
gen:      .byte $01,$9d,$c5,$00,$ce,$73,$fd,$e2,$10
          .byte $01,$bf,$ae,$00,$de,$f7,$7f,$e5,$29
          .byte $01,$fb,$d9,$20,$ff,$fe,$7b,$ee,$52
          .byte $01,$73,$96,$40,$bd,$ee,$e3,$fd,$ad
          .byte $00,$77,$29,$a0,$39,$cf,$c7,$5f,$5a
ms32_const: .byte $01,$0c,$e0,$79,$5c,$2f,$d1,$e6,$2a
res_init:   .byte $00,$00,$00,$00,$00,$02,$31,$81,$b3

; Per seed size (see seed_sizes): total string length and payload length.
str_len:  .byte 48, 54, 61, 67, 74
pay_len:  .byte 26, 32, 39, 45, 52

.code

; ---- Checksum ---------------------------------------------------------------

; cx_polymod: compute the residue of cx_data[0 .. cx_len-1] into res.
; Clobbers A, X, Y.
cx_polymod:
    ldx #8
@init:
    lda res_init,x
    sta res,x
    dex
    bpl @init
    stz cx_pos
@loop:
    ldx cx_pos
    cpx cx_len
    bcs @done
    lda cx_data,x
    jsr cx_step
    inc cx_pos
    bra @loop
@done:
    rts

; cx_step: feed the 5-bit value in A into the residue. This is one iteration
; of the loop in BIP-93 ms32_polymod. Clobbers A, X, Y.
cx_step:
    sta value
    ; top = residue >> 60
    lda res+1
    lsr a
    lsr a
    lsr a
    lsr a
    sta top
    lda res
    lsr a                   ; carry = bit 64
    bcc @shift
    lda top
    ora #$10
    sta top
@shift:
    ; residue = (residue & 0x0fffffffffffffff) << 5 ^ value
    ldy #5
@shl:
    asl res+8
    rol res+7
    rol res+6
    rol res+5
    rol res+4
    rol res+3
    rol res+2
    rol res+1
    rol res
    dey
    bne @shl
    lda res
    and #$01
    sta res
    lda res+8
    ora value
    sta res+8
    ; residue ^= GEN[i] for each bit i set in top
    ldx #0                  ; offset of GEN[i] in gen
@gen:
    lsr top
    bcc @skip
    ldy #0
@xor:
    lda gen,x
    eor res,y
    sta res,y
    inx
    iny
    cpy #9
    bne @xor
    bra @next
@skip:
    txa
    adc #9                  ; carry is clear
    tax
@next:
    cpx #5*9
    bcc @gen
    rts

; cx_verify: C=0 if cx_data has a valid checksum. Clobbers A, X, Y.
cx_verify:
    jsr cx_polymod
    ldx #8
@loop:
    lda res,x
    cmp ms32_const,x
    bne @bad
    dex
    bpl @loop
    clc
    rts
@bad:
    sec
    rts

; cx_add_checksum: append the 13 checksum values to cx_data.
; Clobbers A, X, Y.
cx_add_checksum:
    jsr cx_polymod
    lda #CX_CHK_LEN         ; feed in 13 zeros
    sta cx_pos
@zeros:
    lda #0
    jsr cx_step
    dec cx_pos
    bne @zeros
    ldx #8
@const:
    lda res,x
    eor ms32_const,x
    sta res,x
    dex
    bpl @const
    ; Read the 65-bit result 5 bits at a time, starting at bit 64.
    lda #<res
    ldx #>res
    jsr bits_start
    lda #$01
    sta bitmask
    lda cx_len
    clc
    adc #CX_CHK_LEN
    sta cx_pos
    ldx cx_len
@out:
    lda #5
    jsr bits_get
    lda val
    sta cx_data,x
    inx
    cpx cx_pos
    bne @out
    stx cx_len
    rts

; ---- Encoding ---------------------------------------------------------------

; cx_encode: build the codex32 secret for the seed in cx_data, using
; cx_thresh and cx_id, with the padding bits set to zero.
; Clobbers A, X, Y.
cx_encode:
    lda cx_thresh
    sta cx_data
    ldx #3
@id:
    lda cx_id,x
    sta cx_data+1,x
    dex
    bpl @id
    lda #CX_VS
    sta cx_data+5
    jsr seed_to_buf
    jsr seed_index
    lda pay_len,x
    clc
    adc #CX_HDR_LEN
    sta cx_len
    lda #<buf
    ldx #>buf
    jsr bits_start
    ldx #CX_HDR_LEN
@payload:
    lda #5
    jsr bits_get
    lda val
    sta cx_data,x
    inx
    cpx cx_len
    bne @payload
    jmp cx_add_checksum

; cx_print: print cx_data as an uppercase codex32 string. Clobbers A, X, Y.
cx_print:
    PRINT "MS1"
    ldx #0
@loop:
    cpx cx_len
    bcs @done
    ldy cx_data,x
    lda charset,y
    jsr toupper
    jsr putc
    inx
    bra @loop
@done:
    rts

; cx_detail: print each payload character of cx_data with its 5 bits, four
; per line. Clobbers A, X, Y.
cx_detail:
    lda #CX_HDR_LEN
    sta cx_pos
@item:
    lda cx_len
    sec
    sbc #CX_CHK_LEN
    cmp cx_pos
    beq @end
    PRINT "  "
    ldx cx_pos
    ldy cx_data,x
    lda charset,y
    jsr toupper
    jsr putc
    jsr space
    ldx cx_pos
    lda cx_data,x
    sta val
    stz val+1
    lda #5
    jsr print_bits
    inc cx_pos
    lda cx_pos
    sec
    sbc #CX_HDR_LEN
    and #3
    bne @item
    jsr newline
    bra @item
@end:
    lda cx_pos
    sec
    sbc #CX_HDR_LEN
    and #3
    beq @done
    jsr newline
@done:
    rts

; ---- Decoding ---------------------------------------------------------------

; cx_charval: convert the character in A (either case) to its 5-bit value.
; C=1 if it is not a codex32 character. Clobbers X.
cx_charval:
    jsr tolower
    ldx #31
@loop:
    cmp charset,x
    beq @found
    dex
    bpl @loop
    sec
    rts
@found:
    txa
    clc
    rts

; cx_decode: parse and check the codex32 string in linebuf at offset Y.
; On success returns C=0 with the seed in buf and its length in A, and sets
; cx_thresh, cx_id and have_id. Otherwise prints why and returns C=1.
cx_decode:
    jsr cx_scan
    bcs @fail
    jsr cx_read
    bcs @fail
    jsr cx_check
    bcs @fail
    ; It is a valid secret. Keep the header, unpack the payload into buf.
    lda cx_data
    sta cx_thresh
    ldx #3
@id:
    lda cx_data+1,x
    sta cx_id,x
    dex
    bpl @id
    lda #1
    sta have_id
    lda #<buf
    ldx #>buf
    jsr bits_start
    ldx sizeidx
    lda pay_len,x
    clc
    adc #CX_HDR_LEN
    sta cx_pos
    ldx #CX_HDR_LEN
@unpack:
    lda cx_data,x
    sta val
    lda #5
    jsr bits_put
    inx
    cpx cx_pos
    bne @unpack
    ldx sizeidx
    lda seed_sizes,x
    clc
@fail:
    rts

; cx_scan: find the codex32 string in linebuf at offset Y, check its case
; and length, and set start and sizeidx. C=1 on error.
cx_scan:
    jsr skip_spaces
    sty start
    stz cases
    ldx #0
@measure:
    lda linebuf,y
    beq @measured
    cmp #' '
    beq @measured
    cmp #'a'
    bcc @notlower
    cmp #'z'+1
    bcs @notlower
    lda #1
    bra @case
@notlower:
    cmp #'A'
    bcc @counted
    cmp #'Z'+1
    bcs @counted
    lda #2
@case:
    ora cases
    sta cases
@counted:
    iny
    inx
    bra @measure
@measured:
    jsr skip_spaces
    bne @trailing
    lda cases
    cmp #3
    beq @mixed
    txa
    ldx #4
@length:
    cmp str_len,x
    beq @found
    dex
    bpl @length
    FAIL "ERR length must be 48, 54, 61, 67 or 74"
@found:
    stx sizeidx
    clc
    rts
@trailing:
    FAIL "ERR unexpected text after string"
@mixed:
    FAIL "ERR mixed upper and lower case"

; cx_read: check the "MS1" prefix and threshold digit of the string at start,
; and convert its data part into cx_data. C=1 on error.
cx_read:
    ldy start
    lda linebuf,y
    jsr tolower
    cmp #'m'
    bne @hrp
    iny
    lda linebuf,y
    jsr tolower
    cmp #'s'
    bne @hrp
    iny
    lda linebuf,y
    cmp #'1'
    bne @hrp
    iny
    ; The threshold must be a digit.
    lda linebuf,y
    cmp #'0'
    bcc @thresh
    cmp #'9'+1
    bcs @thresh
    stz cx_len
@convert:
    lda linebuf,y
    beq @done
    cmp #' '
    beq @done
    jsr cx_charval
    bcs @badchar
    ldx cx_len
    sta cx_data,x
    inc cx_len
    iny
    bra @convert
@done:
    clc
    rts
@hrp:
    FAIL "ERR must start with MS1"
@thresh:
    FAIL "ERR threshold must be a digit"
@badchar:
    FAIL "ERR invalid character"

; cx_check: check the header rules and checksum of cx_data, and that it is
; the secret rather than a share. C=1 on error.
cx_check:
    ; Threshold 0 is only allowed on the secret.
    lda cx_data
    cmp #CX_V0
    bne @checksum
    lda cx_data+5
    cmp #CX_VS
    bne @thresh0
@checksum:
    jsr cx_verify
    bcs @badsum
    lda cx_data+5
    cmp #CX_VS
    bne @share
    clc
    rts
@thresh0:
    FAIL "ERR threshold 0 requires share index S"
@badsum:
    FAIL "ERR checksum invalid"
@share:
    PRINT "checksum valid; share "
    ldx cx_data+5
    lda charset,x
    jsr toupper
    jsr putc
    FAIL " is not the secret"

; cx_parse_id: set the identifier from the 4 characters in linebuf at
; offset Y. Returns C=0 on success, otherwise prints why and returns C=1.
cx_parse_id:
    jsr skip_spaces
    stz cx_pos
@loop:
    lda linebuf,y
    jsr cx_charval
    bcs @bad
    ldx cx_pos
    sta cx_data,x
    iny
    inc cx_pos
    lda cx_pos
    cmp #4
    bne @loop
    jsr skip_spaces
    bne @bad
    ldx #3
@copy:
    lda cx_data,x
    sta cx_id,x
    dex
    bpl @copy
    lda #1
    sta have_id
    clc
    rts
@bad:
    FAIL "ERR identifier must be 4 codex32 characters"
