; hex.s -- the seed as hexadecimal.
;
; Each hex digit stands for 4 bits (a "nibble"), so two digits make a byte:
; the first digit is the byte's high 4 bits, the second its low 4 bits.

.include "astragal.inc"

.bss
nibbles: .res 1             ; hex digits read so far

.code

; hex_parse: parse hex digits from linebuf, starting at offset Y, into buf.
; Spaces are ignored. On success returns C=0 and the byte count (16, 20, 24,
; 28 or 32) in A. Returns C=1 on a bad digit or length.
hex_parse:
    stz nibbles             ; no digits yet
@next:
    lda linebuf,y           ; A = next character
    beq @end                ; 0: end of the line
    iny                     ; step past it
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
    sec                     ; failure
    rts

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

; hex_print: print the seed in hex, in groups of 4 bytes. Clobbers A, X.
hex_print:
    ldx #0                  ; X = byte position
@loop:
    cpx seedlen             ; printed every byte?
    bcs @done               ; yes: finished
    txa                     ; A = byte position
    beq @digits             ; the first byte: no space before it
    and #3                  ; the start of a group of 4?
    bne @digits             ; no: no space
    jsr space               ; yes: a space between groups
@digits:
    lda seed,x              ; A = this byte
    jsr print_hex8          ; print it as two hex digits
    inx                     ; next byte
    bra @loop
@done:
    rts
