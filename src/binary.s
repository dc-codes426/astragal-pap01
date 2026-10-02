; binary.s -- the seed as binary digits.
;
; Each binary digit is one bit of the seed, written into buf with bits_put
; and read back out with print_bits (see bits.s and console.s).

.include "astragal.inc"

.code

; bin_parse: parse binary digits from linebuf, starting at offset Y, into
; buf. Spaces are ignored. 256 digits don't fit on one line, so this keeps
; reading lines until it gets an empty one or has 256 digits. On success
; returns C=0 and the byte count (16, 20, 24, 28 or 32) in A. Returns C=1 on
; a bad digit or length.
bin_parse:
    lda #<buf               ; start writing bits at the
    ldx #>buf               ; beginning of buf
    jsr bits_start
@next:
    lda linebuf,y           ; A = next character
    beq @more               ; 0: end of this line
    iny                     ; step past it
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
@more:
    lda byteidx             ; A = bytes filled so far
    cmp #SEED_MAX           ; all 32?
    beq @end                ; 256 digits is the most there can be
    PRINT "bits> "          ; prompt for another line
    jsr readline            ; read it into linebuf
    beq @end                ; an empty line ends the input
    ldy #0                  ; start at its first character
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
    sec                     ; failure
    rts

; bin_print: print the seed in binary, 4 bytes per line. Lines after the
; first are indented 8 spaces. Clobbers A, X, Y.
bin_print:
    ldx #0                  ; X = byte position
@loop:
    cpx seedlen             ; printed every byte?
    bcs @done               ; yes: finished
    txa                     ; A = byte position
    beq @byte               ; the first byte: nothing before it
    and #3                  ; the start of a group of 4?
    bne @space              ; no: just a space
    jsr newline             ; yes: start a new line, indented to
    PRINT "        "        ; line up under the first
    bra @byte
@space:
    jsr space               ; a space between bytes
@byte:
    lda seed,x              ; val = this byte
    sta val
    phx                     ; save X; print_bits uses it
    lda #8                  ; print all 8 bits
    jsr print_bits
    plx                     ; restore X
    inx                     ; next byte
    bra @loop
@done:
    rts
