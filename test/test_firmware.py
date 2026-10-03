"""Tests of the PAP-01 firmware, run on the emulator in emu.py.

Expected values come from the BIP-93 and BIP-39 test vectors, and from the
reference implementations in reference.py.

Run with: make test
"""

import hashlib
import os
import random
import re
import unittest

from emu import Device
import reference as ref

HERE = os.path.dirname(__file__)
ROM = os.path.join(HERE, "..", "build", "astragal.rom")
LABELS = os.path.join(HERE, "..", "build", "astragal.lbl")

SIZES = (16, 20, 24, 28, 32)
SEED_MAX = 32


def memory_areas():
    """{name: (start, size)} for each MEMORY area in astragal.cfg."""
    with open(os.path.join(HERE, "..", "astragal.cfg")) as f:
        return {name: (int(start, 16), int(size, 16)) for name, start, size in
                re.findall(r"^\s*(\w+):\s*start = \$(\w+), size = \$(\w+)",
                           f.read(), re.M)}


AREAS = memory_areas()


def parse_show(out):
    """Pull the encodings out of the output of the show command."""
    hexline = re.search(r"^hex +(.*)$", out, re.M).group(1)
    codex = re.search(r"^codex32 +(.*)$", out, re.M).group(1)
    binary = re.search(r"^bin +([01 ]+\n(?: {8}[01 ]+\n)*)", out, re.M).group(1)
    words = re.findall(r"^  (\d\d) ([01]{11}) ([a-z]+)$", out, re.M)
    return {
        "seed": bytes.fromhex(hexline.replace(" ", "")),
        "hex": hexline,
        "bin": binary,
        "codex32": codex,
        "words": [w for _, _, w in words],
        "numbers": [int(n) for n, _, _ in words],
        "bits": [int(b, 2) for _, b, _ in words],
    }


def format_bin(seed):
    """The bin lines the firmware should print for seed."""
    rows = [" ".join(f"{b:08b}" for b in seed[i:i + 4])
            for i in range(0, len(seed), 4)]
    return "\n".join((" " * 8 if i else "") + r for i, r in enumerate(rows)) + "\n"


class FirmwareTest(unittest.TestCase):
    def setUp(self):
        self.dev = Device(ROM, LABELS)
        self.dev.run()

    def cmd(self, line):
        return self.dev.command(line)

    def assert_error(self, line, message):
        out = self.cmd(line)
        self.assertIn(message, out)
        self.assertNotIn("\nhex ", out)

    def assert_shows(self, out, seed, ident=None, threshold="0"):
        shown = parse_show(out)
        self.assertEqual(shown["seed"], seed)
        self.assertEqual(shown["bin"], format_bin(seed))
        if ident is not None:
            self.assertEqual(shown["codex32"],
                             ref.codex32_secret(seed, ident, threshold).upper())
        self.assertEqual(shown["words"], ref.bip39_mnemonic(seed))
        self.assertEqual(shown["bits"], ref.bip39_indices(seed))
        self.assertEqual(shown["numbers"], list(range(1, len(seed) * 3 // 4 + 1)))


class TestHexInput(FirmwareTest):
    def test_all_sizes(self):
        rng = random.Random(93)
        self.cmd("i test")
        for size in SIZES:
            seeds = [bytes(size), b"\xff" * size,
                     bytes(rng.randrange(256) for _ in range(size)),
                     bytes(rng.randrange(256) for _ in range(size))]
            for seed in seeds:
                with self.subTest(seed=seed.hex()):
                    out = self.cmd("h " + seed.hex())
                    self.assertIn(f"seed    {size:02d} bytes", out)
                    self.assert_shows(out, seed, "test")

    def test_spaces_and_uppercase(self):
        seed = bytes(range(16))
        out = self.cmd("h 00010203 04050607 08090A0B 0C0D0E0F")
        self.assertEqual(parse_show(out)["seed"], seed)

    def test_hex_is_grouped(self):
        out = self.cmd("h " + "ab" * 20)
        self.assertEqual(parse_show(out)["hex"],
                         " ".join(["abababab"] * 5))

    def test_errors(self):
        for bad in ("h", "h 00", "h " + "0" * 31, "h " + "0" * 33,
                    "h " + "0" * 36, "h " + "0" * 72, "h " + "0" * 31 + "g"):
            with self.subTest(line=bad):
                self.assert_error(bad, "ERR need 32, 40, 48, 56 or 64 hex digits")

    def test_codex32_needs_identifier(self):
        out = self.cmd("h " + "00" * 16)
        self.assertIn("codex32 (set an identifier: i XXXX)", out)
        out = self.cmd("i acdx")
        self.assertIn("identifier set", out)
        self.assertEqual(parse_show(out)["codex32"],
                         ref.codex32_secret(bytes(16), "acdx").upper())


class TestBinaryInput(FirmwareTest):
    ERROR = "ERR need 128, 160, 192, 224 or 256 binary digits"

    def enter(self, lines):
        """Type the b command over several lines; return all the output."""
        out = self.cmd("b " + lines[0])
        for line in lines[1:]:
            out += self.cmd(line)
        return out

    def test_all_sizes(self):
        rng = random.Random(2)
        for size in SIZES:
            seed = bytes(rng.randrange(256) for _ in range(size))
            bits = "".join(f"{b:08b}" for b in seed)
            with self.subTest(size=size):
                # As copied from the bin display, one row per line.
                rows = format_bin(seed).splitlines()
                end = [] if size == SEED_MAX else [""]
                self.assert_shows(self.enter(rows + end), seed)
                # Split anywhere, spaces anywhere.
                chunks = [bits[i:i + 100] for i in range(0, len(bits), 100)]
                chunks[0] = " ".join(chunks[0])
                self.assert_shows(self.enter(chunks + end), seed)

    def test_ends_by_itself_at_256_bits(self):
        out = self.enter(["0" * 200, "1" * 56])
        self.assertNotIn("bits> \n", out.split("bits> ", 1)[1])
        self.assertEqual(parse_show(out)["seed"], bytes(25) + b"\xff" * 7)

    def test_errors(self):
        for n in (0, 1, 127, 129, 136, 168, 255):
            with self.subTest(bits=n):
                out = self.enter(["1" * n, ""])
                self.assertIn(self.ERROR, out)
                self.assertNotIn("\nhex ", out)
        for lines in (["1" * 200, "1" * 57], ["0" * 127 + "2"],
                      ["0" * 64, "0" * 63 + "x"]):
            with self.subTest(lines=lines):
                out = self.enter(lines)
                self.assertIn(self.ERROR, out)
        self.assertIn("no seed loaded", self.cmd("s"))


class TestCodex32(FirmwareTest):
    # (string, master seed hex), from the BIP-93 test vectors.
    VECTORS = [
        ("ms10testsxxxxxxxxxxxxxxxxxxxxxxxxxx4nzvca9cmczlw",
         "318c6318c6318c6318c6318c6318c631"),
        ("MS12NAMES6XQGUZTTXKEQNJSJZV4JV3NZ5K3KWGSPHUH6EVW",
         "d1808e096b35b209ca12132b264662a5"),
        ("ms13cashsllhdmn9m42vcsamx24zrxgs3qqjzqud4m0d6nln",
         "ffeeddccbbaa99887766554433221100"),
        ("ms10leetsllhdmn9m42vcsamx24zrxgs3qrl7ahwvhw4fnzrhve25gvezzyqqtum9pgv99ycma",
         "ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100"),
        ("ms10seedsqqqsyqcyq5rqwzqfpg9scrgwpugpzysn9vaqzzvs20xnl",
         "000102030405060708090a0b0c0d0e0f10111213"),
        ("ms10seedsyqsjygeyy5nzw2pf9g4jctfw9ucrzv3nxs6nvdau84gz0632s0xs",
         "202122232425262728292a2b2c2d2e2f3031323334353637"),
        ("ms10seedsgpq5ys6yg4rywjzfff95cn2wfag9z5jn2324v46ct9d9hrcduqw8c3lccl",
         "404142434445464748494a4b4c4d4e4f505152535455565758595a5b"),
    ]

    def test_vectors(self):
        for codex, seed_hex in self.VECTORS:
            seed = bytes.fromhex(seed_hex)
            for text in (codex.lower(), codex.upper()):
                with self.subTest(codex=text):
                    out = self.cmd("c " + text)
                    # Re-encoding keeps the threshold and identifier but sets
                    # the padding bits to zero.
                    self.assert_shows(out, seed, codex[4:8], codex[3])

    def test_zero_padding_round_trips(self):
        for codex in ("ms13cashsllhdmn9m42vcsamx24zrxgs3qqjzqud4m0d6nln",
                      self.VECTORS[3][0]):
            out = self.cmd("c " + codex)
            self.assertEqual(parse_show(out)["codex32"], codex.upper())

    def test_random_round_trips(self):
        rng = random.Random(32)
        for size in SIZES:
            seed = bytes(rng.randrange(256) for _ in range(size))
            ident = "".join(rng.choice(ref.CHARSET) for _ in range(4))
            codex = ref.codex32_secret(seed, ident, rng.choice("023456789"))
            with self.subTest(codex=codex):
                out = self.cmd("c " + codex)
                self.assertEqual(parse_show(out)["codex32"], codex.upper())
                self.assertEqual(parse_show(out)["seed"], seed)

    def test_share_is_not_converted(self):
        out = self.cmd("c MS12NAMEA320ZYXWVUTSRQPNMLKJHGFEDCAXRPP870HKKQRM")
        self.assertIn("checksum valid; share A is not the secret", out)
        out = self.cmd("s")
        self.assertIn("no seed loaded", out)

    def test_every_single_substitution_is_caught(self):
        codex = self.VECTORS[2][0]
        rng = random.Random(1)
        for pos in range(3, len(codex)):
            wrong = rng.choice([c for c in ref.CHARSET if c != codex[pos]])
            bad = codex[:pos] + wrong + codex[pos + 1:]
            with self.subTest(pos=pos):
                out = self.cmd("c " + bad)
                self.assertRegex(out, r"ERR (checksum invalid|threshold)")

    def test_errors(self):
        good = self.VECTORS[2][0]
        zero_share = ref.ms32_encode(
            [ref.CHARSET.index(c) for c in "0casha"] + [0] * 26)
        letter_threshold = ref.ms32_encode(
            [ref.CHARSET.index(c) for c in "acashs"] + [0] * 26)
        cases = [
            (good[:-1], "ERR length must be 48, 54, 61, 67 or 74"),
            (good + "q", "ERR length must be 48, 54, 61, 67 or 74"),
            ("", "ERR length must be"),
            (good[:10] + good[10:].upper(), "ERR mixed upper and lower case"),
            (good + " x", "ERR unexpected text after string"),
            ("mx" + good[2:], "ERR must start with MS1"),
            (good[:20] + "b" + good[21:], "ERR invalid character"),
            (good[:20] + "1" + good[21:], "ERR invalid character"),
            (zero_share, "ERR threshold 0 requires share index S"),
            (letter_threshold, "ERR threshold must be a digit"),
        ]
        for line, message in cases:
            with self.subTest(line=line):
                self.assert_error("c " + line, message)

    def test_error_keeps_previous_seed(self):
        self.cmd("c " + self.VECTORS[2][0])
        self.cmd("c " + self.VECTORS[2][0][:-1] + "q")
        out = self.cmd("s")
        self.assertEqual(parse_show(out)["seed"].hex(), self.VECTORS[2][1])

    def test_detail(self):
        codex = self.VECTORS[3][0]
        self.cmd("c " + codex)
        out = self.cmd("d")
        pairs = re.findall(r"([A-Z0-9]) ([01]{5})", out)
        payload = codex.upper()[9:-13]
        self.assertEqual("".join(c for c, _ in pairs), payload)
        for char, bits in pairs:
            self.assertEqual(int(bits, 2), ref.CHARSET.index(char.lower()))

    def test_identifier_errors(self):
        for line in ("i", "i acd", "i acdxy", "i ac1d", "i acbd", "i acdx e"):
            with self.subTest(line=line):
                self.assert_error(line, "ERR identifier must be 4 codex32 characters")


class TestBIP39(FirmwareTest):
    # (entropy hex, mnemonic), from the BIP-39 test vectors.
    VECTORS = [
        ("00000000000000000000000000000000",
         "abandon abandon abandon abandon abandon abandon abandon abandon "
         "abandon abandon abandon about"),
        ("7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f",
         "legal winner thank year wave sausage worth useful legal winner "
         "thank yellow"),
        ("80808080808080808080808080808080",
         "letter advice cage absurd amount doctor acoustic avoid letter "
         "advice cage above"),
        ("ffffffffffffffffffffffffffffffff",
         "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong"),
        ("0000000000000000000000000000000000000000000000000000000000000000",
         " ".join(["abandon"] * 23 + ["art"])),
        ("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
         " ".join(["zoo"] * 23 + ["vote"])),
    ]

    def test_vectors(self):
        for entropy_hex, mnemonic in self.VECTORS:
            entropy = bytes.fromhex(entropy_hex)
            self.assertEqual(ref.bip39_mnemonic(entropy), mnemonic.split())
            with self.subTest(mnemonic=mnemonic):
                out = self.cmd("h " + entropy_hex)
                self.assertEqual(parse_show(out)["words"], mnemonic.split())
                out = self.cmd("w " + mnemonic)
                self.assert_shows(out, entropy)

    def test_random_round_trips(self):
        rng = random.Random(39)
        for size in SIZES:
            seed = bytes(rng.randrange(256) for _ in range(size))
            words = ref.bip39_mnemonic(seed)
            with self.subTest(seed=seed.hex()):
                self.assert_shows(self.cmd("w " + " ".join(words)), seed)

    def test_abbreviations_and_case(self):
        seed = bytes.fromhex("9e885d952ad362caeb4efe34a8e91bd2")
        words = ref.bip39_mnemonic(seed)
        short = " ".join(w[:4].upper() for w in words)
        self.assert_shows(self.cmd("w   " + short + "  "), seed)

    def test_every_word_decodes(self):
        # 24-word mnemonics whose first 23 words, between them, use every
        # word in the list. The last word holds the checksum.
        rng = random.Random(2048)
        order = list(range(2048))
        rng.shuffle(order)
        order += order[:23 - len(order) % 23]
        for i in range(0, len(order), 23):
            bits = 0
            for index in order[i:i + 23]:
                bits = (bits << 11) | index
            seed = (bits << 3).to_bytes(32, "big")
            words = ref.bip39_mnemonic(seed)
            with self.subTest(words=words[:23]):
                out = self.cmd("w " + " ".join(words))
                self.assertEqual(parse_show(out)["seed"], seed)

    def test_errors(self):
        twelve = self.VECTORS[0][1]
        cases = [
            ("abandon " * 12, "ERR BIP-39 checksum invalid"),
            ("zoo " * 12, "ERR BIP-39 checksum invalid"),
            ("abandon abandon xyzzy", "ERR unknown word 03"),
            ("aba " + twelve, "ERR unknown word 01"),       # too short
            ("abandons " + twelve, "ERR unknown word 01"),  # too long
            ("abandonabandon", "ERR unknown word 01"),
            ("acti", "ERR need 12, 15, 18, 21 or 24 words"),
            ("", "ERR need 12, 15, 18, 21 or 24 words"),
            (twelve + " abandon", "ERR need 12, 15, 18, 21 or 24 words"),
            ("abandon " * 25, "ERR more than 24 words"),
        ]
        for line, message in cases:
            with self.subTest(line=line):
                self.assert_error("w " + line, message)


class TestSHA256(FirmwareTest):
    def test_against_hashlib(self):
        buf, sha_h = self.dev.labels["buf"], self.dev.labels["sha_h"]
        rng = random.Random(256)
        for length in (0, 1, 16, 20, 24, 28, 31, 32, 33, 34, 55):
            msg = bytes(rng.randrange(256) for _ in range(length))
            with self.subTest(length=length):
                self.dev.write(buf, msg)
                self.dev.call("sha256_buf", a=length)
                self.assertEqual(self.dev.read(sha_h, 32),
                                 hashlib.sha256(msg).digest())


class TestDevice(FirmwareTest):
    def test_wipe_leaves_no_copy_of_the_seed(self):
        seed = bytes.fromhex("8d1fa2e4c03b66572a90f4d1ee09b7c5"
                             "3a6f8124d0c99e17b2556a03fc48e1d9")
        self.cmd("i wipe")
        self.cmd("h " + seed.hex())
        self.assertIn(seed, self.dev.ram())
        out = self.cmd("x")
        self.assertIn("ASTRAGAL PAP-01", out)
        ram = self.dev.ram()
        for chunk in range(0, 32, 4):
            self.assertNotIn(seed[chunk:chunk + 4], ram)
        self.assertNotIn(hashlib.sha256(seed).digest()[:4], ram)
        self.assertIn("no seed loaded", self.cmd("s"))

    def test_secret_only_in_secret_region(self):
        """Between commands, the seed is only in SECRET, and scratch is zero."""
        seed = bytes.fromhex("8d1fa2e4c03b66572a90f4d1ee09b7c5"
                             "3a6f8124d0c99e17b2556a03fc48e1d9")
        codex = ref.codex32_secret(seed, "acdx")
        words = ref.bip39_mnemonic(seed)
        bits = "".join(f"{b:08b}" for b in seed)
        # Pieces of the seed in every form the firmware handles it in.
        pieces = [seed[i:i + 4] for i in range(0, 32, 4)]
        pieces.append(hashlib.sha256(seed).digest()[:4])
        pieces += [seed.hex()[i:i + 8].encode() for i in range(0, 64, 8)]
        pieces += [codex.upper()[i:i + 8].encode() for i in range(9, 61, 8)]
        pieces += [" ".join(words[i:i + 2]).encode() for i in range(0, 24, 2)]
        pieces += [bits[i:i + 32].encode() for i in range(0, 256, 32)]

        start, size = AREAS["SECRET"]
        commands = [
            ["i acdx"], ["h " + seed.hex()], ["s"], ["d"],
            ["b " + bits[:128], bits[128:]], ["c " + codex],
            ["w " + " ".join(words)],
            ["w " + " ".join(words[:23] + ["zoo"])],    # bad checksum
            ["c " + codex[:-1] + "q"],                  # bad checksum
            ["h " + seed.hex() + "0"],                  # wrong length
        ]
        for lines in commands:
            with self.subTest(command=lines[0][:20]):
                for line in lines:
                    self.cmd(line)
                ram = self.dev.ram()
                outside = ram[:start] + bytes(size) + ram[start + size:]
                for piece in pieces:
                    self.assertNotIn(piece, outside)
                for area in ("ZPSCR", "SCRATCH"):
                    a, n = AREAS[area]
                    self.assertEqual(ram[a:a + n], bytes(n), area)
                if not lines[0].startswith("i "):   # a seed is loaded
                    self.assertEqual(ram[start:start + 32], seed)

    def test_wipe_scratch_clears_every_scratch_area(self):
        """wipe_scratch zeroes ZPSCR, SCRATCH and the stack below SP."""
        for area in ("ZPSCR", "SCRATCH"):
            a, n = AREAS[area]
            self.dev.write(a, b"\xaa" * n)
        sp = self.dev.mpu.sp
        self.dev.write(0x100, b"\xaa" * (sp + 1))     # all unused stack
        secret_start, secret_size = AREAS["SECRET"]
        self.dev.write(secret_start, b"\x55" * secret_size)
        self.dev.call("wipe_scratch")
        ram = self.dev.ram()
        for area in ("ZPSCR", "SCRATCH"):
            a, n = AREAS[area]
            self.assertEqual(ram[a:a + n], bytes(n), area)
        # call() pushes a 2-byte return address, so the routine sees SP - 2;
        # everything below that must be zero.
        self.assertEqual(ram[0x100:0x100 + sp - 1], bytes(sp - 1), "stack")
        # The kept secret is left alone.
        self.assertEqual(ram[secret_start:secret_start + secret_size],
                         b"\x55" * secret_size)

    def test_help_and_unknown_command(self):
        self.assertIn("h <hex>", self.cmd("?"))
        self.assertIn("ERR unknown command", self.cmd("q"))
        self.assertIn("no seed loaded", self.cmd("d"))

    def test_line_editing(self):
        out = self.cmd("h 00\x08\x08" + "11" * 16)
        self.assertEqual(parse_show(out)["seed"], b"\x11" * 16)

    def test_long_line_is_truncated_safely(self):
        out = self.cmd("w " + "abandon " * 40)
        self.assertIn("ERR more than 24 words", out)
        self.assertIn("identifier set", self.cmd("i test"))

    def test_speed(self):
        """Report cycle counts; at 1 MHz, cycles / 10^6 = seconds."""
        self.cmd("i test")
        start = self.dev.mpu.processorCycles
        self.cmd("h " + "a5" * 32)
        cycles = self.dev.mpu.processorCycles - start
        print(f"\n    show 256-bit seed: {cycles} cycles", end=" ")
        self.assertLess(cycles, 2_000_000)


if __name__ == "__main__":
    unittest.main()
