// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// la32_liveo_bind.sv — verification-only checker for port-contract.md §10.3.
//
// Bound into la32_chip and compiled alongside it for corpus runs, so it runs
// over every one of the 402 cases at both latencies.  It asserts, every cycle,
// that `live_o` equals bit for bit the same per-slot liveness the §10.1 status
// byte reports in bit 1 — the value the corpus pins through `state_sha256`.
// That is the §10.3 requirement, and it is what catches the realistic failure
// mode for a packed mirror of an unpacked array: a reversed or offset index.
//
// This file is never part of the DUT; it is added to the Verilator command line
// only for the checking build.
// =============================================================================

`default_nettype none

module la32_liveo_check (
    input wire        clk,
    input wire        rst_n,
    input wire [31:0] live_o_p,
    input wire        live_ref [0:31]
);
    integer errors = 0;
    reg     announced = 1'b0;

    always @(posedge clk) if (rst_n) begin
        reg [31:0] ref_packed;
        integer s;
        ref_packed = 32'd0;
        for (s = 0; s < 32; s = s + 1) ref_packed[s] = live_ref[s];
        if (live_o_p !== ref_packed) begin
            errors = errors + 1;
            $display("LIVE_O MISMATCH: live_o=%08x status-bit1=%08x", live_o_p, ref_packed);
            $fatal(1, "live_o does not mirror the status byte's bit 1 (port-contract.md 10.3)");
        end
        // one line per case that actually reaches a live slot, so a clean run is
        // positive evidence rather than the checker never having been reached
        if (!announced && ref_packed != 32'd0) begin
            announced = 1'b1;
            $display("LIVE_O_EXERCISED %08x", ref_packed);
        end
    end
endmodule

bind la32_chip la32_liveo_check u_liveo_chk (
    .clk(clk), .rst_n(rst_n), .live_o_p(live_o), .live_ref(live)
);

`default_nettype wire
