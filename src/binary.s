; binary.s -- the seed as binary digits.
;
; Each binary digit is one bit of the seed, most significant bit of each
; byte first.
;
; Core module: the two routines below convert between text and bytes, and
; never print. See astragal.inc for the conventions. Collecting 256 digits
; over several input lines is the user interface's job (read_binary in
; ui.s); bin_decode gets them as one string.

.include "astragal.inc"

; Working memory, wiped after every command (see astragal.cfg).
.segment "SCRATCH"
enclen:  .res 1             ; number of bytes being encoded
curbyte: .res 1             ; byte being encoded, shifted as its bits go out

.code

; bin_decode: decode the binary digits in the string at A/X into buf. Spaces
; are ignored. On success returns C=0 and the byte count (16, 20, 24, 28 or
; 32) in A. On a bad digit or the wrong number of digits returns C=1 and
; E_BIN in A. Clobbers X.
bin_decode:
    jsr in_start            ; start reading the string
    lda #<buf               ; start writing bits at the
    ldx #>buf               ; beginning of buf
    jsr bits_start
@next:
    jsr in_get              ; A = next character
    beq @end                ; NUL: end of the string
    cmp #' '                ; a space?
    beq @next               ; yes: skip it
    cmp #'0'                ; a '0'?
    beq @digit              ; yes: a digit
    cmp #'1'                ; a '1'?
    bne @bad                ; no: not a binary digit
@digit:
    ldx byteidx             ; X = bytes filled so far
    cpx #SEED_MAX           ; buf already holds 32 bytes?
    bcs @bad                ; more than 256 bits
    and #1                  ; '0' is $30, '1' is $31
    sta val                 ; val = the bit, 0 or 1
    lda #1                  ; write 1 bit
    jsr bits_put
    bra @next
@end:
    lda bitmask             ; back at the leftmost bit of a byte?
    cmp #$80                ; whole number of bytes
    bne @bad                ; no: the digit count isn't a multiple of 8
    lda byteidx             ; A = bytes filled
    and #3                  ; whole number of 32-bit words
    bne @bad                ; (a multiple of 4 bytes), or it's bad
    lda byteidx
    cmp #SEED_MIN           ; at least 16 bytes (128 bits)?
    bcc @bad                ; no: too few
    clc                     ; success; A = byte count
    rts
@bad:
    FAIL E_BIN

; bin_encode: write the A bytes in buf to text as binary digits, 8 per byte,
; with no spaces. Clobbers A, X, Y.
bin_encode:
    sta enclen              ; number of bytes to encode
    jsr out_start           ; start writing at the beginning of text
    ldx #0                  ; X = byte position
@byte:
    cpx enclen              ; encoded every byte?
    bcs @done               ; yes: finished
    lda buf,x               ; curbyte = this byte
    sta curbyte
    ldy #8                  ; Y = bits left in it
@bit:
    asl curbyte             ; carry = the next bit, leftmost first
    lda #'0'                ; A = '0'...
    adc #0                  ; ...plus carry: '0' or '1'
    jsr out_putc            ; write it
    dey                     ; one fewer bit left
    bne @bit                ; repeat until all 8 are written
    inx                     ; next byte
    bra @byte
@done:
    jmp out_end             ; end the text; out_end returns for us
