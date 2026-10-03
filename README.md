Code written in assembly.

Phase 1:
User input of large number in any encoding. Up to 256-bit
Switch numbers between different encodings: btwise, BIP-93 bech32, BIP-39 mnemonic

Future:
Mix two or more numbers together
User input of dice, coins, cards
HRNG
sharing: SLIP-39, BIP-93

## Status

Phase 1 runs in an emulator. You can enter a seed (128-256 bits) as hex,
binary, a codex32 secret, or a BIP-39 mnemonic. The firmware then shows it
in all four encodings, along with the bits behind each codex32 character and
each BIP-39 word so you can check the conversion by hand.

## Target

W65C02S, written for the ca65 assembler (cc65 toolchain). The memory map in
`astragal.cfg` is provisional:

| Address       | Device                                   |
|---------------|------------------------------------------|
| `$0000-$3FFF` | SRAM (62256, lower 16 KB decoded)        |
| `$6000-$6001` | Console I/O ports (placeholder)          |
| `$8000-$FFFF` | ROM (AT27C256 OTP EPROM, 32 KB)          |

SRAM is divided by what it may hold:

| Address       | Region    | Holds                                      | Wiped                 |
|---------------|-----------|--------------------------------------------|-----------------------|
| `$0000-$00BF` | ZP        | Non-secret pointers                        | On reset              |
| `$00C0-$00FF` | ZPSCR     | The core's zero-page variables             | After every command   |
| `$0100-$01FF` | Stack     | Return addresses; unused part may hold leftovers | Unused part after every command |
| `$0200-$2FFF` | RAM       | Settings and user interface state, never secret | On reset         |
| `$3000-$37FF` | SCRATCH   | The core's working memory, the typed line  | After every command   |
| `$3800-$3FFF` | SECRET    | The seed (room reserved for mixing and sharing) | On reset or `x`  |

The ROM image uses about 16 KB: 4.5 KB of code and 11 KB of word list.
Showing a 256-bit seed in all encodings takes about 0.5 M cycles, which is
about half a second at 1 MHz.

The display and keypad haven't been chosen yet. Until they are, `src/hal.s`
reads and writes characters through two ports, the way a serial terminal
would. It's the only file that touches I/O hardware.

## Building and testing

Requires `ca65` and `ld65` (Debian: `apt install cc65`), and Python 3 with
`py65` (`pip install py65`) for the emulator.

    make            # build/astragal.rom, plus .lst listings and a .map
    make test       # run the test suite on the emulator (about 3 minutes)
    make run        # interactive session on the emulator

## Commands

    h <hex>       enter seed as hex (32, 40, 48, 56 or 64 digits)
    b <bits>      enter seed as binary (128, 160, 192, 224 or 256 digits),
                  over as many lines as needed; an empty line ends it
    c <codex32>   enter seed as a codex32 secret
    w <words>     enter seed as a BIP-39 mnemonic (4-letter abbreviations ok)
    i <id>        set the 4-character codex32 identifier
    s             show the seed in every encoding
    d             show the codex32 payload, 5 bits per character
    x             wipe memory and restart

## Layout

The firmware has two layers. The **core** converts between bytes and text
and never prints or reads input. The **user interface** reads commands,
calls the core, and shows the results and errors. A test checks that no
core file refers to printing or input.

Each encoding file in the core has two public routines: `*_decode` (text to
bytes in `buf`) and `*_encode` (bytes in `buf` to text, in the standard's
own form). Decoders report problems as error codes; the user interface
turns them into messages. The conventions are at the top of
`src/astragal.inc`.

| File                    | Layer | Contents                                  |
|-------------------------|-------|-------------------------------------------|
| `src/astragal.inc`      |       | Conventions, constants, error codes, symbol declarations, macros |
| `src/hex.s`             | Core  | Hex: `hex_decode`, `hex_encode`           |
| `src/binary.s`          | Core  | Binary: `bin_decode`, `bin_encode`        |
| `src/codex32.s`         | Core  | BIP-93: `cx_decode`, `cx_encode`, `cx_parse_id`, and the checksum |
| `src/bip39.s`           | Core  | BIP-39: `bip39_decode`, `bip39_encode`, and word lookup |
| `src/bits.s`            | Core  | Reading and writing bit fields            |
| `src/sha256.s`          | Core  | SHA-256 of one block (for the BIP-39 checksum) |
| `src/text.s`            | Core  | Reading input text and writing output text |
| `src/state.s`, `zp.s`   | Core  | Seed, working buffers and shared variables |
| `src/main.s`            | UI    | Reset, RAM wipe, command loop, commands   |
| `src/ui.s`              | UI    | Display formats, error messages, multi-line binary input |
| `src/console.s`         | UI    | Printing, line input                      |
| `src/hal.s`             | UI    | Character I/O (hardware-specific)         |
| `tools/gen_wordlist.py` |       | Builds the word list from `data/`, checking its SHA-256 |
| `test/emu.py`           |       | Emulator harness (py65), and interactive runner |
| `test/reference.py`     |       | BIP-93 reference code and a BIP-39 reference |
| `test/test_firmware.py` |       | End-to-end tests through the command line |
| `test/test_core.py`     |       | Tests of each core routine called directly, and of the layer rule |

## Design decisions

- **Amnesia.** Reset (and the `x` command) zeroes all of SRAM before doing
  anything else. Nothing is ever written outside SRAM. The emulator treats
  any other write as a bus error, and a test checks that no copy of the seed
  survives a wipe.
- **Secrets in known places.** SRAM is divided by what each part may hold
  (see `astragal.cfg`). The seed is kept in the SECRET region. Everything
  the core uses while working, and the typed line, is in SCRATCH or
  zero-page scratch, which are wiped after every command along with the
  unused part of the stack. So between commands the seed is only in SECRET.
  A test runs every command and then searches the rest of RAM for pieces of
  the seed in each of its forms. SECRET has room reserved for the numbers
  that mixing and sharing will keep.
- **codex32 scope.** Only the regular 13-character checksum is supported.
  It covers 128-256 bit seeds. 512-bit seeds need the long checksum and are
  out of scope for phase 1. Shares are checked but not converted, since a
  share's payload isn't the seed.
- **codex32 output** is uppercase, as BIP-93 recommends for handwritten
  strings, and always uses zero padding bits. BIP-93 allows nonzero padding,
  so a secret entered with it comes back with different final characters.
  The seed is the same.
- **Input case.** codex32 input must be all uppercase or all lowercase, per
  BIP-93. BIP-39 words and hex are accepted in any case.
- **Word list storage.** Words are stored as plain ASCII, with bit 7 set on
  the last letter, so the ROM contents can be read and checked directly.
- **Show the work.** Each BIP-39 word is printed with its 11 bits, and `d`
  prints each codex32 payload character with its 5 bits. You can check
  either encoding against the binary by hand.
