; codex32.s -- BIP-93 codex32 strings.
;
; A codex32 string is "MS1" followed by the data part: threshold (1 char),
; identifier (4), share index (1), payload, and a 13-character BCH checksum.
; This module supports the regular checksum only, which covers seeds of
; 16-32 bytes. The data part is held in cx_data as 5-bit character values.
;
; Every codex32 character stands for a 5-bit number, 0-31: its position in
; charset below. So "q" is 0, "p" is 1, ... "l" is 31. This module works
; with those numbers, and only turns them back into letters for text.
;
; Core module: cx_decode and cx_encode convert between text and bytes, and
; never print. See astragal.inc for the conventions. codex32 has two more
; inputs than the other encodings, the threshold and the identifier:
; cx_decode sets them from the string, cx_parse_id sets the identifier on
; its own, and cx_encode uses them.
;
; The parts, in order:
;   Checksum  cx_polymod, cx_step, cx_verify, cx_add_checksum
;   Encoding  cx_encode (bytes -> text)
;   Decoding  cx_charval, cx_decode (text -> bytes), and its three steps
;             cx_scan, cx_read and cx_check; also cx_parse_id

.include "astragal.inc"

; Working memory, wiped after every command (see astragal.cfg).
.segment "SCRATCH"
cx_data:  .res CX_DATA_MAX  ; data part, one 5-bit value per character
cx_len:   .res 1            ; number of values in cx_data
cx_pos:   .res 1            ; loop position or limit
res:      .res 9            ; checksum residue, 65 bits, big-endian:
                            ; bit 64 is bit 0 of res+0
top:      .res 1            ; top 5 bits of the residue, during cx_step
value:    .res 1            ; value being fed in, during cx_step
start:    .res 2            ; address where the string starts
cases:    .res 1            ; bit 0: saw lowercase, bit 1: saw uppercase
sizeidx:  .res 1            ; seed size index (see seed_sizes)
enclen:   .res 1            ; seed length while encoding

.rodata
; The 32 codex32 characters. A character's 5-bit value is its position here.
charset:  .byte "qpzry9x8gf2tvdw0s3jn54khce6mua7l"

; ---- Checksum constants -------------------------------------------------------
;
; How the checksum works, in plain words:
;
; The checksum is like the remainder of a long division. The string's
; characters are fed in one at a time, and the "residue" is the remainder
; so far. It is 65 bits wide: room for 13 characters of 5 bits each, which
; is why the checksum is 13 characters long.
;
; Each step (cx_step) shifts the residue left by one character (5 bits) and
; adds the new character in at the bottom. That pushes 5 bits off the top.
; Each of those 5 bits is folded back in by XORing in one of the five fixed
; numbers in gen. This is the "division" part: it keeps the residue at 65
; bits, and it is what makes almost any error in the string change the
; final residue.
;
; A string is valid when feeding in its whole data part, checksum included,
; leaves the residue equal to ms32_const. To create a checksum, feed in the
; data followed by 13 zeros and XOR the result with ms32_const. The 13
; characters of that result are the checksum: appending them instead of the
; zeros makes the residue come out equal to ms32_const.
;
; These are 65-bit numbers stored in 9 bytes, most significant byte first.
; The first byte only ever uses its lowest bit (bit 64).

; BIP-93 ms32_polymod constants GEN[0]-GEN[4], 9 bytes each. GEN[i] is
; XORed in when bit i of the 5 bits pushed off the top is set.
gen:      .byte $01,$9d,$c5,$00,$ce,$73,$fd,$e2,$10
          .byte $01,$bf,$ae,$00,$de,$f7,$7f,$e5,$29
          .byte $01,$fb,$d9,$20,$ff,$fe,$7b,$ee,$52
          .byte $01,$73,$96,$40,$bd,$ee,$e3,$fd,$ad
          .byte $00,$77,$29,$a0,$39,$cf,$c7,$5f,$5a
; MS32_CONST: the residue a valid string leaves behind.
ms32_const: .byte $01,$0c,$e0,$79,$5c,$2f,$d1,$e6,$2a
; The starting residue, 0x23181b3. It is what you get by starting from 1
; and feeding in the prefix "ms", expanded to the five values 3, 3, 0, 13,
; 19 as in bech32. Starting here means the prefix is part of the checksum
; without having to feed it in every time.
res_init:   .byte $00,$00,$00,$00,$00,$02,$31,$81,$b3

; Per seed size (see seed_sizes): total string length and payload length.
; For example a 16-byte seed is 128 bits, which takes 26 characters of 5
; bits (130 bits, the last 2 being padding). The string is then
; "MS1" (3) + header (6) + payload (26) + checksum (13) = 48 characters.
str_len:  .byte 48, 54, 61, 67, 74
pay_len:  .byte 26, 32, 39, 45, 52

.code

; ---- Checksum ---------------------------------------------------------------

; cx_polymod: compute the residue of cx_data[0 .. cx_len-1] into res. This is
; BIP-93 ms32_polymod: start from res_init and feed in each value.
; In: cx_data, cx_len. Out: res. Clobbers A, X, Y, cx_pos.
cx_polymod:
    ldx #8                  ; copy the 9 bytes of res_init, last first
@init:
    lda res_init,x          ; A = byte X of the starting residue
    sta res,x               ; store it in the residue
    dex                     ; next byte down
    bpl @init               ; repeat until X goes below 0
    stz cx_pos              ; cx_pos = 0, the first value to feed in
@loop:
    ldx cx_pos              ; X = position of the next value
    cpx cx_len              ; past the last value?
    bcs @done               ; yes: finished
    lda cx_data,x           ; A = the next value
    jsr cx_step             ; feed it into the residue
    inc cx_pos              ; move to the next value
    bra @loop
@done:
    rts

; cx_step: feed the 5-bit value in A into the residue. This is one iteration
; of the loop in BIP-93 ms32_polymod:
;   top = residue >> 60
;   residue = (residue & 0x0fffffffffffffff) << 5 ^ value
;   residue ^= GEN[i] for each bit i set in top
; In: A, res. Out: res. Clobbers A, X, Y, top, value.
cx_step:
    sta value               ; keep the value to feed in
    ; top = residue >> 60, the 5 bits that the shift will push out
    ; (bit 64 from res+0, bits 63-60 from the high half of res+1).
    lda res+1               ; A = residue bits 63-56
    lsr a                   ; shift right 4 times, leaving
    lsr a                   ; bits 63-60 in the low 4 bits
    lsr a
    lsr a
    sta top                 ; top = bits 63-60, as bits 3-0
    lda res                 ; A = res+0, which holds only bit 64
    lsr a                   ; carry = bit 64
    bcc @shift              ; bit 64 clear: top is complete
    lda top                 ; bit 64 set: put it in bit 4 of top
    ora #$10
    sta top
@shift:
    ; residue = (residue & 0x0fffffffffffffff) << 5 ^ value
    ldy #5                  ; shift the whole residue left 5 times
@shl:
    asl res+8               ; shift the lowest byte left; carry = its top bit
    rol res+7               ; each rol shifts the next byte up, taking
    rol res+6               ; in the carry from the byte below it, so
    rol res+5               ; the 9 bytes shift as one 72-bit number
    rol res+4
    rol res+3
    rol res+2
    rol res+1
    rol res
    dey                     ; one shift done
    bne @shl                ; repeat until all 5 are done
    lda res                 ; the old top 5 bits are now in bits 5-1
    and #$01                ; of res+0: keep only bit 0 (the new bit 64)
    sta res                 ; and drop them
    lda res+8               ; the low 5 bits are now zero, so OR-ing in
    ora value               ; the new value is the same as XOR-ing it
    sta res+8
    ; residue ^= GEN[i] for each bit i set in top
    ldx #0                  ; offset of GEN[i] in gen
@gen:
    lsr top                 ; carry = bit i of top (bit 0 first)
    bcc @skip               ; bit clear: leave the residue as it is
    ldy #0                  ; bit set: XOR GEN[i] into the residue,
@xor:                       ; one byte at a time (Y = byte number)
    lda gen,x               ; A = byte Y of GEN[i]
    eor res,y               ; XOR with byte Y of the residue
    sta res,y               ; and store it back
    inx                     ; next byte of gen
    iny                     ; next byte of res
    cpy #9                  ; all 9 bytes done?
    bne @xor                ; no: next byte
    bra @next               ; yes: X now points at GEN[i+1]
@skip:
    txa                     ; move X past GEN[i] without using it:
    adc #9                  ; carry is clear
    tax                     ; X = X + 9, the offset of GEN[i+1]
@next:
    cpx #5*9                ; past GEN[4], the end of the table?
    bcc @gen                ; no: next bit of top
    rts

; cx_verify: check the checksum of cx_data[0 .. cx_len-1], which must
; include the 13 checksum values at the end. C=0 if it is valid (the residue
; equals ms32_const), C=1 if not. Clobbers A, X, Y, cx_pos.
cx_verify:
    jsr cx_polymod          ; res = residue of the whole data part
    ldx #8                  ; compare 9 bytes, last first
@loop:
    lda res,x               ; A = byte X of the residue
    cmp ms32_const,x        ; does it match ms32_const?
    bne @bad                ; no: invalid
    dex                     ; next byte down
    bpl @loop               ; repeat until X goes below 0
    clc                     ; all 9 match: C=0, valid
    rts
@bad:
    sec                     ; C=1, invalid
    rts

; cx_add_checksum: append the 13 checksum values to cx_data. This is BIP-93
; ms32_create_checksum.
; In: cx_data[0 .. cx_len-1] without a checksum. Out: cx_data with the
; checksum appended, and cx_len 13 larger. Clobbers A, X, Y, cx_pos, res.
cx_add_checksum:
    jsr cx_polymod          ; res = residue of the data so far
    lda #CX_CHK_LEN         ; feed in 13 zeros
    sta cx_pos              ; cx_pos counts them down
@zeros:
    lda #0                  ; A = 0
    jsr cx_step             ; feed it in
    dec cx_pos              ; one fewer to go
    bne @zeros              ; repeat until all 13 are fed in
    ldx #8                  ; residue ^= ms32_const, 9 bytes, last first
@const:
    lda res,x               ; A = byte X of the residue
    eor ms32_const,x        ; XOR with byte X of the constant
    sta res,x               ; and store it back
    dex                     ; next byte down
    bpl @const              ; repeat until X goes below 0
    ; Read the 65-bit result 5 bits at a time, starting at bit 64.
    lda #<res               ; point the bit reader (bits.s)
    ldx #>res               ; at the residue
    jsr bits_start          ; it starts at bit 7 of res+0...
    lda #$01                ; ...but the residue starts at bit 0 of res+0
    sta bitmask             ; (bit 64), so start there instead
    lda cx_len              ; cx_pos = cx_len + 13, the position just
    clc                     ; past the last checksum value
    adc #CX_CHK_LEN
    sta cx_pos
    ldx cx_len              ; X = where the first checksum value goes
@out:
    lda #5                  ; read the next 5 bits
    jsr bits_get            ; into val (bits_get keeps X)
    lda val                 ; A = the 5-bit value
    sta cx_data,x           ; append it to cx_data
    inx                     ; next position
    cpx cx_pos              ; all 13 written?
    bne @out                ; no: next one
    stx cx_len              ; cx_len now includes the checksum
    rts

; ---- Encoding ---------------------------------------------------------------

; cx_encode: write the codex32 secret for the A bytes in buf to text, as an
; uppercase string starting "MS1". Uses cx_thresh and cx_id for the header,
; and sets the padding bits to zero. Also leaves the data part (header,
; payload and checksum, without "MS1") in cx_data and cx_len, so the user
; interface can show the bits behind each character.
; Clobbers A, X, Y, buf (zeroed after the seed), cx_pos, res.
cx_encode:
    sta enclen              ; number of bytes to encode
    jsr buf_pad             ; zero buf after them: zero padding bits
    lda cx_thresh           ; header character 0: the threshold
    sta cx_data
    ldx #3                  ; header characters 1-4: the identifier,
@id:                        ; copied last first
    lda cx_id,x             ; A = identifier character X
    sta cx_data+1,x         ; store it after the threshold
    dex                     ; next character down
    bpl @id                 ; repeat until X goes below 0
    lda #CX_VS              ; header character 5: share index 's',
    sta cx_data+5           ; which marks the secret itself
    lda enclen              ; A = seed length
    jsr seed_index          ; X = index of this seed size in the tables
    lda pay_len,x           ; A = payload length for this size
    clc
    adc #CX_HDR_LEN         ; plus the 6 header characters
    sta cx_len              ; = where the payload ends
    lda #<buf               ; point the bit reader (bits.s)
    ldx #>buf               ; at the seed in buf
    jsr bits_start
    ldx #CX_HDR_LEN         ; X = where the payload starts in cx_data
@payload:
    lda #5                  ; read the next 5 bits of the seed
    jsr bits_get            ; into val (bits_get keeps X)
    lda val                 ; A = the 5-bit value
    sta cx_data,x           ; store it as the next payload character
    inx                     ; next position
    cpx cx_len              ; reached the end of the payload?
    bne @payload            ; no: next character
    jsr cx_add_checksum     ; append the checksum to cx_data
    ; Write the string: "MS1", then each value as its character.
    jsr out_start           ; start writing at the beginning of text
    lda #'M'                ; the prefix, which isn't stored in cx_data
    jsr out_putc
    lda #'S'
    jsr out_putc
    lda #'1'
    jsr out_putc
    ldx #0                  ; X = position in cx_data
@char:
    cpx cx_len              ; past the last value?
    bcs @end                ; yes: finished
    ldy cx_data,x           ; Y = the 5-bit value
    lda charset,y           ; A = its character
    jsr toupper             ; in upper case
    jsr out_putc            ; write it
    inx                     ; next value
    bra @char
@end:
    jmp out_end             ; end the text; out_end returns for us

; ---- Decoding ---------------------------------------------------------------

; cx_charval: convert the character in A (either case) to its 5-bit value.
; C=0 and the value in A if it is a codex32 character; C=1 if not.
; Clobbers X.
cx_charval:
    jsr tolower             ; charset is lowercase
    ldx #31                 ; search charset from the end
@loop:
    cmp charset,x           ; is it character X?
    beq @found              ; yes
    dex                     ; no: try the one before
    bpl @loop               ; until X goes below 0
    sec                     ; not in charset: C=1
    rts
@found:
    txa                     ; A = its position, which is its value
    clc                     ; C=0, found
    rts

; cx_decode: decode the codex32 secret in the string at A/X into buf.
; On success returns C=0 with the seed in buf and its length in A, and sets
; cx_thresh, cx_id and have_id. On failure returns C=1 and an error code
; (E_CX_*) in A; for E_CX_SHARE, X holds the share index character.
; Nonzero padding bits are accepted, as BIP-93 allows; they land in buf
; just past the end of the seed and are not used. Clobbers X, Y.
cx_decode:
    jsr in_start            ; start reading the string
    jsr cx_scan             ; find the string, check its case and length
    bcs @fail               ; error: code in A
    jsr cx_read             ; check "MS1", fill cx_data
    bcs @fail               ; error: code in A
    jsr cx_check            ; check the header and the checksum
    bcs @fail               ; error: code in A (and X)
    ; It is a valid secret. Keep the header, unpack the payload into buf.
    lda cx_data             ; header character 0: the threshold
    sta cx_thresh
    ldx #3                  ; header characters 1-4: the identifier,
@id:                        ; copied last first
    lda cx_data+1,x         ; A = identifier character X
    sta cx_id,x             ; keep it
    dex                     ; next character down
    bpl @id                 ; repeat until X goes below 0
    lda #1                  ; mark the identifier as set
    sta have_id
    lda #<buf               ; point the bit writer (bits.s)
    ldx #>buf               ; at buf
    jsr bits_start
    ldx sizeidx             ; X = index of this seed size in the tables
    lda pay_len,x           ; A = payload length for this size
    clc
    adc #CX_HDR_LEN         ; plus the 6 header characters
    sta cx_pos              ; = where the payload ends
    ldx #CX_HDR_LEN         ; X = where the payload starts
@unpack:
    lda cx_data,x           ; A = the next payload value
    sta val                 ; val = the bits to write
    lda #5                  ; write its 5 bits into buf
    jsr bits_put            ; (bits_put keeps X)
    inx                     ; next payload value
    cpx cx_pos              ; reached the end of the payload?
    bne @unpack             ; no: next one
    ldx sizeidx             ; A = the seed length in bytes,
    lda seed_sizes,x        ; from this seed size's index
    clc                     ; C=0, success
@fail:
    rts

; cx_scan: find the codex32 string at inptr, check its case and length, and
; set start and sizeidx. The string must be the only thing left in the
; text. C=1 and an error code in A on failure. Clobbers A, X.
; Checking the length here also guarantees that cx_read can't write past
; the end of cx_data, however long the text is.
cx_scan:
    jsr in_skip_spaces      ; skip any spaces before the string
    lda inptr               ; remember where it starts
    sta start
    lda inptr+1
    sta start+1
    stz cases               ; no letters seen yet
    ldx #0                  ; X = length of the string so far
@measure:
    jsr in_get              ; A = next character
    beq @measured           ; NUL: the string has ended
    cmp #' '                ; a space?
    beq @measured           ; yes: the string has ended
    cmp #'a'                ; below 'a'?
    bcc @notlower           ; yes: not a lowercase letter
    cmp #'z'+1              ; above 'z'?
    bcs @notlower           ; yes: not a lowercase letter
    lda #1                  ; lowercase: bit 0
    bra @case
@notlower:
    cmp #'A'                ; below 'A'?
    bcc @counted            ; yes: not a letter (a digit, say)
    cmp #'Z'+1              ; above 'Z'?
    bcs @counted            ; yes: not a letter
    lda #2                  ; uppercase: bit 1
@case:
    ora cases               ; record which case was seen
    sta cases
@counted:
    inx                     ; one more in the length
    bne @measure            ; 256 or more wraps X to 0: far too long
    bra @badlen
@measured:
    jsr in_skip_spaces      ; skip spaces after the string
    bne @trailing           ; anything else left is an error
    lda cases               ; both bits set means both cases were seen,
    cmp #3                  ; which BIP-93 forbids
    beq @mixed
    txa                     ; A = the string's length
    ldx #4                  ; look it up in str_len, from the end
@length:
    cmp str_len,x           ; is it the length for size X?
    beq @found              ; yes
    dex                     ; no: try the size before
    bpl @length             ; until X goes below 0
@badlen:
    FAIL E_CX_LENGTH
@found:
    stx sizeidx             ; remember the seed size
    clc                     ; C=0, success
    rts
@trailing:
    FAIL E_CX_TRAILING
@mixed:
    FAIL E_CX_MIXED

; cx_read: check the "MS1" prefix and threshold digit of the string at start,
; and convert its data part (everything after "MS1") into cx_data and
; cx_len. C=1 and an error code in A on failure. Clobbers A, X.
cx_read:
    lda start               ; read from the start of the string again
    ldx start+1
    jsr in_start
    jsr in_get              ; first character must be 'm' or 'M'
    jsr tolower
    cmp #'m'
    bne @hrp                ; it isn't
    jsr in_get              ; second must be 's' or 'S'
    jsr tolower
    cmp #'s'
    bne @hrp                ; it isn't
    jsr in_get              ; third must be the separator '1'
    cmp #'1'
    bne @hrp                ; it isn't
    ; The threshold, the first character of the data part, must be a digit.
    jsr in_peek             ; A = the threshold character
    cmp #'0'                ; below '0'?
    bcc @thresh             ; yes: not a digit
    cmp #'9'+1              ; above '9'?
    bcs @thresh             ; yes: not a digit
    stz cx_len              ; cx_data is empty so far
@convert:
    jsr in_get              ; A = next character
    beq @done               ; NUL: finished
    cmp #' '                ; a space?
    beq @done               ; yes: finished
    jsr cx_charval          ; A = its 5-bit value
    bcs @badchar            ; not a codex32 character
    ldx cx_len              ; X = next free position in cx_data
    sta cx_data,x           ; store the value
    inc cx_len              ; one more value
    bra @convert
@done:
    clc                     ; C=0, success
    rts
@hrp:
    FAIL E_CX_HRP
@thresh:
    FAIL E_CX_THRESH
@badchar:
    FAIL E_CX_CHAR

; cx_check: check the header rules and checksum of cx_data, and that it is
; the secret rather than a share. C=1 and an error code in A on failure;
; for E_CX_SHARE, X holds the share index character. Clobbers A, X, Y.
cx_check:
    ; Threshold 0 is only allowed on the secret.
    lda cx_data             ; A = the threshold
    cmp #CX_V0              ; is it '0'?
    bne @checksum           ; no: nothing more to check here
    lda cx_data+5           ; yes: the share index
    cmp #CX_VS              ; must be 's'
    bne @thresh0            ; it isn't
@checksum:
    jsr cx_verify           ; check the checksum
    bcs @badsum             ; invalid
    lda cx_data+5           ; valid. Is the share index 's'?
    cmp #CX_VS
    bne @share              ; no: it's a share, not the secret
    clc                     ; yes: C=0, success
    rts
@thresh0:
    FAIL E_CX_THRESH0
@badsum:
    FAIL E_CX_SUM
@share:
    ; The share's checksum is valid, but its payload isn't the seed.
    ldx cx_data+5           ; X = the share index value
    lda charset,x           ; A = its character
    jsr toupper             ; in upper case
    tax                     ; X = the character, as the detail
    FAIL E_CX_SHARE

; cx_parse_id: set the identifier from the 4 characters in the string at
; A/X. Spaces before and after are ignored. Returns C=0 on success, or C=1
; and E_CX_ID in A. The characters are collected in cx_data first, so cx_id
; only changes if all 4 are valid. This overwrites cx_data, which cx_encode
; rebuilds whenever it's next needed. Clobbers A, X, cx_pos.
cx_parse_id:
    jsr in_start            ; start reading the string
    jsr in_skip_spaces      ; skip spaces before the identifier
    stz cx_pos              ; cx_pos = characters read so far
@loop:
    jsr in_get              ; A = next character
    jsr cx_charval          ; A = its 5-bit value
    bcs @bad                ; not a codex32 character (or the NUL)
    ldx cx_pos              ; X = where it goes
    sta cx_data,x           ; keep it for now
    inc cx_pos              ; one more read
    lda cx_pos
    cmp #4                  ; all 4 read?
    bne @loop               ; no: next one
    jsr in_skip_spaces      ; skip spaces after the identifier
    bne @bad                ; anything else left is an error
    ldx #3                  ; all valid: copy the 4 values into cx_id,
@copy:                      ; last first
    lda cx_data,x           ; A = character X
    sta cx_id,x             ; store it
    dex                     ; next character down
    bpl @copy               ; repeat until X goes below 0
    lda #1                  ; mark the identifier as set
    sta have_id
    clc                     ; C=0, success
    rts
@bad:
    FAIL E_CX_ID
