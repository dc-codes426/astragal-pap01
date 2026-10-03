; ui.s -- showing results and errors on the serial console.
;
; The core's encoders write plain strings to the text buffer, in each
; standard's own form: "3f9a...", "0011...", "MS10...", "abandon ...". This
; file decides how those strings look on the screen: grouping, line breaks,
; numbering, and the bits behind each character or word. It also turns the
; core's error codes into messages, and collects binary input over several
; lines.
;
; Everything that depends on the console's size and shape is here or in
; main.s, so this is the file to rewrite for the LED display and keypad.

.include "astragal.inc"

.bss
num:     .res 1             ; word or character number being shown
pos:     .res 1             ; position in cx_data being shown
errcode: .res 1             ; error being shown
detail:  .res 1             ; its detail value, from X

.rodata
; The message for each error code, in the order of the E_* codes in
; astragal.inc, starting at 1.
err_msgs:
    .addr msg_hex, msg_bin, msg_count, msg_toomany, msg_word, msg_bipsum
    .addr msg_length, msg_trailing, msg_mixed, msg_hrp, msg_thresh
    .addr msg_char, msg_thresh0, msg_cxsum, msg_share, msg_id
err_msgs_end:
.assert err_msgs_end - err_msgs = 2 * E_LAST, error, "err_msgs needs one entry per error code"

msg_hex:      .asciiz "ERR need 32, 40, 48, 56 or 64 hex digits"
msg_bin:      .asciiz "ERR need 128, 160, 192, 224 or 256 binary digits"
msg_count:    .asciiz "ERR need 12, 15, 18, 21 or 24 words"
msg_toomany:  .asciiz "ERR more than 24 words"
msg_word:     .asciiz "ERR unknown word "       ; then the word's number
msg_bipsum:   .asciiz "ERR BIP-39 checksum invalid"
msg_length:   .asciiz "ERR length must be 48, 54, 61, 67 or 74"
msg_trailing: .asciiz "ERR unexpected text after string"
msg_mixed:    .asciiz "ERR mixed upper and lower case"
msg_hrp:      .asciiz "ERR must start with MS1"
msg_thresh:   .asciiz "ERR threshold must be a digit"
msg_char:     .asciiz "ERR invalid character"
msg_thresh0:  .asciiz "ERR threshold 0 requires share index S"
msg_cxsum:    .asciiz "ERR checksum invalid"
msg_share:    .asciiz "checksum valid; share "  ; then the share index
msg_id:       .asciiz "ERR identifier must be 4 codex32 characters"

.code

; show_error: print the message for error code A, with detail X, and end
; the line. Clobbers A, X, Y.
show_error:
    sta errcode             ; keep the code
    stx detail              ; and the detail
    asl a                   ; Y = code * 2, the offset of its
    tay                     ; entry, counting from 1
    lda err_msgs-2,y        ; A/X = the message's address
    ldx err_msgs-1,y
    jsr print_str           ; print the message
    lda errcode             ; an unknown word?
    cmp #E_BIP39_WORD
    bne @share              ; no: check for a share
    lda detail              ; yes: add the word's number
    jsr print_dec8
    bra @done
@share:
    cmp #E_CX_SHARE         ; a share instead of the secret?
    bne @done               ; no: the message is complete
    lda detail              ; yes: add the share index
    jsr putc
    PRINT " is not the secret"
@done:
    jmp newline             ; end the line; newline returns for us

; show_text: print the text buffer as it is. Clobbers A, X.
show_text:
    lda #<text              ; read from the text buffer
    ldx #>text
    jsr in_start
@loop:
    jsr in_get              ; A = next character
    beq @done               ; NUL: finished
    jsr putc                ; print it
    bra @loop
@done:
    rts

; show_hex: print the hex in the text buffer with a space after every 8
; digits (4 bytes). Clobbers A, X.
show_hex:
    lda #<text              ; read from the text buffer
    ldx #>text
    jsr in_start
    ldx #0                  ; X = digits printed so far
@loop:
    jsr in_get              ; A = next digit
    beq @done               ; NUL: finished
    pha                     ; keep it while deciding on a space
    txa                     ; A = digits printed so far
    beq @digit              ; none: no space before the first
    and #7                  ; the start of a group of 8?
    bne @digit              ; no: no space
    jsr space               ; yes: a space between groups
@digit:
    pla                     ; the digit again
    jsr putc                ; print it
    inx                     ; one more printed
    bra @loop
@done:
    rts

; show_bin: print the binary digits in the text buffer as bytes: a space
; after every 8 digits, and a new line after every 32 (4 bytes). Lines after
; the first are indented 8 spaces, to line up under the first. Clobbers A,
; X, Y.
show_bin:
    lda #<text              ; read from the text buffer
    ldx #>text
    jsr in_start
    ldx #0                  ; X = digits printed so far, wrapping from
@loop:                      ; 255 to 0 after the last of 256
    jsr in_get              ; A = next digit
    beq @done               ; NUL: finished
    pha                     ; keep it while deciding on a break
    txa                     ; A = digits printed so far
    beq @digit              ; none: nothing before the first
    and #31                 ; the start of a line of 32?
    bne @group              ; no: maybe a space
    jsr newline             ; yes: start a new line, indented
    PRINT "        "
    bra @digit
@group:
    and #7                  ; the start of a byte?
    bne @digit              ; no: nothing between digits
    jsr space               ; yes: a space between bytes
@digit:
    pla                     ; the digit again
    jsr putc                ; print it
    inx                     ; one more printed
    bra @loop
@done:
    rts

; show_bip39: print the mnemonic in the text buffer one word per line, with
; its number and the 11 bits of its index (from bip39_idx), so the words can
; be checked against the binary by hand. Clobbers A, X, Y, val.
show_bip39:
    lda #<text              ; read from the text buffer
    ldx #>text
    jsr in_start
    lda #1                  ; the first word is number 1
    sta num
@word:
    PRINT "  "              ; indent
    lda num                 ; A = word number
    jsr print_dec8          ; print it as two digits
    jsr space
    lda num                 ; X = offset of this word's index in
    asl a                   ; bip39_idx: (num - 1) * 2, taken
    tax                     ; care of by the -2 below
    lda bip39_idx-2,x       ; val = the word's index
    sta val
    lda bip39_idx-1,x
    sta val+1
    lda #11                 ; print its 11 bits
    jsr print_bits
    jsr space
@letter:
    jsr in_get              ; A = next letter of the word
    beq @last               ; NUL: that was the last word
    cmp #' '                ; a space?
    beq @next               ; yes: the word is finished
    jsr putc                ; print the letter
    bra @letter
@next:
    jsr newline             ; end this word's line
    inc num                 ; on to the next word
    bra @word
@last:
    jmp newline             ; end the last line; newline returns for us

; show_detail: print each payload character of the codex32 secret with its
; 5 bits, four per line, so the payload can be checked against the binary
; by hand. The header and checksum are not printed. Uses cx_data and cx_len,
; and the string in the text buffer, as cx_encode left them.
; Clobbers A, X, Y, val.
show_detail:
    lda #CX_HDR_LEN         ; start at the first payload character,
    sta pos                 ; just after the 6 header characters
@item:
    lda cx_len              ; A = cx_len - 13, the position just past
    sec                     ; the payload (where the checksum starts)
    sbc #CX_CHK_LEN
    cmp pos                 ; reached it?
    beq @end                ; yes: finished
    PRINT "  "              ; indent
    ldx pos                 ; X = position of this character
    lda text+3,x            ; A = its character in the string, which
    jsr putc                ; is 3 further on, after "MS1"; print it
    jsr space               ; then a space
    ldx pos                 ; X = position again
    lda cx_data,x           ; val = its 5-bit value
    sta val
    stz val+1
    lda #5                  ; print the 5 bits in binary
    jsr print_bits
    inc pos                 ; next character
    lda pos                 ; A = number printed so far,
    sec                     ; pos - 6
    sbc #CX_HDR_LEN
    and #3                  ; a multiple of 4?
    bne @item               ; no: carry on along this line
    jsr newline             ; yes: four on this line, start a new one
    bra @item
@end:
    lda pos                 ; A = number printed, pos - 6
    sec
    sbc #CX_HDR_LEN
    and #3                  ; a multiple of 4?
    beq @done               ; yes: the last line already ended
    jsr newline             ; no: end the last, partly filled line
@done:
    rts

; read_binary: collect binary digits into the text buffer, starting with
; the arguments of the command line (linebuf from offset 1), then asking for
; more lines with "bits> " until one of these:
;   - an empty line,
;   - 256 or more digits (the most a seed can have),
;   - a character that isn't a binary digit; bin_decode will reject it.
; Spaces are left out. The text is NUL-terminated, ready for bin_decode.
; Clobbers A, X, Y.
;
; Size: a line is at most LINE_MAX (250) characters, and another line is
; only asked for while there are fewer than 256 digits, so the text holds at
; most 255 + 250 characters, well under TEXT_MAX.
read_binary:
    jsr out_start           ; start writing at the beginning of text
    ldy #1                  ; Y = first character after the command letter
@char:
    lda linebuf,y           ; A = next character of the line
    beq @eol                ; NUL: end of the line
    iny                     ; step past it
    cmp #' '                ; a space?
    beq @char               ; yes: leave it out
    jsr out_putc            ; add it to the text
    cmp #'0'                ; a binary digit?
    beq @char
    cmp #'1'
    beq @char               ; yes: carry on
    bra @end                ; no: stop here
@eol:
    lda outptr+1            ; 256 or more digits? Compare outptr
    cmp #>(text+256)        ; with the address 256 past the start
    bcc @more               ; of text: high bytes first...
    bne @end
    lda outptr              ; ...then low bytes
    cmp #<(text+256)
    bcs @end                ; yes: no more can fit in a seed
@more:
    PRINT "bits> "          ; ask for another line
    jsr readline            ; read it into linebuf
    beq @end                ; an empty line ends the input
    ldy #0                  ; start at its first character
    bra @char
@end:
    jmp out_end             ; end the text; out_end returns for us
