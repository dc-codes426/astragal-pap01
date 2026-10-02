; state.s -- the seed and other state shared between modules.
;
; All of this lives in SRAM and is wiped on reset (see main.s).

.include "astragal.inc"

.bss
seed:      .res SEED_MAX    ; the current seed
seedlen:   .res 1           ; its length in bytes; 0 when no seed is loaded
buf:       .res BUF_SIZE    ; working buffer for encoders and decoders
linebuf:   .res LINE_MAX+1  ; the last input line, NUL-terminated
linelen:   .res 1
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
    ldx #0
@copy:
    cpx seedlen
    bcs @zero
    lda seed,x
    sta buf,x
    inx
    bra @copy
@zero:
    cpx #BUF_SIZE
    bcs @done
    stz buf,x
    inx
    bra @zero
@done:
    rts

; buf_to_seed: make the first A bytes of buf the new seed, and zero the
; unused end of the seed. Clobbers A, X.
buf_to_seed:
    sta seedlen
    ldx #0
@copy:
    cpx seedlen
    bcs @zero
    lda buf,x
    sta seed,x
    inx
    bra @copy
@zero:
    cpx #SEED_MAX
    bcs @done
    stz seed,x
    inx
    bra @zero
@done:
    rts

; seed_index: X = position of seedlen in seed_sizes (0-4). Clobbers A.
seed_index:
    lda seedlen
    sec
    sbc #SEED_MIN
    lsr a
    lsr a
    tax
    rts
