// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// tb_midtick.cpp — the §13 mid-tick read gate for port-contract.md §4.3
// (bundle rev 2026-08-30).
//
// §4.3 makes a status read legal at ANY instant, inside a running sample-tick
// included; only writes keep the between-ticks guarantee.  The gate this bench
// implements: status reads issued at adversarial offsets inside running ticks
// must each deliver the byte a settled, idle-time read would have returned.
//
// Two independent checks, because they fail differently:
//
//   A. ORACLE.  An oracle watches the pending bits through the side-effect-free
//      state read-back every cycle, timestamps each 0->1 transition with the
//      sample-tick index, and computes the argmin over (stamp, slot, class)
//      itself.  Every mid-tick delivery is checked against it.
//   B. DIFFERENTIAL, model-free.  The same deterministic scenario is run twice:
//      once with the read issued at a mid-tick offset, once with that read
//      deferred to the following inter-tick gap.  The two bytes must agree.
//      This compares the design against itself under two timings, which is
//      literally what §4.3 asserts, and it shares no machinery with A.
//
// Adversarial offsets: a dense sweep across a whole tick, which covers the
// cycles adjacent to a raise and the interior of a retire-provoked resweep,
// plus explicit back-to-back reads that land the second inside the first's
// sweep, and reads straddling a cancelling write in the preceding gap.
// =============================================================================

#include <verilated.h>
#include "Vla32_chip.h"
#include <cstdio>
#include <cstdint>
#include <cstring>

static Vla32_chip* d;
static long tickno = 0;
static int  fails = 0, checks = 0;

// ---- the oracle -------------------------------------------------------------
struct Ev { bool pend; long stamp; };
static Ev   ora[32][3];
static bool prevp[32][3], curp[32][3];

static bool     in_read = false, saw_clear = false;
static int      cleared_s = -1, cleared_c = -1, n_cleared = 0;
static uint8_t  expect_byte = 0;
static bool     irq_at_req = false;
static int      last_ack_lat = 0;   // r_req -> r_ack, in clocks
static int      worst_mid_lat = 0;

static uint8_t dbg(int sel, int idx) {
    d->dbg_sel = sel; d->dbg_idx = idx; d->eval();
    return d->dbg_rdata;
}
static uint8_t encode(int s, int c) {
    if (c == 0) return 0xA0 | s;
    if (c == 1) return 0x80 | s;
    return (uint8_t)(s + 1);
}
static bool argmin(int& bs, int& bc) {
    bool found = false; long bt = 0;
    for (int s = 0; s < 32; s++)
        for (int c = 0; c < 3; c++)
            if (ora[s][c].pend && (!found || ora[s][c].stamp < bt)) {
                found = true; bt = ora[s][c].stamp; bs = s; bc = c;
            }
    return found;
}
static void sample() {
    for (int s = 0; s < 32; s++) {
        uint8_t st = dbg(1, 4 * s + 2);
        curp[s][0] = (st >> 5) & 1; curp[s][1] = (st >> 6) & 1; curp[s][2] = (st >> 7) & 1;
    }
    for (int s = 0; s < 32; s++)
        for (int c = 0; c < 3; c++) {
            if (curp[s][c] && !prevp[s][c]) { ora[s][c].pend = true; ora[s][c].stamp = tickno; }
            else if (!curp[s][c] && prevp[s][c]) {
                if (in_read && !saw_clear) {
                    int bs, bc; bool any = argmin(bs, bc);
                    expect_byte = any ? encode(bs, bc) : 0x00;
                    cleared_s = s; cleared_c = c; saw_clear = true;
                }
                if (in_read) n_cleared++;
                ora[s][c].pend = false;
            }
        }
    memcpy(prevp, curp, sizeof(prevp));
}

static void clk() {
    if (d->wm_req) { d->wm_data = 0x1234; d->wm_ack = 1; } else { d->wm_ack = 0; }
    d->clk = 0; d->eval();
    d->clk = 1; d->eval();
    sample();
}

static void reset_dut() {
    d->rst_n = 0; d->gen2 = 0;
    d->r_req = 0; d->r_we = 0; d->r_addr = 0; d->r_wdata = 0;
    d->tick = 0; d->dbg_sel = 0; d->dbg_idx = 0;
    d->rvout_l = 0; d->rvout_r = 0; d->wm_ack = 0; d->wm_data = 0;
    for (int i = 0; i < 4; i++) clk();
    d->rst_n = 1;
    while (d->busy) clk();
    memset(ora, 0, sizeof(ora)); memset(prevp, 0, sizeof(prevp));
    for (int s = 0; s < 32; s++) { uint8_t st = dbg(1, 4*s+2);
        prevp[s][0]=(st>>5)&1; prevp[s][1]=(st>>6)&1; prevp[s][2]=(st>>7)&1; }
    tickno = 0;
}

static uint8_t access(bool we, int addr, uint8_t data, bool tracked) {
    d->r_req = 1; d->r_we = we; d->r_addr = addr; d->r_wdata = data;
    if (tracked) {
        in_read = true; saw_clear = false; n_cleared = 0;
        cleared_s = cleared_c = -1; expect_byte = 0;
        d->eval(); irq_at_req = d->irq;
    }
    int g = 0; d->eval();
    while (!d->r_ack && g++ < 200000) clk();
    last_ack_lat = g;
    uint8_t v = d->r_rdata;
    clk();
    d->r_req = 0; d->r_we = 0;
    if (tracked) in_read = false;
    return v;
}
static void wr(int a, uint8_t v) { access(true, a, v, false); }

// a generated-wave slot whose amplitude and cutoff ramps both complete, so it
// raises on a known cadence and keeps re-arming
static void arm_synth(int s) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x1C); wr(257 + 2*s, 72);
    wr(64  + 2*s, 0x00); wr(65  + 2*s, 200);
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xC8);
    wr(128 + 2*s, 0xFF); wr(129 + 2*s, 0xFF);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xA0);
}
static void arm_pcm(int s) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x9C); wr(257 + 2*s, 0x08);
    wr(65  + 2*s, 0x00);
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xFF);
    wr(128 + 2*s, 0x00); wr(129 + 2*s, 0x00);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xC0);
}

// run one sample-tick to completion, with no read inside it
static void plain_tick() {
    while (d->busy) clk();
    d->tick = 1; tickno++; clk(); d->tick = 0;
    int g = 0;
    while (!d->s_valid && g++ < 200000) clk();
    clk();
}

// run one sample-tick, issuing a tracked read `off` cycles after the strobe.
// Returns the delivered byte, or 0x100 if the tick ended before the offset.
static int tick_with_read(int off, int extra_reads) {
    while (d->busy) clk();
    d->tick = 1; tickno++; clk(); d->tick = 0;
    int cyc = 1, got = 0x100, g = 0;
    while (!d->s_valid && g++ < 200000) {
        if (cyc == off) {
            if (extra_reads) {
                // back-to-back: the FIRST read's retire provokes a resweep and
                // the tracked second read is issued into it, so the gate is
                // measuring a delivery made while the head is unsettled
                d->eval();
                if (d->irq) access(false, 0, 0, false);
                d->eval();
                if (d->irq) got = access(false, 0, 0, true);
            } else {
                got = access(false, 0, 0, true);
            }
        }
        clk(); cyc++;
    }
    clk();
    return got;
}

// §4.3's deployment rationale is latency: a design that defers a mid-tick read
// to the inter-tick gap adds up to a whole tick to the completion loop and
// pushes it past the eight-sample-tick lock.  A conforming read is serviced
// within the delivery machinery's own bounded time — the resweep plus a few
// states — never within a tick's length.
static const int READ_LAT_LIMIT = 120;

static void check_oracle(const char* tag, int off, int got) {
    if (got == 0x100) return;                 // the tick was shorter than the offset
    checks++;
    if (last_ack_lat > worst_mid_lat) worst_mid_lat = last_ack_lat;
    if (last_ack_lat > READ_LAT_LIMIT) {
        fails++;
        printf("  FAIL %-14s off %3d: mid-tick read acknowledged after %d clocks "
               "(limit %d) — the read path is gap-quantized\n",
               tag, off, last_ack_lat, READ_LAT_LIMIT);
    }
    if (irq_at_req) {
        if (got == 0x00)
            { fails++; printf("  FAIL %-14s off %3d: irq high but byte 0x00\n", tag, off); }
        else if (!saw_clear)
            { fails++; printf("  FAIL %-14s off %3d: byte 0x%02x but nothing retired\n", tag, off, got); }
        else if (got != expect_byte)
            { fails++; printf("  FAIL %-14s off %3d: byte 0x%02x, oracle argmin 0x%02x\n",
                              tag, off, got, expect_byte); }
        else if (got != encode(cleared_s, cleared_c))
            { fails++; printf("  FAIL %-14s off %3d: byte 0x%02x names a different event "
                              "than the one retired\n", tag, off, got); }
        else if (n_cleared != 1)
            { fails++; printf("  FAIL %-14s off %3d: %d bits cleared, expected 1\n",
                              tag, off, n_cleared); }
    } else if (got != 0x00) {
        fails++; printf("  FAIL %-14s off %3d: irq low but byte 0x%02x\n", tag, off, got);
    }
}

// build the scenario, run `warm` ticks, so every run starts from one state
static void scenario(int warm, bool with_pcm, bool cancel_first) {
    reset_dut();
    arm_synth(0); arm_synth(5); arm_synth(17);
    if (with_pcm) arm_pcm(8);
    for (int t = 0; t < warm; t++) plain_tick();
    if (cancel_first) { wr(128 + 2*5, 0xFF); wr(129 + 2*5, 0x80); }  // cancel slot 5's amp
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    d = new Vla32_chip;

    const int MAXOFF = 360;                   // a whole tick's worth of offsets
    int measured = 0, diff_checked = 0, mid_reads = 0;

    // ---- A. oracle check at every offset, four scenario shapes -------------
    for (int sc = 0; sc < 4; sc++) {
        const char* tag = sc == 0 ? "plain" : sc == 1 ? "with-pcm"
                        : sc == 2 ? "after-cancel" : "back-to-back";
        for (int off = 1; off <= MAXOFF; off++) {
            scenario(9, sc == 1, sc == 2);
            int got = tick_with_read(off, sc == 3 ? 2 : 0);
            if (got != 0x100) { measured++; if (irq_at_req) mid_reads++; }
            check_oracle(tag, off, got);
        }
    }

    // ---- B. differential: mid-tick read versus the same read deferred ------
    // to the following inter-tick gap.  Model-free: the design against itself.
    for (int sc = 0; sc < 2; sc++) {
        for (int off = 1; off <= MAXOFF; off += 1) {
            scenario(9, sc == 1, false);
            int a = tick_with_read(off, 0);
            bool a_irq = irq_at_req;
            if (a == 0x100 || !a_irq) continue;   // a read the host would not make

            scenario(9, sc == 1, false);
            plain_tick();                          // the same tick, no read inside
            d->eval();
            if (!d->irq) {
                fails++; checks++;
                printf("  FAIL differential  off %3d: irq fell by the gap\n", off);
                continue;
            }
            int b = access(false, 0, 0, true);
            checks++; diff_checked++;
            if (a != b) {
                fails++;
                printf("  FAIL differential  off %3d: mid-tick byte 0x%02x, "
                       "idle-time byte 0x%02x\n", off, a, b);
            }
        }
    }

    printf("mid-tick read gate (port-contract §4.3/§13): %d assertions, %d failures\n",
           checks, fails);
    printf("  %d reads issued inside a running tick (%d under a raised irq), "
           "offsets 1..%d; %d differential pairs mid-tick vs idle-time\n",
           measured, mid_reads, MAXOFF, diff_checked);
    printf("  worst mid-tick read acknowledge latency: %d clocks (limit %d)\n",
           worst_mid_lat, READ_LAT_LIMIT);
    delete d;
    return fails ? 1 : 0;
}
