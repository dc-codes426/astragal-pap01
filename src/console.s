; console.s -- text output, line input and character helpers.

.include "astragal.inc"

.code

; putc: print the character in A. Preserves A, X, Y.
putc:
    jmp io_putc

; print_inline: print the NUL-terminated string (under 255 characters) that
; follows the JSR to this routine, and return to the code after the string.
; This is what the PRINT macro expands to. Clobbers A, Y.
print_inline:
    pla                     ; the return address is the last byte of the JSR
    sta strptr
    pla
    sta strptr+1
    ldy #0
@loop:
    iny
    lda (strptr),y
    beq @done
    jsr putc
    bra @loop
@done:
    tya                     ; return to the NUL; RTS adds 1
    clc
    adc strptr
    sta strptr
    bcc @return
    inc strptr+1
@return:
    lda strptr+1
    pha
    lda strptr
    pha
    rts

; newline, space: print a line feed or a space. Clobber A.
newline:
    lda #$0A
    jmp putc
space:
    lda #' '
    jmp putc

; print_hex8: print A as two lowercase hex digits. Preserves X, Y.
print_hex8:
    pha
    lsr a
    lsr a
    lsr a
    lsr a
    jsr @digit
    pla
    and #$0F
@digit:
    cmp #10
    bcc @num
    adc #'a'-'0'-10-1       ; carry is set, so this adds 'a'-'0'-10
@num:
    adc #'0'
    jmp putc

; print_dec8: print A (0-99) as two decimal digits. Clobbers A, X.
print_dec8:
    ldx #0
@tens:
    cmp #10
    bcc @ones
    sbc #10
    inx
    bra @tens
@ones:
    pha
    txa
    ora #'0'
    jsr putc
    pla
    ora #'0'
    jmp putc

; print_bits: print the low A bits (1-16) of val in binary, most significant
; bit first. Clobbers A, X, Y, val.
print_bits:
    tax
    jsr val_align
@loop:
    asl val
    rol val+1
    lda #'0'
    adc #0
    jsr putc
    dex
    bne @loop
    rts

; readline: read a line into linebuf, echoing it, until CR or LF. Backspace
; and DEL erase. Other control characters are ignored. The line is
; NUL-terminated. Returns its length in A and linelen, with Z set if empty.
; Clobbers X.
readline:
    ldx #0
@get:
    jsr io_getc
    cmp #$0D
    beq @end
    cmp #$0A
    beq @end
    cmp #$08
    beq @erase
    cmp #$7F
    beq @erase
    bcs @get                ; not ASCII
    cmp #' '
    bcc @get                ; other control character
    cpx #LINE_MAX
    bcs @get                ; line is full
    sta linebuf,x
    inx
    jsr putc
    bra @get
@erase:
    cpx #0
    beq @get
    dex
    lda #$08
    jsr putc
    jsr space
    lda #$08
    jsr putc
    bra @get
@end:
    stz linebuf,x
    stx linelen
    jsr newline
    lda linelen
    rts

; tolower, toupper: convert the letter in A. Other characters are unchanged.
tolower:
    cmp #'A'
    bcc @done
    cmp #'Z'+1
    bcs @done
    ora #$20
@done:
    rts

toupper:
    cmp #'a'
    bcc @done
    cmp #'z'+1
    bcs @done
    and #$DF
@done:
    rts

; skip_spaces: advance Y past spaces in linebuf. Returns the next character
; in A, with Z set at the end of the line.
skip_spaces:
    dey
@loop:
    iny
    lda linebuf,y
    cmp #' '
    beq @loop
    cmp #0
    rts
