// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// la32_chip_fetch_stub.sv — the second placeholder design: same ports, same
// power-up state, same silence — but it *fetches*.
//
// The plain stub (la32_chip_stub.sv) never asserts wm_req, so a run against it
// proves nothing about the wave-memory handshake and nothing at all about
// WM_LATENCY: at latency 0 and at latency 7 it does exactly the same thing.
// That left the one half of the acceptance bar that a slow store is supposed
// to check (../port-contract.md §12) undemonstrated until the first real
// implementation arrived.
//
// This stub closes that.  It issues a fixed, deterministic demand-fetch
// sequence through wm_* on every sample-tick, honouring the handshake of
// ../port-contract.md §7.2 exactly: one request outstanding, the address
// stable for the whole request, no combinational path from wm_ack or wm_data
// back to wm_req or wm_addr, and the sample-tick stalled until every word has
// been acknowledged.  Because it *waits* rather than assuming a fetch time,
// its recorded address sequence is identical at every latency — which is the
// property the WM_LATENCY=7 run exists to check, now checkable before any
// implementation exists.
//
//   make selftest-fetch     runs selftest-fetch.jsonl against this stub at
//                           WM_LATENCY 0 and WM_LATENCY 7; both must report
//                           the same line and exit 0.
//
// It is NOT a partial implementation.  The four addresses it reads per
// sample-tick are a stand-in shaped like two live playback slots; they are not
// what any real configuration would ask for, and every case in ../vectors/
// fails against it, exactly as against the plain stub.
// =============================================================================

`default_nettype none

module la32_chip (
    // ---- clock and reset ---------------------------------------------------
    input  wire         clk,
    input  wire         rst_n,

    // ---- machine generation ------------------------------------------------
    input  wire         gen2,

    // ---- host register port ------------------------------------------------
    input  wire         r_req,
    input  wire         r_we,
    input  wire  [8:0]  r_addr,
    input  wire  [7:0]  r_wdata,
    output logic [7:0]  r_rdata,
    output logic        r_ack,

    // ---- completion interrupt ----------------------------------------------
    output logic        irq,

    // ---- sample-tick pacing ------------------------------------------------
    input  wire         tick,
    output logic        busy,

    // ---- wave-memory fetch --------------------------------------------------
    output logic        wm_req,
    output logic [18:0] wm_addr,
    input  wire  [15:0] wm_data,
    input  wire         wm_ack,

    // ---- stream outputs ------------------------------------------------------
    output logic               s_valid,
    output logic signed [15:0] dry_l,
    output logic signed [15:0] dry_r,
    output logic signed [15:0] send_l,
    output logic signed [15:0] send_r,
    output logic signed [15:0] rvin_l,
    output logic signed [15:0] rvin_r,
    input  wire  signed [15:0] rvout_l,
    input  wire  signed [15:0] rvout_r,
    output logic signed [15:0] ret_l,
    output logic signed [15:0] ret_r,

    // ---- state read-back (verification only) ---------------------------------
    input  wire  [3:0]  dbg_sel,
    input  wire  [7:0]  dbg_idx,
    output logic [7:0]  dbg_rdata
);

    // -------------------------------------------------------------------------
    // The fetch sequence.  Four words per sample-tick, in the shape §7.3
    // requires of two live playback slots served in ascending slot order: two
    // consecutive words for the low slot, then two for the high one.  Both
    // walk forward one word per sample-tick.
    // -------------------------------------------------------------------------
    localparam int          N_READS = 4;
    localparam logic [18:0] BASE0   = 19'h00100;   // the low slot's wave page
    localparam logic [18:0] BASE1   = 19'h08000;   // the high slot's

    logic [1:0]  rd_idx;      // which of the tick's four reads is outstanding
    logic [18:0] tickno;      // sample-ticks completed since reset
    logic        run;         // a sample-tick is in progress

    // wm_addr is a function of REGISTERED state only: no path from wm_ack or
    // wm_data reaches it, so a server that acknowledges combinationally cannot
    // close a loop through this module.
    wire [18:0] base = rd_idx[1] ? BASE1 : BASE0;
    assign wm_addr = base + tickno + {18'd0, rd_idx[0]};

    assign busy = run;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            run     <= 1'b0;
            rd_idx  <= 2'd0;
            tickno  <= 19'd0;
            wm_req  <= 1'b0;
            s_valid <= 1'b0;
        end else begin
            s_valid <= 1'b0;
            if (!run) begin
                // Accept a sample-tick and issue its first read.
                if (tick) begin
                    run    <= 1'b1;
                    rd_idx <= 2'd0;
                    wm_req <= 1'b1;
                end
            end else if (wm_ack) begin
                // One ack retires one word.  Hold the request until the last.
                if (rd_idx == N_READS[1:0] - 2'd1) begin
                    wm_req  <= 1'b0;
                    run     <= 1'b0;
                    tickno  <= tickno + 19'd1;
                    s_valid <= 1'b1;
                end else begin
                    rd_idx <= rd_idx + 2'd1;
                end
            end
        end
    end

    // Everything else is the plain stub.
    assign irq     = 1'b0;
    assign r_ack   = r_req;
    assign r_rdata = 8'h00;

    assign dry_l  = 16'sd0;
    assign dry_r  = 16'sd0;
    assign send_l = 16'sd0;
    assign send_r = 16'sd0;
    assign rvin_l = 16'sd0;
    assign rvin_r = 16'sd0;
    assign ret_l  = 16'sd0;
    assign ret_r  = 16'sd0;

    // The power-up state image of port-contract.md §2 and §10: everything
    // reads zero except the two pitch bytes of every slot, which read 0xFF.
    always_comb begin
        dbg_rdata = 8'h00;
        if (dbg_sel == 4'd0 && ((dbg_idx[2:0] == 3'd4) || (dbg_idx[2:0] == 3'd5)))
            dbg_rdata = 8'hFF;
    end

    // Unused inputs, named so a lint run does not flag them.
    wire _unused = &{1'b0, gen2, r_we, r_addr, r_wdata, wm_data,
                     rvout_l, rvout_r, dbg_idx[7:3], 1'b0};

endmodule

`default_nettype wire
