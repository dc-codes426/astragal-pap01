; zp.s -- zero-page variables shared between modules.
;
; The zero page is the first 256 bytes of RAM ($0000-$00FF). The CPU reaches
; it with shorter, faster instructions, and only zero-page variables can be
; used as pointers (the (ptr) and (ptr),y addressing modes). So the pointers,
; and the variables used in the tightest loops, live here.
;
; Like all of RAM, these are zeroed on reset (see main.s). The core's
; variables are in zero-page scratch, which is also wiped after every
; command: some of them carry secret data, such as bits of the seed (val)
; or which word of the list is being looked at (widx, wptr).

.include "astragal.inc"

; ---- Never secret -------------------------------------------------------------
.zeropage
strptr:  .res 2     ; console.s: string being printed; main.s: wipe pointer

; ---- Zero-page scratch: the core's variables, wiped after every command -------
.segment "ZPSCRATCH": zeropage
bptr:    .res 2     ; bits.s: buffer being read or written
byteidx: .res 1     ; bits.s: offset of the current byte in that buffer
bitmask: .res 1     ; bits.s: mask of the current bit in that byte
val:     .res 2     ; value of a bit field (bits.s, console.s)
tmp:     .res 1     ; scratch; never preserved across a call
wptr:    .res 2     ; bip39.s: pointer into the word list
widx:    .res 2     ; bip39.s: word index, 0-2047
inptr:   .res 2     ; text.s: next character of the text being read
outptr:  .res 2     ; text.s: where the next character of output goes
