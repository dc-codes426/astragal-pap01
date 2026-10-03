; sha256.s -- SHA-256 (FIPS 180-4) of a short message.
;
; BIP-39 only needs the hash of the seed itself, at most 32 bytes, so this
; handles messages that fit in a single 64-byte block (up to 55 bytes).
; 32-bit words are stored big-endian, as in the standard, so the message
; block and the result need no byte swapping.
;
; How a 32-bit word is held: the 6502 works on one byte at a time, so each
; 32-bit word takes 4 bytes in a row, most significant byte first
; ("big-endian"). For a word at address w:
;
;     w+0  bits 31-24   (most significant)
;     w+1  bits 23-16
;     w+2  bits 15-8
;     w+3  bits 7-0     (least significant)
;
; The 8-bit CPU can't add, rotate or shift a whole word at once, so the
; macros and routines below do it one byte at a time. Once you trust them,
; the rest of the file reads like the standard.
;
; Section numbers below refer to FIPS 180-4.

.include "astragal.inc"

; Working memory, wiped after every command (see astragal.cfg).
.segment "SCRATCH"
sha_h:   .res 32            ; hash state H0-H7; the result
sha_v:   .res 32            ; working variables a-h
sha_w:   .res 256           ; message schedule W0-W63
t1:      .res 4             ; T1 in a round; also scratch in the schedule
t2:      .res 4             ; T2 in a round; also scratch in the schedule
rt:      .res 4             ; value being rotated
sh:      .res 4             ; value being shifted
fn:      .res 4             ; Ch or Maj
sha_x:   .res 1             ; 4 * round number
sha_len: .res 1             ; message length in bytes

; Addresses of the working variables inside sha_v, 4 bytes each.
; d is never named: it is only moved into e (see the shuffle in @round).
VA = sha_v+0                ; a
VB = sha_v+4                ; b
VC = sha_v+8                ; c
VE = sha_v+16               ; e
VF = sha_v+20               ; f
VG = sha_v+24               ; g
VH = sha_v+28               ; h

; ---- 32-bit macros (big-endian) -------------------------------------------
;
; Each macro expands into straight-line code: .repeat 4, i writes its body
; four times, with i = 0, 1, 2, 3, once for each byte of the word.
; All of them clobber A. The "X" versions add the X register to the address
; of one operand, so X picks which word of a table to use (X = 4 * index).

; CP32: dst = src. Copies the 4 bytes in order.
.macro CP32 dst, src
    .repeat 4, i            ; for each byte i = 0..3:
    lda src+i               ; A = byte i of src
    sta dst+i               ; byte i of dst = A
    .endrepeat
.endmacro

; CP32X: dst = src[X]. Copies the word at src+X.
.macro CP32X dst, src
    .repeat 4, i            ; for each byte i = 0..3:
    lda src+i,x             ; A = byte i of the word at src+X
    sta dst+i               ; byte i of dst = A
    .endrepeat
.endmacro

; ST32X: dst[X] = src. Stores src into the word at dst+X.
.macro ST32X dst, src
    .repeat 4, i            ; for each byte i = 0..3:
    lda src+i               ; A = byte i of src
    sta dst+i,x             ; byte i of the word at dst+X = A
    .endrepeat
.endmacro

; XOR32: dst ^= src. XOR works bit by bit, with nothing carried between
; bytes, so the bytes can be done in any order.
.macro XOR32 dst, src
    .repeat 4, i            ; for each byte i = 0..3:
    lda dst+i               ; A = byte i of dst
    eor src+i               ; A = A XOR byte i of src
    sta dst+i               ; put it back in dst
    .endrepeat
.endmacro

; ADD32: dst += src, modulo 2^32, as the standard requires.
; Addition is done the way you add by hand: start at the least significant
; byte (w+3) and work up to the most significant (w+0), so each byte's
; carry goes into the next. The 6502's adc adds the carry flag in for us
; and sets it again for the next byte. The carry out of the top byte is
; dropped, which is what makes it modulo 2^32.
.macro ADD32 dst, src
    clc                     ; no carry into the lowest byte
    .repeat 4, i            ; for i = 0..3, byte 3-i: from w+3 up to w+0
    lda dst+3-i             ; A = this byte of dst
    adc src+3-i             ; A = A + this byte of src + carry
    sta dst+3-i             ; put it back; carry goes to the next byte
    .endrepeat
.endmacro

; ADD32X: dst += src[X], modulo 2^32. Same as ADD32, but the word added is
; at src+X.
.macro ADD32X dst, src
    clc                     ; no carry into the lowest byte
    .repeat 4, i            ; for i = 0..3, byte 3-i: from w+3 up to w+0
    lda dst+3-i             ; A = this byte of dst
    adc src+3-i,x           ; A = A + this byte of src[X] + carry
    sta dst+3-i             ; put it back; carry goes to the next byte
    .endrepeat
.endmacro

.rodata
; Initial hash value H0-H7 (section 5.3.3). .dbyt stores each 16-bit
; number high byte first, so each pair of numbers is one big-endian word:
; $6a09, $e667 is H0 = $6a09e667.
sha_iv:
    .dbyt $6a09, $e667, $bb67, $ae85, $3c6e, $f372, $a54f, $f53a
    .dbyt $510e, $527f, $9b05, $688c, $1f83, $d9ab, $5be0, $cd19
; The 64 round constants K0-K63 (section 4.2.2), stored the same way.
sha_k:
    .dbyt $428a, $2f98, $7137, $4491, $b5c0, $fbcf, $e9b5, $dba5
    .dbyt $3956, $c25b, $59f1, $11f1, $923f, $82a4, $ab1c, $5ed5
    .dbyt $d807, $aa98, $1283, $5b01, $2431, $85be, $550c, $7dc3
    .dbyt $72be, $5d74, $80de, $b1fe, $9bdc, $06a7, $c19b, $f174
    .dbyt $e49b, $69c1, $efbe, $4786, $0fc1, $9dc6, $240c, $a1cc
    .dbyt $2de9, $2c6f, $4a74, $84aa, $5cb0, $a9dc, $76f9, $88da
    .dbyt $983e, $5152, $a831, $c66d, $b003, $27c8, $bf59, $7fc7
    .dbyt $c6e0, $0bf3, $d5a7, $9147, $06ca, $6351, $1429, $2967
    .dbyt $27b7, $0a85, $2e1b, $2138, $4d2c, $6dfc, $5338, $0d13
    .dbyt $650a, $7354, $766a, $0abb, $81c2, $c92e, $9272, $2c85
    .dbyt $a2bf, $e8a1, $a81a, $664b, $c24b, $8b70, $c76c, $51a3
    .dbyt $d192, $e819, $d699, $0624, $f40e, $3585, $106a, $a070
    .dbyt $19a4, $c116, $1e37, $6c08, $2748, $774c, $34b0, $bcb5
    .dbyt $391c, $0cb3, $4ed8, $aa4a, $5b9c, $ca4f, $682e, $6ff3
    .dbyt $748f, $82ee, $78a5, $636f, $84c8, $7814, $8cc7, $0208
    .dbyt $90be, $fffa, $a450, $6ceb, $bef9, $a3f7, $c671, $78f2

.code

; sha256_buf: hash the first A bytes of buf into sha_h.
; In:  A = message length in bytes; must be 55 or less (not checked).
;      buf = the message.
; Out: sha_h = the 32-byte SHA-256 hash.
; Clobbers A, X, Y and tmp. The message stays in sha_w afterwards.
sha256_buf:
    sta sha_len             ; keep the message length
    ; Padding (section 5.1.1): the 64-byte block is the message, a $80
    ; byte (a single 1 bit), zeros, and the message length in bits as a
    ; 64-bit number in the last 8 bytes. The block is W0-W15 (section 5.2).
    ldx #0                  ; X = position in the block
@copy:
    cpx sha_len             ; copied the whole message?
    bcs @pad                ; yes: start the padding
    lda buf,x               ; A = next message byte
    sta sha_w,x             ; put it in the block
    inx                     ; next byte
    bra @copy
@pad:
    lda #$80                ; a 1 bit, then seven 0 bits
    sta sha_w,x             ; goes right after the message
    inx                     ; next byte
@zero:
    cpx #62                 ; reached the last 2 bytes of the block?
    bcs @length             ; yes: write the length there
    stz sha_w,x             ; no: this byte is zero
    inx                     ; next byte
    bra @zero
@length:
    ; Bytes 56-61 are already zero: the length (at most 55 * 8 = 440
    ; bits) fits in the last two bytes, 62 and 63.
    ; Length in bits = bytes * 8, computed as three left shifts of the
    ; 16-bit value in sha_w+62 (high) and A (low).
    stz sha_w+62            ; high byte starts at 0
    lda sha_len             ; low byte starts as the length in bytes
    asl a                   ; shift left; the top bit goes to carry...
    rol sha_w+62            ; ...and carry goes into the high byte (x2)
    asl a                   ; again
    rol sha_w+62            ; (x4)
    asl a                   ; and again
    rol sha_w+62            ; (x8)
    sta sha_w+63            ; store the low byte
    ; Initial hash value (section 5.3.3): copy H0-H7 into sha_h.
    ldx #31                 ; 32 bytes, copied from the last to the first
@iv:
    lda sha_iv,x            ; A = byte X of the initial hash value
    sta sha_h,x             ; into the hash state
    dex                     ; previous byte
    bpl @iv                 ; until X goes below 0
    ; fall through

; sha256_block: hash one 64-byte block into sha_h (section 6.2.2).
; In:  sha_w bytes 0-63 = the block, as W0-W15.
;      sha_h = the hash state so far.
; Out: sha_h = the updated hash state.
; Clobbers A, X, Y and tmp. Fills sha_w with W16-W63, and uses sha_v,
; t1, t2, rt, sh, fn and sha_x.
sha256_block:
    ; Step 1, message schedule (section 6.2.2, step 1):
    ; W[t] = s1(W[t-2]) + W[t-7] + s0(W[t-15]) + W[t-16], for t = 16..63
    ; (s0 and s1 are the standard's small sigma functions, section 4.1.2.)
    ; X = 4*t is the offset of W[t] in sha_w; so W[t-n] is at sha_w-n*4+X.
    ldx #16*4               ; start at t = 16
    stx sha_x               ; keep 4*t
@schedule:
    ; t1 = s1(W[t-2]) = ROTR17 ^ ROTR19 ^ SHR10
    CP32X rt, sha_w-2*4     ; rt = W[t-2], for rotating
    CP32X sh, sha_w-2*4     ; sh = W[t-2], for shifting
    ldy #17                 ; rotate right 17 bits:
    jsr rotr                ; rt = ROTR17(W[t-2])
    CP32 t1, rt             ; t1 = ROTR17
    ldy #2                  ; 2 more bits makes 19:
    jsr rotr                ; rt = ROTR19(W[t-2])
    XOR32 t1, rt            ; t1 = ROTR17 ^ ROTR19
    ldy #10                 ; shift right 10 bits:
    jsr shr                 ; sh = SHR10(W[t-2])
    XOR32 t1, sh            ; t1 = ROTR17 ^ ROTR19 ^ SHR10 = s1
    ; t2 = s0(W[t-15]) = ROTR7 ^ ROTR18 ^ SHR3
    ldx sha_x               ; X = 4*t
    CP32X rt, sha_w-15*4    ; rt = W[t-15], for rotating
    CP32X sh, sha_w-15*4    ; sh = W[t-15], for shifting
    ldy #7                  ; rotate right 7 bits:
    jsr rotr                ; rt = ROTR7(W[t-15])
    CP32 t2, rt             ; t2 = ROTR7
    ldy #11                 ; 11 more bits makes 18:
    jsr rotr                ; rt = ROTR18(W[t-15])
    XOR32 t2, rt            ; t2 = ROTR7 ^ ROTR18
    ldy #3                  ; shift right 3 bits:
    jsr shr                 ; sh = SHR3(W[t-15])
    XOR32 t2, sh            ; t2 = ROTR7 ^ ROTR18 ^ SHR3 = s0
    ; W[t] = t1 + t2 + W[t-7] + W[t-16]
    ADD32 t1, t2            ; t1 = s1 + s0
    ldx sha_x               ; X = 4*t
    ADD32X t1, sha_w-7*4    ; t1 += W[t-7]
    ADD32X t1, sha_w-16*4   ; t1 += W[t-16]
    ST32X sha_w, t1         ; W[t] = t1
    txa                     ; A = 4*t
    clc
    adc #4                  ; A = 4*(t+1)
    sta sha_x               ; keep it
    tax                     ; and in X for the next pass
    beq @rounds_init        ; done after W[63], when 4*t wraps to 0
    jmp @schedule           ; (too far for a branch instruction)

@rounds_init:
    ; Step 2: a..h = H0..H7 (section 6.2.2, step 2).
    ldx #31                 ; 32 bytes, from the last to the first
@load:
    lda sha_h,x             ; A = byte X of the hash state
    sta sha_v,x             ; into the working variables
    dex                     ; previous byte
    bpl @load               ; until X goes below 0
    stz sha_x               ; start at round t = 0 (sha_x = 4*t)
@round:
    ; Step 3, one round t = 0..63 (section 6.2.2, step 3).
    ; S0 and S1 are the standard's capital sigma functions (section 4.1.2).
    ; T1 = h + S1(e) + Ch(e,f,g) + K[t] + W[t]
    ; S1(e) = ROTR6 ^ ROTR11 ^ ROTR25
    CP32 rt, VE             ; rt = e
    ldy #6                  ; rotate right 6 bits:
    jsr rotr                ; rt = ROTR6(e)
    CP32 t1, rt             ; t1 = ROTR6
    ldy #5                  ; 5 more bits makes 11:
    jsr rotr                ; rt = ROTR11(e)
    XOR32 t1, rt            ; t1 = ROTR6 ^ ROTR11
    ldy #14                 ; 14 more bits makes 25:
    jsr rotr                ; rt = ROTR25(e)
    XOR32 t1, rt            ; t1 = ROTR6 ^ ROTR11 ^ ROTR25 = S1(e)
    ; Ch(e,f,g) = (e AND f) XOR (NOT e AND g)  (section 4.1.2)
    ; "Choose": each bit of e picks the bit from f (if 1) or g (if 0).
    ; Bitwise, so it is done one byte at a time, X = 3..0.
    ldx #3                  ; X = byte within the word
@ch:
    lda VE,x                ; A = byte of e
    and VF,x                ; A = e AND f
    sta tmp                 ; keep it
    lda VE,x                ; A = byte of e
    eor #$FF                ; A = NOT e
    and VG,x                ; A = NOT e AND g
    eor tmp                 ; A = (e AND f) XOR (NOT e AND g)
    sta fn,x                ; byte of Ch
    dex                     ; previous byte
    bpl @ch                 ; until all 4 are done
    ADD32 t1, fn            ; t1 = S1(e) + Ch
    ADD32 t1, VH            ; t1 += h
    ldx sha_x               ; X = 4*t
    ADD32X t1, sha_k        ; t1 += K[t]
    ADD32X t1, sha_w        ; t1 += W[t]; now t1 = T1
    ; T2 = S0(a) + Maj(a,b,c)
    ; S0(a) = ROTR2 ^ ROTR13 ^ ROTR22
    CP32 rt, VA             ; rt = a
    ldy #2                  ; rotate right 2 bits:
    jsr rotr                ; rt = ROTR2(a)
    CP32 t2, rt             ; t2 = ROTR2
    ldy #11                 ; 11 more bits makes 13:
    jsr rotr                ; rt = ROTR13(a)
    XOR32 t2, rt            ; t2 = ROTR2 ^ ROTR13
    ldy #9                  ; 9 more bits makes 22:
    jsr rotr                ; rt = ROTR22(a)
    XOR32 t2, rt            ; t2 = ROTR2 ^ ROTR13 ^ ROTR22 = S0(a)
    ; Maj(a,b,c) = (a AND b) OR (c AND (a OR b))
    ; "Majority": each bit is whichever value at least two of a, b, c have.
    ; The standard writes it (a AND b) XOR (a AND c) XOR (b AND c); this
    ; form gives the same result. Done one byte at a time, X = 3..0.
    ldx #3                  ; X = byte within the word
@maj:
    lda VA,x                ; A = byte of a
    ora VB,x                ; A = a OR b
    and VC,x                ; A = c AND (a OR b)
    sta tmp                 ; keep it
    lda VA,x                ; A = byte of a
    and VB,x                ; A = a AND b
    ora tmp                 ; A = (a AND b) OR (c AND (a OR b))
    sta fn,x                ; byte of Maj
    dex                     ; previous byte
    bpl @maj                ; until all 4 are done
    ADD32 t2, fn            ; t2 = S0(a) + Maj = T2
    ; The shuffle: h=g, g=f, f=e, e=d, d=c, c=b, b=a.
    ; Each variable moves up one slot (4 bytes) in sha_v. Copying from the
    ; last byte down means nothing is overwritten before it is copied.
    ldx #27                 ; bytes 0-27 (a..g) move to 4-31 (b..h)
@move:
    lda sha_v,x             ; A = byte X
    sta sha_v+4,x           ; goes 4 bytes up, into the next variable
    dex                     ; previous byte
    bpl @move               ; until X goes below 0
    ; e = d + T1, a = T1 + T2
    ; After the shuffle, slot e holds the old d, and slot a still holds
    ; the old a (it was copied to b, not cleared).
    ADD32 VE, t1            ; e = d + T1
    CP32 VA, t1             ; a = T1
    ADD32 VA, t2            ; a = T1 + T2
    lda sha_x               ; A = 4*t
    clc
    adc #4                  ; A = 4*(t+1)
    sta sha_x               ; next round
    beq @add                ; done after round 63, when 4*t wraps to 0
    jmp @round              ; (too far for a branch instruction)

@add:
    ; Step 4: H[i] += working variable i, for i = 0..7, modulo 2^32
    ; (section 6.2.2, step 4). Like ADD32, but in a loop over all eight
    ; words: X starts at the last byte of H7 and counts down through every
    ; byte, so within each word the bytes go from least to most significant.
    ldx #31                 ; the last (least significant) byte of H7
@word:
    clc                     ; no carry into the lowest byte of this word
    .repeat 4               ; the 4 bytes of the word, low to high:
    lda sha_h,x             ; A = byte of H[i]
    adc sha_v,x             ; A = A + byte of the variable + carry
    sta sha_h,x             ; put it back; carry goes to the next byte
    dex                     ; next byte up (dex leaves carry alone)
    .endrepeat
    bpl @word               ; until X goes below 0: all 8 words done
    rts

; rotr: rotate the word rt right by Y bits (Y > 0).
; A rotation moves every bit Y places to the right, and the bits that fall
; off the right end come back in at the left. This does it one bit at a
; time, Y times. Calling it again rotates further from where rt is now,
; which is how the code above gets ROTR19 from ROTR17 with 2 more bits.
; Clobbers A, Y.
rotr:
    lda rt+3                ; A = the lowest byte
    lsr a                   ; carry = bit 0, the bit about to fall off
    ror rt                  ; top byte: carry in at bit 31, bit 24 out
    ror rt+1                ; next byte: bit 24 in, bit 16 out
    ror rt+2                ; next byte: bit 16 in, bit 8 out
    ror rt+3                ; lowest byte: bit 8 in, bit 0 out (dropped)
    dey                     ; one bit done
    bne rotr                ; repeat until Y reaches 0
    rts

; shr: shift the word sh right by Y bits (Y > 0).
; Like rotr, but the bits that fall off the right are lost, and zeros come
; in at the left. Clobbers Y.
shr:
    lsr sh                  ; top byte: 0 in at bit 31, bit 24 out to carry
    ror sh+1                ; next byte: bit 24 in, bit 16 out
    ror sh+2                ; next byte: bit 16 in, bit 8 out
    ror sh+3                ; lowest byte: bit 8 in, bit 0 out (dropped)
    dey                     ; one bit done
    bne shr                 ; repeat until Y reaches 0
    rts
