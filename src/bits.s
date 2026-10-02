; bits.s -- reading and writing bit fields in a byte buffer.
;
; All three encodings are the same bits grouped differently: 8 bits per hex
; byte, 5 per codex32 character and 11 per BIP-39 word. These routines walk a
; buffer one bit at a time, most significant bit of each byte first.
;
; The current position is kept in three zero-page variables (zp.s):
;   bptr     the address of the buffer
;   byteidx  which byte of the buffer we are in (0, 1, 2, ...)
;   bitmask  which bit of that byte: $80 for the leftmost bit, then $40,
;            $20 ... down to $01 for the rightmost
; The field being read or written is held in val (2 bytes, so up to 16 bits).

.include "astragal.inc"

.code

; bits_start: start at the first bit of the buffer at A (low) / X (high).
; Clobbers A.
bits_start:
    sta bptr                ; buffer address, low byte
    stx bptr+1              ; buffer address, high byte
    stz byteidx             ; first byte
    lda #$80                ; leftmost bit of that byte
    sta bitmask
    rts

; bits_get: read the next A bits (1-16) into the low bits of val.
; Preserves X, Y.
bits_get:
    phx                     ; save X and Y on the stack
    phy
    tax                     ; X = number of bits still to read
    stz val                 ; start with val = 0
    stz val+1
@loop:
    ldy byteidx             ; Y = current byte
    lda (bptr),y            ; A = that byte of the buffer
    and bitmask             ; keep only the current bit
    cmp #1                  ; carry = the bit (set if A is 1 or more)
    rol val                 ; shift val left one place, putting the
    rol val+1               ; bit in at the bottom
    jsr advance             ; move to the next bit
    dex                     ; one fewer bit to read
    bne @loop               ; more to read: repeat
    ply                     ; restore Y and X
    plx
    rts

; bits_put: write the low A bits (1-16) of val. Preserves X, Y. Clobbers val.
bits_put:
    phx                     ; save X and Y on the stack
    phy
    tax                     ; X = number of bits still to write
    jsr val_align           ; move the field's top bit to bit 15 of val
@loop:
    asl val                 ; carry = the next bit
    rol val+1               ; (shift val left; bit 15 drops into carry)
    ldy byteidx             ; Y = current byte
    lda bitmask             ; A = mask for the current bit
    bcc @clear              ; the bit is 0: go clear it
    ora (bptr),y            ; the bit is 1: set it in the byte
    bra @store
@clear:
    eor #$FF                ; flip the mask: every bit but this one
    and (bptr),y            ; clear just this bit in the byte
@store:
    sta (bptr),y            ; write the byte back
    jsr advance             ; move to the next bit
    dex                     ; one fewer bit to write
    bne @loop               ; more to write: repeat
    ply                     ; restore Y and X
    plx
    rts

; val_align: shift val left by 16-A, so the top bit of an A-bit field is in
; bit 15. Clobbers A, Y.
val_align:
    sta tmp                 ; tmp = field width A
    lda #16
    sec                     ; set carry for a plain subtraction
    sbc tmp                 ; A = 16 - width
    tay                     ; Y = places to shift
    beq @done               ; a 16-bit field is already aligned
@loop:
    asl val                 ; shift val (16 bits) left one place:
    rol val+1               ; low byte first, its top bit carried up
    dey                     ; one fewer place to shift
    bne @loop
@done:
    rts

; advance: move to the next bit. Clobbers A.
advance:
    lsr bitmask             ; mask moves one bit to the right
    bne @done               ; still inside this byte: done
    lda #$80                ; past the rightmost bit: start again
    sta bitmask             ; at the leftmost bit...
    inc byteidx             ; ...of the next byte
@done:
    rts
