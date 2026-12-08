// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// breverb_stub.sv — a placeholder design with the right ports and the right
// handshakes, synthesising nothing.
//
// It exists so the harness plumbing can be exercised before an implementation
// exists.  It honours the frame handshake this harness defines (one tick strobe
// per 768-clock frame, one wet_valid per frame, busy low again before the next
// tick, a wet_valid latency well inside the 200-clock budget), comes out of
// reset with both outputs at zero, and produces SILENCE for ever.
//
// Every vector that asks for anything other than silence therefore FAILS
// against it, which is the point: `make selftest` replays only the silent
// cases, so it exercises the harness's handshake, format, latency-budget,
// PASS and FAIL paths without an implementation existing.
//
// Replace it with the design under test:  make run DUT=<file.sv> VECTORS=../vectors
// =============================================================================

`default_nettype none

module breverb (
    // ---- clock and reset ---------------------------------------------------
    input  wire                clk,
    input  wire                rst_n,

    // ---- settings-set select (constant for a whole case) -------------------
    input  wire                cm32l,      // 0 = MT-32 set, 1 = CM-32L set

    // ---- sample-tick pacing ------------------------------------------------
    input  wire                tick,       // one-cycle strobe, once per frame
    output logic               busy,       // high while the tick is in flight

    // ---- parameter port ----------------------------------------------------
    input  wire  [1:0]         mode,
    input  wire  [2:0]         time_p,
    input  wire  [2:0]         level,
    input  wire                prm_wr,     // one-cycle, only between ticks

    // ---- audio -------------------------------------------------------------
    input  wire signed [15:0]  in_l,
    input  wire signed [15:0]  in_r,
    output logic signed [15:0] wet_l,
    output logic signed [15:0] wet_r,
    output logic               wet_valid   // one-cycle strobe, once per frame
);

    // Four clocks of "work", then a wet_valid strobe carrying silence.
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt       <= 3'd0;
            busy      <= 1'b0;
            wet_valid <= 1'b0;
        end else begin
            wet_valid <= 1'b0;
            if (tick) begin
                cnt  <= 3'd4;
                busy <= 1'b1;
            end else if (cnt != 3'd0) begin
                cnt <= cnt - 3'd1;
                if (cnt == 3'd1) begin
                    busy      <= 1'b0;
                    wet_valid <= 1'b1;
                end
            end
        end
    end

    assign wet_l = 16'sd0;
    assign wet_r = 16'sd0;

    // Unused inputs, named so a lint run does not flag them.
    wire _unused = &{1'b0, cm32l, mode, time_p, level, prm_wr, in_l, in_r, 1'b0};

endmodule

`default_nettype wire
