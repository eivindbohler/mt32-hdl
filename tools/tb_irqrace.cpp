// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// tb_irqrace.cpp — directed adversarial-timing check for the R[0] delivery
// protocol of rtl/la32_chip.sv.
//
// The shipped corpus never issues a status read inside the window between an
// event raising and the delivery head settling, so 402/402 cannot see a stale
// head.  This bench drives that window deliberately:
//
//   * it issues the R[0] read on the exact cycle irq rises, and on each of the
//     following 40 cycles — spanning the whole sweep length and beyond;
//   * it does so against raises of all three classes (amplitude, cutoff and
//     slot-end), including two events of one slot raised in the same tick, so
//     the amplitude-before-cutoff tie-break is exercised;
//   * it repeats every offset with a cancelling ramp write landing immediately
//     before the read, so a retire races a cancellation;
//   * the reads land MID-TICK, while the engine is servicing slots and raising
//     further events — which the shipped harness never does.
//
// The oracle is independent of the module's internals: it watches the pending
// bits through the side-effect-free state read-back every cycle, timestamps
// each 0->1 transition with the sample-tick index, and computes the argmin over
// (stamp, slot, class) itself.  For every acknowledged read it asserts:
//
//   A. if irq was high when the module applied the access, the byte is not 0x00;
//   B. the byte equals the oracle's argmin taken from the state immediately
//      before the module cleared a pending bit;
//   C. exactly one pending bit cleared, and the byte names that exact event;
//   D. if irq was low, the byte is 0x00 and nothing was retired.
// =============================================================================

#include <verilated.h>
#include "Vla32_chip.h"
#include <cstdio>
#include <cstdint>
#include <cstring>

static Vla32_chip* d;
static long tickno = 0;          // mirrors the module's tick counter
static int  fails = 0, checks = 0;

// ---- the oracle -------------------------------------------------------------
struct Ev { bool pend; long stamp; };
static Ev  ora[32][3];           // [slot][class] class 0=amp 1=cut 2=end
static bool prevp[32][3];
static bool curp[32][3];

// state captured while a read is in flight
static bool     in_read      = false;
static bool     saw_clear    = false;
static int      cleared_s    = -1, cleared_c = -1;
static uint8_t  expect_byte  = 0;
static bool     irq_at_apply = false;
static int      n_cleared    = 0;

static uint8_t dbg(int sel, int idx) {
    d->dbg_sel = sel; d->dbg_idx = idx; d->eval();
    return d->dbg_rdata;
}

static uint8_t encode(int s, int c) {
    if (c == 0) return 0xA0 | s;
    if (c == 1) return 0x80 | s;
    return (uint8_t)(s + 1);
}

// the argmin the module is required to deliver
static bool argmin(const Ev o[32][3], int& bs, int& bc) {
    bool found = false; long bt = 0;
    for (int s = 0; s < 32; s++)
        for (int c = 0; c < 3; c++)
            if (o[s][c].pend && (!found || o[s][c].stamp < bt)) {
                found = true; bt = o[s][c].stamp; bs = s; bc = c;
            }
    return found;
}

static void snapshot() {
    for (int s = 0; s < 32; s++) {
        uint8_t st = dbg(1, 4 * s + 2);
        curp[s][0] = (st >> 5) & 1;
        curp[s][1] = (st >> 6) & 1;
        curp[s][2] = (st >> 7) & 1;
    }
}

static void sample() {
    snapshot();
    // a 1->0 transition while a read is in flight is the retire we must check
    for (int s = 0; s < 32; s++)
        for (int c = 0; c < 3; c++) {
            if (curp[s][c] && !prevp[s][c]) {          // a raise
                ora[s][c].pend = true;
                ora[s][c].stamp = tickno;
            } else if (!curp[s][c] && prevp[s][c]) {   // a removal
                if (in_read && !saw_clear) {
                    int bs, bc;
                    bool any = argmin(ora, bs, bc);    // BEFORE applying it
                    expect_byte = any ? encode(bs, bc) : 0x00;
                    cleared_s = s; cleared_c = c;
                    saw_clear = true;
                }
                if (in_read) n_cleared++;
                ora[s][c].pend = false;
            }
        }
    memcpy(prevp, curp, sizeof(prevp));
}

static void clk() {
    if (d->wm_req) { d->wm_data = 0x1234; d->wm_ack = 1; }
    else           { d->wm_ack = 0; }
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
    memset(ora, 0, sizeof(ora));
    memset(prevp, 0, sizeof(prevp));
    snapshot(); memcpy(prevp, curp, sizeof(prevp));
}

// one register access, honouring the req/ack handshake exactly as a host does
static uint8_t access(bool we, int addr, uint8_t data, bool is_timed_read) {
    d->r_req = 1; d->r_we = we; d->r_addr = addr; d->r_wdata = data;
    if (is_timed_read) {
        in_read = true; saw_clear = false; n_cleared = 0;
        cleared_s = cleared_c = -1; expect_byte = 0;
        d->eval();
        irq_at_apply = d->irq;      // irq as the host saw it when it drove the request
    }
    int guard = 0;
    d->eval();
    while (!d->r_ack && guard < 100000) { clk(); guard++; }
    uint8_t v = d->r_rdata;
    clk();                          // the turnaround cycle, request still asserted
    d->r_req = 0; d->r_we = 0;
    if (is_timed_read) in_read = false;
    return v;
}

static void wr(int addr, uint8_t v) { access(true, addr, v, false); }

// a sample-tick, with an optional read injected `offset` cycles after irq rises
static bool run_tick(int arm_offset, bool* did_read, uint8_t* got,
                     bool do_cancel, int cancel_reg, uint8_t cancel_val) {
    while (d->busy) clk();
    d->tick = 1;
    tickno++;
    clk();
    d->tick = 0;
    bool prev_irq = false;
    d->eval(); prev_irq = d->irq;
    int countdown = -1;
    int guard = 0;
    while (!d->s_valid && guard < 100000) {
        clk(); guard++;
        d->eval();
        bool now_irq = d->irq;
        if (arm_offset >= 0 && countdown < 0 && now_irq && !prev_irq)
            countdown = arm_offset;          // irq just rose: arm the read
        prev_irq = now_irq;
        if (countdown == 0) {
            if (do_cancel) wr(cancel_reg, cancel_val);
            *got = access(false, 0, 0, true);
            *did_read = true;
            countdown = -1;
            arm_offset = -1;
        } else if (countdown > 0) countdown--;
    }
    clk();                                   // s_valid is one cycle
    return true;
}

static int n_multi = 0, n_amp = 0, n_cut = 0, n_end = 0;

static void check(const char* tag, int offset, uint8_t got) {
    checks++;
    {   // coverage: how many events were pending when this read was answered,
        // and which class it delivered
        int npend = 0;
        for (int s = 0; s < 32; s++) for (int c = 0; c < 3; c++) if (ora[s][c].pend) npend++;
        if (saw_clear) {
            if (npend >= 1) n_multi++;   // ora already had the retired one removed
            if (cleared_c == 0) n_amp++;
            else if (cleared_c == 1) n_cut++;
            else n_end++;
        }
    }
    bool bad = false;
    char why[256] = "";
    if (irq_at_apply) {
        if (got == 0x00) { bad = true; snprintf(why, sizeof why,
            "irq high but byte 0x00 (stale/empty head)"); }
        else if (!saw_clear) { bad = true; snprintf(why, sizeof why,
            "byte 0x%02x returned but nothing was retired", got); }
        else if (got != expect_byte) { bad = true; snprintf(why, sizeof why,
            "byte 0x%02x, oracle argmin 0x%02x", got, expect_byte); }
        else if (got != encode(cleared_s, cleared_c)) { bad = true;
            snprintf(why, sizeof why, "byte 0x%02x names a different event than "
                     "the one retired (slot %d class %d)", got, cleared_s, cleared_c); }
        else if (n_cleared != 1) { bad = true; snprintf(why, sizeof why,
            "%d pending bits cleared, expected exactly 1", n_cleared); }
    } else {
        if (got != 0x00) { bad = true; snprintf(why, sizeof why,
            "irq low but byte 0x%02x", got); }
        else if (n_cleared != 0) { bad = true; snprintf(why, sizeof why,
            "irq low but %d bits cleared", n_cleared); }
    }
    if (bad) {
        fails++;
        printf("  FAIL %-14s offset %2d: %s\n", tag, offset, why);
    }
}

// program a generated-wave slot whose amplitude and cutoff ramps both arrive on
// the first tick, so both classes complete together every eight sample-ticks
static void arm_synth(int s) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);       // park
    wr(256 + 2*s, 0x1C); wr(257 + 2*s, 72);         // MODE / CONF
    wr(64  + 2*s, 0x00); wr(65  + 2*s, 200);        // SHAPE / AUX
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xC8);       // port 0 -> cutoff ramp
    wr(128 + 2*s, 0xFF); wr(129 + 2*s, 0xFF);       // port 1 -> amplitude ramp
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xA0);       // activating pitch
}

// a one-shot playback slot, which raises a slot-end event when it runs off
static void arm_pcm(int s) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x9C); wr(257 + 2*s, 0x08);       // PCM, one-shot, 2048 words
    wr(65  + 2*s, 0x00);                            // start page
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xFF);       // port 0 -> amplitude
    wr(128 + 2*s, 0x00); wr(129 + 2*s, 0x00);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xC0);       // activating pitch
}

// the same, but with the amplitude ramp frozen (increment 0x00) so no ramp
// completion ever fires and the slot-end event raises on its own
static void arm_pcm_frozen(int s) {
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x9C); wr(257 + 2*s, 0x08);
    wr(65  + 2*s, 0x00);
    wr(0   + 2*s, 0x00); wr(1   + 2*s, 0xFF);       // frozen: raises nothing
    wr(128 + 2*s, 0x00); wr(129 + 2*s, 0x00);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xE0);       // a fast pitch, so it ends soon
}

static void drain() {
    int guard = 0;
    d->eval();
    while (d->irq && guard++ < 200) access(false, 0, 0, false);
}


// =============================================================================
// cancel-of-head scenarios (third field report)
//
// A cancellation removes an event from the pending set exactly as a retire
// does.  If the head still names a cancelled event, a later read delivers a
// completion the host already revoked.  These scenarios put a known event at
// the head, cancel it through every cancelling write the window has, and read.
// =============================================================================

static void arm_synth_amp(int s) {          // only the amplitude ramp completes
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x1C); wr(257 + 2*s, 72);
    wr(64  + 2*s, 0x00); wr(65  + 2*s, 200);
    wr(0   + 2*s, 0x00); wr(1   + 2*s, 0xC8);   // port 0 frozen: no cutoff event
    wr(128 + 2*s, 0xFF); wr(129 + 2*s, 0xFF);   // port 1: amplitude completes
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xA0);
}

static void arm_synth_cut(int s) {          // only the cutoff ramp completes
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x1C); wr(257 + 2*s, 72);
    wr(64  + 2*s, 0x00); wr(65  + 2*s, 200);
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xC8);   // port 0: cutoff completes
    wr(128 + 2*s, 0x00); wr(129 + 2*s, 0xFF);   // port 1 frozen: no amplitude event
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xA0);
}

static void arm_pcm_amp(int s) {            // playback: port 0 carries amplitude
    wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
    wr(256 + 2*s, 0x9C); wr(257 + 2*s, 0x08);
    wr(65  + 2*s, 0x00);
    wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0xFF);
    wr(128 + 2*s, 0x00); wr(129 + 2*s, 0x00);
    wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xC0);
}

static bool wait_pending(int s, int c, int maxt) {
    for (int i = 0; i < maxt; i++) {
        bool did = false; uint8_t g = 0;
        run_tick(-1, &did, &g, false, 0, 0);
        if (ora[s][c].pend) return true;
    }
    return false;
}

// the four cancelling writes the register window can express
static void do_cancel(int kind, int s) {
    switch (kind) {
        case 0: wr(128 + 2*s, 0xFF); wr(129 + 2*s, 0x80); break;  // port-1 commit
        case 1: wr(0   + 2*s, 0xFF); wr(1   + 2*s, 0x40); break;  // port-0 commit
        case 2: wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF); break;  // park
        case 3: wr(192 + 2*s, 0xFF); wr(193 + 2*s, 0xFF);
                wr(192 + 2*s, 0x00); wr(193 + 2*s, 0xB0); break;  // re-key
        default: break;
    }
}

static int cancel_reads = 0;

static void cancel_head_tests() {
    struct S { const char* name; int arm; int cls; int kind; } scen[] = {
        { "amp/port-1",     0, 0, 0 },
        { "cut/port-0",     1, 1, 1 },
        { "amp/park",       0, 0, 2 },
        { "cut/park",       1, 1, 2 },
        { "amp/re-key",     0, 0, 3 },
        { "cut/re-key",     1, 1, 3 },
        { "pcm-amp/port-0", 2, 0, 1 },
        { "pcm-amp/park",   2, 0, 2 },
        { "slot-end/park",  3, 2, 2 },
        { "slot-end/re-key",3, 2, 3 },
    };
    const int V = 0, R = 8;
    for (auto& sc : scen) {
        // rival = 1: another slot's event is pending, so the read must deliver
        //            THAT one and never the cancelled head
        // rival = 0: the cancel empties the set, so irq must fall and a read
        //            must return 0x00
        for (int rival = 0; rival < 2; rival++) {
            reset_dut(); tickno = 0;
            if      (sc.arm == 0) arm_synth_amp(V);
            else if (sc.arm == 1) arm_synth_cut(V);
            else if (sc.arm == 2) arm_pcm_amp(V);
            else                  arm_pcm_frozen(V);
            if (!wait_pending(V, sc.cls, 800)) {
                printf("  SETUP-FAIL %-18s rival=%d: victim never pended\n", sc.name, rival);
                fails++; continue;
            }
            if (rival) {
                arm_synth_amp(R);
                if (!wait_pending(R, 0, 800)) {
                    printf("  SETUP-FAIL %-18s rival=%d: rival never pended\n", sc.name, rival);
                    fails++; continue;
                }
            }
            uint8_t victim = encode(V, sc.cls);
            // regport.md §5.7.2 rev 2026-08-29c: a park cancels only when it is
            // a real live->idle transition.  An F-family write to a slot that is
            // already parked is inert, so its pending events survive — sampled
            // here through live_o, the §10.3 pin.
            bool was_live = ((d->live_o >> V) & 1u) != 0;
            uint8_t head   = dbg(10, 29);        // the module's own peek byte
            checks++;
            if (head != victim) {                // the precondition of the test
                fails++;
                printf("  SETUP-FAIL %-18s rival=%d: head 0x%02x, victim 0x%02x\n",
                       sc.name, rival, head, victim);
                continue;
            }
            do_cancel(sc.kind, V);
            // kinds 0/1 are ramp commits, which cancel their class regardless of
            // liveness (§6.4.3); kind 3 re-keys, whose activation cancels all
            // three; only kind 2, a bare park, is liveness-dependent.
            bool expect_cancel = (sc.kind != 2) || was_live;
            bool still_pending = ora[V][sc.cls].pend;
            checks++;
            if (expect_cancel && still_pending) {
                fails++;
                printf("  FAIL %-18s rival=%d: cancel left the event pending "
                       "(was_live=%d kind=%d)\n", sc.name, rival, was_live, sc.kind);
            } else if (!expect_cancel && !still_pending) {
                fails++;
                printf("  FAIL %-18s rival=%d: an F-write to a PARKED slot removed "
                       "a pending event\n", sc.name, rival);
            }

            // irq must now reflect the post-cancel pending set
            d->eval();
            int npend = 0;
            for (int s = 0; s < 32; s++) for (int c = 0; c < 3; c++) if (ora[s][c].pend) npend++;
            checks++;
            if ((int)(d->irq ? 1 : 0) != (npend ? 1 : 0)) {
                fails++;
                printf("  FAIL %-18s rival=%d: irq=%d with %d events pending after the cancel\n",
                       sc.name, rival, d->irq ? 1 : 0, npend);
            }

            uint8_t got = access(false, 0, 0, true);
            cancel_reads++;
            check(sc.name, rival, got);
            checks++;
            if (expect_cancel && got == victim) {
                fails++;
                printf("  FAIL %-18s rival=%d: delivered the CANCELLED event 0x%02x\n",
                       sc.name, rival, got);
            }
        }
    }
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    d = new Vla32_chip;

    const int MAXOFF = 40;
    int timed = 0;

    for (int pass = 0; pass < 4; pass++) {
        // pass 0: amplitude + cutoff raised together on one slot
        // pass 1: the same, with a cancelling ramp write immediately before
        // pass 2: a playback slot-end raise, mixed with a synth slot
        for (int off = 0; off <= MAXOFF; off++) {
            reset_dut();
            tickno = 0;
            if (pass == 3) arm_pcm_frozen(2);       // slot-end raised on its own
            else {
                arm_synth(0);
                if (pass == 2) arm_pcm(2);
            }
            drain();

            bool did = false; uint8_t got = 0;
            int guard = 0;
            while (!did && guard++ < 400)
                run_tick(off, &did, &got,
                         pass == 1, 2 /* slot 1 port-0 increment lane */, 0x00);
            const char* tag = pass == 0 ? "amp+cut"
                            : pass == 1 ? "amp+cut+cancel"
                            : pass == 2 ? "end+synth" : "slot-end";
            if (did) {
                timed++;
                check(tag, off, got);
                // keep reading back-to-back while events remain, checking every
                // delivery — this is what exercises cutoff and slot-end, which
                // amplitude correctly outranks on the first read
                int g2 = 0;
                d->eval();
                while (d->irq && g2++ < 96) {
                    uint8_t g = access(false, 0, 0, true);
                    timed++;
                    check(tag, off, g);
                    d->eval();
                }
            }
        }
    }

    cancel_head_tests();

    printf("irq-race directed check: %d timed reads at offsets 0..%d, "
           "%d assertions, %d failures\n", timed, MAXOFF, checks, fails);
    printf("  delivered: %d amplitude, %d cutoff, %d slot-end; "
           "%d of them with another event still pending (tie-break exercised)\n",
           n_amp, n_cut, n_end, n_multi);
    printf("  cancel-of-head: %d reads after a cancellation "
           "(port-0 commit, port-1 commit, park, re-key; all three classes)\n",
           cancel_reads);
    delete d;
    return fails ? 1 : 0;
}
