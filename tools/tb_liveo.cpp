// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// tb_liveo.cpp — pin-level check of port-contract.md §10.3's live_o.
//
// The bound checker (la32_liveo_bind.sv) proves live_o mirrors the status
// byte's bit 1 across the whole corpus.  This bench proves the two things that
// check cannot: that live_o tracks the §10.3 transitions at the PINS for every
// slot index, and that it survives the SYNTHESIS macro — §10.2's zeroing
// licence covers the §10 read-back but explicitly NOT this pin, so the same
// binary is built twice and this must pass in both.
//
// The oracle is the stimulus itself: a slot is live from its activating pitch
// until it is parked, or until a one-shot playback slot runs off its wave.
// Under SYNTHESIS the state read-back reads zero, so nothing here uses it.
// =============================================================================

#include <verilated.h>
#include "Vla32_chip.h"
#include <cstdio>
#include <cstdint>
#include <vector>

static Vla32_chip* d;
static int fails = 0, checks = 0;

// ---- a cycle-by-cycle snapshot of every output pin -------------------------
// regport.md §5.7.2 rev 2026-08-29c requires a park by any F-family value to be
// indistinguishable from a park by 0xFFFF.  The only way to say that honestly is
// to compare the whole pin trace, not just liveness.
struct Snap {
    uint32_t live; uint8_t irq, busy, sv, ack, rdata, wreq; uint32_t waddr;
    int16_t s[8];
    bool operator!=(const Snap& o) const {
        if (live != o.live || irq != o.irq || busy != o.busy || sv != o.sv ||
            ack != o.ack || rdata != o.rdata || wreq != o.wreq || waddr != o.waddr)
            return true;
        for (int i = 0; i < 8; i++) if (s[i] != o.s[i]) return true;
        return false;
    }
};
static std::vector<Snap> trace;
static bool tracing = false;

static void clk() {
    if (d->wm_req) { d->wm_data = 0x1234; d->wm_ack = 1; } else { d->wm_ack = 0; }
    d->clk = 0; d->eval();
    d->clk = 1; d->eval();
    if (tracing) {
        Snap t;
        t.live = d->live_o; t.irq = d->irq; t.busy = d->busy; t.sv = d->s_valid;
        t.ack = d->r_ack;   t.rdata = d->r_rdata;
        t.wreq = d->wm_req; t.waddr = d->wm_addr;
        t.s[0]=d->dry_l; t.s[1]=d->dry_r; t.s[2]=d->send_l; t.s[3]=d->send_r;
        t.s[4]=d->rvin_l; t.s[5]=d->rvin_r; t.s[6]=d->ret_l; t.s[7]=d->ret_r;
        trace.push_back(t);
    }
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

static void wr(int addr, uint8_t v) {
    d->r_req = 1; d->r_we = 1; d->r_addr = addr; d->r_wdata = v;
    int g = 0; d->eval();
    while (!d->r_ack && g++ < 100000) clk();
    clk();
    d->r_req = 0; d->r_we = 0;
}

static void run_tick() {
    while (d->busy) clk();
    d->tick = 1; clk(); d->tick = 0;
    int g = 0;
    while (!d->s_valid && g++ < 200000) clk();
    clk();
}

static void expect(uint32_t want, const char* what, int slot) {
    checks++;
    d->eval();
    if (d->live_o != want) {
        fails++;
        if (fails <= 10)
            printf("  FAIL slot %2d %-22s live_o=%08x expected=%08x\n",
                   slot, what, (unsigned)d->live_o, (unsigned)want);
    }
}

static void arm_synth(int s) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x1C); wr(257 + 2*s, 72);
    wr(64  + 2*s, 0x00); wr(65  + 2*s, 200);
    wr(0   + 2*s, 0x00); wr(1   + 2*s, 0xC8);
    wr(128 + 2*s, 0xFF); wr(129 + 2*s, 0xFF);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xA0);   // the activating pitch
}
static void park(int s) { wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF); }

// a one-shot playback slot, which clears its own liveness when the wave ends
static void arm_pcm_oneshot(int s) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x9C); wr(257 + 2*s, 0x08);   // PCM, one-shot, 2048 words
    wr(65  + 2*s, 0x00);
    wr(0   + 2*s, 0x00); wr(1   + 2*s, 0xFF);   // frozen amplitude: no ramp event
    wr(128 + 2*s, 0x00); wr(129 + 2*s, 0x00);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xE0);   // a fast pitch, so it ends soon
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    d = new Vla32_chip;

    // ---- prove the build mode is what we think it is -----------------------
    // The §10 read-back is zeroed under SYNTHESIS (§10.2) while live_o is not
    // (§10.3).  Reading a pitch byte, which is 0xFF out of reset, distinguishes
    // the two builds — so a passing SYNTHESIS run is evidence about the real
    // implemented design and not about an inactive macro.
    reset_dut();
    d->dbg_sel = 0; d->dbg_idx = 4; d->eval();
    {
        uint8_t got = d->dbg_rdata;
#ifdef SYNTHESIS
        uint8_t want = 0x00;  const char* why = "read-back zeroed under SYNTHESIS";
#else
        uint8_t want = 0xFF;  const char* why = "read-back live in simulation";
#endif
        checks++;
        if (got != want) {
            fails++;
            printf("  FAIL build-mode probe: dbg_rdata=0x%02x expected 0x%02x (%s)\n",
                   got, want, why);
        }
    }

    // ---- every slot index, activated and parked one at a time --------------
    for (int s = 0; s < 32; s++) {
        reset_dut();
        expect(0u, "idle after reset", s);
        arm_synth(s);
        expect(1u << s, "live after activation", s);
        run_tick(); run_tick();
        expect(1u << s, "live across ticks", s);
        park(s);
        expect(0u, "cleared by park", s);
        run_tick();
        expect(0u, "stays cleared", s);
    }

    // ---- all 32 live together, then parked in turn -------------------------
    reset_dut();
    uint32_t want = 0;
    for (int s = 0; s < 32; s++) { arm_synth(s); want |= 1u << s; expect(want, "cumulative activation", s); }
    run_tick();
    expect(0xFFFFFFFFu, "all 32 live", -1);
    for (int s = 0; s < 32; s++) { park(s); want &= ~(1u << s); expect(want, "cumulative park", s); }

    // ---- a one-shot playback slot clears its own liveness -------------------
    for (int s = 0; s < 32; s += 7) {
        reset_dut();
        arm_pcm_oneshot(s);
        expect(1u << s, "playback live", s);
        int t = 0;
        while ((d->live_o & (1u << s)) && t++ < 4000) run_tick();
        checks++;
        if (d->live_o & (1u << s)) {
            fails++;
            printf("  FAIL slot %2d one-shot never cleared live_o\n", s);
        }
        expect(0u, "cleared at wave end", s);
    }

    // ---- a park by an F-family value is a park by 0xFFFF, at every pin ------
    {
        const uint16_t pv[] = { 0xFFFF, 0xF800, 0xF000, 0xF001, 0xFFFE, 0xF123 };
        std::vector<Snap> ref;
        for (int k = 0; k < 6; k++) {
            reset_dut();
            trace.clear(); tracing = true;
            arm_synth(3); arm_pcm_oneshot(8); arm_synth(20);
            run_tick(); run_tick(); run_tick();
            // park slot 3 with this pass's F-family value, low lane then high
            wr(192 + 2*3, (uint8_t)(pv[k] & 0xFF));
            wr(193 + 2*3, (uint8_t)(pv[k] >> 8));
            for (int t = 0; t < 6; t++) run_tick();
            tracing = false;
            checks++;
            if (k == 0) ref = trace;
            else if (trace.size() != ref.size()) {
                fails++;
                printf("  FAIL park 0x%04X: trace length %zu vs 0xFFFF's %zu\n",
                       pv[k], trace.size(), ref.size());
            } else {
                size_t bad = 0;
                for (size_t i = 0; i < trace.size(); i++) if (trace[i] != ref[i]) { bad = i + 1; break; }
                if (bad) {
                    fails++;
                    printf("  FAIL park 0x%04X: pin trace diverges from 0xFFFF at cycle %zu\n",
                           pv[k], bad - 1);
                }
            }
        }
    }

#ifdef SYNTHESIS
    const char* mode = "SYNTHESIS defined";
#else
    const char* mode = "simulation build";
#endif
    printf("live_o pin check (%s): %d assertions, %d failures\n", mode, checks, fails);
    delete d;
    return fails ? 1 : 0;
}
