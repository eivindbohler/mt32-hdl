# SPDX-License-Identifier: GPL-2.0-or-later
#
# Copyright (C) 2026 Eivind Bøhler
# =============================================================================
# BReverb verification harness
#
#   make                                  build against the silence stub
#   make selftest                         the harness's own PASS path
#   make run VECTORS=../vectors           build and replay the whole corpus
#   make run VECTORS=../vectors DUT=../../../hdl/breverb.sv
#   make run VECTORS=../vectors/wrap.jsonl        one file
#   make run VECTORS=../vectors MAX_TICKS=20000   skip the long cases
#   make lint DUT=<file.sv>               syntax-check a design on its own
#
# Variables:
#   DUT         SystemVerilog file declaring module breverb
#               (default: breverb_stub.sv)
#   OBJDIR      build directory (default: obj_dir).  Give a second design its
#               own, or switching DUT will reuse the first one's build.
#   VECTORS     directory of .jsonl vector files, or a single .jsonl file
#   MAX_TICKS   skip cases longer than this many sample-ticks (0 = no limit)
#   BUDGET      tick -> wet_valid budget in clocks (default 200); the harness
#               fails any tick over it and always reports the worst observed
#   ARGS        extra harness arguments (-v, -q, --stop-on-fail)
# =============================================================================

VERILATOR ?= verilator
DUT       ?= breverb_stub.sv
VECTORS   ?=
MAX_TICKS ?= 0
BUDGET    ?= 200
ARGS      ?=

OBJDIR ?= obj_dir
BIN    := $(OBJDIR)/Vbreverb

VFLAGS := -cc --exe --build -j 0 \
          --top-module breverb \
          -Mdir $(OBJDIR) \
          -o Vbreverb \
          -Wall -Wno-fatal -Wno-DECLFILENAME \
          -CFLAGS "-O2 -std=c++17"

RUNARGS := $(VECTORS) --budget $(BUDGET) +verilator+rand+reset+0
ifneq ($(MAX_TICKS),0)
RUNARGS += --max-ticks $(MAX_TICKS)
endif
RUNARGS += $(ARGS)

.PHONY: all run lint selftest selftest-echo _selftest_echo clean distclean

all: $(BIN)

$(BIN): $(DUT) sim_main.cpp
	$(VERILATOR) $(VFLAGS) $(DUT) sim_main.cpp

run: $(BIN)
ifeq ($(VECTORS),)
	@echo "error: set VECTORS=<dir-or-file>, e.g. make run VECTORS=../vectors" >&2
	@exit 2
endif
	./$(BIN) $(RUNARGS)

# -Wno-DECLFILENAME matches the build: the file holding module breverb is
# normally named for the design, not for the module.
lint:
	$(VERILATOR) --lint-only --top-module breverb -Wall -Wno-DECLFILENAME $(DUT)

# The harness's own PASS path.  selftest.jsonl holds only cases whose wet
# output is exactly zero on every tick, so the silence stub satisfies the DATA
# compare trivially and what the run actually exercises is the plumbing: the
# 768-clock frame, one wet_valid per tick, the 200-clock latency budget, busy
# falling before the next tick, the parameter-write window, mode changes and
# reset.  Must exit 0 against the stub.
selftest: $(BIN)
	./$(BIN) selftest.jsonl --budget $(BUDGET) +verilator+rand+reset+0

# The second plumbing path: the pass-through stub with --stim-only.  Every wet
# sample the harness captures IS the stimulus sample it drove, so a pass proves
# the frame pacing, the per-tick input delivery, the wet capture and — against
# each case's recorded stim_sha256 — the harness's own reconstruction of every
# stimulus generator.  Data compares are skipped; the echo stub is not a
# reverb.  ECHO_TICKS keeps the run short (768 clocks per tick adds up).
ECHO_VECTORS ?= selftest-echo.jsonl
selftest-echo:
	$(MAKE) DUT=breverb_echo_stub.sv OBJDIR=obj_dir-echo _selftest_echo

_selftest_echo: $(BIN)
	./$(BIN) $(ECHO_VECTORS) --stim-only --budget $(BUDGET) \
	         +verilator+rand+reset+0

clean:
	rm -rf obj_dir obj_dir-*

distclean: clean
