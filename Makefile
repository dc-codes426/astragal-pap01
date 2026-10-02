# Build the PAP-01 firmware ROM image and run the emulator tests.
#
# Requires the cc65 toolchain (ca65, ld65) and Python 3 with py65.

CA65   ?= ca65
LD65   ?= ld65
PYTHON ?= python3

BUILD   := build
ROM     := $(BUILD)/astragal.rom
SOURCES := $(wildcard src/*.s) $(BUILD)/wordlist.s
OBJECTS := $(patsubst %.s,$(BUILD)/%.o,$(notdir $(SOURCES)))

.PHONY: all test run clean

all: $(ROM)

$(ROM): $(OBJECTS) astragal.cfg
	$(LD65) -C astragal.cfg -m $(BUILD)/astragal.map -Ln $(BUILD)/astragal.lbl -o $@ $(OBJECTS)

$(BUILD)/%.o: src/%.s src/astragal.inc | $(BUILD)
	$(CA65) -I src -l $(BUILD)/$*.lst -o $@ $<

$(BUILD)/wordlist.o: $(BUILD)/wordlist.s src/astragal.inc
	$(CA65) -I src -l $(BUILD)/wordlist.lst -o $@ $<

$(BUILD)/wordlist.s: data/bip39-english.txt tools/gen_wordlist.py | $(BUILD)
	$(PYTHON) tools/gen_wordlist.py $< $@

$(BUILD):
	mkdir -p $@

test: $(ROM)
	$(PYTHON) -m unittest discover -s test -v

run: $(ROM)
	$(PYTHON) test/emu.py $(ROM)

clean:
	rm -rf $(BUILD)
