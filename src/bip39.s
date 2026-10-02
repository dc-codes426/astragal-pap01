; bip39.s -- BIP-39 mnemonics (English word list).
;
; The mnemonic is the seed followed by the first seedlen/4 bits of its
; SHA-256 hash, read 11 bits per word. The word list is in wordlist.s,
; generated from data/bip39-english.txt: each word is stored in ASCII with
; bit 7 set on its last letter, and wl_index points to every 32nd word.

.include "astragal.inc"

.bss
tok:     .res 8             ; word being looked up, lowercase
toklen:  .res 1
nwords:  .res 1             ; words in the mnemonic
wordnum: .res 1             ; 1-based position of the current word
seedlen2: .res 1            ; seed length while decoding
csmask:  .res 1             ; checksum bits in the last byte

.rodata
; Per seed size (see seed_sizes): number of words.
word_counts: .byte 12, 15, 18, 21, 24

.code

; bip39_show: print the mnemonic for the seed, one word per line with its
; number and its 11 bits. Clobbers A, X, Y.
bip39_show:
    jsr seed_to_buf
    lda seedlen
    jsr sha256_buf
    ldx seedlen
    lda sha_h               ; checksum bits follow the seed
    sta buf,x
    jsr seed_index
    lda word_counts,x
    sta nwords
    lda #<buf
    ldx #>buf
    jsr bits_start
    lda #1
    sta wordnum
@word:
    lda #11
    jsr bits_get
    lda val
    sta widx
    lda val+1
    sta widx+1
    PRINT "  "
    lda wordnum
    jsr print_dec8
    jsr space
    lda #11
    jsr print_bits
    jsr space
    jsr wl_word
    jsr wl_print
    jsr newline
    lda wordnum
    cmp nwords
    beq @done
    inc wordnum
    bra @word
@done:
    rts

; bip39_decode: parse the mnemonic in linebuf at offset Y. Words may be
; abbreviated to their first 4 letters. On success returns C=0 with the seed
; in buf and its length in A. Otherwise prints why and returns C=1.
bip39_decode:
    stz nwords
    lda #<buf
    ldx #>buf
    jsr bits_start
@next:
    jsr skip_spaces
    beq @end
    ; Copy the word into tok.
    stz toklen
@letter:
    lda linebuf,y
    beq @lookup
    cmp #' '
    beq @lookup
    jsr tolower
    ldx toklen
    cpx #8
    bcs @unknown            ; longer than any word
    sta tok,x
    inc toklen
    iny
    bra @letter
@lookup:
    lda nwords
    cmp #24
    bcs @toomany
    phy
    jsr wl_find
    ply
    bcs @unknown
    lda widx
    sta val
    lda widx+1
    sta val+1
    lda #11
    jsr bits_put
    inc nwords
    bra @next
@toomany:
    FAIL "ERR more than 24 words"
@unknown:
    PRINT "ERR unknown word "
    lda nwords
    inc a
    jsr print_dec8
    jsr newline
    sec
    rts
@end:
    ; The word count gives the seed size.
    lda nwords
    ldx #4
@count:
    cmp word_counts,x
    beq @countok
    dex
    bpl @count
    FAIL "ERR need 12, 15, 18, 21 or 24 words"
@countok:
    lda seed_sizes,x
    sta seedlen2
    ; The checksum is the top seedlen/4 bits of the byte after the seed.
    lsr a
    lsr a
    tay
    lda #0
@mask:
    sec
    ror a
    dey
    bne @mask
    sta csmask
    lda seedlen2
    jsr sha256_buf
    ldx seedlen2
    lda buf,x
    eor sha_h
    and csmask
    bne @badsum
    lda seedlen2
    clc
    rts
@badsum:
    FAIL "ERR BIP-39 checksum invalid"

; ---- Word list ----------------------------------------------------------------

; wl_word: point wptr at word number widx. Clobbers A, X, Y.
wl_word:
    ; wl_index entry widx / 32
    lda widx+1
    asl a
    asl a
    asl a
    sta tmp
    lda widx
    lsr a
    lsr a
    lsr a
    lsr a
    lsr a
    ora tmp
    asl a
    tax
    lda wl_index,x
    sta wptr
    lda wl_index+1,x
    sta wptr+1
    ; then skip widx % 32 words
    lda widx
    and #31
    tax
    beq @done
@skip:
    jsr wl_next
    dex
    bne @skip
@done:
    rts

; wl_next: advance wptr to the next word. Clobbers A, Y.
wl_next:
    ldy #$FF
@find_end:
    iny
    lda (wptr),y
    bpl @find_end
    iny
    tya
    clc
    adc wptr
    sta wptr
    bcc @done
    inc wptr+1
@done:
    rts

; wl_print: print the word at wptr. Clobbers A, Y.
wl_print:
    ldy #0
@loop:
    lda (wptr),y
    pha
    and #$7F
    jsr putc
    iny
    pla
    bpl @loop
    rts

; wl_find: look up tok in the word list. tok matches a word if it is the
; whole word, or the first 4 or more letters of it. Every BIP-39 word is
; unique in its first 4 letters, so at most one word matches.
; Returns C=0 and the index in widx if found, else C=1. Clobbers A, Y.
wl_find:
    lda #<wordlist
    sta wptr
    lda #>wordlist
    sta wptr+1
    stz widx
    stz widx+1
@word:
    ldy #0
@compare:
    cpy toklen
    bcs @prefix             ; tok is shorter than the word
    lda (wptr),y
    and #$7F
    cmp tok,y
    bne @miss
    lda (wptr),y
    bmi @last               ; this was the word's last letter
    iny
    bra @compare
@last:
    iny
    cpy toklen
    beq @found              ; whole word
    bra @miss               ; tok is longer than the word
@prefix:
    cpy #4
    bcs @found
@miss:
    jsr wl_next
    inc widx
    bne @more
    inc widx+1
@more:
    lda widx+1
    cmp #>2048
    bcc @word
    sec
    rts
@found:
    clc
    rts
