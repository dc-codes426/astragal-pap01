; text.s -- reading and writing text in memory, for the core.
;
; The decoders read their input, and the encoders write their output,
; through the routines here. They never print or read the keyboard; that is
; the user interface's job (main.s, ui.s, console.s). This keeps the core
; independent of how text reaches the user.
;
; Input is any NUL-terminated string in memory, read one character at a
; time through the pointer inptr. Output always goes to the `text` buffer
; (state.s), written one character at a time through the pointer outptr.
; Both pointers are 16 bits, so a string can be longer than 255 characters
; (256 binary digits, for example).

.include "astragal.inc"

.code

; ---- Input --------------------------------------------------------------------

; in_start: start reading the NUL-terminated string at A (low) / X (high).
in_start:
    sta inptr               ; the pointer's low byte
    stx inptr+1             ; the pointer's high byte
    rts

; in_peek: A = the current character, without moving past it. Z is set if it
; is the NUL at the end. Preserves X, Y.
in_peek:
    lda (inptr)             ; A = character at inptr; Z set if it's 0
    rts

; in_get: A = the current character, and move past it. Z is set if it is the
; NUL at the end, which is never moved past, so reading after the end keeps
; returning NUL. Preserves X, Y.
in_get:
    lda (inptr)             ; A = character at inptr
    beq @done               ; the NUL: stay on it
    jsr in_next             ; move past the character (keeps A)
    cmp #0                  ; Z clear, since A isn't 0
@done:
    rts

; in_skip_spaces: move past any spaces. Returns the first character that
; isn't a space in A (not moved past), with Z set if it is the NUL at the end.
; Preserves X, Y.
in_skip_spaces:
    lda (inptr)             ; A = current character
    cmp #' '                ; a space?
    bne @done               ; no: stop here
    jsr in_next             ; yes: move past it
    bra in_skip_spaces      ; and look at the next one
@done:
    cmp #0                  ; set Z if it's the NUL
    rts

; in_next: move inptr on by one character. Preserves A, X, Y.
in_next:
    inc inptr               ; add 1 to the low byte;
    bne @done               ; if it wrapped to 0,
    inc inptr+1             ; carry into the high byte
@done:
    rts

; ---- Output -------------------------------------------------------------------

; out_start: start writing at the beginning of the text buffer. Clobbers A.
out_start:
    lda #<text              ; outptr = address of text
    sta outptr
    lda #>text
    sta outptr+1
    rts

; out_putc: append the character in A to the text buffer. Preserves A, X, Y.
; There is no length check: every caller writes far less than TEXT_MAX.
out_putc:
    sta (outptr)            ; store A at outptr
    inc outptr              ; and move outptr on by one:
    bne @done               ; low byte first; if it wrapped to 0,
    inc outptr+1            ; carry into the high byte
@done:
    rts

; out_end: end the text with a NUL. Clobbers A.
out_end:
    lda #0                  ; store a NUL at outptr,
    sta (outptr)            ; without moving past it
    rts

; ---- Characters ---------------------------------------------------------------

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
