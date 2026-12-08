// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// tb_timing.cpp — the §13 timing gate for port-contract.md §5.2 (rev 2026-08-29).
//
// The deployment grants la32_chip a 768-clock frame per sample-tick, 160 of
// which are the host's register-access room.  §5.2 makes the remaining service
// time normative: under a two-class store, the module must complete any
// sample-tick — `tick` acceptance to `s_valid` — within 608 cycles for the
// worst-case workload.
//
//   * server model: every request answered within L_h = 4 cycles, except up to
//     M = 8 requests per sample-tick answered at L_m = 32;
//   * the slow answers are placed ADVERSARIALLY — first requests, last
//     requests, interleaved, and clustered mid-tick;
//   * workload: 32 live slots, half in playback mode with both taps (so 32
//     requests per tick), the §6 completion machinery active throughout;
//   * three slot arrangements, since the contract does not pin which slots are
//     which and the fetch engine's run-ahead depends on where they sit.
//
// The gate fails on any tick exceeding 608 cycles.  fetch_sha256 is checked by
// the corpus run, not here; together they are §7.3.3's proof that overlapping
// the latency changed the timing and nothing else.
// =============================================================================

#include <verilated.h>
#include "Vla32_chip.h"
#include <cstdio>
#include <cstdint>
#include <cstring>

static Vla32_chip* d;

// ---- the two-class wave-memory server ---------------------------------------
static const int L_HIT = 4, L_MISS = 32, M_MISS = 8;
static int  wm_wait = 0, req_idx = 0;
static int  slow_variant = 0;
static int  uniform_lat = 0;   // >0 selects a uniform-latency store
static long total_reqs = 0, slow_served = 0;

static bool is_slow(int i) {
    if (uniform_lat > 0) return false;
    switch (slow_variant) {
        case 0: return i < M_MISS;                       // the first requests
        case 1: return i >= 32 - M_MISS && i < 32;       // the last requests
        case 2: return (i % 4) == 0 && i < 4 * M_MISS;   // interleaved
        default: return i >= 12 && i < 12 + M_MISS;      // clustered mid-tick
    }
}

static void clk() {
    if (d->wm_req) {
        int lat = uniform_lat > 0 ? uniform_lat : (is_slow(req_idx) ? L_MISS : L_HIT);
        if (wm_wait >= lat) { d->wm_data = 0x2345; d->wm_ack = 1; }
        else                { wm_wait++;           d->wm_ack = 0; }
    } else { wm_wait = 0; d->wm_ack = 0; }
    bool served = d->wm_req && d->wm_ack;
    bool slow   = served && is_slow(req_idx);
    d->clk = 0; d->eval();
    d->clk = 1; d->eval();
    if (served) { wm_wait = 0; req_idx++; total_reqs++; if (slow) slow_served++; }
}

static void reset_dut() {
    d->rst_n = 0; d->gen2 = 0;
    d->r_req = 0; d->r_we = 0; d->r_addr = 0; d->r_wdata = 0;
    d->tick = 0; d->dbg_sel = 0; d->dbg_idx = 0;
    d->rvout_l = 0; d->rvout_r = 0; d->wm_ack = 0; d->wm_data = 0;
    for (int i = 0; i < 4; i++) clk();
    d->rst_n = 1;
    while (d->busy) clk();
}

static uint8_t access(bool we, int addr, uint8_t data) {
    d->r_req = 1; d->r_we = we; d->r_addr = addr; d->r_wdata = data;
    int g = 0; d->eval();
    while (!d->r_ack && g < 100000) { clk(); g++; }
    uint8_t v = d->r_rdata;
    clk();
    d->r_req = 0; d->r_we = 0;
    return v;
}
static void wr(int a, uint8_t v) { access(true, a, v); }

// a generated-wave slot with both ramps live, so amplitude and cutoff
// completions keep the §6 machinery busy
static void arm_synth(int s, uint8_t pan) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x18 | (pan & 7)); wr(257 + 2*s, 0x7F);   // NOOUT clear: no ring pairs
    wr(64  + 2*s, 0x80); wr(65  + 2*s, 200);
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xC8);               // port 0 -> cutoff
    wr(128 + 2*s, 0xFF); wr(129 + 2*s, 0xFF);               // port 1 -> amplitude
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0x50);
}

// a looped playback slot: both taps are always in play, so it reads two words
static void arm_pcm(int s, uint8_t page, uint8_t pan) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x98 | (pan & 7)); wr(257 + 2*s, 0x80);   // PCM, looped, 2048 words
    wr(65  + 2*s, page);
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xFF);               // port 0 -> amplitude
    wr(128 + 2*s, 0x00); wr(129 + 2*s, 0x00);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0x60);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    d = new Vla32_chip;

    const int BUDGET = 608, TICKS = 240;
    const int NRAND = 24;      // randomized 16-slot playback placements
    const char* arrname[3] = { "alternating", "synth-low/pcm-high", "pcm-low/synth-high" };
    const char* slowname[4] = { "slow-first", "slow-last", "slow-interleaved", "slow-mid" };

    int  worst_overall = 0, fails = 0;
    long checked = 0;

    for (int arr = 0; arr < 3 + NRAND; arr++) {
        // a deterministic pseudo-random 16-of-32 playback placement for arr >= 3
        bool rmap[32];
        if (arr >= 3) {
            uint32_t x = 0x9E3779B9u * (uint32_t)(arr - 2);
            for (int i = 0; i < 32; i++) rmap[i] = false;
            int placed = 0;
            while (placed < 16) {
                x ^= x << 13; x ^= x >> 17; x ^= x << 5;
                int i = (int)(x % 32u);
                if (!rmap[i]) { rmap[i] = true; placed++; }
            }
        }
        for (int sv = 0; sv < 4; sv++) {
            slow_variant = sv;
            reset_dut();
            req_idx = 0;
            for (int s = 0; s < 32; s++) {
                bool pcm = (arr >= 3) ? rmap[s]
                         : (arr == 0) ? (s & 1) : (arr == 1) ? (s >= 16) : (s < 16);
                if (pcm) arm_pcm(s, (uint8_t)(s * 4), (uint8_t)(s & 7));
                else     arm_synth(s, (uint8_t)(s & 7));
            }
            int worst = 0, worst_tick = -1;
            for (int t = 0; t < TICKS; t++) {
                while (d->busy) clk();
                req_idx = 0;                       // the miss budget is per tick
                d->tick = 1;
                clk();                             // this edge accepts the tick
                d->tick = 0;
                int cycles = 1, guard = 0;
                while (!d->s_valid && guard++ < 100000) { clk(); cycles++; }
                clk();                             // s_valid is one cycle
                checked++;
                if (cycles > worst) { worst = cycles; worst_tick = t; }
                if (cycles > BUDGET) {
                    if (fails < 8)
                        printf("  FAIL %-20s %-17s tick %3d: %d cycles > %d\n",
                               arrname[arr], slowname[sv], t, cycles, BUDGET);
                    fails++;
                }
                // the host services completions between ticks, in its own
                // 160-cycle room; bounded here to keep the run short
                int g2 = 0; d->eval();
                while (d->irq && g2++ < 4) access(false, 0, 0);
            }
            char an[32];
            if (arr >= 3) snprintf(an, sizeof an, "random-%d", arr - 2);
            else          snprintf(an, sizeof an, "%s", arrname[arr]);
            if (arr < 3 || worst > BUDGET - 60)
                printf("  %-20s %-17s worst %3d cycles (tick %d)%s\n",
                       an, slowname[sv], worst, worst_tick,
                       worst > BUDGET ? "   <== OVER BUDGET" : "");
            if (worst > worst_overall) worst_overall = worst;
        }
    }

    // ---- informational: service time against a UNIFORM-latency store, the
    // measurement the field report tabulated.  Worst arrangement only.
    printf("  --- uniform-latency store (informational; frame 768, budget 608) ---\n");
    for (int ul : { 4, 10, 16, 20, 30 }) {
        uniform_lat = ul;
        reset_dut(); req_idx = 0;
        for (int s = 0; s < 32; s++) {
            if (s < 16) arm_pcm(s, (uint8_t)(s * 4), (uint8_t)(s & 7));
            else        arm_synth(s, (uint8_t)(s & 7));
        }
        int worst = 0;
        for (int t = 0; t < 64; t++) {
            while (d->busy) clk();
            req_idx = 0;
            d->tick = 1; clk(); d->tick = 0;
            int cycles = 1, guard = 0;
            while (!d->s_valid && guard++ < 200000) { clk(); cycles++; }
            clk();
            if (cycles > worst) worst = cycles;
            int g2 = 0; d->eval();
            while (d->irq && g2++ < 4) access(false, 0, 0);
        }
        printf("      uniform latency %2d: worst %4d cycles  %s\n", ul, worst,
               worst <= 608 ? "(within the 608 budget)"
                            : worst <= 768 ? "(over budget, inside the frame)"
                                           : "(EXCEEDS THE 768 FRAME)");
    }
    uniform_lat = 0;

    printf("timing gate (port-contract §5.2/§13): %ld ticks measured, worst %d of %d cycles, "
           "%d over budget\n", checked, worst_overall, BUDGET, fails);
    printf("  server: L_h=%d, up to M=%d at L_m=%d per tick, adversarially placed; "
           "%ld requests served, %ld slow\n", L_HIT, M_MISS, L_MISS, total_reqs, slow_served);
    delete d;
    return fails ? 1 : 0;
}
