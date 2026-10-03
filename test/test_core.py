"""Tests of the core: the encoders and decoders, called directly.

These don't go through the command line, so they keep working when the user
interface changes. Each encoding has a decoder (text -> bytes in buf) and an
encoder (bytes in buf -> text); see the conventions in src/astragal.inc.

Run with: make test
"""

import os
import random
import re
import unittest

from test_firmware import FirmwareTest, SIZES
import reference as ref

HERE = os.path.dirname(__file__)
SRC = os.path.join(HERE, "..", "src")
CORE_FILES = ("hex.s", "binary.s", "codex32.s", "bip39.s",
              "bits.s", "sha256.s", "state.s", "text.s")


def error_codes():
    """The E_* error codes, read from astragal.inc."""
    with open(os.path.join(SRC, "astragal.inc")) as f:
        return {name: int(value) for name, value in
                re.findall(r"^(E_\w+)\s*=\s*(\d+)", f.read(), re.M)}


E = error_codes()


class CoreTest(FirmwareTest):
    def setUp(self):
        super().setUp()
        self.dev.take_output()      # discard the startup banner

    def tearDown(self):
        # The core never prints.
        self.assertEqual(self.dev.take_output(), "")

    def label(self, name):
        return self.dev.labels[name]

    def carry(self):
        return self.dev.mpu.p & 1

    def text(self):
        """The NUL-terminated string in the text buffer."""
        data = self.dev.read(self.label("text"), 512)
        return data[:data.index(0)].decode("ascii")

    def encode(self, routine, seed):
        """Put seed in buf, run an encoder, and return the text."""
        self.dev.write(self.label("buf"), seed)
        self.dev.call(routine, a=len(seed))
        return self.text()

    def decode(self, routine, string):
        """Run a decoder on string. Returns (carry, A, X, buf)."""
        address = self.label("text")
        self.dev.write(address, string.encode("ascii") + b"\0")
        self.dev.call(routine, a=address & 0xFF, x=address >> 8)
        mpu = self.dev.mpu
        return self.carry(), mpu.a, mpu.x, self.dev.read(self.label("buf"), 32)

    def assert_decodes(self, routine, string, seed):
        carry, a, _, buf = self.decode(routine, string)
        self.assertEqual(carry, 0, string)
        self.assertEqual(a, len(seed))
        self.assertEqual(buf[:len(seed)], seed)

    def assert_rejects(self, routine, string, code, detail=None):
        carry, a, x, _ = self.decode(routine, string)
        self.assertEqual(carry, 1, string)
        self.assertEqual(a, E[code])
        if detail is not None:
            self.assertEqual(x, detail)

    def random_seeds(self, seed_value):
        rng = random.Random(seed_value)
        for size in SIZES:
            yield bytes(rng.randrange(256) for _ in range(size))
        yield bytes(16)
        yield b"\xff" * 32


class TestHexCore(CoreTest):
    def test_encode(self):
        for seed in self.random_seeds(16):
            with self.subTest(seed=seed.hex()):
                self.assertEqual(self.encode("hex_encode", seed), seed.hex())

    def test_decode(self):
        for seed in self.random_seeds(17):
            with self.subTest(seed=seed.hex()):
                self.assert_decodes("hex_decode", seed.hex(), seed)
                self.assert_decodes("hex_decode", seed.hex().upper(), seed)
                spaced = " ".join(seed.hex()[i:i + 8]
                                  for i in range(0, len(seed) * 2, 8))
                self.assert_decodes("hex_decode", "  " + spaced + " ", seed)

    def test_rejects(self):
        for bad in ("", "00", "0" * 31, "0" * 33, "0" * 36, "0" * 72,
                    "0" * 31 + "g"):
            with self.subTest(text=bad):
                self.assert_rejects("hex_decode", bad, "E_HEX")


class TestBinaryCore(CoreTest):
    def test_encode(self):
        for seed in self.random_seeds(2):
            bits = "".join(f"{b:08b}" for b in seed)
            with self.subTest(seed=seed.hex()):
                self.assertEqual(self.encode("bin_encode", seed), bits)

    def test_decode(self):
        for seed in self.random_seeds(3):
            bits = "".join(f"{b:08b}" for b in seed)
            with self.subTest(seed=seed.hex()):
                self.assert_decodes("bin_decode", bits, seed)
                self.assert_decodes("bin_decode", " ".join(bits), seed)

    def test_long_text(self):
        # More than 255 characters: the decoder reads through a 16-bit
        # pointer, so it isn't limited to one input line.
        seed = bytes(range(32))
        bits = " ".join(f"{b:08b}" for b in seed)
        self.assertGreater(len(bits), 255)
        self.assert_decodes("bin_decode", bits, seed)

    def test_rejects(self):
        for n in (0, 1, 127, 129, 136, 168, 255, 257):
            with self.subTest(bits=n):
                self.assert_rejects("bin_decode", "1" * n, "E_BIN")
        self.assert_rejects("bin_decode", "0" * 127 + "2", "E_BIN")


class TestCodex32Core(CoreTest):
    def set_header(self, ident, threshold):
        self.dev.write(self.label("cx_thresh"), [ref.CHARSET.index(threshold)])
        self.dev.write(self.label("cx_id"), [ref.CHARSET.index(c) for c in ident])

    def test_encode(self):
        rng = random.Random(93)
        for seed in self.random_seeds(93):
            ident = "".join(rng.choice(ref.CHARSET) for _ in range(4))
            threshold = rng.choice("023456789")
            with self.subTest(seed=seed.hex()):
                self.set_header(ident, threshold)
                self.assertEqual(self.encode("cx_encode", seed),
                                 ref.codex32_secret(seed, ident, threshold).upper())

    def test_encode_pads_with_zeros(self):
        # Whatever is in buf after the seed must not leak into the padding.
        seed = bytes(16)
        self.set_header("test", "0")
        self.dev.write(self.label("buf"), seed + b"\xff" * 18)
        self.dev.call("cx_encode", a=len(seed))
        self.assertEqual(self.text(), ref.codex32_secret(seed, "test").upper())

    def test_decode(self):
        from test_firmware import TestCodex32
        for string, seed_hex in TestCodex32.VECTORS:
            seed = bytes.fromhex(seed_hex)
            for text in (string.lower(), string.upper()):
                with self.subTest(text=text):
                    self.assert_decodes("cx_decode", text, seed)
                    self.assertEqual(self.dev.read(self.label("cx_thresh"), 1)[0],
                                     ref.CHARSET.index(string[3].lower()))
                    self.assertEqual(list(self.dev.read(self.label("cx_id"), 4)),
                                     [ref.CHARSET.index(c) for c in string[4:8].lower()])

    def test_rejects(self):
        from test_firmware import TestCodex32
        good = TestCodex32.VECTORS[2][0]
        zero_share = ref.ms32_encode(
            [ref.CHARSET.index(c) for c in "0casha"] + [0] * 26)
        letter_threshold = ref.ms32_encode(
            [ref.CHARSET.index(c) for c in "acashs"] + [0] * 26)
        cases = [
            (good[:-1], "E_CX_LENGTH"),
            ("", "E_CX_LENGTH"),
            ("m" * 300, "E_CX_LENGTH"),     # longer than any line
            (good[:10] + good[10:].upper(), "E_CX_MIXED"),
            (good + " x", "E_CX_TRAILING"),
            ("mx" + good[2:], "E_CX_HRP"),
            (good[:20] + "b" + good[21:], "E_CX_CHAR"),
            (zero_share, "E_CX_THRESH0"),
            (letter_threshold, "E_CX_THRESH"),
            (good[:-1] + ("q" if good[-1] != "q" else "p"), "E_CX_SUM"),
        ]
        for text, code in cases:
            with self.subTest(text=text):
                self.assert_rejects("cx_decode", text, code)
        share = "MS12NAMEA320ZYXWVUTSRQPNMLKJHGFEDCAXRPP870HKKQRM"
        self.assert_rejects("cx_decode", share, "E_CX_SHARE", ord("A"))

    def test_parse_id(self):
        address = self.label("text")
        for text, ok in (("acdx", True), ("  ACDX  ", True), ("acd", False),
                         ("acdxy", False), ("ac1d", False), ("acdx e", False)):
            with self.subTest(text=text):
                self.dev.write(address, text.encode("ascii") + b"\0")
                self.dev.call("cx_parse_id", a=address & 0xFF, x=address >> 8)
                if ok:
                    self.assertEqual(self.carry(), 0)
                    self.assertEqual(list(self.dev.read(self.label("cx_id"), 4)),
                                     [ref.CHARSET.index(c) for c in "acdx"])
                else:
                    self.assertEqual(self.carry(), 1)
                    self.assertEqual(self.dev.mpu.a, E["E_CX_ID"])


class TestBIP39Core(CoreTest):
    def test_encode(self):
        for seed in self.random_seeds(39):
            with self.subTest(seed=seed.hex()):
                self.assertEqual(self.encode("bip39_encode", seed),
                                 " ".join(ref.bip39_mnemonic(seed)))
                indices = ref.bip39_indices(seed)
                raw = self.dev.read(self.label("bip39_idx"), 2 * len(indices))
                self.assertEqual([raw[i] | raw[i + 1] << 8
                                  for i in range(0, len(raw), 2)], indices)

    def test_decode(self):
        for seed in self.random_seeds(40):
            words = ref.bip39_mnemonic(seed)
            with self.subTest(seed=seed.hex()):
                self.assert_decodes("bip39_decode", " ".join(words), seed)
                short = "  ".join(w[:4].upper() for w in words)
                self.assert_decodes("bip39_decode", short, seed)

    def test_rejects(self):
        twelve = " ".join(ref.bip39_mnemonic(bytes(16)))
        self.assert_rejects("bip39_decode", "abandon " * 12, "E_BIP39_SUM")
        self.assert_rejects("bip39_decode", "abandon abandon xyzzy",
                            "E_BIP39_WORD", 3)
        self.assert_rejects("bip39_decode", "abandons " + twelve,
                            "E_BIP39_WORD", 1)
        self.assert_rejects("bip39_decode", "acti", "E_BIP39_COUNT")
        self.assert_rejects("bip39_decode", "", "E_BIP39_COUNT")
        self.assert_rejects("bip39_decode", "abandon " * 25, "E_BIP39_TOOMANY")


class TestLayers(unittest.TestCase):
    """The core never prints, reads input, or touches the input line."""

    FORBIDDEN = r"\b(PRINT|putc|print_\w+|readline|linebuf|io_\w+|show_\w+)\b"

    def test_core_has_no_user_interface(self):
        for name in CORE_FILES:
            with open(os.path.join(SRC, name)) as f:
                for number, line in enumerate(f, 1):
                    code = line.split(";", 1)[0]
                    with self.subTest(file=name, line=number):
                        self.assertNotRegex(code, self.FORBIDDEN)


class TestErrorMessages(FirmwareTest):
    def test_every_code_has_a_message(self):
        self.dev.take_output()
        for name, code in sorted(E.items(), key=lambda item: item[1]):
            if name == "E_LAST":
                continue
            with self.subTest(code=name):
                self.dev.call("show_error", a=code, x=ord("A"))
                out = self.dev.take_output()
                self.assertTrue(out.endswith("\n"))
                self.assertGreater(len(out.strip()), 10)


if __name__ == "__main__":
    unittest.main()
