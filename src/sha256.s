; sha256.s -- SHA-256 (FIPS 180-4) of a short message.
;
; BIP-39 only needs the hash of the seed itself, at most 32 bytes, so this
; handles messages that fit in a single 64-byte block (up to 55 bytes).
; 32-bit words are stored big-endian, as in the standard, so the message
; block and the result need no byte swapping.

.include "astragal.inc"

.bss
sha_h:   .res 32            ; hash state H0-H7; the result
sha_v:   .res 32            ; working variables a-h
sha_w:   .res 256           ; message schedule W0-W63
t1:      .res 4
t2:      .res 4
rt:      .res 4             ; value being rotated
sh:      .res 4             ; value being shifted
fn:      .res 4             ; Ch or Maj
sha_x:   .res 1             ; 4 * round number
sha_len: .res 1             ; message length in bytes

VA = sha_v+0
VB = sha_v+4
VC = sha_v+8
VE = sha_v+16
VF = sha_v+20
VG = sha_v+24
VH = sha_v+28

; ---- 32-bit macros (big-endian) -------------------------------------------

; dst = src
.macro CP32 dst, src
    .repeat 4, i
    lda src+i
    sta dst+i
    .endrepeat
.endmacro

; dst = src[X]
.macro CP32X dst, src
    .repeat 4, i
    lda src+i,x
    sta dst+i
    .endrepeat
.endmacro

; dst[X] = src
.macro ST32X dst, src
    .repeat 4, i
    lda src+i
    sta dst+i,x
    .endrepeat
.endmacro

; dst ^= src
.macro XOR32 dst, src
    .repeat 4, i
    lda dst+i
    eor src+i
    sta dst+i
    .endrepeat
.endmacro

; dst += src
.macro ADD32 dst, src
    clc
    .repeat 4, i
    lda dst+3-i
    adc src+3-i
    sta dst+3-i
    .endrepeat
.endmacro

; dst += src[X]
.macro ADD32X dst, src
    clc
    .repeat 4, i
    lda dst+3-i
    adc src+3-i,x
    sta dst+3-i
    .endrepeat
.endmacro

.rodata
sha_iv:
    .dbyt $6a09, $e667, $bb67, $ae85, $3c6e, $f372, $a54f, $f53a
    .dbyt $510e, $527f, $9b05, $688c, $1f83, $d9ab, $5be0, $cd19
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

; sha256_buf: hash the first A bytes of buf (A <= 55) into sha_h.
; Clobbers A, X, Y.
sha256_buf:
    sta sha_len
    ; Message block: message, $80, zeros, 64-bit length in bits.
    ldx #0
@copy:
    cpx sha_len
    bcs @pad
    lda buf,x
    sta sha_w,x
    inx
    bra @copy
@pad:
    lda #$80
    sta sha_w,x
    inx
@zero:
    cpx #62
    bcs @length
    stz sha_w,x
    inx
    bra @zero
@length:
    stz sha_w+62
    lda sha_len
    asl a
    rol sha_w+62
    asl a
    rol sha_w+62
    asl a
    rol sha_w+62
    sta sha_w+63
    ; Initial hash value.
    ldx #31
@iv:
    lda sha_iv,x
    sta sha_h,x
    dex
    bpl @iv
    ; fall through

; sha256_block: process the message block in sha_w[0..63] into sha_h.
sha256_block:
    ; Message schedule:
    ; W[t] = s1(W[t-2]) + W[t-7] + s0(W[t-15]) + W[t-16], for t = 16..63
    ldx #16*4
    stx sha_x
@schedule:
    ; t1 = s1(W[t-2]) = ROTR17 ^ ROTR19 ^ SHR10
    CP32X rt, sha_w-2*4
    CP32X sh, sha_w-2*4
    ldy #17
    jsr rotr
    CP32 t1, rt
    ldy #2
    jsr rotr
    XOR32 t1, rt
    ldy #10
    jsr shr
    XOR32 t1, sh
    ; t2 = s0(W[t-15]) = ROTR7 ^ ROTR18 ^ SHR3
    ldx sha_x
    CP32X rt, sha_w-15*4
    CP32X sh, sha_w-15*4
    ldy #7
    jsr rotr
    CP32 t2, rt
    ldy #11
    jsr rotr
    XOR32 t2, rt
    ldy #3
    jsr shr
    XOR32 t2, sh
    ; W[t] = t1 + t2 + W[t-7] + W[t-16]
    ADD32 t1, t2
    ldx sha_x
    ADD32X t1, sha_w-7*4
    ADD32X t1, sha_w-16*4
    ST32X sha_w, t1
    txa
    clc
    adc #4
    sta sha_x
    tax
    beq @rounds_init        ; done after W[63], when 4*t wraps to 0
    jmp @schedule

@rounds_init:
    ldx #31
@load:
    lda sha_h,x
    sta sha_v,x
    dex
    bpl @load
    stz sha_x
@round:
    ; t1 = h + S1(e) + Ch(e,f,g) + K[t] + W[t]
    ; S1(e) = ROTR6 ^ ROTR11 ^ ROTR25
    CP32 rt, VE
    ldy #6
    jsr rotr
    CP32 t1, rt
    ldy #5
    jsr rotr
    XOR32 t1, rt
    ldy #14
    jsr rotr
    XOR32 t1, rt
    ; Ch(e,f,g) = (e AND f) XOR (NOT e AND g)
    ldx #3
@ch:
    lda VE,x
    and VF,x
    sta tmp
    lda VE,x
    eor #$FF
    and VG,x
    eor tmp
    sta fn,x
    dex
    bpl @ch
    ADD32 t1, fn
    ADD32 t1, VH
    ldx sha_x
    ADD32X t1, sha_k
    ADD32X t1, sha_w
    ; t2 = S0(a) + Maj(a,b,c)
    ; S0(a) = ROTR2 ^ ROTR13 ^ ROTR22
    CP32 rt, VA
    ldy #2
    jsr rotr
    CP32 t2, rt
    ldy #11
    jsr rotr
    XOR32 t2, rt
    ldy #9
    jsr rotr
    XOR32 t2, rt
    ; Maj(a,b,c) = (a AND b) OR (c AND (a OR b))
    ldx #3
@maj:
    lda VA,x
    ora VB,x
    and VC,x
    sta tmp
    lda VA,x
    and VB,x
    ora tmp
    sta fn,x
    dex
    bpl @maj
    ADD32 t2, fn
    ; h=g, g=f, f=e, e=d, d=c, c=b, b=a
    ldx #27
@move:
    lda sha_v,x
    sta sha_v+4,x
    dex
    bpl @move
    ; e = d + t1, a = t1 + t2
    ADD32 VE, t1
    CP32 VA, t1
    ADD32 VA, t2
    lda sha_x
    clc
    adc #4
    sta sha_x
    beq @add                ; done after round 63
    jmp @round

@add:
    ; H[i] += working variable i
    ldx #31
@word:
    clc
    .repeat 4
    lda sha_h,x
    adc sha_v,x
    sta sha_h,x
    dex
    .endrepeat
    bpl @word
    rts

; rotr: rotate rt right by Y bits (Y > 0). Clobbers A, Y.
rotr:
    lda rt+3
    lsr a                   ; carry = bit 0
    ror rt
    ror rt+1
    ror rt+2
    ror rt+3
    dey
    bne rotr
    rts

; shr: shift sh right by Y bits (Y > 0). Clobbers Y.
shr:
    lsr sh
    ror sh+1
    ror sh+2
    ror sh+3
    dey
    bne shr
    rts
