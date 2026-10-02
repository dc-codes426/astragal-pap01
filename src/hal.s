; hal.s -- hardware abstraction: character input and output.
;
; Phase 1 talks to a serial-style terminal through two memory-mapped ports.
; The emulator in test/emu.py implements them. This file is the only one that
; touches I/O hardware, so it is what gets replaced once the display and
; keypad are chosen.

.include "astragal.inc"

IO_OUT = $6000              ; write: send one character
IO_IN  = $6001              ; read: receive one character (blocks)

.code

; io_init: prepare the I/O hardware.
io_init:
    rts

; io_putc: send the character in A. Preserves A, X, Y.
io_putc:
    sta IO_OUT
    rts

; io_getc: wait for a character and return it in A. Preserves X, Y.
io_getc:
    lda IO_IN
    rts
