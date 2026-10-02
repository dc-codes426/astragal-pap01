; console.s -- text output, line input and character helpers.
;
; Everything here is built on two routines in hal.s: io_putc sends one
; character and io_getc waits for one. Nothing in this file touches the
; hardware directly, so it stays the same when the display and keypad
; replace the serial console.

.include "astragal.inc"

.code

; putc: print the character in A. Preserves A, X, Y.
; Every module prints through here, so this is the one place to change if
; output ever needs to go somewhere else as well.
putc:
    jmp io_putc             ; io_putc sends it and returns for us

; print_inline: print the NUL-terminated string (under 255 characters) that
; follows the JSR to this routine, and return to the code after the string.
; This is what the PRINT macro expands to. Clobbers A, Y and strptr.
;
; How it finds the string: JSR pushes its return address on the stack, and
; that address is the last byte of the JSR instruction itself, one byte
; before the string. So this routine pulls the address off the stack, uses
; it as a pointer to read the string from offset 1 onwards, then puts back
; the address of the string's NUL. RTS adds 1 to whatever address is on the
; stack, so it returns to the first instruction after the string.
print_inline:
    pla                     ; return address, low byte (pushed last)
    sta strptr              ; becomes the pointer's low byte
    pla                     ; return address, high byte
    sta strptr+1            ; strptr = one byte before the string
    ldy #0                  ; Y = offset from strptr
@loop:
    iny                     ; next character (the first is at offset 1)
    lda (strptr),y          ; A = character at strptr + Y
    beq @done               ; 0: end of the string
    jsr putc                ; print it
    bra @loop               ; and go on to the next one
@done:
    tya                     ; return to the NUL; RTS adds 1
    clc                     ; add Y to strptr, so it points
    adc strptr              ; at the NUL: low byte first...
    sta strptr
    bcc @return             ; no carry out: high byte unchanged
    inc strptr+1            ; carry out: the string crossed a page
@return:
    lda strptr+1            ; push the new return address back,
    pha                     ; high byte first...
    lda strptr
    pha                     ; ...then low byte, as JSR does
    rts                     ; return to the byte after the NUL

; newline, space: print a line feed or a space. Clobber A.
newline:
    lda #$0A                ; A = line feed
    jmp putc                ; print it; putc returns for us
space:
    lda #' '                ; A = space
    jmp putc                ; print it; putc returns for us

; print_hex8: print A as two lowercase hex digits. Clobbers A.
; Preserves X, Y.
print_hex8:
    pha                     ; keep the byte for the low digit
    lsr a                   ; move the high 4 bits
    lsr a                   ; down into the low 4 bits
    lsr a
    lsr a                   ; A = high digit, 0-15
    jsr @digit              ; print it
    pla                     ; get the byte back
    and #$0F                ; A = low digit, 0-15
                            ; fall through to print it
; @digit: print A (0-15) as one hex digit.
@digit:
    cmp #10                 ; 0-9 or 10-15? (C=0 if under 10)
    bcc @num                ; 0-9: just add '0'
    adc #'a'-'0'-10-1       ; carry is set, so this adds 'a'-'0'-10
@num:
    adc #'0'                ; carry is clear here; A = the ASCII digit
    jmp putc                ; print it; putc returns for us

; print_dec8: print A (0-99) as two decimal digits. Clobbers A, X.
; Larger values print wrongly; callers only pass seed lengths (16-32) and
; word numbers (1-24).
print_dec8:
    ldx #0                  ; X counts the tens
@tens:
    cmp #10                 ; at least 10 left? (sets C if so)
    bcc @ones               ; no: A is the ones digit
    sbc #10                 ; yes: take 10 away (C is set, so exactly 10)
    inx                     ; and count one ten
    bra @tens
@ones:
    pha                     ; keep the ones digit
    txa                     ; A = tens digit, 0-9
    ora #'0'                ; make it ASCII ('0' is $30)
    jsr putc                ; print it
    pla                     ; A = ones digit, 0-9
    ora #'0'                ; make it ASCII
    jmp putc                ; print it; putc returns for us

; print_bits: print the low A bits (1-16) of val in binary, most significant
; bit first. Clobbers A, X, Y, val.
print_bits:
    tax                     ; X = number of bits left to print
    jsr val_align           ; shift val left so the first bit is bit 15
@loop:
    asl val                 ; shift val left one bit; the bit that
    rol val+1               ; falls out of bit 15 goes into carry
    lda #'0'                ; A = '0'...
    adc #0                  ; ...plus carry: '0' or '1'
    jsr putc                ; print it
    dex                     ; one fewer bit left
    bne @loop               ; repeat until all are printed
    rts

; readline: read a line into linebuf, echoing it, until CR or LF. Backspace
; and DEL erase. Other control characters are ignored, as are characters
; typed once the line holds LINE_MAX. The line is NUL-terminated. Returns
; its length in A and linelen, with Z set if empty. Clobbers X.
;
; Only the line is NUL-terminated: anything left in linebuf after the NUL
; from an earlier, longer line stays there until the next reset wipes it.
readline:
    ldx #0                  ; X = number of characters in the line
@get:
    jsr io_getc             ; wait for the next character
    cmp #$0D                ; carriage return?
    beq @end                ; yes: the line is finished
    cmp #$0A                ; line feed?
    beq @end                ; yes: the line is finished
    cmp #$08                ; backspace?
    beq @erase              ; yes: erase the last character
    cmp #$7F                ; DEL?
    beq @erase              ; yes: erase the last character
    bcs @get                ; not ASCII
    cmp #' '                ; below space?
    bcc @get                ; other control character
    cpx #LINE_MAX           ; room for another character?
    bcs @get                ; line is full
    sta linebuf,x           ; store the character
    inx                     ; one more in the line
    jsr putc                ; echo it
    bra @get                ; and wait for the next
@erase:
    cpx #0                  ; anything to erase?
    beq @get                ; no: ignore it
    dex                     ; drop the last character
    lda #$08                ; on screen: move back one,
    jsr putc
    jsr space               ; overwrite it with a space,
    lda #$08                ; and move back again
    jsr putc
    bra @get                ; and wait for the next character
@end:
    stz linebuf,x           ; end the line with a NUL
    stx linelen             ; store its length
    jsr newline             ; move the terminal to a new line
    lda linelen             ; A = length; Z set if 0
    rts

; tolower, toupper: convert the letter in A. Other characters are unchanged.
; In ASCII, upper and lower case differ only in bit 5 ($20).
tolower:
    cmp #'A'                ; below 'A'?
    bcc @done               ; yes: not a capital, leave it
    cmp #'Z'+1              ; above 'Z'?
    bcs @done               ; yes: not a capital, leave it
    ora #$20                ; set bit 5: 'A' becomes 'a'
@done:
    rts

toupper:
    cmp #'a'                ; below 'a'?
    bcc @done               ; yes: not lowercase, leave it
    cmp #'z'+1              ; above 'z'?
    bcs @done               ; yes: not lowercase, leave it
    and #$DF                ; clear bit 5: 'a' becomes 'A'
@done:
    rts

; skip_spaces: advance Y past spaces in linebuf, starting at offset Y.
; Returns with Y at the first character that isn't a space, that character
; in A, and Z set if it is the NUL at the end of the line.
skip_spaces:
    dey                     ; step back one, since the loop steps forward first
@loop:
    iny                     ; next position
    lda linebuf,y           ; A = character there
    cmp #' '                ; a space?
    beq @loop               ; yes: skip it
    cmp #0                  ; set Z if it's the end of the line
    rts
