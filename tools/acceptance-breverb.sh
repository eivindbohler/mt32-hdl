#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Copyright (C) 2026 Eivind Bøhler
# =============================================================================
# BReverb acceptance run (port-contract.md §10).
#   the 883-case corpus at the default 200-clock budget gate, plus the two
#   selftests against the design and against the stubs.
# =============================================================================
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
DUT=$ROOT/rtl/breverb_chip.sv
H=$ROOT/breverb/harness
status=0
for tool in verilator make c++; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool not found" >&2; exit 2; }
done
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT
echo "   rtl/breverb_chip.sv sha256 $(shasum -a 256 "$DUT" | cut -d' ' -f1)"
if ! make -s -C "$H" DUT="$DUT" OBJDIR=obj_dut >"$LOG" 2>&1; then
    cat "$LOG" >&2
    echo "== build failed ==" >&2
    exit 2
fi
run() {
    out=$("$H/obj_dut/Vbreverb" "$1" --budget 200 +verilator+rand+reset+0 $3 2>&1) || status=1
    echo "   $2  $(echo "$out" | grep 'pass,')"
    echo "$out" | grep -q "0 fail, 0 skip, 0 error" || status=1
    echo "$out" | grep 'worst tick' | sed 's/^/       /'
}
echo "== corpus =="
run "$ROOT/breverb/vectors" "883-case corpus"
echo "== selftests against the design =="
run "$H/selftest.jsonl"      "selftest     "
run "$H/selftest-echo.jsonl" "selftest-echo" --stim-only
echo "== selftests against the stubs =="
make -s -C "$H" selftest      2>&1 | grep 'pass,' | sed 's/^/   stub  /'
make -s -C "$H" selftest-echo 2>&1 | grep 'pass,' | sed 's/^/   stub  /'
[ $status -eq 0 ] && echo "== BREVERB ACCEPTANCE PASS ==" || echo "== BREVERB ACCEPTANCE FAIL =="
exit $status
