// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler
//
// Derived from the reverb emulation in Munt's mt32emu library,
// https://github.com/munt/munt, as an implementation of the specification in
// breverb/, which was written from Munt's source code:
//   Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
//   Copyright (C) 2011-2022 Dean Beeler, Jerome Fisher, Sergey V. Mikayev
//
// The two indented lines come from mt32emu/src/BReverbModel.cpp at Munt commit
// 4e5cc40cd1f70ff5fc0a37b76adf44cf23362397. KNOWN-ARTIFACTS.md lists the code
// in this file whose statements follow Munt's statements one for one.
//
// Munt's license is the GNU Lesser General Public License, version 2.1 or
// later. Its section 3 permits distribution under the GNU General Public
// License, version 2 or later. This file uses that permission, and the notice
// below is Munt's notice with the license name altered as section 3 requires.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 2 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.

// =============================================================================
// breverb_chip.sv.  Implementation of the BReverb device as the breverb/
// bundle specifies it: math-elements.md (arithmetic), topology.md
// (dataflow and tick order), settings.md (every number), quirks.md (the
// anomaly ledger), port-contract.md (pins, frame, budget, licences).
// Bit-exact target: breverb/vectors/*.jsonl.
//
// TIMING DISCIPLINE (port-contract.md, "read before §1").  One memory access
// per cycle, at most two chained wide carry operations per cycle, no
// whole-array combinational scan anywhere, and no path whose depth depends on
// a mode, a length or a tap position.  A tick costs ~45 clocks of the 200-clock
// budget in modes 0-2 and ~14 in mode 3.
//
// RECREATION (port-contract.md §6.3).  Lazy clearing, with the generation tag
// COMPUTED rather than stored.  Every ring advances exactly one cell per tick
// and writes exactly that cell (math-elements.md §3.2.3), so after `age` ticks
// since a recreation the cells written in this generation are exactly
// {1..min(age,N-1)} plus {0} once age reaches N.  A read outside that set
// returns zero.  That is the §6.3.1 semantics — "a read whose tag does not
// match the current generation returns zero" — with the tag derived from the
// ring geometry instead of held beside the data, so it cannot alias (§6.3.2)
// and costs no storage.  The pool is never physically cleared.
// =============================================================================

`default_nettype none

module breverb (
    // ---- clock and reset ---------------------------------------------------
    input  wire                clk,
    input  wire                rst_n,

    // ---- settings-set select -----------------------------------------------
    input  wire                cm32l,

    // ---- sample-tick pacing --------------------------------------------------
    input  wire                tick,
    output logic               busy,

    // ---- parameter port --------------------------------------------------------
    input  wire  [1:0]         mode,
    input  wire  [2:0]         time_p,
    input  wire  [2:0]         level,
    input  wire                prm_wr,

    // ---- audio ------------------------------------------------------------------
    input  wire signed [15:0]  in_l,
    input  wire signed [15:0]  in_r,
    output logic signed [15:0] wet_l,
    output logic signed [15:0] wet_r,
    output logic               wet_valid
);

    // =========================================================================
    // scalar primitives (math-elements.md §4)
    // =========================================================================

    // §4.1 the scaled multiply: the exact product, an arithmetic shift, s16.
    // §4.1.3 proves it never wraps, so 24 bits of product suffice.
    function automatic logic signed [15:0] smul(input logic signed [15:0] s,
                                                input logic [7:0] m);
        logic signed [23:0] p;
        p = $signed(s) * $signed({1'b0, m});
        return p[23:8];
    endfunction

    // §4.2 the two fixed attenuations, both arithmetic (floor) shifts
    function automatic logic signed [15:0] halve(input logic signed [15:0] s);
        return s >>> 1;
    endfunction
    function automatic logic signed [15:0] quarter(input logic signed [15:0] s);
        return s >>> 2;
    endfunction

    // §4.3.1 the device's one saturating operation
    function automatic logic signed [15:0] clip16(input logic signed [20:0] v);
        if (v >  21'sd32767) return  16'sh7FFF;
        if (v < -21'sd32768) return  16'sh8000;
        return v[15:0];
    endfunction

    // =========================================================================
    // the settings tables (settings.md).  Lengths are ALLOCATED (§2.1): the
    // delay constants are already summed in and must not be added again.  Tap
    // positions are NOMINAL (§2.4): the constants are added at the use site.
    // =========================================================================

    localparam int unsigned N_TD = 16003;      // §6.1.1, both sets
    localparam logic [7:0]  F_TD = 8'h68;      // §6.2.1, both sets

    // mode-3 tap positions, §6.3.1 — identical in both sets.  TAPR = 2*TAPL
    // exactly at every entry (§6.3.2): stored outright rather than doubled, so
    // nothing can read as a clamp.
    function automatic logic [13:0] tapl(input logic [2:0] t);
        case (t)
            3'd0: return 14'd400;   3'd1: return 14'd624;
            3'd2: return 14'd960;   3'd3: return 14'd1488;
            3'd4: return 14'd2256;  3'd5: return 14'd3472;
            3'd6: return 14'd5280;  default: return 14'd8000;
        endcase
    endfunction
    function automatic logic [13:0] tapr(input logic [2:0] t);
        case (t)
            3'd0: return 14'd800;   3'd1: return 14'd1248;
            3'd2: return 14'd1920;  3'd3: return 14'd2976;
            3'd4: return 14'd4512;  3'd5: return 14'd6944;
            3'd6: return 14'd10560; default: return 14'd16000;
        endcase
    endfunction

    // §5.2 / §5.3 comb feedback factors, FB(i, time).  Row 0 (the entrance's)
    // is dead (§5.1.2, Q7/Q8) and is not provided at all: `i` here is 1..3.
    function automatic logic [7:0] fb(input logic c, input logic [1:0] md,
                                      input logic [1:0] i, input logic [2:0] t);
        // the "comb 1 is different at time 3,4,5" row (MT-32 all modes,
        // CM-32L mode 1) versus the common row
        logic special1;
        special1 = (i == 2'd1) && (!c || (md == 2'd1));
        if (c && (md == 2'd2)) begin           // CM-32L mode 2: its own row, §5.3.3
            case (t)
                3'd0: return 8'h30; 3'd1: return 8'h58; 3'd2: return 8'h78;
                3'd3: return 8'h88; 3'd4: return 8'hA0; 3'd5: return 8'hB8;
                3'd6: return 8'hC0; default: return 8'hD0;
            endcase
        end else if (special1) begin
            case (t)
                3'd0: return 8'h28; 3'd1: return 8'h48; 3'd2: return 8'h60;
                3'd3: return 8'h70; 3'd4: return 8'h78; 3'd5: return 8'h80;
                3'd6: return 8'h90; default: return 8'h98;
            endcase
        end else begin
            case (t)
                3'd0: return 8'h28; 3'd1: return 8'h48; 3'd2: return 8'h60;
                3'd3: return 8'h78; 3'd4: return 8'h80; 3'd5: return 8'h88;
                3'd6: return 8'h90; default: return 8'h98;
            endcase
        end
    endfunction

    // §6.4 mode-3 feedback, selected by the two-way threshold of topology §5.3.2
    function automatic logic [7:0] tapfb(input logic [2:0] t, input logic [2:0] v);
        // sel = 0 if level < 3 OR time < 6 ; 1 otherwise
        return ((v < 3'd3) || (t < 3'd6)) ? 8'h68 : 8'h60;
    endfunction

    // §7 the dry-amp tables.  Mode 3's is sixteen entries: a base half and a
    // quirk half (§7.4.1, §7.5.1).  The two CM-32L halves are element-wise
    // equal, so the quirk is a no-op there — but the shape and the condition
    // are identical in both personas (§7.5.3, Q13).
    function automatic logic [7:0] dry(input logic c, input logic [1:0] md,
                                       input logic [3:0] idx);
        if (md == 2'd3) begin
            if (c) begin                        // CM-32L, §7.5.1
                case (idx)
                    4'd0, 4'd8: return 8'h20;
                    default:    return 8'h50;
                endcase
            end else begin                      // MT-32, §7.4.1 — the quirk is live
                case (idx)
                    4'd0:  return 8'h10; 4'd1:  return 8'h10; 4'd2:  return 8'h20;
                    4'd3:  return 8'h20; 4'd4:  return 8'h20; 4'd5:  return 8'h20;
                    4'd6:  return 8'h20; 4'd7:  return 8'h20;
                    4'd8:  return 8'h10; 4'd9:  return 8'h20; 4'd10: return 8'h20;
                    4'd11: return 8'h10; 4'd12: return 8'h20; 4'd13: return 8'h10;
                    4'd14: return 8'h20; default: return 8'h10;
                endcase
            end
        end else if (!c) begin
            return 8'h80;                       // MT-32 modes 0-2: constant, §7.2.1
        end else begin
            case (md)                           // CM-32L modes 0-2, §7.3.1
                2'd0: case (idx[2:0])
                          3'd0,3'd1,3'd2,3'd3: return 8'hA0;
                          3'd7:                return 8'hD0;
                          default:             return 8'hB0;
                      endcase
                2'd1: case (idx[2:0])
                          3'd0,3'd1: return 8'hA0;
                          3'd7:      return 8'hE0;
                          default:   return 8'hB0;
                      endcase
                default: case (idx[2:0])
                          3'd0,3'd1: return 8'hA0;
                          3'd6:      return 8'hC0;
                          3'd7:      return 8'hE0;
                          default:   return 8'hB0;
                      endcase
            endcase
        end
    endfunction

    // §8 the wet-level tables.  Never displaced (§8.1).
    function automatic logic [7:0] wet(input logic c, input logic [1:0] md,
                                       input logic [2:0] v);
        if (md == 2'd3) begin
            case (v)                            // §8.2 / §8.3: differ at level 0 only
                3'd0: return c ? 8'h18 : 8'h08;
                3'd1: return 8'h18; 3'd2: return 8'h28; 3'd3: return 8'h40;
                3'd4: return 8'h60; 3'd5: return 8'h80; 3'd6: return 8'hA8;
                default: return 8'hF8;
            endcase
        end else if (c) begin
            case (v)                            // CM-32L modes 0-2 — 6 and 7 both 0xF0
                3'd0: return 8'h10; 3'd1: return 8'h30; 3'd2: return 8'h50;
                3'd3: return 8'h70; 3'd4: return 8'h90; 3'd5: return 8'hC0;
                default: return 8'hF0;
            endcase
        end else begin
            case (v)                            // MT-32 modes 0-2
                3'd0: return 8'h10; 3'd1: return 8'h20; 3'd2: return 8'h30;
                3'd3: return 8'h40; 3'd4: return 8'h50; 3'd5: return 8'h70;
                3'd6: return 8'hA0; default: return 8'hE0;
            endcase
        end
    endfunction

    // =========================================================================
    // coefficient state, latched by a parameter application
    // =========================================================================
    localparam int NR = 7;                       // ring slots: AP0 AP1 AP2 ENT C1 C2 C3
    localparam int R_ENT = 3, R_C1 = 4;   // ring slots: AP0..AP2 = 0..2

    logic [1:0]  c_mode;
    logic        c_started;                      // a parameter application has happened
    logic [13:0] rN   [0:NR-1];
    logic [13:0] rBase[0:NR-1];
    logic [7:0]  c_Fent, c_Aent;
    logic [7:0]  c_Fc  [0:2];
    logic [7:0]  c_Gc  [0:2];
    logic [13:0] c_PL  [0:2];
    logic [13:0] c_PR  [0:2];
    logic [7:0]  c_Adry, c_Awet;
    logic [13:0] c_TL, c_TR;
    logic [7:0]  c_Gtd;

    // ring indexes, and the age that drives the lazy-clear gate
    logic [13:0] pidx [0:NR-1];
    logic [14:0] age;

    // =========================================================================
    // the delay pool: one 16K x 16 single-port memory (port-contract §5.1.1)
    // =========================================================================
    // The address, write-enable and write data are driven COMBINATIONALLY from
    // the current state, so this is the ordinary synchronous-read BRAM shape:
    // an address presented in cycle k, its data registered and usable in k+1.
    logic signed [15:0] mem [0:16383];
    logic [13:0]        mem_addr;
    logic signed [15:0] mem_wdata;
    logic               mem_we;
    logic signed [15:0] mem_q;

    always_ff @(posedge clk) begin
        if (mem_we) mem[mem_addr] <= mem_wdata;
        mem_q <= mem[mem_addr];
    end

    // the lazy-clear gate: computed with each address, registered beside its
    // data, and applied when that data is consumed
    logic        nxt_fresh, rd_fresh;
    logic signed [15:0] rd_val;
    always_comb rd_val = rd_fresh ? mem_q : 16'sd0;

    // freshness of cell `j` of a ring of length `n`, given `age` ticks since
    // the last recreation (see the header note)
    function automatic logic fresh_of(input logic [13:0] j, input logic [13:0] n);
        if (j == 14'd0) return (age >= {1'b0, n});
        else            return ({1'b0, j} <= age);
    endfunction

    // =========================================================================
    // address arithmetic (math-elements.md §3)
    // =========================================================================
    // the advance: p' = (p+1) mod N
    function automatic logic [13:0] nextp(input logic [13:0] p, input logic [13:0] n);
        return (p + 14'd1 == n) ? 14'd0 : (p + 14'd1);
    endfunction

    // §3.3.1 tap(i) = B[(N + q - i) mod N], one subtract and one conditional add
    function automatic logic [13:0] tapcell(input logic [13:0] q, input logic [13:0] n,
                                            input logic [14:0] i);
        logic [15:0] s;
        s = {2'b0, q} + {1'b0, n} - {1'b0, i};
        return (s >= {2'b0, n}) ? 14'(s - {2'b0, n}) : s[13:0];
    endfunction

    // =========================================================================
    // parameter application (topology.md §5, port-contract §7)
    // =========================================================================
    logic        kill;
    logic [3:0]  dry_idx;
    logic        displaced;
    always_comb begin
        kill      = (time_p == 3'd0) && (level == 3'd0);          // §5.5.1
        // §5.6.1: mode 3 only, outside the kill, index displaced by 8
        displaced = (mode == 2'd3) && !kill &&
                    ((time_p == 3'd0) || ((time_p == 3'd1) && (level == 3'd1)));
        dry_idx   = {displaced, level};
    end

    integer k;
    task automatic apply_params;
        begin
            // the tail of the application: coefficients first, amplitudes last,
            // so the kill re-aims a tail in flight (port-contract.md §7.4.3, Q12)
            c_Fent <= 8'h00; c_Aent <= 8'h00;
            for (k = 0; k < 3; k = k + 1) begin
                c_Fc[k] <= 8'h00;
                c_Gc[k] <= fb(cm32l, mode, 2'(k + 1), time_p);
                c_PL[k] <= 14'd0; c_PR[k] <= 14'd0;
            end
            c_TL   <= tapl(time_p);
            c_TR   <= tapr(time_p);
            c_Gtd  <= tapfb(time_p, level);
            c_Adry <= kill ? 8'h00 : dry(cm32l, mode, dry_idx);
            c_Awet <= kill ? 8'h00 : wet(cm32l, mode, level);

            if (mode == 2'd3) begin
                rN[0] <= 14'(N_TD); rBase[0] <= 14'd0;
                for (k = 1; k < NR; k = k + 1) begin
                    rN[k] <= 14'd1; rBase[k] <= 14'd0;
                end
            end else begin
                // lengths and bases, settings.md §3 with the running-sum bases
                case ({cm32l, mode})
                    3'b0_00: begin
                        rN[0]<=14'd994;  rN[1]<=14'd729;  rN[2]<=14'd78;
                        rN[3]<=14'd576;  rN[4]<=14'd2040; rN[5]<=14'd2752; rN[6]<=14'd3629;
                        rBase[0]<=14'd0;    rBase[1]<=14'd994;  rBase[2]<=14'd1723;
                        rBase[3]<=14'd1801; rBase[4]<=14'd2377; rBase[5]<=14'd4417;
                        rBase[6]<=14'd7169;
                    end
                    3'b0_01, 3'b1_01: begin
                        rN[0]<=14'd1324; rN[1]<=14'd809;  rN[2]<=14'd176;
                        rN[3]<=14'd962;  rN[4]<=14'd2619; rN[5]<=14'd3545; rN[6]<=14'd4519;
                        rBase[0]<=14'd0;    rBase[1]<=14'd1324; rBase[2]<=14'd2133;
                        rBase[3]<=14'd2309; rBase[4]<=14'd3271; rBase[5]<=14'd5890;
                        rBase[6]<=14'd9435;
                    end
                    3'b0_10, 3'b1_10: begin
                        rN[0]<=14'd969;  rN[1]<=14'd644;  rN[2]<=14'd157;
                        rN[3]<=14'd117;  rN[4]<=14'd2259; rN[5]<=14'd2839; rN[6]<=14'd3539;
                        rBase[0]<=14'd0;    rBase[1]<=14'd969;  rBase[2]<=14'd1613;
                        rBase[3]<=14'd1770; rBase[4]<=14'd1887; rBase[5]<=14'd4146;
                        rBase[6]<=14'd6985;
                    end
                    default: begin                       // 3'b1_00, CM-32L mode 0
                        rN[0]<=14'd994;  rN[1]<=14'd729;  rN[2]<=14'd78;
                        rN[3]<=14'd706;  rN[4]<=14'd2349; rN[5]<=14'd2839; rN[6]<=14'd3632;
                        rBase[0]<=14'd0;    rBase[1]<=14'd994;  rBase[2]<=14'd1723;
                        rBase[3]<=14'd1801; rBase[4]<=14'd2507; rBase[5]<=14'd4856;
                        rBase[6]<=14'd7695;
                    end
                endcase
                // filter factors, entrance amp and the six tap positions, §4
                case ({cm32l, mode})
                    3'b0_00: begin
                        c_Fent <= 8'hB0; c_Aent <= 8'h80;
                        c_Fc[0] <= 8'h60; c_Fc[1] <= 8'h60; c_Fc[2] <= 8'h60;
                        c_PL[0]<=14'd2040; c_PL[1]<=14'd687;  c_PL[2]<=14'd1814;
                        c_PR[0]<=14'd1019; c_PR[1]<=14'd2072; c_PR[2]<=14'd1;
                    end
                    3'b0_01: begin
                        c_Fent <= 8'h90; c_Aent <= 8'h80;
                        c_Fc[0] <= 8'h60; c_Fc[1] <= 8'h60; c_Fc[2] <= 8'h60;
                        c_PL[0]<=14'd2618; c_PL[1]<=14'd1760; c_PL[2]<=14'd4518;
                        c_PR[0]<=14'd1300; c_PR[1]<=14'd3532; c_PR[2]<=14'd2274;
                    end
                    3'b0_10: begin
                        c_Fent <= 8'h00; c_Aent <= 8'h80;
                        c_Fc[0] <= 8'h60; c_Fc[1] <= 8'h60; c_Fc[2] <= 8'h60;
                        c_PL[0]<=14'd2259; c_PL[1]<=14'd718;  c_PL[2]<=14'd1769;
                        c_PR[0]<=14'd1136; c_PR[1]<=14'd2128; c_PR[2]<=14'd1;
                    end
                    3'b1_00: begin
                        c_Fent <= 8'hA0; c_Aent <= 8'h60;
                        c_Fc[0] <= 8'h60; c_Fc[1] <= 8'h60; c_Fc[2] <= 8'h60;
                        c_PL[0]<=14'd2349; c_PL[1]<=14'd141;  c_PL[2]<=14'd1960;
                        c_PR[0]<=14'd1174; c_PR[1]<=14'd1570; c_PR[2]<=14'd145;
                    end
                    3'b1_01: begin
                        c_Fent <= 8'h80; c_Aent <= 8'h60;
                        c_Fc[0] <= 8'h60; c_Fc[1] <= 8'h60; c_Fc[2] <= 8'h60;
                        c_PL[0]<=14'd2618; c_PL[1]<=14'd1760; c_PL[2]<=14'd4518;
                        c_PR[0]<=14'd1300; c_PR[1]<=14'd3532; c_PR[2]<=14'd2274;
                    end
                    default: begin                       // 3'b1_10, CM-32L mode 2
                        c_Fent <= 8'h00; c_Aent <= 8'h80;
                        c_Fc[0] <= 8'h20; c_Fc[1] <= 8'h20; c_Fc[2] <= 8'h20;
                        c_PL[0]<=14'd2259; c_PL[1]<=14'd718;  c_PL[2]<=14'd1769;
                        c_PR[0]<=14'd1136; c_PR[1]<=14'd2128; c_PR[2]<=14'd1;
                    end
                endcase
            end
        end
    endtask

    // =========================================================================
    // the tick sequencer
    // =========================================================================
    typedef enum logic [5:0] {
        S_IDLE,
        S_D0,  S_D1,
        S_E0,  S_E1,  S_E2,  S_E3,  S_E4,
        S_A0,  S_A1,  S_A2,
        S_L1A, S_L1B,
        S_C0,  S_C1,  S_C2,  S_C3,
        S_TPA, S_TPB,
        S_M0,  S_M1,  S_M2,
        S_30,  S_31,  S_32,  S_33,  S_34,  S_35,  S_36
    } st_e;
    st_e st;

    logic [1:0] ap_i, cb_i;
    logic [2:0] tp_i;

    logic signed [15:0] x_l, x_r;      // this tick's input pair
    logic signed [15:0] d_sig;         // the mono dry signal d
    logic signed [15:0] u_ap;          // the allpass chain's running value
    logic signed [15:0] ent_l, ent_t, ent_w, l0;
    logic signed [15:0] ap_v, ap_st;
    logic signed [15:0] cb_l, cb_f;
    logic signed [15:0] t_oL1, t_oL2, t_oL3, t_oR1, t_oR2, t_oR3;
    logic signed [20:0] mixA_l, mixA_r;
    logic signed [15:0] mixC_l, mixC_r;   // the mix after its single clip

    // one term of the output mix: a + (a >>> 1), the 3/2 weight of §4.3.2
    function automatic logic signed [20:0] onehalf(input logic signed [15:0] a);
        return {{5{a[15]}}, a} + {{5{a[15]}}, halve(a)};
    endfunction
    function automatic logic signed [20:0] sx(input logic signed [15:0] a);
        return {{5{a[15]}}, a};
    endfunction

    // the ring slot each stage is working on
    logic [2:0] r_ap, r_cb;
    always_comb begin
        r_ap = {1'b0, ap_i};                   // AP0..AP2 are slots 0..2
        r_cb = 3'(R_C1) + {1'b0, cb_i};        // C1..C3 are slots 4..6
    end

    // the tap the §3.6 group is reading this pass
    logic [2:0]  tp_ring;
    logic [14:0] tp_off;
    always_comb begin
        case (tp_i)
            3'd0: begin tp_ring = 3'd5; tp_off = {1'b0, c_PL[1]}; end   // oL2 = C2.tap(P_L[1])
            3'd1: begin tp_ring = 3'd6; tp_off = {1'b0, c_PL[2]}; end   // oL3 = C3.tap(P_L[2])
            3'd2: begin tp_ring = 3'd4; tp_off = {1'b0, c_PR[0]}; end   // oR1 = C1.tap(P_R[0])
            3'd3: begin tp_ring = 3'd5; tp_off = {1'b0, c_PR[1]}; end   // oR2 = C2.tap(P_R[1])
            default: begin tp_ring = 3'd6; tp_off = {1'b0, c_PR[2]}; end// oR3 = C3.tap(P_R[2])
        endcase
    end

    // ---- memory address / write decode, per state -------------------------
    always_comb begin
        logic [13:0] pn_c, ca_c;
        mem_addr  = 14'd0;
        mem_we    = 1'b0;
        mem_wdata = 16'sd0;
        nxt_fresh = 1'b0;
        pn_c      = 14'd0;
        ca_c      = 14'd0;
        case (st)
            // entrance: B[p], then B[p'] (the fused link read), then the store
            S_E0: begin
                mem_addr  = rBase[R_ENT] + pidx[R_ENT];
                nxt_fresh = fresh_of(pidx[R_ENT], rN[R_ENT]);
            end
            S_E1: begin
                pn_c      = nextp(pidx[R_ENT], rN[R_ENT]);
                mem_addr  = rBase[R_ENT] + pn_c;
                nxt_fresh = fresh_of(pn_c, rN[R_ENT]);
            end
            S_E4: begin
                pn_c      = nextp(pidx[R_ENT], rN[R_ENT]);
                mem_addr  = rBase[R_ENT] + pn_c;
                mem_wdata = smul(ent_w, c_Aent);
                mem_we    = 1'b1;
            end
            // allpass: read B[p'], then store input − feedback/2 into it
            S_A0: begin
                pn_c      = nextp(pidx[r_ap], rN[r_ap]);
                mem_addr  = rBase[r_ap] + pn_c;
                nxt_fresh = fresh_of(pn_c, rN[r_ap]);
            end
            S_A1: begin
                pn_c      = nextp(pidx[r_ap], rN[r_ap]);
                mem_addr  = rBase[r_ap] + pn_c;
                mem_wdata = u_ap - halve(rd_val);
                mem_we    = 1'b1;
            end
            // oL1, read BEFORE comb 1's step (topology §3.6.2, Q1)
            S_L1A: begin
                ca_c      = tapcell(pidx[R_C1], rN[R_C1], {1'b0, c_PL[0]} - 15'd1);
                mem_addr  = rBase[R_C1] + ca_c;
                nxt_fresh = fresh_of(ca_c, rN[R_C1]);
            end
            // comb: B[p] before the advance, B[p'] after it, then the store
            S_C0: begin
                mem_addr  = rBase[r_cb] + pidx[r_cb];
                nxt_fresh = fresh_of(pidx[r_cb], rN[r_cb]);
            end
            S_C1: begin
                pn_c      = nextp(pidx[r_cb], rN[r_cb]);
                mem_addr  = rBase[r_cb] + pn_c;
                nxt_fresh = fresh_of(pn_c, rN[r_cb]);
            end
            S_C3: begin
                pn_c      = nextp(pidx[r_cb], rN[r_cb]);
                mem_addr  = rBase[r_cb] + pn_c;
                mem_wdata = smul(cb_l, c_Fc[cb_i]) - cb_f;
                mem_we    = 1'b1;
            end
            // the other five output taps, AFTER the steps
            S_TPA: begin
                ca_c      = tapcell(pidx[tp_ring], rN[tp_ring], tp_off);
                mem_addr  = rBase[tp_ring] + ca_c;
                nxt_fresh = fresh_of(ca_c, rN[tp_ring]);
            end
            // mode 3
            S_30: begin
                mem_addr  = rBase[0] + pidx[0];
                nxt_fresh = fresh_of(pidx[0], rN[0]);
            end
            S_31: begin
                // §5.4.2: the feedback tap is evaluated AFTER the advance
                pn_c      = nextp(pidx[0], rN[0]);
                ca_c      = tapcell(pn_c, rN[0], {1'b0, c_TR} + 15'd1);
                mem_addr  = rBase[0] + ca_c;
                nxt_fresh = fresh_of(ca_c, rN[0]);
            end
            S_33: begin
                mem_addr  = rBase[0] + pidx[0];
                mem_wdata = smul(cb_l, F_TD) - cb_f;
                mem_we    = 1'b1;
            end
            S_34: begin
                ca_c      = tapcell(pidx[0], rN[0], {1'b0, c_TL} + 15'd2);
                mem_addr  = rBase[0] + ca_c;
                nxt_fresh = fresh_of(ca_c, rN[0]);
            end
            S_35: begin
                ca_c      = tapcell(pidx[0], rN[0], {1'b0, c_TR} + 15'd2);
                mem_addr  = rBase[0] + ca_c;
                nxt_fresh = fresh_of(ca_c, rN[0]);
            end
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        int j;
        if (!rst_n) begin
            st <= S_IDLE; busy <= 1'b0; wet_valid <= 1'b0;
            wet_l <= 16'sd0; wet_r <= 16'sd0;
            rd_fresh <= 1'b0;
            // reset is a recreation (port-contract §2.2.2): age 0 makes every
            // cell read as zero, and every index goes to its initial value
            age <= 15'd0;
            for (j = 0; j < NR; j = j + 1) pidx[j] <= 14'd0;
            c_mode <= 2'd0; c_started <= 1'b0;
            ap_i <= 2'd0; cb_i <= 2'd0; tp_i <= 3'd0;
        end else begin
            wet_valid <= 1'b0;
            rd_fresh  <= nxt_fresh;

            // ---- parameter application (port-contract §7, topology.md §5) ---
            // §4.4.3 closes the phase question.  Because the deployment never
            // lands a write inside a tick, applying it on the strobe and
            // applying it at the next tick boundary are the same thing.
            if (prm_wr) begin
                if (!c_started || (mode != c_mode)) begin
                    // a mode change is a recreation (topology.md §6.1, Q20):
                    // every cell reads as zero from here, every index is 0
                    age <= 15'd0;
                    for (j = 0; j < NR; j = j + 1) pidx[j] <= 14'd0;
                end
                c_mode    <= mode;
                c_started <= 1'b1;
                apply_params();
            end

            case (st)
                S_IDLE: if (tick) begin
                    busy <= 1'b1;
                    x_l  <= in_l;
                    x_r  <= in_r;
                    st   <= S_D0;
                end

                // ---- input conditioning (topology.md §3.2 / §4.1) ----------
                // each input is shifted BEFORE the addition; mode 3 halves
                // where the others quarter (a genuine 6 dB difference, Q14)
                S_D0: begin
                    d_sig <= (c_mode == 2'd3) ? (halve(x_l)   + halve(x_r))
                                              : (quarter(x_l) + quarter(x_r));
                    st    <= S_D1;
                end
                S_D1: begin
                    d_sig <= smul(d_sig, c_Adry);
                    st    <= (c_mode == 2'd3) ? S_30 : S_E0;
                end

                // ---- the entrance element (math-elements §5.3, topology §3.3)
                S_E0: st <= S_E1;
                S_E1: begin
                    ent_l <= rd_val;              // B[p], the outgoing cell
                    st    <= S_E2;
                end
                S_E2: begin
                    l0    <= rd_val;              // ℓ₀, the ring's oldest sample
                    ent_t <= smul(ent_l, c_Fent);
                    st    <= S_E3;
                end
                S_E3: begin                       // w = ⟨smul(l,F) + u⟩₁₆
                    ent_w <= ent_t + d_sig;
                    st    <= S_E4;
                end
                S_E4: begin                       // store, scaled by the output amp
                    pidx[R_ENT] <= nextp(pidx[R_ENT], rN[R_ENT]);
                    u_ap <= l0;                   // ℓ₀ drives the allpass chain
                    ap_i <= 2'd0;
                    st   <= S_A0;
                end

                // ---- the three series allpasses (math-elements §5.1) --------
                S_A0: st <= S_A1;
                S_A1: begin                       // store: input − feedback/2
                    ap_v  <= rd_val;
                    ap_st <= u_ap - halve(rd_val);
                    pidx[r_ap] <= nextp(pidx[r_ap], rN[r_ap]);
                    st <= S_A2;
                end
                S_A2: begin
                    // §5.1.2: the feedforward is taken from the freshly stored
                    // cell AFTER its reduction to s16 — not from a wide value
                    u_ap <= ap_v + halve(ap_st);
                    if (ap_i == 2'd2) st <= S_L1A;
                    else begin ap_i <= ap_i + 2'd1; st <= S_A0; end
                end

                // ---- oL1, read BEFORE comb 1's step ------------------------
                S_L1A: st <= S_L1B;
                S_L1B: begin
                    t_oL1 <= rd_val;
                    cb_i  <= 2'd0;
                    st    <= S_C0;
                end

                // ---- the three parallel combs (math-elements §5.2) ----------
                S_C0: st <= S_C1;
                S_C1: begin
                    cb_l <= rd_val;               // the newest stored sample
                    st   <= S_C2;
                end
                S_C2: begin                       // f = ⟨u + smul(v,G)⟩₁₆
                    cb_f <= u_ap + smul(rd_val, c_Gc[cb_i]);
                    st   <= S_C3;
                end
                S_C3: begin                       // store, INVERTED (§5.2.2, Q2)
                    pidx[r_cb] <= nextp(pidx[r_cb], rN[r_cb]);
                    if (cb_i == 2'd2) begin tp_i <= 3'd0; st <= S_TPA; end
                    else begin cb_i <= cb_i + 2'd1; st <= S_C0; end
                end

                // ---- the other five output taps ----------------------------
                S_TPA: st <= S_TPB;
                S_TPB: begin
                    case (tp_i)
                        3'd0: t_oL2 <= rd_val;
                        3'd1: t_oL3 <= rd_val;
                        3'd2: t_oR1 <= rd_val;
                        3'd3: t_oR2 <= rd_val;
                        default: t_oR3 <= rd_val;
                    endcase
                    if (tp_i == 3'd4) st <= S_M0;
                    else begin tp_i <= tp_i + 3'd1; st <= S_TPA; end
                end

                // ---- the output mix (§3.7, math-elements §4.3) --------------
                // evaluated wide and clipped exactly once, split over two
                // cycles so no cycle chains more than two wide adds
                S_M0: begin
                    mixA_l <= onehalf(t_oL1) + onehalf(t_oL2);
                    mixA_r <= onehalf(t_oR1) + onehalf(t_oR2);
                    st <= S_M1;
                end
                S_M1: begin                       // the third term, then the
                    mixC_l <= clip16(mixA_l + sx(t_oL3));   // one and only clip
                    mixC_r <= clip16(mixA_r + sx(t_oR3));
                    st <= S_M2;
                end
                S_M2: begin                       // §3.7.4: the wet multiply is
                    wet_l <= smul(mixC_l, c_Awet);          // after the clip
                    wet_r <= smul(mixC_r, c_Awet);
                    wet_valid <= 1'b1;
                    busy <= 1'b0;
                    age  <= (age >= 15'(N_TD)) ? age : (age + 15'd1);
                    st   <= S_IDLE;
                end

                // ---- mode 3: the tap-delay tick (topology §4.6) -------------
                S_30: st <= S_31;
                S_31: begin
                    cb_l    <= rd_val;            // B[p], before the advance
                    pidx[0] <= nextp(pidx[0], rN[0]);
                    st      <= S_32;
                end
                S_32: begin                       // f = ⟨u + smul(z,G)⟩₁₆
                    cb_f <= d_sig + smul(rd_val, c_Gtd);
                    st   <= S_33;
                end
                S_33: st <= S_34;                 // store, INVERTED as §5.2.2
                S_34: st <= S_35;
                S_35: begin
                    t_oL1 <= rd_val;              // oL = tap(T_L + Δ_out)
                    st    <= S_36;
                end
                S_36: begin
                    // §4.5: no mix and no clip in mode 3 — the taps go straight
                    // through the wet amp
                    wet_l <= smul(t_oL1, c_Awet);
                    wet_r <= smul(rd_val, c_Awet);
                    wet_valid <= 1'b1;
                    busy <= 1'b0;
                    age  <= (age >= 15'(N_TD)) ? age : (age + 15'd1);
                    st   <= S_IDLE;
                end

                default: st <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
