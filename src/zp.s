; zp.s -- zero-page variables shared between modules.

.include "astragal.inc"

.zeropage
bptr:    .res 2     ; bits.s: buffer being read or written
byteidx: .res 1     ; bits.s: offset of the current byte in that buffer
bitmask: .res 1     ; bits.s: mask of the current bit in that byte
val:     .res 2     ; value of a bit field (bits.s, console.s)
tmp:     .res 1     ; scratch; never preserved across a call
strptr:  .res 2     ; console.s: string being printed
wptr:    .res 2     ; bip39.s: pointer into the word list
widx:    .res 2     ; bip39.s: word index, 0-2047
