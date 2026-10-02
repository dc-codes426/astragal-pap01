"""Reference implementations the firmware is tested against.

The codex32 functions are the BIP-93 reference code. The BIP-39 functions
follow the BIP-39 text and use Python's hashlib for SHA-256.
"""

import hashlib
import os

CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"

with open(os.path.join(os.path.dirname(__file__), "..", "data",
                       "bip39-english.txt")) as _f:
    WORDS = _f.read().split()

# ---- codex32 (BIP-93) ----------------------------------------------------

MS32_CONST = 0x10ce0795c2fd1e62a


def ms32_polymod(values):
    GEN = [
        0x19dc500ce73fde210,
        0x1bfae00def77fe529,
        0x1fbd920fffe7bee52,
        0x1739640bdeee3fdad,
        0x07729a039cfc75f5a,
    ]
    residue = 0x23181b3
    for v in values:
        b = (residue >> 60)
        residue = (residue & 0x0fffffffffffffff) << 5 ^ v
        for i in range(5):
            residue ^= GEN[i] if ((b >> i) & 1) else 0
    return residue


def ms32_create_checksum(data):
    polymod = ms32_polymod(data + [0] * 13) ^ MS32_CONST
    return [(polymod >> 5 * (12 - i)) & 31 for i in range(13)]


def ms32_encode(data):
    combined = data + ms32_create_checksum(data)
    return "ms1" + "".join(CHARSET[d] for d in combined)


def convertbits(data, frombits, tobits):
    """Regroup bits, padding the last group with zeros."""
    acc = bits = 0
    out = []
    for value in data:
        acc = (acc << frombits) | value
        bits += frombits
        while bits >= tobits:
            bits -= tobits
            out.append((acc >> bits) & ((1 << tobits) - 1))
    if bits:
        out.append((acc << (tobits - bits)) & ((1 << tobits) - 1))
    return out


def codex32_secret(seed, ident, threshold="0"):
    """The codex32 secret for seed, with zero padding bits."""
    data = [CHARSET.index(c) for c in threshold + ident.lower() + "s"]
    return ms32_encode(data + convertbits(seed, 8, 5))


def codex32_seed(codex):
    """The master seed in a valid codex32 secret."""
    codex = codex.lower()
    data = [CHARSET.index(c) for c in codex[3:]]
    assert ms32_polymod(data) == MS32_CONST
    payload = data[6:-13]
    return bytes(convertbits(payload, 5, 8)[:len(payload) * 5 // 8])


# ---- BIP-39 ----------------------------------------------------------------

def bip39_indices(entropy):
    cs = len(entropy) // 4
    bits = int.from_bytes(entropy, "big") << cs
    bits |= hashlib.sha256(entropy).digest()[0] >> (8 - cs)
    n = (len(entropy) * 8 + cs) // 11
    return [(bits >> (11 * (n - 1 - i))) & 0x7FF for i in range(n)]


def bip39_mnemonic(entropy):
    return [WORDS[i] for i in bip39_indices(entropy)]
