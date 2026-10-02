; hex.s -- the seed as hexadecimal.

.include "astragal.inc"

.bss
nibbles: .res 1

.code

; hex_parse: parse hex digits from linebuf, starting at offset Y, into buf.
; Spaces are ignored. On success returns C=0 and the byte count (16, 20, 24,
; 28 or 32) in A. Returns C=1 on a bad digit or length.
hex_parse:
    stz nibbles
@next:
    lda linebuf,y
    beq @end
    iny
    cmp #' '
    beq @next
    jsr hexval
    bcs @bad
    ldx nibbles
    cpx #SEED_MAX*2
    bcs @bad
    pha
    txa
    lsr a                   ; X = byte offset, carry = low nibble
    tax
    pla
    bcs @low
    asl a
    asl a
    asl a
    asl a
    sta buf,x
    bra @counted
@low:
    ora buf,x
    sta buf,x
@counted:
    inc nibbles
    bra @next
@end:
    lda nibbles
    and #7                  ; whole number of 32-bit words
    bne @bad
    lda nibbles
    cmp #SEED_MIN*2
    bcc @bad
    lsr a
    clc
    rts
@bad:
    sec
    rts

; hexval: convert the hex digit in A to its value. C=1 if not a hex digit.
hexval:
    jsr tolower
    cmp #'0'
    bcc @bad
    cmp #'9'+1
    bcc @digit
    cmp #'a'
    bcc @bad
    cmp #'f'+1
    bcs @bad
    sbc #'a'-10-1           ; carry is clear, so this subtracts 'a'-10
    clc
    rts
@digit:
    sbc #'0'-1              ; carry is clear, so this subtracts '0'
    clc
    rts
@bad:
    sec
    rts

; hex_print: print the seed in hex, in groups of 4 bytes. Clobbers A, X.
hex_print:
    ldx #0
@loop:
    cpx seedlen
    bcs @done
    txa
    beq @digits
    and #3
    bne @digits
    jsr space
@digits:
    lda seed,x
    jsr print_hex8
    inx
    bra @loop
@done:
    rts
