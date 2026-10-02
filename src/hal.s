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

; io_init: prepare the I/O hardware. The placeholder ports need no setup,
; so this does nothing yet. A real serial chip (the ACIA) will be set up here.
io_init:
    rts                     ; nothing to do

; io_putc: send the character in A. Preserves A, X, Y.
io_putc:
    sta IO_OUT              ; writing to the port sends the character
    rts

; io_getc: wait for a character and return it in A. Preserves X, Y.
; In the emulator, reading IO_IN waits until a key is pressed. Real hardware
; won't wait by itself, so its version will need a loop that checks whether
; a character has arrived.
io_getc:
    lda IO_IN               ; A = the next character typed
    rts
