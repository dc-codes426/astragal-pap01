#!/usr/bin/env python3
"""Run the PAP-01 firmware on an emulated W65C02 (py65).

As a program, this gives an interactive terminal on the device:

    python3 test/emu.py build/astragal.rom

As a module, Device drives the firmware from tests. It models the
provisional memory map in astragal.cfg: SRAM below $4000, the console ports
at $6000/$6001, and ROM from $8000. A write anywhere else raises BusError,
so a stray write to ROM or unmapped space fails loudly.
"""

import sys

from py65.devices.mpu65c02 import MPU
from py65.memory import ObservableMemory

RAM_TOP = 0x4000
IO_OUT = 0x6000
IO_IN = 0x6001
ROM_BASE = 0x8000
RESET_VECTOR = 0xFFFC
RETURN_SENTINEL = 0xFFF0    # call() returns here; ROM fill, never executed


class NeedInput(Exception):
    """The firmware is waiting for a character and none is queued."""


class BusError(Exception):
    """The firmware wrote outside SRAM and the output port."""


class Device:
    def __init__(self, rom_path, labels_path=None):
        with open(rom_path, "rb") as f:
            rom = f.read()
        if len(rom) != 0x10000 - ROM_BASE:
            raise ValueError(f"{rom_path}: expected a 32 KB ROM image")
        self.mem = ObservableMemory()
        self.mem.write(ROM_BASE, list(rom))
        self.mem.subscribe_to_write([IO_OUT], self._write_out)
        self.mem.subscribe_to_read([IO_IN], self._read_in)
        unmapped = [a for a in range(RAM_TOP, 0x10000) if a != IO_OUT]
        self.mem.subscribe_to_write(unmapped, self._write_unmapped)
        self.mpu = MPU(memory=self.mem)
        self.labels = load_labels(labels_path) if labels_path else {}
        self.input = bytearray()
        self.output = bytearray()
        self.reset()

    # ---- I/O ports --------------------------------------------------------

    def _write_out(self, address, value):
        self.output.append(value)

    def _read_in(self, address):
        if not self.input:
            raise NeedInput()
        return self.input.pop(0)

    def _write_unmapped(self, address, value):
        raise BusError(f"write of ${value:02X} to ${address:04X} "
                       f"at PC ${self.mpu.pc:04X}")

    # ---- Running ----------------------------------------------------------

    def reset(self):
        """Power-on reset: start at the reset vector."""
        self.mpu.reset()
        self.mpu.pc = self.word(RESET_VECTOR)

    def run(self, max_steps=50_000_000):
        """Run until the firmware waits for input. Returns the output."""
        for _ in range(max_steps):
            pc = self.mpu.pc
            try:
                self.mpu.step()
            except NeedInput:
                self.mpu.pc = pc    # retry the read when input arrives
                return self.take_output()
        raise RuntimeError(f"no input request after {max_steps} steps")

    def command(self, line):
        """Type a line and return everything printed until the next prompt."""
        self.input += line.encode("ascii") + b"\r"
        return self.run()

    def take_output(self):
        text = self.output.decode("ascii")
        self.output.clear()
        return text

    def call(self, name, a=0, x=0, y=0, max_steps=10_000_000):
        """Call a firmware routine directly and return the cycles it took."""
        self.mpu.a, self.mpu.x, self.mpu.y = a, x, y
        self.push_word(RETURN_SENTINEL - 1)
        self.mpu.pc = self.labels[name]
        start = self.mpu.processorCycles
        for _ in range(max_steps):
            if self.mpu.pc == RETURN_SENTINEL:
                return self.mpu.processorCycles - start
            self.mpu.step()
        raise RuntimeError(f"{name} did not return after {max_steps} steps")

    # ---- Memory -----------------------------------------------------------

    def word(self, address):
        return self.mem[address] | (self.mem[address + 1] << 8)

    def push_word(self, value):
        sp = self.mpu.sp
        self.mem[0x100 + sp] = value >> 8
        self.mem[0x100 + ((sp - 1) & 0xFF)] = value & 0xFF
        self.mpu.sp = (sp - 2) & 0xFF

    def read(self, address, length):
        return bytes(self.mem[address:address + length])

    def write(self, address, data):
        self.mem[address:address + len(data)] = list(data)

    def ram(self):
        return self.read(0, RAM_TOP)


def load_labels(path):
    """Read an ld65 -Ln label file into {name: address}."""
    labels = {}
    with open(path) as f:
        for line in f:
            parts = line.split()
            if len(parts) == 3 and parts[0] == "al":
                labels[parts[2].lstrip(".")] = int(parts[1], 16)
    return labels


def main():
    if len(sys.argv) != 2:
        sys.exit(f"usage: {sys.argv[0]} <rom>")
    device = Device(sys.argv[1])
    # The firmware echoes what it reads, so the terminal must not.
    print(device.run(), end="", flush=True)
    for line in sys.stdin:
        device.input += line.rstrip("\r\n").encode("ascii", "replace") + b"\r"
        out = device.run()
        # Drop the echo of the line just typed; the terminal already shows it.
        print(out.split("\n", 1)[1] if "\n" in out else out, end="", flush=True)


if __name__ == "__main__":
    main()
