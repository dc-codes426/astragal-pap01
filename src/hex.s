; hex.s -- the seed as hexadecimal.
;
; Each hex digit stands for 4 bits (a "nibble"), so two digits make a byte:
; the first digit is the byte's high 4 bits, the second its low 4 bits.
;
; Core module: the two routines below convert between text and bytes, and
; never print. See astragal.inc for the conventions.

.include "astragal.inc"

; Working memory, wiped after every command (see astragal.cfg).
.segment "SCRATCH"
nibbles: .res 1             ; hex digits read so far
enclen:  .res 1             ; number of bytes being encoded

.code

; hex_decode: decode the hex digits in the string at A/X into buf. Spaces
; are ignored, and digits may be in either case. On success returns C=0 and
; the byte count (16, 20, 24, 28 or 32) in A. On a bad digit or the wrong
; number of digits returns C=1 and E_HEX in A. Clobbers X, Y.
hex_decode:
    jsr in_start            ; start reading the string
    stz nibbles             ; no digits yet
@next:
    jsr in_get              ; A = next character
    beq @end                ; NUL: end of the string
    cmp #' '                ; a space?
    beq @next               ; yes: skip it
    jsr hexval              ; A = the digit's value, 0-15
    bcs @bad                ; carry set: not a hex digit
    ldx nibbles             ; X = digits so far
    cpx #SEED_MAX*2         ; already have 64?
    bcs @bad                ; yes: too many
    pha                     ; save the digit's value
    txa                     ; A = digits so far
    lsr a                   ; X = byte offset, carry = low nibble
    tax                     ; (an odd count means this is a byte's 2nd digit)
    pla                     ; A = the digit's value again
    bcs @low                ; second digit of the byte: go to @low
    asl a                   ; first digit: shift it into the
    asl a                   ; high 4 bits
    asl a
    asl a
    sta buf,x               ; store it; the low 4 bits are now 0
    bra @counted
@low:
    ora buf,x               ; combine with the high digit already there
    sta buf,x
@counted:
    inc nibbles             ; one more digit
    bra @next
@end:
    lda nibbles             ; A = digits read
    and #7                  ; whole number of 32-bit words
    bne @bad                ; (a multiple of 8 digits), or it's bad
    lda nibbles
    cmp #SEED_MIN*2         ; at least 32 digits (128 bits)?
    bcc @bad                ; no: too few
    lsr a                   ; A = digits / 2 = bytes
    clc                     ; success
    rts
@bad:
    FAIL E_HEX

; hexval: convert the hex digit in A to its value. C=1 if not a hex digit.
; Accepts 0-9, a-f and A-F.
hexval:
    jsr tolower             ; treat A-F as a-f
    cmp #'0'                ; below '0'?
    bcc @bad                ; yes: not a digit
    cmp #'9'+1              ; '0' to '9'?
    bcc @digit              ; yes: a decimal digit
    cmp #'a'                ; between '9' and 'a'?
    bcc @bad                ; yes: not a digit
    cmp #'f'+1              ; above 'f'?
    bcs @bad                ; yes: not a digit
    sbc #'a'-10-1           ; carry is clear, so this subtracts 'a'-10
    clc                     ; success: 'a' gives 10, 'f' gives 15
    rts
@digit:
    sbc #'0'-1              ; carry is clear, so this subtracts '0'
    clc                     ; success: '0' gives 0, '9' gives 9
    rts
@bad:
    sec                     ; failure
    rts

; hex_encode: write the A bytes in buf to text as lowercase hex digits, two
; per byte, with no spaces. Clobbers A, X.
hex_encode:
    sta enclen              ; number of bytes to encode
    jsr out_start           ; start writing at the beginning of text
    ldx #0                  ; X = byte position
@loop:
    cpx enclen              ; encoded every byte?
    bcs @done               ; yes: finished
    lda buf,x               ; A = this byte
    lsr a                   ; move the high 4 bits
    lsr a                   ; down into the low 4 bits
    lsr a
    lsr a                   ; A = high digit, 0-15
    jsr @digit              ; write it
    lda buf,x               ; A = the byte again
    and #$0F                ; A = low digit, 0-15
    jsr @digit              ; write it
    inx                     ; next byte
    bra @loop
@done:
    jmp out_end             ; end the text; out_end returns for us

; @digit: write A (0-15) to text as one hex digit. Preserves X.
@digit:
    cmp #10                 ; 0-9 or 10-15? (C=0 if under 10)
    bcc @num                ; 0-9: just add '0'
    adc #'a'-'0'-10-1       ; carry is set, so this adds 'a'-'0'-10
@num:
    adc #'0'                ; carry is clear here; A = the ASCII digit
    jmp out_putc            ; write it; out_putc returns for us
