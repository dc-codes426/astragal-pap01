; main.s -- reset, RAM wipe and the command loop.
;
; Execution starts here. On power-up or reset the CPU reads the RESET vector
; and jumps to `reset`, which wipes all of RAM and then runs the command
; loop forever. Each command is a short routine that calls the core to do
; the conversion, then ui.s to show the result or the error.

.include "astragal.inc"

; Start and size of the memory regions, from astragal.cfg.
.import __ZPSCR_START__, __ZPSCR_SIZE__
.import __SCRATCH_START__, __SCRATCH_SIZE__
.import __SECRET_START__, __SECRET_SIZE__

; Checked when linking: the wipe loops below rely on these.
.assert __SECRET_START__ + __SECRET_SIZE__ = RAM_TOP, error, "RAM_TOP must be the end of SECRET (astragal.cfg)"
.assert __SCRATCH_SIZE__ .mod 256 = 0, error, "SCRATCH must be a whole number of 256-byte pages"
.assert __SCRATCH_START__ .mod 256 = 0, error, "SCRATCH must start on a page boundary"

; The CPU reads these three addresses from the top of ROM ($FFFA-$FFFF).
.segment "VECTORS"
    .addr interrupt         ; NMI: non-maskable interrupt (unused)
    .addr reset             ; RESET: where the CPU starts after power-up
    .addr interrupt         ; IRQ/BRK: interrupt request (unused)

.rodata
; The command letters, in the same order as their routines in cmd_addrs.
cmd_keys:
    .byte "hbcwisdx?", 0    ; one letter per command; 0 ends the list
; The routine for each letter in cmd_keys, two bytes per address.
cmd_addrs:
    .addr cmd_hex, cmd_binary, cmd_codex32, cmd_words, cmd_id
    .addr cmd_show, cmd_detail, cmd_wipe, cmd_help

.code

; interrupt: nothing uses interrupts, so if one happens, return at once.
interrupt:
    rti                     ; return from interrupt

; reset: prepare the CPU, wipe all of RAM, then enter the command loop.
reset:
    sei                     ; ignore interrupt requests
    cld                     ; binary arithmetic, not decimal mode
    ldx #$FF                ; the stack starts at the top of page 1...
    txs                     ; ...so set the stack pointer to $FF ($01FF)
    ; Wipe all of SRAM, so nothing from before the reset survives.
    ; Step 1: zero page ($0000-$00FF), using X as the address offset.
    ldx #0                  ; X = 0, the first zero-page address
@zp:
    stz $00,x               ; write 0 to address X
    inx                     ; next address; after 255, X wraps to 0
    bne @zp                 ; repeat until X wraps, after 256 bytes
    ; Step 2: $0100 up to RAM_TOP, one 256-byte page at a time, through
    ; the pointer strptr (low byte, then high byte).
    stz strptr              ; pointer low byte = $00
    lda #$01                ; pointer high byte = $01, so the
    sta strptr+1            ; pointer starts at $0100
    ldy #0                  ; Y = offset within the page
@page:
    lda #0                  ; the value to write
@byte:
    sta (strptr),y          ; write 0 to strptr + Y
    iny                     ; next byte; after 255, Y wraps to 0
    bne @byte               ; repeat until the whole page is done
    inc strptr+1            ; move the pointer to the next page
    lda strptr+1            ; A = the page just reached
    cmp #>RAM_TOP           ; is it the first page above RAM?
    bne @page               ; no: wipe it too
    stz strptr+1            ; yes: done. Clear the pointer's high byte,
                            ; the last nonzero byte left in RAM

    lda #CX_V0              ; default codex32 threshold is '0'
    sta cx_thresh           ; (an unshared secret)
    jsr io_init             ; set up the console hardware
    PRINT "ASTRAGAL PAP-01 seed encoder. ? for help."
    jsr newline             ; end the line

; main_loop: read a command line, run the matching command, repeat forever.
main_loop:
    PRINT "> "              ; the prompt
    jsr readline            ; read a line into linebuf; Z set if empty
    beq main_loop           ; empty line: prompt again
    lda linebuf             ; A = first character, the command letter
    jsr tolower             ; accept upper or lower case
    sta tmp                 ; keep it for comparing
    ldx #0                  ; X = position in cmd_keys
@find:
    lda cmd_keys,x          ; A = next command letter
    beq @unknown            ; 0: end of list, no match
    cmp tmp                 ; is it the letter typed?
    beq @run                ; yes: run that command
    inx                     ; no: try the next letter
    bra @find
@run:
    txa                     ; A = position of the matching letter
    asl a                   ; times 2, since each address is 2 bytes
    tax                     ; X = offset of its address in cmd_addrs
    jsr @jump               ; call the command; its rts returns here
    jsr wipe_scratch        ; clear its working copies of any secret
    bra main_loop           ; then prompt for the next command
@jump:
    jmp (cmd_addrs,x)       ; go to the address stored at cmd_addrs + X
@unknown:
    PRINT "ERR unknown command. ? for help."
    jsr newline             ; end the line
    bra main_loop           ; prompt again

; wipe_scratch: zero the working memory that may hold secret data: the
; zero-page scratch, the SCRATCH region and the unused part of the stack.
; Called after every command, so that between commands secret data is only
; in SECRET. Clobbers A, X, Y.
wipe_scratch:
    ; Zero-page scratch, one byte at a time.
    ldx #<(__ZPSCR_SIZE__-1) ; X = offset of its last byte
@zp:
    stz <__ZPSCR_START__,x  ; zero the byte at offset X
    dex                     ; next byte down
    cpx #$FF                ; went below offset 0?
    bne @zp                 ; no: carry on
    ; SCRATCH, one 256-byte page at a time, through strptr.
    stz strptr              ; pointer = start of SCRATCH
    lda #>__SCRATCH_START__ ; (it starts on a page boundary)
    sta strptr+1
    ldx #>__SCRATCH_SIZE__  ; X = pages to wipe
    ldy #0                  ; Y = offset within the page
    lda #0                  ; the value to write
@page:
    sta (strptr),y          ; write 0 to strptr + Y
    iny                     ; next byte; after 255, Y wraps to 0
    bne @page               ; repeat until the whole page is done
    inc strptr+1            ; move the pointer to the next page
    dex                     ; one fewer page left
    bne @page               ; repeat until all are done
    ; The unused part of the stack: everything below the stack pointer.
    ; Values pushed and then pulled (pha, pla) stay there otherwise.
    tsx                     ; X = stack pointer; $0100+X is the next
@stack:                     ; free byte, and all below it is unused
    stz $0100,x             ; zero it
    dex                     ; next byte down
    cpx #$FF                ; went below $0100?
    bne @stack              ; no: carry on
    rts

; ---- Commands ---------------------------------------------------------------
; Each command's arguments start at linebuf+1, just after the command letter.
; The core's decoders return with carry clear (C=0) on success, with the
; bytes in buf and their count in A; or with carry set (C=1) and an error
; code in A, which show_error turns into a message.

; ARGS: A/X = the address of the command's arguments, for a decoder.
.macro ARGS
    lda #<(linebuf+1)
    ldx #>(linebuf+1)
.endmacro

; cmd_hex: h <hex>. Enter the seed as hex digits.
cmd_hex:
    ARGS                    ; A/X = the hex digits
    jsr hex_decode          ; decode them into buf
    bcs @bad                ; carry set: error code in A
    jsr buf_to_seed         ; make buf the new seed (length in A)
    lda #CX_V0              ; hex carries no threshold, so reset it
    sta cx_thresh           ; to '0' (an unshared secret)
    jmp cmd_show            ; show the new seed; cmd_show returns for us
@bad:
    jmp show_error          ; say why; show_error returns for us

; cmd_binary: b <bits>. Enter the seed as binary digits, over as many lines
; as needed.
cmd_binary:
    jsr read_binary         ; collect the digits into text
    lda #<text              ; A/X = the digits
    ldx #>text
    jsr bin_decode          ; decode them into buf
    bcs @bad                ; carry set: error code in A
    jsr buf_to_seed         ; make buf the new seed (length in A)
    lda #CX_V0              ; binary carries no threshold, so reset it
    sta cx_thresh           ; to '0' (an unshared secret)
    jmp cmd_show            ; show the new seed
@bad:
    jmp show_error          ; say why

; cmd_codex32: c <codex32>. Enter the seed as a codex32 secret.
cmd_codex32:
    ARGS                    ; A/X = the codex32 string
    jsr cx_decode           ; check and decode; also sets threshold and id
    bcs @bad                ; carry set: error code in A (and X)
    jsr buf_to_seed         ; make buf the new seed (length in A)
    jmp cmd_show            ; show the new seed
@bad:
    jmp show_error          ; say why

; cmd_words: w <words>. Enter the seed as a BIP-39 mnemonic.
cmd_words:
    ARGS                    ; A/X = the words
    jsr bip39_decode        ; look up the words and check the checksum
    bcs @bad                ; carry set: error code in A (and X)
    jsr buf_to_seed         ; make buf the new seed (length in A)
    lda #CX_V0              ; a mnemonic carries no threshold, so reset
    sta cx_thresh           ; it to '0' (an unshared secret)
    jmp cmd_show            ; show the new seed
@bad:
    jmp show_error          ; say why

; cmd_id: i <id>. Set the 4-character codex32 identifier.
cmd_id:
    ARGS                    ; A/X = the identifier
    jsr cx_parse_id         ; check and store it
    bcs @bad                ; carry set: error code in A
    PRINT "identifier set"
    jsr newline             ; end the line
    lda seedlen             ; is a seed loaded?
    beq @done               ; no: nothing to show
    jmp cmd_show            ; yes: show it with the new identifier
@done:
    rts
@bad:
    jmp show_error          ; say why

; cmd_show: s. Show the seed in every encoding. Each encoding starts from a
; fresh copy of the seed in buf, since an encoder may change buf.
cmd_show:
    lda seedlen             ; is a seed loaded?
    bne @show               ; yes: show it
    PRINT "no seed loaded"
    jmp newline             ; end the line
@show:
    PRINT "seed    "
    lda seedlen             ; A = seed length in bytes
    jsr print_dec8          ; print it as a decimal number
    PRINT " bytes"
    jsr newline             ; end the line
    PRINT "hex     "
    jsr seed_in_buf         ; buf = the seed, A = its length
    jsr hex_encode          ; text = the seed as hex
    jsr show_hex            ; print it in groups
    jsr newline             ; end the line
    PRINT "bin     "
    jsr seed_in_buf         ; buf = the seed, A = its length
    jsr bin_encode          ; text = the seed in binary
    jsr show_bin            ; print it as bytes, 4 to a line
    jsr newline             ; end the line
    PRINT "codex32 "
    lda have_id             ; has an identifier been set?
    bne @codex32            ; yes: show the codex32 secret
    PRINT "(set an identifier: i XXXX)"
    bra @bip39              ; skip codex32
@codex32:
    jsr seed_in_buf         ; buf = the seed, A = its length
    jsr cx_encode           ; text = the codex32 secret
    jsr show_text           ; print it as it is
@bip39:
    jsr newline             ; end the line
    PRINT "bip39"
    jsr newline             ; end the line
    jsr seed_in_buf         ; buf = the seed, A = its length
    jsr bip39_encode        ; text = the mnemonic
    jmp show_bip39          ; print one word per line; returns for us

; cmd_detail: d. Show the codex32 payload, 5 bits per character.
cmd_detail:
    lda seedlen             ; is a seed loaded?
    bne @show               ; yes: show it
    PRINT "no seed loaded"
    jmp newline             ; end the line
@show:
    PRINT "codex32 payload, 5 bits per character:"
    jsr newline             ; end the line
    jsr seed_in_buf         ; buf = the seed, A = its length
    jsr cx_encode           ; build the codex32 secret
    jmp show_detail         ; print each character with its bits

; seed_in_buf: copy the seed into buf, ready for an encoder, and return its
; length in A. Clobbers X.
seed_in_buf:
    jsr seed_to_buf         ; buf = the seed, the rest zeroed
    lda seedlen             ; A = its length
    rts

; cmd_wipe: x. Wipe memory and restart, exactly as a power-on reset does.
cmd_wipe:
    jmp reset               ; reuse the one wipe routine

; cmd_help: ?. List the commands.
cmd_help:
    PRINT "h <hex>      enter seed as hex"
    jsr newline
    PRINT "b <bits>     enter seed as binary, over several lines"
    jsr newline
    PRINT "c <codex32>  enter seed as a codex32 secret"
    jsr newline
    PRINT "w <words>    enter seed as a BIP-39 mnemonic"
    jsr newline
    PRINT "i <id>       set the 4-character codex32 identifier"
    jsr newline
    PRINT "s            show the seed in every encoding"
    jsr newline
    PRINT "d            show the codex32 payload bits"
    jsr newline
    PRINT "x            wipe memory and restart"
    jmp newline             ; end the line; newline returns for us
