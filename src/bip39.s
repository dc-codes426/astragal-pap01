; bip39.s -- BIP-39 mnemonics (English word list).
;
; The mnemonic is the seed followed by the first seedlen/4 bits of its
; SHA-256 hash, read 11 bits per word. For a 16-byte (128-bit) seed that is
; 4 checksum bits, 132 bits in all, which makes 12 words; for 32 bytes it is
; 8 bits, 264 in all, which makes 24 words.
;
; The checksum: hash the seed with sha256_buf. The first byte of the hash,
; sha_h, holds the checksum in its top seedlen/4 bits (4 to 8 bits). Put
; that byte straight after the seed in buf, and reading 11-bit words from
; the start of buf picks up exactly those top bits at the end.
;
; The word list is in wordlist.s, generated from data/bip39-english.txt by
; tools/gen_wordlist.py, which checks the file's SHA-256 first. Each word is
; stored in plain ASCII with bit 7 set on its last letter, so a word ends at
; the first byte with bit 7 set, and the next word starts right after it.
; There is no separate length or terminator, and the ROM can be read as
; text. To find word N without counting through all the words before it,
; wl_index holds the address of every 32nd word (0, 32, 64 ... 2016): look
; up entry N / 32, then skip forward N % 32 words.

.include "astragal.inc"

.bss
tok:     .res 8             ; word being looked up, lowercase
toklen:  .res 1             ; number of letters in tok
nwords:  .res 1             ; words in the mnemonic
wordnum: .res 1             ; 1-based position of the current word
seedlen2: .res 1            ; seed length while decoding
csmask:  .res 1             ; checksum bits in the last byte

.rodata
; Per seed size (see seed_sizes): number of words.
word_counts: .byte 12, 15, 18, 21, 24

.code

; bip39_show: print the mnemonic for the seed, one word per line with its
; number and its 11 bits. Clobbers A, X, Y, buf, val, widx, wptr and the
; SHA-256 working memory.
bip39_show:
    jsr seed_to_buf         ; buf = the seed, rest of buf zeroed
    lda seedlen             ; A = number of bytes to hash
    jsr sha256_buf          ; sha_h = SHA-256 of the seed
    ldx seedlen             ; X = offset just after the seed in buf
    lda sha_h               ; checksum bits follow the seed
    sta buf,x               ; put the first hash byte there
    jsr seed_index          ; X = seed size index, 0-4
    lda word_counts,x       ; A = words for this size, 12-24
    sta nwords
    lda #<buf               ; start reading bits
    ldx #>buf               ; at the first bit
    jsr bits_start          ; of buf
    lda #1                  ; the first word is number 1
    sta wordnum
@word:
    lda #11                 ; read the next 11 bits
    jsr bits_get            ; into val: the word's index, 0-2047
    lda val                 ; copy the index to widx,
    sta widx                ; since print_bits will clobber val
    lda val+1
    sta widx+1
    PRINT "  "              ; indent
    lda wordnum             ; A = word number
    jsr print_dec8          ; print it as two digits
    jsr space
    lda #11                 ; print the 11 bits of the index
    jsr print_bits
    jsr space
    jsr wl_word             ; wptr = the word with index widx
    jsr wl_print            ; print the word
    jsr newline             ; end the line
    lda wordnum             ; was that the last word?
    cmp nwords
    beq @done               ; yes: finished
    inc wordnum             ; no: on to the next word
    bra @word
@done:
    rts

; bip39_decode: parse the mnemonic in linebuf at offset Y. Words may be
; abbreviated to their first 4 letters. On success returns C=0 with the seed
; in buf and its length in A. Otherwise prints why and returns C=1.
; Clobbers A, X, Y, buf, val, widx, wptr and the SHA-256 working memory.
;
; Each word's 11-bit index is written into buf, one after another, so buf
; ends up holding the seed followed by the checksum bits. The checksum is
; then recomputed from the seed part and compared.
bip39_decode:
    stz nwords              ; no words read yet
    lda #<buf               ; start writing bits
    ldx #>buf               ; at the first bit
    jsr bits_start          ; of buf
@next:
    jsr skip_spaces         ; Y = start of the next word
    beq @end                ; end of line: no more words
    ; Copy the word into tok.
    stz toklen              ; tok is empty
@letter:
    lda linebuf,y           ; A = next character
    beq @lookup             ; end of line: the word is complete
    cmp #' '                ; a space?
    beq @lookup             ; yes: the word is complete
    jsr tolower             ; the word list is lowercase
    ldx toklen              ; X = position in tok
    cpx #8                  ; already 8 letters?
    bcs @unknown            ; longer than any word
    sta tok,x               ; store the letter
    inc toklen              ; one more letter
    iny                     ; next character in the line
    bra @letter
@lookup:
    lda nwords              ; already 24 words?
    cmp #24
    bcs @toomany            ; yes: too many
    phy                     ; keep our place in the line
    jsr wl_find             ; widx = index of the word in tok
    ply                     ; back to our place in the line
    bcs @unknown            ; carry set: not in the word list
    lda widx                ; val = the word's index
    sta val
    lda widx+1
    sta val+1
    lda #11                 ; write its 11 bits
    jsr bits_put            ; into buf, after the previous word's
    inc nwords              ; one more word
    bra @next               ; and look for the next
@toomany:
    FAIL "ERR more than 24 words"
@unknown:
    PRINT "ERR unknown word "
    lda nwords              ; A = words read before this one
    inc a                   ; = this word's number, counting from 1
    jsr print_dec8          ; print it
    jsr newline             ; end the line
    sec                     ; failure
    rts
@end:
    ; The word count gives the seed size.
    lda nwords              ; A = number of words
    ldx #4                  ; search word_counts from the end
@count:
    cmp word_counts,x       ; this size's word count?
    beq @countok            ; yes: X = the size index
    dex                     ; no: try the next smaller size
    bpl @count              ; until all 5 have been tried
    FAIL "ERR need 12, 15, 18, 21 or 24 words"
@countok:
    lda seed_sizes,x        ; A = seed length in bytes
    sta seedlen2
    ; The checksum is the top seedlen/4 bits of the byte after the seed.
    lsr a                   ; divide by 4: A = number of
    lsr a                   ; checksum bits, 4-8
    tay                     ; Y counts them
    lda #0                  ; build the mask in A
@mask:
    sec                     ; shift a 1 into A
    ror a                   ; from the top
    dey                     ; once per checksum bit
    bne @mask               ; so the top Y bits are set
    sta csmask              ; e.g. 4 bits: %11110000
    lda seedlen2            ; A = number of bytes to hash
    jsr sha256_buf          ; sha_h = SHA-256 of the seed part of buf
    ldx seedlen2            ; X = offset just after the seed
    lda buf,x               ; A = the byte holding the checksum from the words
    eor sha_h               ; compare with the hash: differing bits are 1
    and csmask              ; look only at the checksum bits
    bne @badsum             ; any differ: wrong checksum
    lda seedlen2            ; A = seed length, for the caller
    clc                     ; success
    rts
@badsum:
    FAIL "ERR BIP-39 checksum invalid"

; ---- Word list ----------------------------------------------------------------

; wl_word: point wptr at word number widx (0-2047). Clobbers A, X, Y.
wl_word:
    ; wl_index entry widx / 32
    ; widx / 32 = high byte * 8 + low byte / 32.
    lda widx+1              ; A = high byte of widx, 0-7
    asl a                   ; times 8...
    asl a
    asl a
    sta tmp
    lda widx                ; ...plus the low byte
    lsr a                   ; divided by 32
    lsr a
    lsr a
    lsr a
    lsr a
    ora tmp                 ; A = widx / 32, 0-63
    asl a                   ; times 2, since each address is 2 bytes
    tax                     ; X = offset of that entry in wl_index
    lda wl_index,x          ; wptr = the address in that entry:
    sta wptr                ; the word numbered 32 * (widx / 32)
    lda wl_index+1,x
    sta wptr+1
    ; then skip widx % 32 words
    lda widx                ; A = widx % 32: the low 5 bits
    and #31
    tax                     ; X = words to skip
    beq @done               ; none: already there
@skip:
    jsr wl_next             ; skip one word
    dex
    bne @skip               ; until all are skipped
@done:
    rts

; wl_next: advance wptr to the next word. Clobbers A, Y.
wl_next:
    ldy #$FF                ; so the first INY makes Y = 0
@find_end:
    iny                     ; next letter
    lda (wptr),y            ; A = letter at wptr + Y
    bpl @find_end           ; bit 7 clear: not the last letter yet
    iny                     ; Y = length of the word
    tya                     ; add it to wptr:
    clc
    adc wptr                ; low byte first...
    sta wptr
    bcc @done               ; no carry out: high byte unchanged
    inc wptr+1              ; carry out: crossed a page
@done:
    rts

; wl_print: print the word at wptr. Clobbers A, Y.
wl_print:
    ldy #0                  ; Y = position in the word
@loop:
    lda (wptr),y            ; A = next letter, maybe with bit 7 set
    pha                     ; keep it to check bit 7 after printing
    and #$7F                ; clear bit 7 to get plain ASCII
    jsr putc                ; print the letter
    iny                     ; next position
    pla                     ; the letter as stored
    bpl @loop               ; bit 7 clear: more letters follow
    rts                     ; bit 7 set: that was the last letter

; wl_find: look up tok in the word list. tok matches a word if it is the
; whole word, or the first 4 or more letters of it. Every BIP-39 word is
; unique in its first 4 letters, so at most one word matches.
; Returns C=0 and the index in widx if found, else C=1. Clobbers A, Y.
; It checks the words in order, so a lookup takes up to 2048 comparisons.
wl_find:
    lda #<wordlist          ; wptr = the first word
    sta wptr
    lda #>wordlist
    sta wptr+1
    stz widx                ; widx = 0, its index
    stz widx+1
@word:
    ldy #0                  ; Y = position in tok and in the word
@compare:
    cpy toklen              ; reached the end of tok?
    bcs @prefix             ; tok is shorter than the word
    lda (wptr),y            ; A = the word's letter here
    and #$7F                ; without the end-of-word bit
    cmp tok,y               ; same as tok's letter?
    bne @miss               ; no: not this word
    lda (wptr),y            ; the letter again, as stored
    bmi @last               ; this was the word's last letter
    iny                     ; more letters: compare the next one
    bra @compare
@last:
    iny                     ; Y = length of the word
    cpy toklen              ; is tok the same length?
    beq @found              ; whole word
    bra @miss               ; tok is longer than the word
@prefix:
    cpy #4                  ; tok matched the word's first Y letters;
    bcs @found              ; 4 or more is enough to identify it
@miss:
    jsr wl_next             ; move to the next word
    inc widx                ; and add 1 to its index,
    bne @more               ; low byte first; if it wrapped to 0,
    inc widx+1              ; carry into the high byte
@more:
    lda widx+1              ; tried all 2048 words?
    cmp #>2048              ; (index 2048 has high byte 8)
    bcc @word               ; no: compare the next word
    sec                     ; yes: tok isn't in the list
    rts
@found:
    clc                     ; found: widx is its index
    rts
