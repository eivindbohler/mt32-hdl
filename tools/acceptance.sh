#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Copyright (C) 2026 Eivind Bøhler
# =============================================================================
# la32 acceptance run.
#
#   1. the corpus at WM_LATENCY=0 and =7 (port-contract.md §12) — the two runs
#      must report the identical line, and fetch_sha256 in it is §7.3.3's proof
#      that the run-ahead fetch engine changed the timing and nothing else;
#   2. the delivery-race and cancel-of-head adversarial benches (§6 properties
#      the corpus cannot see);
#   3. the §5.2 / §13 timing gate: the two-class store, adversarial slow-answer
#      placement, 608 cycles asserted over the worst-case workload;
#   4. the §4.3 / §13 mid-tick read gate: status reads issued at adversarial
#      offsets inside running ticks, each delivered byte checked against the
#      settled head an idle-time read would return, plus the read-acknowledge
#      latency that §4.3's completion-loop rationale depends on;
#   5. the §10.3 live_o checks: a checker bound into the DUT for a second corpus
#      pass (live_o against the status byte's bit 1, every cycle, every case),
#      and a pin-level bench built twice — with and without SYNTHESIS, since
#      §10.2's zeroing licence does not cover this pin.
#
# Usage: ROM_DIR=<directory> tools/acceptance.sh
#        tools/acceptance.sh <wave1> <wave2>
#
# ROM_DIR names a directory that holds the two Roland PCM ROM images,
# MT32_PCM.ROM and CM32L_PCM.ROM.  The repository does not contain them and
# ROM_DIR has no default.  With the images the corpus must give 402 passes.
# Without them the harness skips the 26 session cases and the corpus must
# give 376 passes.
# =============================================================================
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
for tool in verilator make python3 c++; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool not found" >&2; exit 2; }
done
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT
# Runs a build command and prints its output only when the command fails.
build() {
    if ! "$@" >"$LOG" 2>&1; then
        cat "$LOG" >&2
        echo "== build failed: $* ==" >&2
        exit 2
    fi
}
W1=${1:-${ROM_DIR:+$ROM_DIR/MT32_PCM.ROM}}
W2=${2:-${ROM_DIR:+$ROM_DIR/CM32L_PCM.ROM}}
if [ -n "$W1" ] && [ -n "$W2" ]; then
    set -- --wave1 "$W1" --wave2 "$W2"
    EXPECT="TOTAL 402 pass, 0 fail, 0 skip, 0 error"
else
    echo "== no PCM ROM images given: the 26 session cases are skipped =="
    set -- --allow-skip
    EXPECT="TOTAL 376 pass, 0 fail, 26 skip, 0 error"
fi
DUT=$ROOT/rtl/la32_chip.sv
status=0

echo "== regenerating the constant tables and reassembling the DUT =="
if ! ( cd "$ROOT/tools" && python3 gen_tables.py >/dev/null 2>&1 ); then
    echo "   gen_tables.py did not reproduce the pinned digests on this machine;"
    echo "   the run uses the committed tools/tables.svh"
fi
# The file is written only when its content changes, so a run on an
# up-to-date tree leaves the file and its timestamp alone.
python3 - <<'PY'
body = open('rtl/la32_body.sv').read()
tables = open('tools/tables.svh').read()
chip = body.replace('//TABLES//', tables)
try:
    old = open('rtl/la32_chip.sv').read()
except FileNotFoundError:
    old = None
if chip != old:
    open('rtl/la32_chip.sv', 'w').write(chip)
    print('   rtl/la32_chip.sv was out of date and has been rewritten: commit it')
PY
echo "   rtl/la32_chip.sv sha256 $(shasum -a 256 "$DUT" | cut -d' ' -f1)"

echo "== corpus =="
build make -s -C "$ROOT/la32/harness" DUT="$DUT" OBJDIR=obj_dir-dut
for L in 0 7; do
    out=$("$ROOT/la32/harness/obj_dir-dut/Vla32_chip" "$ROOT/la32/vectors" \
          --wm-latency $L "$@" +verilator+rand+reset+0 | tail -1)
    echo "   WM_LATENCY=$L  $out"
    echo "$out" | grep -q "$EXPECT" || status=1
done

echo "== live_o (§10.3): bound checker over the corpus =="
build make -s -C "$ROOT/la32/harness" \
     DUT="$DUT $ROOT/tools/la32_liveo_bind.sv" OBJDIR=obj_dir-liveo
for L in 0 7; do
    out=$("$ROOT/la32/harness/obj_dir-liveo/Vla32_chip" "$ROOT/la32/vectors" \
          --wm-latency $L "$@" +verilator+rand+reset+0 2>&1)
    tot=$(echo "$out" | grep TOTAL)
    ex=$(echo "$out" | grep -c LIVE_O_EXERCISED || true)
    mm=$(echo "$out" | grep -c MISMATCH || true)
    echo "   WM_LATENCY=$L  $tot  |  cases reaching a live slot: $ex, mismatches: $mm"
    echo "$tot" | grep -q "$EXPECT" || status=1
    [ "$mm" = "0" ] || status=1
done

echo "== adversarial benches and the timing gate =="
cd "$ROOT/tools"
for t in tb_irqrace tb_timing tb_liveo tb_midtick; do
    build verilator -cc --exe --build -j 0 --top-module la32_chip \
        -Mdir "obj_dir-${t#tb_}" -o "$t" -Wno-fatal -Wno-DECLFILENAME \
        -CFLAGS "-O2 -std=c++17" "$DUT" "$t.cpp"
done
build verilator -cc --exe --build -j 0 --top-module la32_chip -Mdir obj_dir-liveo-syn \
    -o tb_liveo_syn +define+SYNTHESIS -Wno-fatal -Wno-DECLFILENAME \
    -CFLAGS "-O2 -std=c++17 -DSYNTHESIS" "$DUT" tb_liveo.cpp
./obj_dir-irqrace/tb_irqrace || status=1
./obj_dir-midtick/tb_midtick || status=1
./obj_dir-liveo/tb_liveo || status=1
./obj_dir-liveo-syn/tb_liveo_syn || status=1
./obj_dir-timing/tb_timing | tail -8
./obj_dir-timing/tb_timing >/dev/null 2>&1 || status=1

[ $status -eq 0 ] && echo "== ACCEPTANCE PASS ==" || echo "== ACCEPTANCE FAIL =="
exit $status
