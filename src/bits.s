; bits.s -- reading and writing bit fields in a byte buffer.
;
; All three encodings are the same bits grouped differently: 8 bits per hex
; byte, 5 per codex32 character and 11 per BIP-39 word. These routines walk a
; buffer one bit at a time, most significant bit of each byte first.

.include "astragal.inc"

.code

; bits_start: start at the first bit of the buffer at A (low) / X (high).
; Clobbers A.
bits_start:
    sta bptr
    stx bptr+1
    stz byteidx
    lda #$80
    sta bitmask
    rts

; bits_get: read the next A bits (1-16) into the low bits of val.
; Preserves X, Y.
bits_get:
    phx
    phy
    tax
    stz val
    stz val+1
@loop:
    ldy byteidx
    lda (bptr),y
    and bitmask
    cmp #1                  ; carry = the bit
    rol val
    rol val+1
    jsr advance
    dex
    bne @loop
    ply
    plx
    rts

; bits_put: write the low A bits (1-16) of val. Preserves X, Y. Clobbers val.
bits_put:
    phx
    phy
    tax
    jsr val_align
@loop:
    asl val                 ; carry = the next bit
    rol val+1
    ldy byteidx
    lda bitmask
    bcc @clear
    ora (bptr),y
    bra @store
@clear:
    eor #$FF
    and (bptr),y
@store:
    sta (bptr),y
    jsr advance
    dex
    bne @loop
    ply
    plx
    rts

; val_align: shift val left by 16-A, so the top bit of an A-bit field is in
; bit 15. Clobbers A, Y.
val_align:
    sta tmp
    lda #16
    sec
    sbc tmp
    tay
    beq @done
@loop:
    asl val
    rol val+1
    dey
    bne @loop
@done:
    rts

; advance: move to the next bit. Clobbers A.
advance:
    lsr bitmask
    bne @done
    lda #$80
    sta bitmask
    inc byteidx
@done:
    rts
