// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler

// =============================================================================
// breverb_echo_stub.sv — the second plumbing stub: a pass-through.
//
// It presents the tick's own input pair as the wet pair, one clock later.  It
// is not a reverb and it fails every data compare; what it is for is
// `make selftest-echo`, which replays real corpus vectors with --stim-only.
// Because the observed wet stream IS the stimulus, that run proves end to end
// that the harness
//
//   * paces exactly one tick per 768-clock frame,
//   * delivers the right input pair on the right tick,
//   * reconstructs every stimulus generator bit-exactly from the vector's
//     own "stimulus" object (against each case's recorded stim_sha256), and
//   * captures and digests the wet stream correctly.
//
// The silence stub cannot show any of that, because silence is silence no
// matter what you feed it.
// =============================================================================

`default_nettype none

module breverb (
    input  wire                clk,
    input  wire                rst_n,
    input  wire                cm32l,
    input  wire                tick,
    output logic               busy,
    input  wire  [1:0]         mode,
    input  wire  [2:0]         time_p,
    input  wire  [2:0]         level,
    input  wire                prm_wr,
    input  wire signed [15:0]  in_l,
    input  wire signed [15:0]  in_r,
    output logic signed [15:0] wet_l,
    output logic signed [15:0] wet_r,
    output logic               wet_valid
);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy      <= 1'b0;
            wet_valid <= 1'b0;
            wet_l     <= 16'sd0;
            wet_r     <= 16'sd0;
        end else begin
            wet_valid <= tick;
            busy      <= tick;
            if (tick) begin
                wet_l <= in_l;
                wet_r <= in_r;
            end
        end
    end

    wire _unused = &{1'b0, cm32l, mode, time_p, level, prm_wr, 1'b0};

endmodule

`default_nettype wire
