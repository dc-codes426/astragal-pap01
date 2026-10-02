; binary.s -- the seed as binary digits.

.include "astragal.inc"

.code

; bin_parse: parse binary digits from linebuf, starting at offset Y, into
; buf. Spaces are ignored. 256 digits don't fit on one line, so this keeps
; reading lines until it gets an empty one or has 256 digits. On success
; returns C=0 and the byte count (16, 20, 24, 28 or 32) in A. Returns C=1 on
; a bad digit or length.
bin_parse:
    lda #<buf
    ldx #>buf
    jsr bits_start
@next:
    lda linebuf,y
    beq @more
    iny
    cmp #' '
    beq @next
    cmp #'0'
    beq @digit
    cmp #'1'
    bne @bad
@digit:
    ldx byteidx
    cpx #SEED_MAX
    bcs @bad                ; more than 256 bits
    and #1                  ; '0' is $30, '1' is $31
    sta val
    lda #1
    jsr bits_put
    bra @next
@more:
    lda byteidx
    cmp #SEED_MAX
    beq @end                ; 256 digits is the most there can be
    PRINT "bits> "
    jsr readline
    beq @end                ; an empty line ends the input
    ldy #0
    bra @next
@end:
    lda bitmask
    cmp #$80                ; whole number of bytes
    bne @bad
    lda byteidx
    and #3                  ; whole number of 32-bit words
    bne @bad
    lda byteidx
    cmp #SEED_MIN
    bcc @bad
    clc
    rts
@bad:
    sec
    rts

; bin_print: print the seed in binary, 4 bytes per line. Lines after the
; first are indented 8 spaces. Clobbers A, X, Y.
bin_print:
    ldx #0
@loop:
    cpx seedlen
    bcs @done
    txa
    beq @byte
    and #3
    bne @space
    jsr newline
    PRINT "        "
    bra @byte
@space:
    jsr space
@byte:
    lda seed,x
    sta val
    phx
    lda #8
    jsr print_bits
    plx
    inx
    bra @loop
@done:
    rts
