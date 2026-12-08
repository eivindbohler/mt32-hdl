# SPDX-License-Identifier: GPL-2.0-or-later
#
# Copyright (C) 2026 Eivind Bøhler
# =============================================================================
# LA32 verification harness
#
#   make                                     build against the stub design
#   make run VECTORS=../vectors              build and replay the corpus
#   make run VECTORS=../vectors DUT=../../my_chip.sv \
#            WAVE1=<image> WAVE2=<image>
#   make run VECTORS=../vectors/pair.jsonl   one file
#   make run VECTORS=../vectors WM_LATENCY=7 slow wave memory
#   make lint DUT=../../my_chip.sv           syntax-check a design on its own
#   make selftest                            the harness's own PASS path
#   make selftest-fetch                      the same, against the fetching
#                                            stub, at WM_LATENCY 0 and 7
#
# Variables:
#   DUT          SystemVerilog file declaring module la32_chip
#                (default: la32_chip_stub.sv)
#   OBJDIR       build directory (default: obj_dir).  Give a second design its
#                own, or switching DUT will reuse the first one's build.
#   VECTORS      directory of .jsonl vector files, or a single .jsonl file
#   WAVE1        the first machine generation's wave-store image, which is the
#                Roland PCM ROM image of the MT-32.  Cases whose "wave" field
#                is "store-g1" are skipped without it.
#   WAVE2        the second machine generation's wave-store image, which is
#                the Roland PCM ROM image of the CM-32L.
#   WM_LATENCY   wave-memory acknowledge latency in clk cycles (default 0)
#   MAX_TICKS    skip cases longer than this many sample-ticks (default 0 =
#                no limit)
#   ARGS         extra harness arguments (-v, -q, --stop-on-fail, --allow-skip)
# =============================================================================

VERILATOR  ?= verilator
DUT        ?= la32_chip_stub.sv
VECTORS    ?=
WAVE1      ?=
WAVE2      ?=
WM_LATENCY ?= 0
MAX_TICKS  ?= 0
ARGS       ?=

OBJDIR ?= obj_dir
BIN    := $(OBJDIR)/Vla32_chip

VFLAGS := -cc --exe --build -j 0 \
          --top-module la32_chip \
          -Mdir $(OBJDIR) \
          -o Vla32_chip \
          -Wall -Wno-fatal -Wno-DECLFILENAME \
          -CFLAGS "-O2 -std=c++17"

RUNARGS := $(VECTORS) --wm-latency $(WM_LATENCY) +verilator+rand+reset+0
ifneq ($(WAVE1),)
RUNARGS += --wave1 $(WAVE1)
endif
ifneq ($(WAVE2),)
RUNARGS += --wave2 $(WAVE2)
endif
ifneq ($(MAX_TICKS),0)
RUNARGS += --max-ticks $(MAX_TICKS)
endif
RUNARGS += $(ARGS)

.PHONY: all run lint selftest selftest-fetch _selftest_fetch clean distclean

all: $(BIN)

$(BIN): $(DUT) sim_main.cpp
	$(VERILATOR) $(VFLAGS) $(DUT) sim_main.cpp

run: $(BIN)
ifeq ($(VECTORS),)
	@echo "error: set VECTORS=<dir-or-file>, e.g. make run VECTORS=../vectors" >&2
	@exit 2
endif
	./$(BIN) $(RUNARGS)

# -Wno-DECLFILENAME matches the build: the file holding module la32_chip is
# named for the design, not for the module, and both stubs and every real DUT
# would otherwise fail this target on a naming convention alone.
lint:
	$(VERILATOR) --lint-only --top-module la32_chip -Wall -Wno-DECLFILENAME $(DUT)

# The harness's own PASS path: cases a conforming design satisfies before it
# has generated anything.  Must exit 0 even against the stub.
selftest: $(BIN)
	./$(BIN) selftest.jsonl +verilator+rand+reset+0

# The wave-memory handshake's own PASS path.  la32_chip_fetch_stub.sv issues a
# fixed demand-fetch sequence and waits for every acknowledge, so its recorded
# address sequence must be the same at every latency.  Both runs below must
# report the same line and exit 0 — which is what demonstrates that the
# WM_LATENCY mechanism is wired all the way through, rather than being
# exercised for the first time by whoever connects a real design.
selftest-fetch:
	$(MAKE) DUT=la32_chip_fetch_stub.sv OBJDIR=obj_dir-fetch _selftest_fetch

_selftest_fetch: $(BIN)
	@echo "== fetching stub, WM_LATENCY=0"
	./$(BIN) selftest-fetch.jsonl --wm-latency 0 +verilator+rand+reset+0
	@echo "== fetching stub, WM_LATENCY=7"
	./$(BIN) selftest-fetch.jsonl --wm-latency 7 +verilator+rand+reset+0

clean:
	rm -rf obj_dir obj_dir-fetch

distclean: clean
