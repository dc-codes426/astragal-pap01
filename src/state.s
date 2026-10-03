; state.s -- the seed and other state shared between modules.
;
; All of this lives in SRAM and is wiped on reset (see main.s). Each
; variable is in the region for what it may hold (see astragal.cfg): the
; seed in SECRET, the working buffers in SCRATCH, and settings in general
; RAM.
;
; There are two copies of the seed's bytes. `seed` holds the current seed.
; `buf` is the working buffer that every encoding reads from and writes to:
; a decoder writes its result into buf, and only if decoding succeeds is it
; copied into seed (buf_to_seed). Before encoding, seed is copied into buf
; (seed_to_buf).
;
; `text` holds the encoders' output, and the binary digits the user
; interface collects over several lines.

.include "astragal.inc"

; The kept secret, wiped only on reset or the x command.
.segment "SECRET"
seed:      .res SEED_MAX    ; the current seed
seedlen:   .res 1           ; its length in bytes; 0 when no seed is loaded

; Working buffers, wiped after every command.
.segment "SCRATCH"
buf:       .res BUF_SIZE    ; working buffer for encoders and decoders
text:      .res TEXT_MAX+1  ; encoded text, NUL-terminated

; Settings, never secret.
.bss
cx_thresh: .res 1           ; codex32 threshold, as a character value
cx_id:     .res 4           ; codex32 identifier, as character values
have_id:   .res 1           ; nonzero once cx_id has been set

.rodata
; Supported seed sizes in bytes. seed_index gives the position in this table,
; which the per-size tables in codex32.s and bip39.s follow.
seed_sizes: .byte 16, 20, 24, 28, 32

.code

; seed_to_buf: copy the seed into buf and zero the rest of buf.
; Clobbers A, X.
seed_to_buf:
    ldx #0                  ; X = byte position
@copy:
    cpx seedlen             ; copied the whole seed?
    bcs @pad                ; yes: zero the rest
    lda seed,x              ; copy one byte
    sta buf,x
    inx                     ; next byte
    bra @copy
@pad:
    txa                     ; A = seedlen, where the zeros start
    jmp buf_pad             ; zero the rest; buf_pad returns for us

; buf_pad: zero buf from offset A to the end. Clobbers A, X.
buf_pad:
    tax                     ; X = byte position
@loop:
    cpx #BUF_SIZE           ; reached the end of buf?
    bcs @done               ; yes: finished
    stz buf,x               ; zero one byte
    inx                     ; next byte
    bra @loop
@done:
    rts

; buf_to_seed: make the first A bytes of buf the new seed, and zero the
; unused end of the seed. Clobbers A, X.
buf_to_seed:
    sta seedlen             ; the new seed's length
    ldx #0                  ; X = byte position
@copy:
    cpx seedlen             ; copied the whole seed?
    bcs @zero               ; yes: zero the rest
    lda buf,x               ; copy one byte
    sta seed,x
    inx                     ; next byte
    bra @copy
@zero:
    cpx #SEED_MAX           ; reached the end of seed?
    bcs @done               ; yes: finished
    stz seed,x              ; zero one byte, so no part of an
    inx                     ; older, longer seed is left behind
    bra @zero
@done:
    rts

; seed_index: X = position of the seed length A in seed_sizes (0-4).
; A must be one of the supported sizes. Clobbers A.
; The sizes go up in steps of 4 from 16, so the position is (A-16)/4.
seed_index:
    sec                     ; set carry for a plain subtraction
    sbc #SEED_MIN           ; A = 0, 4, 8, 12 or 16
    lsr a                   ; divide by 2
    lsr a                   ; and by 2 again: A = 0-4
    tax                     ; X = the position
    rts
