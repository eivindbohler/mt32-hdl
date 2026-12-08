// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// la32_chip_stub.sv — a placeholder design with the right ports and the right
// handshakes, synthesising nothing.
//
// It exists so the harness plumbing can be exercised before an implementation
// exists.  It honours every handshake of ../port-contract.md, comes out of
// reset in the power-up state that §2 specifies, and produces silence.  Every
// vector that asks for more than the power-up state therefore FAILS against
// it, which is the point: a run against the stub exercises the harness's
// PASS, FAIL, SKIP and ERROR paths.
//
// Replace it with the implementation under test: make DUT=<file.sv>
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

    // The stub is never busy, never fetches and never interrupts.
    assign busy    = 1'b0;
    assign irq     = 1'b0;
    assign wm_req  = 1'b0;
    assign wm_addr = 19'd0;

    // The register port acknowledges combinationally and reads as 0x00.
    assign r_ack   = r_req;
    assign r_rdata = 8'h00;

    // A sample-tick completes in one clock and presents silence.
    always_ff @(posedge clk) begin
        if (!rst_n) s_valid <= 1'b0;
        else        s_valid <= tick;
    end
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
    // Region 0 is 32 groups of eight bytes; bytes 4 and 5 of each group are
    // the slot's committed pitch lanes.
    always_comb begin
        dbg_rdata = 8'h00;
        if (dbg_sel == 4'd0 && ((dbg_idx[2:0] == 3'd4) || (dbg_idx[2:0] == 3'd5)))
            dbg_rdata = 8'hFF;
    end

    // Unused inputs, named so a lint run does not flag them.
    wire _unused = &{1'b0, gen2, r_we, r_addr, r_wdata, wm_data, wm_ack,
                     rvout_l, rvout_r, dbg_idx[7:3], 1'b0};

endmodule

`default_nettype wire
