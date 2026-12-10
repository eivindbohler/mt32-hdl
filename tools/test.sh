#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Copyright (C) 2026 Eivind Bøhler
# =============================================================================
# Runs the mt32-hdl test suite: tools/acceptance-breverb.sh and
# tools/acceptance.sh, in parallel. Prints one line per run with its time and
# its case counts, and exits with status 1 if either run fails.
#
# Usage: tools/test.sh [breverb] [la32]
#
# With no argument both runs start. The reverb run needs no ROM image. The LA32
# run reads the two Roland PCM ROM images from one of:
#
#   ROM_DIR=<dir>                  a directory that holds MT32_PCM.ROM and
#                                  CM32L_PCM.ROM
#   MT32_PCM=<file> CM32L_PCM=<file>
#                                  the two images by path
#
# Without them it skips the 26 session cases and requires 376 passes instead
# of 402. An image whose SHA-256 differs from la32/vectors/README.md section
# 7.2 stops the script with status 2.
#
# The logs go to a temporary directory. The script deletes it when both runs
# pass, and prints its path when one fails.
# =============================================================================
set -u
cd "$(dirname "$0")/.."

usage() {
    sed -n '/^# Usage/,/^# ====/p' "$0" | sed '$d' | cut -c3- >&2
    exit 2
}

RUNS=${*:-breverb la32}
for r in $RUNS; do
    case $r in
        breverb|la32) ;;
        *) usage ;;
    esac
done

W1=${MT32_PCM:-${ROM_DIR:+$ROM_DIR/MT32_PCM.ROM}}
W2=${CM32L_PCM:-${ROM_DIR:+$ROM_DIR/CM32L_PCM.ROM}}
if [ -n "$W1" ] || [ -n "$W2" ]; then
    for f in "$W1" "$W2"; do
        if [ ! -f "$f" ]; then
            echo "test.sh: ROM image not found: ${f:-(not set)}" >&2
            echo "test.sh: the LA32 run needs both MT32_PCM.ROM and CM32L_PCM.ROM" >&2
            exit 2
        fi
    done
    # The session cases hold only for the dumps they were recorded from:
    # la32/vectors/README.md section 7.2.
    sha256() {
        if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi |
            awk '{print $1}'
    }
    bad=0
    for pair in "$W1 d9164063f293410cf33f2f64cdcea6893b44723fe41938e07ec9aef58b406238" \
                "$W2 0dc50190bb7ea3fb212c970346b771a511772b528801e7eda6d27efda8c40698"; do
        f=${pair% *} want=${pair##* }
        if [ "$(sha256 "$f")" != "$want" ]; then
            echo "test.sh: $f is not the dump the vectors were recorded from" >&2
            echo "  its SHA-256 should be $want" >&2
            bad=1
        fi
    done
    [ $bad = 0 ] || exit 2
fi

LOGDIR=$(mktemp -d "${TMPDIR:-/tmp}/mt32-hdl-test.XXXXXX")

# Starts one run in the background. Writes "<exit status> <seconds>" to
# $LOGDIR/<name>.rc when it ends.
start() {
    name=$1
    shift
    (
        t0=$(date +%s)
        "$@" >"$LOGDIR/$name.log" 2>&1
        rc=$?
        echo "$rc $(($(date +%s) - t0))" >"$LOGDIR/$name.rc"
    ) &
}

for r in $RUNS; do
    case $r in
        breverb) start breverb sh tools/acceptance-breverb.sh ;;
        la32)
            if [ -n "$W1" ]; then
                start la32 sh tools/acceptance.sh "$W1" "$W2"
            else
                start la32 sh tools/acceptance.sh
            fi
            ;;
    esac
done
wait

status=0
for r in $RUNS; do
    read -r rc secs <"$LOGDIR/$r.rc"
    case $r in
        breverb) counts=$(grep -m1 'case corpus' "$LOGDIR/$r.log" | sed 's/^ *[0-9]*-case corpus *//') ;;
        la32) counts=$(grep -m1 'TOTAL' "$LOGDIR/$r.log" | sed 's/.*TOTAL *//') ;;
    esac
    if [ "$rc" = 0 ]; then
        result=PASS
    else
        result=FAIL
        status=1
    fi
    printf '%-4s %-8s %4ss  %s\n' "$result" "$r" "$secs" "${counts:-no case counts in the log}"
    if grep -q 'la32_chip.sv was out of date' "$LOGDIR/$r.log"; then
        echo "     rtl/la32_chip.sv did not match rtl/la32_body.sv and tools/tables.svh."
        echo "     The run rewrote it. Commit the new file with your change."
    fi
done

if [ $status -eq 0 ]; then
    rm -rf "$LOGDIR"
else
    echo "logs: $LOGDIR"
fi
exit $status
