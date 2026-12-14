// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler
//
// Derived from the LA32 emulation in Munt's mt32emu library,
// https://github.com/munt/munt, as an implementation of the specification in
// la32/, which was written from Munt's source code:
//   Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
//   Copyright (C) 2011-2026 Dean Beeler, Jerome Fisher, Sergey V. Mikayev
//
// The two indented lines come from mt32emu/src/LA32WaveGenerator.cpp at Munt
// commit 4e5cc40cd1f70ff5fc0a37b76adf44cf23362397. KNOWN-ARTIFACTS.md lists
// the code in this file whose statements follow Munt's statements one for one.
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
// la32_chip.sv.  Implementation of the LA32 synthesis chip as the la32/ bundle
// specifies it: port-contract.md (pins), math-wg.md / math-ramp.md
// (per-slot datapath), engine.md (pairing, mix, streams), regport.md (window),
// quirks.md (anomaly ledger).  Bit-exact target: la32/vectors/*.jsonl.
//
// tools/acceptance.sh assembles rtl/la32_chip.sv from rtl/la32_body.sv and
// tools/tables.svh.  Edit rtl/la32_body.sv, not rtl/la32_chip.sv.
//
// Generated tables ALOG/LSIN/RDEC come from the closed forms of math-wg.md §3
// (generator: tools/gen_tables.py, dumps verified against §3.4's digests).
//
// TIMING DISCIPLINE.  Every register-to-register path is bounded: no single
// cycle scans or selects across a whole-array structure, and no cycle chains
// more than about two wide carry operations.  The two structures that would
// otherwise dominate are handled explicitly:
//
//   * The completion delivery choice — the argmin over all 96 pending events'
//     (raise-stamp, slot, class) keys — is NOT re-derived combinationally.  A
//     serial sweep visits one slot per cycle and commits a registered head.
//     The sample-tick and the register port each wait for it to settle, so a
//     status read and the state read-back never observe a stale choice.
//   * The per-slot datapath is spread across that slot's own service states,
//     one bounded step per cycle, instead of one enormous cone.
//
// A sample-tick therefore takes a few hundred clocks and a register access a
// few dozen.  Nothing observable depends on either: port-contract.md §5 leaves
// the cycles-per-sample-tick free and §4 allows any acknowledge latency.
//
// SLOT STATE IN LUT-RAM.  The wide per-slot arrays (the committed registers and
// their holding bytes, the phases, the segment geometry, the ramp units'
// current/target/increment, the raise stamps, the samples, rao/rds and
// fol_first) are 32-entry RAMs with one write port and asynchronous reads, so
// they map to distributed RAM instead of flip-flops with 32-way read muxes:
//
//   * a write `A[i] <= v` is registered as the write in flight (A_pw, A_pa,
//     A_pd) and lands in the RAM on the next edge; every read is the RAM merged
//     with that write in flight, so each read sees exactly the value a
//     flip-flop array would have held, cycle for cycle;
//   * the tick writes at [cur], the register port at [wslot]; §4 keeps host
//     writes between ticks (a mid-tick status read, §4.3, touches none of these
//     arrays), so the two never write one array in the same clock -- checked in
//     simulation;
//   * the reset's all-slot clear is a 32-clock sweep from the start of a reset
//     (power-up too), during which busy is high and the register port waits:
//     with a reset of 32 clocks or more nothing differs at all.
//
// Each RAM keeps its array's name, so a hierarchical reference from outside (a
// testbench's debug print) still compiles; it reads the RAM, without the write
// in flight.  The narrow state (live, pcm, seg, rq, the ramp flags), `live`
// (read whole by live_o) and the arrays only the state read-back reads stay in
// flip-flops.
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
    output logic [7:0]  dbg_rdata,

    // ---- deployment liveness (§10.3) ----------------------------------------
    output logic [31:0] live_o
);

    // ---- generated constant tables (math-wg.md §3) --------------------------
    // SPDX-License-Identifier: GPL-2.0-or-later
    // Generated by tools/gen_tables.py from the closed forms of math-wg.md §3.
    localparam bit [12:0] ALOG [0:511] = '{
        13'd10, 13'd21, 13'd32, 13'd43, 13'd54, 13'd65, 13'd76, 13'd87,
        13'd98, 13'd109, 13'd120, 13'd131, 13'd142, 13'd153, 13'd164, 13'd175,
        13'd185, 13'd196, 13'd207, 13'd218, 13'd229, 13'd239, 13'd250, 13'd261,
        13'd272, 13'd282, 13'd293, 13'd304, 13'd314, 13'd325, 13'd336, 13'd346,
        13'd357, 13'd368, 13'd378, 13'd389, 13'd399, 13'd410, 13'd420, 13'd431,
        13'd441, 13'd452, 13'd462, 13'd473, 13'd483, 13'd494, 13'd504, 13'd514,
        13'd525, 13'd535, 13'd546, 13'd556, 13'd566, 13'd577, 13'd587, 13'd597,
        13'd607, 13'd618, 13'd628, 13'd638, 13'd648, 13'd659, 13'd669, 13'd679,
        13'd689, 13'd699, 13'd709, 13'd719, 13'd730, 13'd740, 13'd750, 13'd760,
        13'd770, 13'd780, 13'd790, 13'd800, 13'd810, 13'd820, 13'd830, 13'd840,
        13'd850, 13'd860, 13'd870, 13'd880, 13'd889, 13'd899, 13'd909, 13'd919,
        13'd929, 13'd939, 13'd949, 13'd958, 13'd968, 13'd978, 13'd988, 13'd997,
        13'd1007, 13'd1017, 13'd1027, 13'd1036, 13'd1046, 13'd1056, 13'd1065, 13'd1075,
        13'd1085, 13'd1094, 13'd1104, 13'd1113, 13'd1123, 13'd1132, 13'd1142, 13'd1152,
        13'd1161, 13'd1171, 13'd1180, 13'd1190, 13'd1199, 13'd1208, 13'd1218, 13'd1227,
        13'd1237, 13'd1246, 13'd1256, 13'd1265, 13'd1274, 13'd1284, 13'd1293, 13'd1302,
        13'd1312, 13'd1321, 13'd1330, 13'd1340, 13'd1349, 13'd1358, 13'd1367, 13'd1377,
        13'd1386, 13'd1395, 13'd1404, 13'd1413, 13'd1423, 13'd1432, 13'd1441, 13'd1450,
        13'd1459, 13'd1468, 13'd1477, 13'd1486, 13'd1495, 13'd1505, 13'd1514, 13'd1523,
        13'd1532, 13'd1541, 13'd1550, 13'd1559, 13'd1568, 13'd1577, 13'd1585, 13'd1594,
        13'd1603, 13'd1612, 13'd1621, 13'd1630, 13'd1639, 13'd1648, 13'd1657, 13'd1665,
        13'd1674, 13'd1683, 13'd1692, 13'd1701, 13'd1710, 13'd1718, 13'd1727, 13'd1736,
        13'd1745, 13'd1753, 13'd1762, 13'd1771, 13'd1779, 13'd1788, 13'd1797, 13'd1805,
        13'd1814, 13'd1823, 13'd1831, 13'd1840, 13'd1848, 13'd1857, 13'd1866, 13'd1874,
        13'd1883, 13'd1891, 13'd1900, 13'd1908, 13'd1917, 13'd1925, 13'd1934, 13'd1942,
        13'd1951, 13'd1959, 13'd1967, 13'd1976, 13'd1984, 13'd1993, 13'd2001, 13'd2009,
        13'd2018, 13'd2026, 13'd2035, 13'd2043, 13'd2051, 13'd2059, 13'd2068, 13'd2076,
        13'd2084, 13'd2093, 13'd2101, 13'd2109, 13'd2117, 13'd2126, 13'd2134, 13'd2142,
        13'd2150, 13'd2158, 13'd2166, 13'd2175, 13'd2183, 13'd2191, 13'd2199, 13'd2207,
        13'd2215, 13'd2223, 13'd2231, 13'd2239, 13'd2247, 13'd2255, 13'd2264, 13'd2272,
        13'd2280, 13'd2288, 13'd2296, 13'd2304, 13'd2311, 13'd2319, 13'd2327, 13'd2335,
        13'd2343, 13'd2351, 13'd2359, 13'd2367, 13'd2375, 13'd2383, 13'd2391, 13'd2398,
        13'd2406, 13'd2414, 13'd2422, 13'd2430, 13'd2437, 13'd2445, 13'd2453, 13'd2461,
        13'd2469, 13'd2476, 13'd2484, 13'd2492, 13'd2499, 13'd2507, 13'd2515, 13'd2523,
        13'd2530, 13'd2538, 13'd2545, 13'd2553, 13'd2561, 13'd2568, 13'd2576, 13'd2584,
        13'd2591, 13'd2599, 13'd2606, 13'd2614, 13'd2621, 13'd2629, 13'd2636, 13'd2644,
        13'd2651, 13'd2659, 13'd2666, 13'd2674, 13'd2681, 13'd2689, 13'd2696, 13'd2704,
        13'd2711, 13'd2719, 13'd2726, 13'd2733, 13'd2741, 13'd2748, 13'd2755, 13'd2763,
        13'd2770, 13'd2778, 13'd2785, 13'd2792, 13'd2799, 13'd2807, 13'd2814, 13'd2821,
        13'd2829, 13'd2836, 13'd2843, 13'd2850, 13'd2858, 13'd2865, 13'd2872, 13'd2879,
        13'd2886, 13'd2894, 13'd2901, 13'd2908, 13'd2915, 13'd2922, 13'd2929, 13'd2936,
        13'd2943, 13'd2951, 13'd2958, 13'd2965, 13'd2972, 13'd2979, 13'd2986, 13'd2993,
        13'd3000, 13'd3007, 13'd3014, 13'd3021, 13'd3028, 13'd3035, 13'd3042, 13'd3049,
        13'd3056, 13'd3063, 13'd3070, 13'd3077, 13'd3084, 13'd3091, 13'd3097, 13'd3104,
        13'd3111, 13'd3118, 13'd3125, 13'd3132, 13'd3139, 13'd3146, 13'd3152, 13'd3159,
        13'd3166, 13'd3173, 13'd3180, 13'd3186, 13'd3193, 13'd3200, 13'd3207, 13'd3213,
        13'd3220, 13'd3227, 13'd3234, 13'd3240, 13'd3247, 13'd3254, 13'd3260, 13'd3267,
        13'd3274, 13'd3280, 13'd3287, 13'd3294, 13'd3300, 13'd3307, 13'd3313, 13'd3320,
        13'd3327, 13'd3333, 13'd3340, 13'd3346, 13'd3353, 13'd3359, 13'd3366, 13'd3372,
        13'd3379, 13'd3386, 13'd3392, 13'd3399, 13'd3405, 13'd3411, 13'd3418, 13'd3424,
        13'd3431, 13'd3437, 13'd3444, 13'd3450, 13'd3457, 13'd3463, 13'd3469, 13'd3476,
        13'd3482, 13'd3488, 13'd3495, 13'd3501, 13'd3508, 13'd3514, 13'd3520, 13'd3527,
        13'd3533, 13'd3539, 13'd3545, 13'd3552, 13'd3558, 13'd3564, 13'd3571, 13'd3577,
        13'd3583, 13'd3589, 13'd3595, 13'd3602, 13'd3608, 13'd3614, 13'd3620, 13'd3626,
        13'd3633, 13'd3639, 13'd3645, 13'd3651, 13'd3657, 13'd3663, 13'd3670, 13'd3676,
        13'd3682, 13'd3688, 13'd3694, 13'd3700, 13'd3706, 13'd3712, 13'd3718, 13'd3724,
        13'd3730, 13'd3736, 13'd3742, 13'd3748, 13'd3754, 13'd3760, 13'd3766, 13'd3772,
        13'd3778, 13'd3784, 13'd3790, 13'd3796, 13'd3802, 13'd3808, 13'd3814, 13'd3820,
        13'd3826, 13'd3832, 13'd3838, 13'd3844, 13'd3849, 13'd3855, 13'd3861, 13'd3867,
        13'd3873, 13'd3879, 13'd3885, 13'd3890, 13'd3896, 13'd3902, 13'd3908, 13'd3914,
        13'd3919, 13'd3925, 13'd3931, 13'd3937, 13'd3943, 13'd3948, 13'd3954, 13'd3960,
        13'd3965, 13'd3971, 13'd3977, 13'd3983, 13'd3988, 13'd3994, 13'd4000, 13'd4005,
        13'd4011, 13'd4017, 13'd4022, 13'd4028, 13'd4034, 13'd4039, 13'd4045, 13'd4050,
        13'd4056, 13'd4062, 13'd4067, 13'd4073, 13'd4078, 13'd4084, 13'd4089, 13'd4095
    };

    localparam bit [12:0] LSIN [0:511] = '{
        13'd8191, 13'd7950, 13'd7195, 13'd6698, 13'd6327, 13'd6030, 13'd5784, 13'd5572,
        13'd5387, 13'd5223, 13'd5075, 13'd4941, 13'd4818, 13'd4704, 13'd4599, 13'd4500,
        13'd4408, 13'd4321, 13'd4239, 13'd4161, 13'd4088, 13'd4017, 13'd3950, 13'd3886,
        13'd3825, 13'd3766, 13'd3709, 13'd3655, 13'd3602, 13'd3551, 13'd3502, 13'd3454,
        13'd3408, 13'd3364, 13'd3320, 13'd3278, 13'd3238, 13'd3198, 13'd3159, 13'd3121,
        13'd3085, 13'd3049, 13'd3014, 13'd2980, 13'd2946, 13'd2914, 13'd2882, 13'd2851,
        13'd2820, 13'd2790, 13'd2761, 13'd2732, 13'd2704, 13'd2676, 13'd2649, 13'd2623,
        13'd2596, 13'd2571, 13'd2546, 13'd2521, 13'd2496, 13'd2473, 13'd2449, 13'd2426,
        13'd2403, 13'd2381, 13'd2359, 13'd2337, 13'd2315, 13'd2294, 13'd2274, 13'd2253,
        13'd2233, 13'd2213, 13'd2193, 13'd2174, 13'd2155, 13'd2136, 13'd2117, 13'd2099,
        13'd2081, 13'd2063, 13'd2046, 13'd2028, 13'd2011, 13'd1994, 13'd1977, 13'd1961,
        13'd1944, 13'd1928, 13'd1912, 13'd1896, 13'd1881, 13'd1865, 13'd1850, 13'd1835,
        13'd1820, 13'd1805, 13'd1790, 13'd1776, 13'd1762, 13'd1748, 13'd1734, 13'd1720,
        13'd1706, 13'd1692, 13'd1679, 13'd1666, 13'd1652, 13'd1639, 13'd1626, 13'd1614,
        13'd1601, 13'd1588, 13'd1576, 13'd1564, 13'd1552, 13'd1539, 13'd1527, 13'd1516,
        13'd1504, 13'd1492, 13'd1481, 13'd1469, 13'd1458, 13'd1447, 13'd1436, 13'd1425,
        13'd1414, 13'd1403, 13'd1392, 13'd1381, 13'd1371, 13'd1360, 13'd1350, 13'd1340,
        13'd1329, 13'd1319, 13'd1309, 13'd1299, 13'd1289, 13'd1279, 13'd1270, 13'd1260,
        13'd1250, 13'd1241, 13'd1232, 13'd1222, 13'd1213, 13'd1204, 13'd1195, 13'd1185,
        13'd1176, 13'd1167, 13'd1159, 13'd1150, 13'd1141, 13'd1132, 13'd1124, 13'd1115,
        13'd1107, 13'd1098, 13'd1090, 13'd1082, 13'd1073, 13'd1065, 13'd1057, 13'd1049,
        13'd1041, 13'd1033, 13'd1025, 13'd1017, 13'd1010, 13'd1002, 13'd994, 13'd987,
        13'd979, 13'd972, 13'd964, 13'd957, 13'd949, 13'd942, 13'd935, 13'd928,
        13'd920, 13'd913, 13'd906, 13'd899, 13'd892, 13'd885, 13'd879, 13'd872,
        13'd865, 13'd858, 13'd851, 13'd845, 13'd838, 13'd832, 13'd825, 13'd819,
        13'd812, 13'd806, 13'd799, 13'd793, 13'd787, 13'd781, 13'd774, 13'd768,
        13'd762, 13'd756, 13'd750, 13'd744, 13'd738, 13'd732, 13'd726, 13'd721,
        13'd715, 13'd709, 13'd703, 13'd698, 13'd692, 13'd686, 13'd681, 13'd675,
        13'd670, 13'd664, 13'd659, 13'd653, 13'd648, 13'd642, 13'd637, 13'd632,
        13'd627, 13'd621, 13'd616, 13'd611, 13'd606, 13'd601, 13'd596, 13'd591,
        13'd586, 13'd581, 13'd576, 13'd571, 13'd566, 13'd561, 13'd556, 13'd552,
        13'd547, 13'd542, 13'd537, 13'd533, 13'd528, 13'd523, 13'd519, 13'd514,
        13'd510, 13'd505, 13'd501, 13'd496, 13'd492, 13'd487, 13'd483, 13'd479,
        13'd474, 13'd470, 13'd466, 13'd462, 13'd457, 13'd453, 13'd449, 13'd445,
        13'd441, 13'd437, 13'd433, 13'd429, 13'd425, 13'd421, 13'd417, 13'd413,
        13'd409, 13'd405, 13'd401, 13'd397, 13'd394, 13'd390, 13'd386, 13'd382,
        13'd378, 13'd375, 13'd371, 13'd367, 13'd364, 13'd360, 13'd357, 13'd353,
        13'd350, 13'd346, 13'd343, 13'd339, 13'd336, 13'd332, 13'd329, 13'd325,
        13'd322, 13'd319, 13'd315, 13'd312, 13'd309, 13'd306, 13'd302, 13'd299,
        13'd296, 13'd293, 13'd290, 13'd286, 13'd283, 13'd280, 13'd277, 13'd274,
        13'd271, 13'd268, 13'd265, 13'd262, 13'd259, 13'd256, 13'd253, 13'd251,
        13'd248, 13'd245, 13'd242, 13'd239, 13'd236, 13'd234, 13'd231, 13'd228,
        13'd225, 13'd223, 13'd220, 13'd217, 13'd215, 13'd212, 13'd209, 13'd207,
        13'd204, 13'd202, 13'd199, 13'd197, 13'd194, 13'd192, 13'd189, 13'd187,
        13'd184, 13'd182, 13'd180, 13'd177, 13'd175, 13'd173, 13'd170, 13'd168,
        13'd166, 13'd163, 13'd161, 13'd159, 13'd157, 13'd155, 13'd152, 13'd150,
        13'd148, 13'd146, 13'd144, 13'd142, 13'd140, 13'd138, 13'd136, 13'd134,
        13'd132, 13'd130, 13'd128, 13'd126, 13'd124, 13'd122, 13'd120, 13'd118,
        13'd116, 13'd114, 13'd112, 13'd110, 13'd109, 13'd107, 13'd105, 13'd103,
        13'd102, 13'd100, 13'd98, 13'd96, 13'd95, 13'd93, 13'd91, 13'd90,
        13'd88, 13'd87, 13'd85, 13'd83, 13'd82, 13'd80, 13'd79, 13'd77,
        13'd76, 13'd74, 13'd73, 13'd71, 13'd70, 13'd69, 13'd67, 13'd66,
        13'd64, 13'd63, 13'd62, 13'd60, 13'd59, 13'd58, 13'd56, 13'd55,
        13'd54, 13'd53, 13'd51, 13'd50, 13'd49, 13'd48, 13'd47, 13'd46,
        13'd44, 13'd43, 13'd42, 13'd41, 13'd40, 13'd39, 13'd38, 13'd37,
        13'd36, 13'd35, 13'd34, 13'd33, 13'd32, 13'd31, 13'd30, 13'd29,
        13'd28, 13'd27, 13'd26, 13'd26, 13'd25, 13'd24, 13'd23, 13'd22,
        13'd22, 13'd21, 13'd20, 13'd19, 13'd19, 13'd18, 13'd17, 13'd16,
        13'd16, 13'd15, 13'd14, 13'd14, 13'd13, 13'd13, 13'd12, 13'd11,
        13'd11, 13'd10, 13'd10, 13'd9, 13'd9, 13'd8, 13'd8, 13'd7,
        13'd7, 13'd6, 13'd6, 13'd6, 13'd5, 13'd5, 13'd5, 13'd4,
        13'd4, 13'd4, 13'd3, 13'd3, 13'd3, 13'd2, 13'd2, 13'd2,
        13'd2, 13'd1, 13'd1, 13'd1, 13'd1, 13'd1, 13'd1, 13'd1,
        13'd0, 13'd0, 13'd0, 13'd0, 13'd0, 13'd0, 13'd0, 13'd0
    };

    localparam bit [7:0] RDEC [0:7] = '{
        8'd31, 8'd16, 8'd12, 8'd8, 8'd5, 8'd3, 8'd2, 8'd1
    };


    // ---- constants (math-wg.md §4, math-ramp.md §5) --------------------------
    localparam logic [26:0] CMID  = 27'd33554432;   // 128 << 18
    localparam logic [26:0] CDEC  = 27'd37748736;   // 144 << 18
    localparam logic [26:0] CMAX  = 27'd62914560;   // 240 << 18
    localparam logic [26:0] AWK   = 27'd67117056;   // 2^26 + 2^13
    localparam logic [25:0] RCMAX = 26'd66846720;   // 255 << 18
    localparam logic [27:0] QL1   = 28'd262144;     // one quarter-sine segment
    localparam logic [27:0] QL2   = 28'd524288;
    localparam logic [27:0] QL3   = 28'd786432;

    // pan-leg magnitudes, even indices of engine.md §4.1.2 (the only reachable ones)
    localparam logic [13:0] PANMAG2 [0:7] = '{
        14'd0, 14'd1170, 14'd2341, 14'd3511, 14'd4681, 14'd5851, 14'd7022, 14'd8192
    };

    // ---- helper functions ----------------------------------------------------

    // math-wg.md §3.1: interpolated antilog, 4096..8189
    function automatic logic [12:0] falog12(input logic [11:0] f);
        logic [8:0]  i;
        logic [2:0]  k;
        logic [12:0] e1, e2;
        i  = f[11:3];
        k  = ~f[2:0];
        e2 = 13'd8191 - ALOG[i];
        e1 = (i == 9'd0) ? 13'd8191 : (13'd8191 - ALOG[i - 9'd1]);
        return e2 + (13'((e1 - e2) * k) >> 3);
    endfunction

    // math-wg.md §2.4: log word to linear, |v| <= 8189
    function automatic logic signed [15:0] flin(input logic [15:0] m, input logic sgn);
        logic [12:0] v;
        v = falog12(m[11:0]) >> m[15:12];
        return sgn ? -$signed({3'b000, v}) : $signed({3'b000, v});
    endfunction

    // math-wg.md §5: synth phase increment (even, u20)
    function automatic logic [19:0] fdph(input logic [15:0] pitch);
        logic [27:0] t;
        t = 28'(falog12(~pitch[11:0])) << pitch[15:12];
        return t[27:8] & 20'hFFFFE;
    endfunction

    // math-wg.md §10.4: playback step (u19)
    function automatic logic [18:0] fstep(input logic [15:0] pitch);
        logic [27:0] t;
        t = 28'(falog12(~pitch[11:0])) << pitch[15:12];
        return t[27:9];
    endfunction

    // math-ramp.md §3/§4: increment decode
    function automatic logic [18:0] fri(input logic [7:0] inc);
        logic [12:0] base;
        logic [27:0] t;
        logic [18:0] r;
        if (inc == 8'h00) return 19'd0;
        base = 13'd8191 - ALOG[9'd511 - {inc[2:0], 6'b000000}];
        t    = 28'(base) << inc[6:3];
        r    = 19'((t + 28'd64) >> 9);
        if (inc[7]) r = r + 19'd1;
        return r;
    endfunction

    // engine.md §6: output conditioning
    function automatic logic [15:0] fG1(input logic [15:0] w);
        return (w & 16'h8000) | ({w[14:0], 1'b0} & 16'h7FFE);
    endfunction
    function automatic logic [15:0] fG2(input logic [15:0] w);
        return (w & 16'h8000) | ({w[14:0], 1'b0} & 16'h7FFE) | {15'b0, w[14]};
    endfunction

    // engine.md §4.3: asymmetric saturating add rail
    function automatic logic signed [15:0] fsat(input logic signed [17:0] x);
        if (x > 18'sd32767)  return 16'sd32767;
        if (x < -18'sd32768) return -16'sd32768;
        return x[15:0];
    endfunction

    // engine.md §3.4.2: 14-bit two's-complement wrap of a ring operand
    function automatic logic signed [15:0] fw14(input logic signed [15:0] v);
        return {{2{v[13]}}, v[13:0]};
    endfunction

    // =========================================================================
    // architectural state
    // =========================================================================

    // committed registers (regport.md §2, §4, §5)
    logic [7:0]  r_mode  [0:31];
    logic [7:0]  r_conf  [0:31];
    logic [7:0]  r_shape [0:31];
    logic [7:0]  r_aux   [0:31];
    logic [7:0]  r_pitl  [0:31];
    logic [7:0]  r_pith  [0:31];
    // low-lane holding bytes (regport.md §3.3, Q49)
    logic [7:0]  hold0 [0:31];
    logic [7:0]  hold2 [0:31];
    logic [7:0]  hold3 [0:31];
    logic [7:0]  hold4 [0:31];
    // global registers
    logic [7:0]  grp  [0:23];
    logic [7:0]  gctl [0:3];

    // slot state
    logic        live   [0:31];
    logic        pcm    [0:31];    // mode latched at activation
    logic [26:0] pha    [0:31];    // u20 synth / u27 playback
    logic [2:0]  seg    [0:31];
    logic [26:0] segp   [0:31];
    logic [26:0] resp   [0:31];
    logic [1:0]  rq     [0:31];
    logic [6:0]  bf     [0:31];
    logic [15:0] m1     [0:31];    // first output log magnitude
    logic [15:0] m2     [0:31];    // second output log magnitude
    logic        sg1    [0:31];
    logic        sg2    [0:31];
    logic signed [15:0] ps [0:31];
    logic [15:0] rao    [0:31];
    logic [7:0]  rds    [0:31];
    // the wave generator's own sticky mode latches: each updated only while
    // the slot runs a tick in the relevant mode, frozen across a mode-change
    // re-key (pinned by the poly/steal sessions)
    logic        tap_en [0:31];   // status bit 3: second playback tap enabled
    logic        saw_en [0:31];   // status bit 4: sawtooth multiply enabled

    // ramp units (math-ramp.md §2)
    logic [25:0] rc0 [0:31];  logic [25:0] rt0 [0:31];  logic [18:0] ri0 [0:31];
    logic        rdn0 [0:31]; logic [2:0]  rcd0 [0:31]; logic        rif0 [0:31];
    logic [25:0] rc1 [0:31];  logic [25:0] rt1 [0:31];  logic [18:0] ri1 [0:31];
    logic        rdn1 [0:31]; logic [2:0]  rcd1 [0:31]; logic        rif1 [0:31];

    // completion delivery (port-contract.md §6): a pending bit and a raise
    // stamp per slot per class.  The pending bits are packed so that `irq` is
    // a balanced OR-reduce rather than a ninety-six-deep chain.
    logic [31:0] p_amp, p_cut, p_end;
    logic [31:0] st_amp [0:31];  logic [31:0] st_cut [0:31];  logic [31:0] st_end [0:31];

    // engine bookkeeping
    logic [31:0] tick_no;
    logic signed [15:0] acc_dl, acc_dr, acc_sl, acc_sr;
    logic signed [15:0] o_dry_l, o_dry_r, o_snd_l, o_snd_r;
    logic signed [15:0] o_rvi_l, o_rvi_r, o_ret_l, o_ret_r;

    assign dry_l  = o_dry_l;  assign dry_r  = o_dry_r;
    assign send_l = o_snd_l;  assign send_r = o_snd_r;
    assign rvin_l = o_rvi_l;  assign rvin_r = o_rvi_r;
    assign ret_l  = o_ret_l;  assign ret_r  = o_ret_r;

    assign irq = (|p_amp) | (|p_cut) | (|p_end);

    // ---- slot state in LUT-RAM: the write in flight and the merged reads ----
    logic       busy_r;                  // the slot engine is mid-tick
    logic [5:0] ini_n = 6'd0;            // slots cleared since the last reset began
    logic       ini_rst_d = 1'b1;
    wire        ini_on = !ini_n[5];      // the reset's clear is still sweeping
    logic [7:0] r_mode_pd;  logic r_mode_pw;  logic [4:0] r_mode_pa;  logic r_mode_wt, r_mode_wr;
    logic [7:0] r_mode__cur;
    logic [7:0] r_mode__icur;
    logic [7:0] r_mode__mx_s;
    logic [7:0] r_mode__pr_fol;
    logic [7:0] r_mode__pr_lead;
    logic [7:0] r_mode__wslot;
    logic [7:0] r_conf_pd;  logic r_conf_pw;  logic [4:0] r_conf_pa;  logic r_conf_wt, r_conf_wr;
    logic [7:0] r_conf__cur;
    logic [7:0] r_conf__icur;
    logic [7:0] r_conf__wslot;
    logic [7:0] r_shape_pd;  logic r_shape_pw;  logic [4:0] r_shape_pa;  logic r_shape_wt, r_shape_wr;
    logic [7:0] r_shape__cur;
    logic [7:0] r_aux_pd;  logic r_aux_pw;  logic [4:0] r_aux_pa;  logic r_aux_wt, r_aux_wr;
    logic [7:0] r_aux__cur;
    logic [7:0] r_aux__icur;
    logic [7:0] r_pitl_pd;  logic r_pitl_pw;  logic [4:0] r_pitl_pa;  logic r_pitl_wt, r_pitl_wr;
    logic [7:0] r_pitl__cur;
    logic [7:0] r_pith_pd;  logic r_pith_pw;  logic [4:0] r_pith_pa;  logic r_pith_wt, r_pith_wr;
    logic [7:0] r_pith__cur;
    logic [7:0] hold0_pd;  logic hold0_pw;  logic [4:0] hold0_pa;  logic hold0_wt, hold0_wr;
    logic [7:0] hold0__wslot;
    logic [7:0] hold2_pd;  logic hold2_pw;  logic [4:0] hold2_pa;  logic hold2_wt, hold2_wr;
    logic [7:0] hold2__wslot;
    logic [7:0] hold3_pd;  logic hold3_pw;  logic [4:0] hold3_pa;  logic hold3_wt, hold3_wr;
    logic [7:0] hold3__wslot;
    logic [7:0] hold4_pd;  logic hold4_pw;  logic [4:0] hold4_pa;  logic hold4_wt, hold4_wr;
    logic [7:0] hold4__wslot;
    logic [26:0] pha_pd;  logic pha_pw;  logic [4:0] pha_pa;  logic pha_wt, pha_wr;
    logic [26:0] pha__cur;
    logic [26:0] pha__icur;
    logic [26:0] segp_pd;  logic segp_pw;  logic [4:0] segp_pa;  logic segp_wt, segp_wr;
    logic [26:0] segp__cur;
    logic [26:0] resp_pd;  logic resp_pw;  logic [4:0] resp_pa;  logic resp_wt, resp_wr;
    logic [26:0] resp__cur;
    logic [25:0] rc0_pd;  logic rc0_pw;  logic [4:0] rc0_pa;  logic rc0_wt, rc0_wr;
    logic [25:0] rc0__cur;
    logic [25:0] rt0_pd;  logic rt0_pw;  logic [4:0] rt0_pa;  logic rt0_wt, rt0_wr;
    logic [25:0] rt0__cur;
    logic [18:0] ri0_pd;  logic ri0_pw;  logic [4:0] ri0_pa;  logic ri0_wt, ri0_wr;
    logic [18:0] ri0__cur;
    logic [25:0] rc1_pd;  logic rc1_pw;  logic [4:0] rc1_pa;  logic rc1_wt, rc1_wr;
    logic [25:0] rc1__cur;
    logic [25:0] rt1_pd;  logic rt1_pw;  logic [4:0] rt1_pa;  logic rt1_wt, rt1_wr;
    logic [25:0] rt1__cur;
    logic [18:0] ri1_pd;  logic ri1_pw;  logic [4:0] ri1_pa;  logic ri1_wt, ri1_wr;
    logic [18:0] ri1__cur;
    logic [31:0] st_amp_pd;  logic st_amp_pw;  logic [4:0] st_amp_pa;  logic st_amp_wt, st_amp_wr;
    logic [31:0] st_amp__sw_s;
    logic [31:0] st_cut_pd;  logic st_cut_pw;  logic [4:0] st_cut_pa;  logic st_cut_wt, st_cut_wr;
    logic [31:0] st_cut__sw_s;
    logic [31:0] st_end_pd;  logic st_end_pw;  logic [4:0] st_end_pa;  logic st_end_wt, st_end_wr;
    logic [31:0] st_end__sw_s;
    logic signed [15:0] ps_pd;  logic ps_pw;  logic [4:0] ps_pa;  logic ps_wt, ps_wr;
    logic signed [15:0] ps__pr_fol;
    logic signed [15:0] ps__pr_lead;
    logic [15:0] rao_pd;  logic rao_pw;  logic [4:0] rao_pa;  logic rao_wt, rao_wr;
    logic [15:0] rao__cur;
    logic [7:0] rds_pd;  logic rds_pw;  logic [4:0] rds_pa;  logic rds_wt, rds_wr;
    logic [7:0] rds__cur;
    logic signed [15:0] fol_first_pd;  logic fol_first_pw;  logic [4:0] fol_first_pa;  logic fol_first_wt, fol_first_wr;
    logic signed [15:0] fol_first__pr_fol;

    // ---- §10.3 deployment liveness ------------------------------------------
    // live_o[s] mirrors slot s's liveness: the same registered bit the §10.1
    // status byte reports in bit 1 and the §6.3 idle-slot rule gates on — set
    // at activation, cleared by a park and by a playback slot running off its
    // unlooped end.  Observability only: nothing in the module reads it back.
    // It is deliberately OUTSIDE the `ifndef SYNTHESIS` that zeroes the §10
    // read-back, because §10.2's licence does not cover it — the deployment
    // needs this pin live in the implemented design.
    always_comb begin
        for (int s = 0; s < 32; s++) live_o[s] = live[s];
    end

    // =========================================================================
    // Completion delivery: the registered head, and the serial sweep that
    // maintains it.
    //
    // The delivered event is the argmin over every pending (stamp, slot,
    // class), ties broken by ascending slot and then class order amplitude <
    // cutoff < slot-end (port-contract.md §6.1).  That is computed one slot
    // per cycle: each cycle picks the best of one slot's three classes and
    // folds it into a running best, so the widest combinational structure here
    // is two 32-bit compares rather than ninety-six.
    // =========================================================================
    logic        hd_v;             // a delivery choice is available
    logic [4:0]  hd_s;
    logic [1:0]  hd_c;
    logic [31:0] hd_t;             // its raise stamp, so an out-of-order raise
                                   // can be compared against it

    logic       sw_busy, dirty;
    logic [5:0] sw_i;
    logic       bst_v;  logic [4:0] bst_s;  logic [1:0] bst_c;  logic [31:0] bst_t;

    // `hd_ok` is the pin-level guarantee: the head is the true argmin over the
    // pending set as it stands right now.  It can only be false while a sweep
    // provoked by a REMOVAL is in flight, and the register port refuses to
    // acknowledge an access until it is true again — so a read is never
    // answered from a head that a raise, a retire or a cancellation has
    // invalidated.  A RAISE never clears it, because a raise never has to be
    // swept for: see the incremental update at the raise sites below.
    logic       hd_ok;
    assign hd_ok = !dirty && !sw_busy;

    // the candidate for the slot the sweep is visiting this cycle
    logic [4:0]  sw_s;
    logic        cand_v;  logic [1:0] cand_c;  logic [31:0] cand_t;
    logic        nb_v;    logic [4:0] nb_s;    logic [1:0] nb_c;   logic [31:0] nb_t;
    always_comb begin
        logic ac_v;  logic [1:0] ac_c;  logic [31:0] ac_t;
        sw_s = sw_i[4:0];
        // amplitude versus cutoff: lower stamp wins, ties to amplitude
        if (p_amp[sw_s] && (!p_cut[sw_s] || st_amp__sw_s <= st_cut__sw_s)) begin
            ac_v = 1'b1; ac_c = 2'd0; ac_t = st_amp__sw_s;
        end else if (p_cut[sw_s]) begin
            ac_v = 1'b1; ac_c = 2'd1; ac_t = st_cut__sw_s;
        end else begin
            ac_v = 1'b0; ac_c = 2'd0; ac_t = 32'd0;
        end
        // ... then versus slot-end, by the same rule
        if (ac_v && (!p_end[sw_s] || ac_t <= st_end__sw_s)) begin
            cand_v = 1'b1; cand_c = ac_c; cand_t = ac_t;
        end else if (p_end[sw_s]) begin
            cand_v = 1'b1; cand_c = 2'd2; cand_t = st_end__sw_s;
        end else begin
            cand_v = 1'b0; cand_c = 2'd0; cand_t = 32'd0;
        end
        // fold into the running best; strictly-less keeps the lower slot index
        if (cand_v && (!bst_v || cand_t < bst_t)) begin
            nb_v = 1'b1; nb_s = sw_s; nb_c = cand_c; nb_t = cand_t;
        end else begin
            nb_v = bst_v; nb_s = bst_s; nb_c = bst_c; nb_t = bst_t;
        end
    end

    // the byte a status read would return (regport.md §6.2.1)
    logic [7:0] peek;
    always_comb begin
        if (!hd_v)             peek = 8'h00;
        else if (hd_c == 2'd0) peek = 8'hA0 | {3'b000, hd_s};
        else if (hd_c == 2'd1) peek = 8'h80 | {3'b000, hd_s};
        else                   peek = {3'b000, hd_s} + 8'd1;
    end

    // =========================================================================
    // Host register port.  r_ack is registered and asserted for exactly one
    // cycle, after the access's effect has been applied and the delivery sweep
    // has re-settled, so the byte a status read returns and the head the state
    // read-back shows are never stale.
    // =========================================================================
    // The host drives a fresh request only after it has seen an acknowledge, so
    // RP_ACK spends one turnaround cycle in which the acknowledged request is
    // still on the pins before the port will look at r_req again.
    typedef enum logic [2:0] { RP_IDLE, RP_APPLY, RP_SWEEP, RP_ACK } rp_e;
    rp_e        rp;
    logic [7:0] rd_data;
    assign r_rdata = rd_data;

    logic [2:0] wbank;
    logic [4:0] wslot;
    logic       wlane;
    assign wbank = r_addr[8:6];
    assign wslot = r_addr[5:1];
    assign wlane = r_addr[0];

    // =========================================================================
    // The slot engine.  One slot is in flight at a time and its datapath runs
    // across the states below, one bounded step per cycle.
    // =========================================================================
    typedef enum logic [4:0] {
        ST_IDLE,
        ST_SLOT,  ST_AW1,  ST_AW2,
        ST_SY1,   ST_SY2,  ST_SY3,  ST_SY4,  ST_SY5,  ST_SY6,
        ST_PW1,   ST_PW2,  ST_PC1,  ST_PC2,  ST_PC3,  ST_PC4,
        ST_PR1,   ST_PR2,  ST_PR3,
        ST_FIN
    } state_e;
    state_e     state;
    logic [4:0] cur;
    // Pass 0 generates every live generated-wave slot, pass 1 every live
    // playback slot, pass 2 runs the 16 pair/mix stages in ascending order.
    // Generation of a slot depends only on that slot's tick-start state, so the
    // order between passes is free; the ascending-slot per-add saturation of
    // engine.md §4.3.3 lives entirely in pass 2 and is untouched.  Splitting
    // them is what lets the generated-wave slots' processing overlap the
    // playback slots' fetch latency (port-contract.md §5.2).
    logic [1:0] pass;

    logic [4:0] adv_cur;
    logic [1:0] adv_pass;
    state_e     adv_state;
    always_comb begin
        adv_cur = cur + 5'd1; adv_pass = pass; adv_state = ST_SLOT;
        if (cur == 5'd31) begin
            if (pass == 2'd0) begin adv_pass = 2'd1; adv_cur = 5'd0; end
            else begin adv_pass = 2'd2; adv_cur = 5'd1; adv_state = ST_PR1; end
        end
    end

    // ---- per-slot pipeline registers (one slot in flight) --------------------
    logic [16:0] aw10_r;            // the amplitude term, AW >> 10
    logic [26:0] cw_r;              // the clamped cutoff word
    logic        cwlo_r;            // cw < CMID
    logic [26:0] cwsub_r;           // (CMID - cw) >> 9
    logic [14:0] cx_r;              // cutoff excess
    logic [31:0] cutterm_r;         // the resonance path's cutoff attenuation

    logic [15:0] t_m1, t_m2;        // the two output log magnitudes in flight
    logic        t_s1, t_s2;
    logic [31:0] t_vrea, t_vreb;    // the resonance sum, in two halves
    logic [12:0] t_cos;             // the sawtooth cosine's log-sine entry
    logic        t_cosgn, t_saw;
    logic signed [15:0] t_la, t_lb; // the two linear components
    logic signed [15:0] t_psv;      // the slot sample in flight
    logic [6:0]  t_bf;

    logic [19:0] t_phan;            // the advanced synth phase
    logic [19:0] t_rlf;             // resonance length factor
    logic [14:0] t_cxw;             // cx - wx
    logic        t_wxlt;            // wx < cx
    logic [27:0] t_hpl;
    logic [27:0] t_b1, t_b2, t_b3, t_b4;   // segment-ladder boundaries
    logic [27:0] t_p;               // the segment product

    logic [15:0] word1, word2;
    logic        got2;
    logic [27:0] t_phn;             // the advanced playback position
    logic [26:0] t_phw;             // ... after the loop wrap
    logic        t_dies;
    logic signed [15:0] fol_first [0:31];  // each slot's un-interpolated first tap

    logic        t_doa, t_dob;
    logic [4:0]  t_sa, t_sb;
    logic signed [15:0] t_va, t_vb;

    // ---- ramp recurrence (math-ramp.md §5) for the slot in flight ------------
    logic [25:0] n_rc0, n_rc1;
    logic [2:0]  n_rcd0, n_rcd1;
    logic        fire0, fire1;
    always_comb begin
        n_rc0 = rc0__cur; n_rcd0 = rcd0[cur]; fire0 = 1'b0;
        if (rcd0[cur] != 3'd0) begin
            n_rcd0 = rcd0[cur] - 3'd1;
            if (rcd0[cur] == 3'd1) fire0 = 1'b1;
        end else if (ri0__cur != 19'd0) begin
            if (rdn0[cur]) begin
                if ({7'b0, ri0__cur} > rc0__cur) begin
                    n_rc0 = rt0__cur; n_rcd0 = 3'd7;
                end else begin
                    n_rc0 = rc0__cur - {7'b0, ri0__cur};
                    if (n_rc0 <= rt0__cur) begin n_rc0 = rt0__cur; n_rcd0 = 3'd7; end
                end
            end else begin
                if ((RCMAX - rc0__cur) < {7'b0, ri0__cur}) begin
                    n_rc0 = rt0__cur; n_rcd0 = 3'd7;
                end else begin
                    n_rc0 = rc0__cur + {7'b0, ri0__cur};
                    if (n_rc0 >= rt0__cur) begin n_rc0 = rt0__cur; n_rcd0 = 3'd7; end
                end
            end
        end
        n_rc1 = rc1__cur; n_rcd1 = rcd1[cur]; fire1 = 1'b0;
        if (rcd1[cur] != 3'd0) begin
            n_rcd1 = rcd1[cur] - 3'd1;
            if (rcd1[cur] == 3'd1) fire1 = 1'b1;
        end else if (ri1__cur != 19'd0) begin
            if (rdn1[cur]) begin
                if ({7'b0, ri1__cur} > rc1__cur) begin
                    n_rc1 = rt1__cur; n_rcd1 = 3'd7;
                end else begin
                    n_rc1 = rc1__cur - {7'b0, ri1__cur};
                    if (n_rc1 <= rt1__cur) begin n_rc1 = rt1__cur; n_rcd1 = 3'd7; end
                end
            end else begin
                if ((RCMAX - rc1__cur) < {7'b0, ri1__cur}) begin
                    n_rc1 = rt1__cur; n_rcd1 = 3'd7;
                end else begin
                    n_rc1 = rc1__cur + {7'b0, ri1__cur};
                    if (n_rc1 >= rt1__cur) begin n_rc1 = rt1__cur; n_rcd1 = 3'd7; end
                end
            end
        end
    end

    // ---- playback addressing (math-wg.md §10.2, §10.3) -----------------------
    logic [18:0] pcm_wlen;
    logic [19:0] pcm_ix2;
    logic        pcm_ringfol, pcm_need2;
    always_comb begin
        pcm_wlen    = 19'h800 << r_conf__cur[6:4];
        pcm_ix2     = {1'b0, pha__cur[26:8]} + 20'd1;
        pcm_ringfol = cur[0] && r_mode__cur[5];
        pcm_need2   = !pcm_ringfol && ((pcm_ix2 < {1'b0, pcm_wlen}) || r_conf__cur[7]);
    end

    // =========================================================================
    // The fetch issue engine (port-contract.md §7.3.3, rev 2026-08-29).
    //
    // §7.3.1's own argument establishes that every address a tick consumes is a
    // pure function of the state the tick starts from, and §4 guarantees no host
    // access lands inside a tick — so the whole request list is derivable at
    // tick acceptance.  This engine walks the slots in ascending order from
    // there and issues each playback slot's words ahead of the step that
    // consumes them, buffering the answers.  The request SET and ORDER are
    // untouched — same words, ascending slot, first tap then second, the same
    // skip rules — so `fetches`, `fetch_head` and `fetch_sha256` are bit-identical
    // to the issue-at-consumption design.  What changes is only WHEN each request
    // is presented, which is what lets store latency overlap other slots'
    // processing instead of serializing against it (§5.2's budget).
    //
    // The engine reads each slot's state strictly before the processing pipeline
    // mutates that slot: the pipeline cannot pass a playback slot's pop states
    // until this engine has pushed that slot's words, so issue(s) always precedes
    // the PC4 that advances pha[s].
    // =========================================================================
    typedef enum logic [1:0] { IS_IDLE, IS_SCAN, IS_W1, IS_W2 } issue_e;
    issue_e      ist;
    logic [5:0]  icur;                 // 0..32; 32 means the walk is finished

    logic [18:0] iwlen;
    logic [19:0] iix2;
    logic        iringfol, ineed2;
    logic [19:0] ia1, ia2;
    always_comb begin
        logic [4:0] s;
        s        = icur[4:0];
        iwlen    = 19'h800 << r_conf__icur[6:4];
        iix2     = {1'b0, pha__icur[26:8]} + 20'd1;
        iringfol = s[0] && r_mode__icur[5];
        ineed2   = !iringfol && ((iix2 < {1'b0, iwlen}) || r_conf__icur[7]);
        ia1      = {1'b0, r_aux__icur, 11'b0} + {1'b0, pha__icur[26:8]};
        ia2      = {1'b0, r_aux__icur, 11'b0} +
                   ((iix2 < {1'b0, iwlen}) ? iix2 : (iix2 - {1'b0, iwlen}));
    end
    logic ilive;
    assign ilive = (icur < 6'd32) && live[icur[4:0]] && pcm[icur[4:0]];

    // the answered-word buffer: shallow, since the engine only has to ride out a
    // slow answer, never a whole tick's worth of them
    localparam int FD = 16;
    logic [15:0] fifo [0:FD-1];
    logic [4:0]  f_wr, f_rd, f_cnt;
    assign f_cnt = f_wr - f_rd;
    logic f_room, f_empty;
    assign f_room  = (f_cnt <= 5'd14);   // space for a slot's two words
    assign f_empty = (f_cnt == 5'd0);

    // ---- ST_SY1's step: the square word and the resonance sum's parts --------
    logic [8:0]  sy_isq, sy_ib;
    logic [12:0] sy_a, sy_b;
    logic [17:0] sy_vsq;
    logic [8:0]  sy_d9;
    logic [31:0] sy_decay, sy_win;
    always_comb begin
        sy_isq   = segp__cur[17:9];
        sy_ib    = resp__cur[17:9];
        sy_a     = (seg[cur] == 3'd0 || seg[cur] == 3'd3) ? LSIN[sy_isq] :
                   (seg[cur] == 3'd2 || seg[cur] == 3'd5) ? LSIN[~sy_isq] : 13'd0;
        sy_vsq   = {3'b0, sy_a, 2'b00} + {1'b0, aw10_r}
                 + (cwlo_r ? 18'(cwsub_r) : 18'd0);
        sy_b     = (rq[cur] == 2'd1 || rq[cur] == 2'd3) ? LSIN[~sy_ib] : LSIN[sy_ib];
        sy_d9    = {1'b0, rds__cur} + ((seg[cur] < 3'd3) ? 9'd0 : 9'd1);
        sy_decay = (32'(resp__cur >> 4) * 32'(sy_d9)) >> 8;
        sy_win   = (seg[cur] == 3'd0 || seg[cur] == 3'd3) ? 32'({LSIN[sy_isq], 2'b00}) :
                   (seg[cur] == 3'd2 || seg[cur] == 3'd5) ? 32'({LSIN[~sy_isq], 3'b000}) :
                   32'd0;
    end

    // ---- the sawtooth cosine, from the raw phase (math-wg.md §9) -------------
    logic [20:0] sy_z;
    always_comb sy_z = {1'b0, pha__cur[19:0]} + 21'(QL1);

    // ---- the segment ladder as parallel boundary compares --------------------
    // b0 = QL, b1 = QL+HPL, b2 = 2QL+HPL, b3 = 3QL+HPL, b4 = TOT-QL.  Equivalent
    // to math-wg.md §6.5's ladder — the low plateau never has to be formed —
    // and one compare deep rather than five chained subtract-and-compares.
    logic [2:0]  ge_seg;
    logic [27:0] ge_base, ge_segp, ge_resp;
    always_comb begin
        if      (t_p <  QL1)  begin ge_seg = 3'd0; ge_base = 28'd0; end
        else if (t_p <  t_b1) begin ge_seg = 3'd1; ge_base = QL1;   end
        else if (t_p <  t_b2) begin ge_seg = 3'd2; ge_base = t_b1;  end
        else if (t_p <  t_b3) begin ge_seg = 3'd3; ge_base = t_b2;  end
        else if (t_p <  t_b4) begin ge_seg = 3'd4; ge_base = t_b3;  end
        else                  begin ge_seg = 3'd5; ge_base = t_b4;  end
        ge_segp = t_p - ge_base;
        ge_resp = (ge_seg >= 3'd3) ? (t_p - t_b2) : t_p;
    end

    // ---- ST_PR1: the pair combiner (engine.md §3) ----------------------------
    logic [4:0]  pr_lead, pr_fol;
    logic        pr_ring, pr_leadmix;
    logic signed [15:0] pr_x, pr_y, pr_ring_p, pr_contrib;
    logic signed [27:0] pr_prod;
    always_comb begin
        pr_lead    = {cur[4:1], 1'b0};
        pr_fol     = {cur[4:1], 1'b1};
        pr_ring    = r_mode__pr_fol[5];
        pr_leadmix = !r_mode__pr_lead[5];
        pr_x       = ps__pr_lead;
        pr_y       = live[pr_fol] ? (pcm[pr_fol] ? fol_first__pr_fol : ps__pr_fol) : 16'sd0;
        pr_prod    = 28'(fw14(pr_x)) * 28'(fw14(pr_y));
        pr_ring_p  = 16'(pr_prod >>> 13);
        pr_contrib = pr_leadmix ? 16'(pr_x + pr_ring_p) : pr_ring_p;
    end

    // ---- ST_PR2 / ST_PR3: the pan multiply (engine.md §4.2, §4.3) ------------
    logic [4:0]  mx_s;
    logic signed [15:0] mx_v;
    logic signed [14:0] mx_cl, mx_cr;
    logic signed [30:0] mx_pl, mx_pr;
    logic        mx_dry;
    always_comb begin
        mx_s   = (state == ST_PR2) ? t_sa : t_sb;
        mx_v   = (state == ST_PR2) ? t_va : t_vb;
        mx_cl  = mx_s[2] ? -15'(PANMAG2[r_mode__mx_s[2:0]])
                         :  15'(PANMAG2[r_mode__mx_s[2:0]]);
        mx_cr  = mx_s[2] ? -15'(PANMAG2[3'd7 - r_mode__mx_s[2:0]])
                         :  15'(PANMAG2[3'd7 - r_mode__mx_s[2:0]]);
        mx_pl  = 31'(mx_v) * 31'(mx_cl);
        mx_pr  = 31'(mx_v) * 31'(mx_cr);
        mx_dry = r_mode__mx_s[3];      // NOREV set: the contribution is dry
    end

    // =========================================================================
    // The one clocked process
    // =========================================================================
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            r_mode_pw <= 1'b0; r_mode_wt <= 1'b0; r_mode_wr <= 1'b0;
            r_conf_pw <= 1'b0; r_conf_wt <= 1'b0; r_conf_wr <= 1'b0;
            r_shape_pw <= 1'b0; r_shape_wt <= 1'b0; r_shape_wr <= 1'b0;
            r_aux_pw <= 1'b0; r_aux_wt <= 1'b0; r_aux_wr <= 1'b0;
            r_pitl_pw <= 1'b0; r_pitl_wt <= 1'b0; r_pitl_wr <= 1'b0;
            r_pith_pw <= 1'b0; r_pith_wt <= 1'b0; r_pith_wr <= 1'b0;
            hold0_pw <= 1'b0; hold0_wt <= 1'b0; hold0_wr <= 1'b0;
            hold2_pw <= 1'b0; hold2_wt <= 1'b0; hold2_wr <= 1'b0;
            hold3_pw <= 1'b0; hold3_wt <= 1'b0; hold3_wr <= 1'b0;
            hold4_pw <= 1'b0; hold4_wt <= 1'b0; hold4_wr <= 1'b0;
            pha_pw <= 1'b0; pha_wt <= 1'b0; pha_wr <= 1'b0;
            segp_pw <= 1'b0; segp_wt <= 1'b0; segp_wr <= 1'b0;
            resp_pw <= 1'b0; resp_wt <= 1'b0; resp_wr <= 1'b0;
            rc0_pw <= 1'b0; rc0_wt <= 1'b0; rc0_wr <= 1'b0;
            rt0_pw <= 1'b0; rt0_wt <= 1'b0; rt0_wr <= 1'b0;
            ri0_pw <= 1'b0; ri0_wt <= 1'b0; ri0_wr <= 1'b0;
            rc1_pw <= 1'b0; rc1_wt <= 1'b0; rc1_wr <= 1'b0;
            rt1_pw <= 1'b0; rt1_wt <= 1'b0; rt1_wr <= 1'b0;
            ri1_pw <= 1'b0; ri1_wt <= 1'b0; ri1_wr <= 1'b0;
            st_amp_pw <= 1'b0; st_amp_wt <= 1'b0; st_amp_wr <= 1'b0;
            st_cut_pw <= 1'b0; st_cut_wt <= 1'b0; st_cut_wr <= 1'b0;
            st_end_pw <= 1'b0; st_end_wt <= 1'b0; st_end_wr <= 1'b0;
            ps_pw <= 1'b0; ps_wt <= 1'b0; ps_wr <= 1'b0;
            rao_pw <= 1'b0; rao_wt <= 1'b0; rao_wr <= 1'b0;
            rds_pw <= 1'b0; rds_wt <= 1'b0; rds_wr <= 1'b0;
            fol_first_pw <= 1'b0; fol_first_wt <= 1'b0; fol_first_wr <= 1'b0;
            for (int s = 0; s < 32; s++) begin
                
                
                
                
                
                live[s] <= 1'b0; pcm[s] <= 1'b0;
                seg[s] <= 3'd0; 
                rq[s] <= 2'd0; bf[s] <= 7'd0;
                m1[s] <= 16'd0; m2[s] <= 16'd0; sg1[s] <= 1'b0; sg2[s] <= 1'b0;
                
                tap_en[s] <= 1'b0; saw_en[s] <= 1'b0;
                
                rdn0[s] <= 1'b0; rcd0[s] <= 3'd0; rif0[s] <= 1'b0;
                
                rdn1[s] <= 1'b0; rcd1[s] <= 3'd0; rif1[s] <= 1'b0;
                
            end
            p_amp <= 32'd0; p_cut <= 32'd0; p_end <= 32'd0;
            for (int i = 0; i < 24; i++) grp[i] <= 8'h00;
            for (int i = 0; i < 4;  i++) gctl[i] <= 8'h00;
            tick_no <= 32'd0;
            acc_dl <= 16'sd0; acc_dr <= 16'sd0; acc_sl <= 16'sd0; acc_sr <= 16'sd0;
            o_dry_l <= 16'sd0; o_dry_r <= 16'sd0; o_snd_l <= 16'sd0; o_snd_r <= 16'sd0;
            o_rvi_l <= 16'sd0; o_rvi_r <= 16'sd0; o_ret_l <= 16'sd0; o_ret_r <= 16'sd0;
            state <= ST_IDLE; cur <= 5'd0; pass <= 2'd0;
            busy_r <= 1'b0; s_valid <= 1'b0;
            wm_req <= 1'b0; wm_addr <= 19'd0;
            word1 <= 16'd0; word2 <= 16'd0; got2 <= 1'b0;
            ist <= IS_IDLE; icur <= 6'd0; f_wr <= 5'd0; f_rd <= 5'd0;
            for (int i = 0; i < FD; i++) fifo[i] <= 16'd0;
            hd_v <= 1'b0; hd_s <= 5'd0; hd_c <= 2'd0; hd_t <= 32'd0;
            sw_busy <= 1'b0; dirty <= 1'b0; sw_i <= 6'd0;
            bst_v <= 1'b0; bst_s <= 5'd0; bst_c <= 2'd0; bst_t <= 32'd0;
            rp <= RP_IDLE; r_ack <= 1'b0; rd_data <= 8'h00;
            aw10_r <= 17'd0; cw_r <= 27'd0; cwlo_r <= 1'b0; cwsub_r <= 27'd0;
            cx_r <= 15'd0; cutterm_r <= 32'd0;
            t_m1 <= 16'd0; t_m2 <= 16'd0; t_s1 <= 1'b0; t_s2 <= 1'b0;
            t_vrea <= 32'd0; t_vreb <= 32'd0;
            t_cos <= 13'd0; t_cosgn <= 1'b0; t_saw <= 1'b0;
            t_la <= 16'sd0; t_lb <= 16'sd0; t_psv <= 16'sd0; t_bf <= 7'd0;
            t_phan <= 20'd0; t_rlf <= 20'd0; t_cxw <= 15'd0; t_wxlt <= 1'b0;
            t_hpl <= 28'd0; t_b1 <= 28'd0; t_b2 <= 28'd0; t_b3 <= 28'd0; t_b4 <= 28'd0;
            t_p <= 28'd0; t_phn <= 28'd0; t_phw <= 27'd0; t_dies <= 1'b0;
            t_doa <= 1'b0; t_dob <= 1'b0; t_sa <= 5'd0; t_sb <= 5'd0;
            t_va <= 16'sd0; t_vb <= 16'sd0;
        end else begin
            s_valid <= 1'b0;
            r_mode_pw <= 1'b0; r_mode_wt <= 1'b0; r_mode_wr <= 1'b0;
            r_conf_pw <= 1'b0; r_conf_wt <= 1'b0; r_conf_wr <= 1'b0;
            r_shape_pw <= 1'b0; r_shape_wt <= 1'b0; r_shape_wr <= 1'b0;
            r_aux_pw <= 1'b0; r_aux_wt <= 1'b0; r_aux_wr <= 1'b0;
            r_pitl_pw <= 1'b0; r_pitl_wt <= 1'b0; r_pitl_wr <= 1'b0;
            r_pith_pw <= 1'b0; r_pith_wt <= 1'b0; r_pith_wr <= 1'b0;
            hold0_pw <= 1'b0; hold0_wt <= 1'b0; hold0_wr <= 1'b0;
            hold2_pw <= 1'b0; hold2_wt <= 1'b0; hold2_wr <= 1'b0;
            hold3_pw <= 1'b0; hold3_wt <= 1'b0; hold3_wr <= 1'b0;
            hold4_pw <= 1'b0; hold4_wt <= 1'b0; hold4_wr <= 1'b0;
            pha_pw <= 1'b0; pha_wt <= 1'b0; pha_wr <= 1'b0;
            segp_pw <= 1'b0; segp_wt <= 1'b0; segp_wr <= 1'b0;
            resp_pw <= 1'b0; resp_wt <= 1'b0; resp_wr <= 1'b0;
            rc0_pw <= 1'b0; rc0_wt <= 1'b0; rc0_wr <= 1'b0;
            rt0_pw <= 1'b0; rt0_wt <= 1'b0; rt0_wr <= 1'b0;
            ri0_pw <= 1'b0; ri0_wt <= 1'b0; ri0_wr <= 1'b0;
            rc1_pw <= 1'b0; rc1_wt <= 1'b0; rc1_wr <= 1'b0;
            rt1_pw <= 1'b0; rt1_wt <= 1'b0; rt1_wr <= 1'b0;
            ri1_pw <= 1'b0; ri1_wt <= 1'b0; ri1_wr <= 1'b0;
            st_amp_pw <= 1'b0; st_amp_wt <= 1'b0; st_amp_wr <= 1'b0;
            st_cut_pw <= 1'b0; st_cut_wt <= 1'b0; st_cut_wr <= 1'b0;
            st_end_pw <= 1'b0; st_end_wt <= 1'b0; st_end_wr <= 1'b0;
            ps_pw <= 1'b0; ps_wt <= 1'b0; ps_wr <= 1'b0;
            rao_pw <= 1'b0; rao_wt <= 1'b0; rao_wr <= 1'b0;
            rds_pw <= 1'b0; rds_wt <= 1'b0; rds_wr <= 1'b0;
            fol_first_pw <= 1'b0; fol_first_wt <= 1'b0; fol_first_wr <= 1'b0;

            // -----------------------------------------------------------------
            // the delivery sweep.  It runs only when something has been REMOVED
            // from the pending set — a retire or a cancellation — because only
            // a removal can change which event is the argmin in a way that
            // cannot be computed in place.  This block is first in the process
            // so that a `dirty <= 1'b1` raised anywhere below overrides the
            // clear here and provokes another pass.
            // -----------------------------------------------------------------
            if (sw_busy) begin
                bst_v <= nb_v; bst_s <= nb_s; bst_c <= nb_c; bst_t <= nb_t;
                sw_i  <= sw_i + 6'd1;
                if (sw_i == 6'd31) begin
                    hd_v <= nb_v; hd_s <= nb_s; hd_c <= nb_c; hd_t <= nb_t;
                    sw_busy <= 1'b0;
                end
            end else if (dirty) begin
                sw_busy <= 1'b1; sw_i <= 6'd0; dirty <= 1'b0;
                bst_v <= 1'b0; bst_s <= 5'd0; bst_c <= 2'd0; bst_t <= 32'd0;
            end

            // -----------------------------------------------------------------
            // the host register port
            // -----------------------------------------------------------------
            case (rp)
                RP_IDLE: if (r_req && !ini_on) rp <= RP_APPLY;

                // The access does nothing until the head is settled, so the
                // byte captured here is the true current head however the
                // request is timed relative to a raise, a retire or a cancel.
                RP_APPLY: if (hd_ok) begin
                    rd_data <= 8'h00;
                    // any access may remove something from the pending set, so
                    // the head is re-derived before the acknowledge is released
                    dirty   <= 1'b1;
                    if (!r_we) begin
                        // regport.md §6.1: R[0] on read delivers and retires one
                        // event; every other address reads 0x00
                        if (r_addr == 9'd0) begin
                            rd_data <= peek;
                            if (hd_v) begin
                                hd_v <= 1'b0;   // this event is gone; the sweep
                                                // below finds its successor
                                if (hd_c == 2'd0) begin
                                    p_amp[hd_s] <= 1'b0;
                                    if (pcm[hd_s]) rif0[hd_s] <= 1'b0;
                                    else           rif1[hd_s] <= 1'b0;
                                end else if (hd_c == 2'd1) begin
                                    p_cut[hd_s] <= 1'b0;
                                    rif0[hd_s]  <= 1'b0;
                                end else begin
                                    p_end[hd_s] <= 1'b0;
                                end
                            end
                        end
                    end else begin
                        case (wbank)
                            3'd0: begin
                                if (!wlane) begin hold0_pw <= 1'b1; hold0_pa <= wslot; hold0_pd <= r_wdata; hold0_wr <= 1'b1; end
                                else begin
                                    // ramp command, port 0 (math-ramp.md §3)
                                    begin ri0_pw <= 1'b1; ri0_pa <= wslot; ri0_pd <= fri(hold0__wslot); ri0_wr <= 1'b1; end
                                    rdn0[wslot] <= hold0__wslot[7];
                                    begin rt0_pw <= 1'b1; rt0_pa <= wslot; rt0_pd <= {r_wdata, 18'b0}; rt0_wr <= 1'b1; end
                                    rcd0[wslot] <= 3'd0;
                                    rif0[wslot] <= 1'b0;
                                    if (pcm[wslot]) p_amp[wslot] <= 1'b0;
                                    else            p_cut[wslot] <= 1'b0;
                                end
                            end
                            3'd1: begin
                                if (!wlane) begin r_shape_pw <= 1'b1; r_shape_pa <= wslot; r_shape_pd <= r_wdata; r_shape_wr <= 1'b1; end
                                else        begin r_aux_pw <= 1'b1; r_aux_pa <= wslot; r_aux_pd <= r_wdata; r_aux_wr <= 1'b1; end
                            end
                            3'd2: begin
                                if (!wlane) begin hold2_pw <= 1'b1; hold2_pa <= wslot; hold2_pd <= r_wdata; hold2_wr <= 1'b1; end
                                else begin
                                    begin ri1_pw <= 1'b1; ri1_pa <= wslot; ri1_pd <= fri(hold2__wslot); ri1_wr <= 1'b1; end
                                    rdn1[wslot] <= hold2__wslot[7];
                                    begin rt1_pw <= 1'b1; rt1_pa <= wslot; rt1_pd <= {r_wdata, 18'b0}; rt1_wr <= 1'b1; end
                                    rcd1[wslot] <= 3'd0;
                                    rif1[wslot] <= 1'b0;
                                    if (!pcm[wslot]) p_amp[wslot] <= 1'b0;
                                end
                            end
                            3'd3: begin
                                if (!wlane) begin hold3_pw <= 1'b1; hold3_pa <= wslot; hold3_pd <= r_wdata; hold3_wr <= 1'b1; end
                                else begin
                                    // pitch commit: the activation control
                                    // (regport.md §5.7)
                                    begin r_pitl_pw <= 1'b1; r_pitl_pa <= wslot; r_pitl_pd <= hold3__wslot; r_pitl_wr <= 1'b1; end
                                    begin r_pith_pw <= 1'b1; r_pith_pa <= wslot; r_pith_pd <= r_wdata; r_pith_wr <= 1'b1; end
                                    // regport.md §5.7.2 rev 2026-08-29c (Q59):
                                    // every F-family value is terminal.  On a
                                    // LIVE slot it parks — liveness falls and
                                    // all three pending classes cancel per
                                    // §6.4.4, indistinguishably from a 0xFFFF
                                    // park.  On an already-parked slot only the
                                    // register moves: the slot stays parked and
                                    // whatever it had pending survives, which is
                                    // what lets a slot-end raised by the wave's
                                    // own end outlive the host's disposal write.
                                    if (r_wdata[7:4] == 4'hF) begin
                                        if (live[wslot]) begin
                                            live[wslot]  <= 1'b0;
                                            p_amp[wslot] <= 1'b0;
                                            p_cut[wslot] <= 1'b0;
                                            p_end[wslot] <= 1'b0;
                                        end
                                    end else if (!live[wslot]) begin
                                        live[wslot]  <= 1'b1;
                                        pcm[wslot]   <= r_mode__wslot[7];
                                        p_amp[wslot] <= 1'b0;
                                        p_cut[wslot] <= 1'b0;
                                        p_end[wslot] <= 1'b0;
                                        begin rc0_pw <= 1'b1; rc0_pa <= wslot; rc0_pd <= 26'd0; rc0_wr <= 1'b1; end rcd0[wslot] <= 3'd0;
                                        rif0[wslot] <= 1'b0;
                                        begin rc1_pw <= 1'b1; rc1_pa <= wslot; rc1_pd <= 26'd0; rc1_wr <= 1'b1; end rcd1[wslot] <= 3'd0;
                                        rif1[wslot] <= 1'b0;
                                        begin pha_pw <= 1'b1; pha_pa <= wslot; pha_pd <= 27'd0; pha_wr <= 1'b1; end
                                        if (!r_mode__wslot[7]) begin
                                            seg[wslot] <= 3'd0; begin segp_pw <= 1'b1; segp_pa <= wslot; segp_pd <= 27'd0; segp_wr <= 1'b1; end
                                            begin resp_pw <= 1'b1; resp_pa <= wslot; resp_pd <= 27'd0; resp_wr <= 1'b1; end rq[wslot] <= 2'd0;
                                            begin rao_pw <= 1'b1; rao_pa <= wslot; rao_pd <= {(6'd32 - {1'b0, r_conf__wslot[4:0]}), 10'b0}; rao_wr <= 1'b1; end
                                            begin rds_pw <= 1'b1; rds_pa <= wslot; rds_pd <= {RDEC[r_conf__wslot[4:2]][5:0], 2'b00}; rds_wr <= 1'b1; end
                                        end
                                    end
                                end
                            end
                            3'd4: begin
                                if (!wlane) begin hold4_pw <= 1'b1; hold4_pa <= wslot; hold4_pd <= r_wdata; hold4_wr <= 1'b1; end
                                else begin
                                    begin r_mode_pw <= 1'b1; r_mode_pa <= wslot; r_mode_pd <= hold4__wslot; r_mode_wr <= 1'b1; end
                                    begin r_conf_pw <= 1'b1; r_conf_pa <= wslot; r_conf_pd <= r_wdata; r_conf_wr <= 1'b1; end
                                end
                            end
                            3'd5: begin
                                if (r_addr[3:0] < 4'd6)
                                    grp[5'({3'b000, r_addr[5:4]} * 5'd6) +
                                        5'({1'b0, r_addr[3:0]})] <= r_wdata;
                            end
                            3'd7: begin
                                if (r_addr[5:0] < 6'd4) gctl[r_addr[1:0]] <= r_wdata;
                            end
                            default: ;
                        endcase
                    end
                    rp <= RP_SWEEP;
                end

                // Hold the acknowledge until the head is settled again, so the
                // next access — and any state read-back of the peek byte —
                // starts from a correct head.
                RP_SWEEP: if (hd_ok) begin
                    r_ack <= 1'b1;
                    rp    <= RP_ACK;
                end

                RP_ACK: begin
                    r_ack <= 1'b0;
                    rp    <= RP_IDLE;
                end

                default: rp <= RP_IDLE;
            endcase

            // -----------------------------------------------------------------
            // the fetch issue engine (§7.3.3): ascending slot order, first tap
            // then second, one request outstanding, run ahead of consumption
            // -----------------------------------------------------------------
            case (ist)
                IS_IDLE: ;

                IS_SCAN: begin
                    if (icur >= 6'd32)      ist  <= IS_IDLE;
                    else if (!ilive)        icur <= icur + 6'd1;
                    else if (f_room) begin
                        wm_addr <= ia1[18:0];
                        wm_req  <= 1'b1;
                        ist     <= IS_W1;
                    end
                end

                IS_W1: if (wm_ack) begin
                    fifo[f_wr[3:0]] <= wm_data;
                    f_wr <= f_wr + 5'd1;
                    if (ineed2) begin
                        wm_addr <= ia2[18:0];    // request held, address advanced
                        ist     <= IS_W2;
                    end else begin
                        wm_req <= 1'b0;
                        icur   <= icur + 6'd1;
                        ist    <= IS_SCAN;
                    end
                end

                IS_W2: if (wm_ack) begin
                    fifo[f_wr[3:0]] <= wm_data;
                    f_wr   <= f_wr + 5'd1;
                    wm_req <= 1'b0;
                    icur   <= icur + 6'd1;
                    ist    <= IS_SCAN;
                end

                default: ist <= IS_IDLE;
            endcase

            // -----------------------------------------------------------------
            // the slot engine
            // -----------------------------------------------------------------
            case (state)
                ST_IDLE: begin
                    if (tick && !busy_r && !ini_on) begin
                        busy_r  <= 1'b1;
                        tick_no <= tick_no + 32'd1;
                        acc_dl  <= 16'sd0; acc_dr <= 16'sd0;
                        acc_sl  <= 16'sd0; acc_sr <= 16'sd0;
                        cur     <= 5'd0;
                        pass    <= 2'd0;
                        state   <= ST_SLOT;
                        icur    <= 6'd0;      // the fetch engine runs from here
                        ist     <= IS_SCAN;
                        f_wr    <= 5'd0; f_rd <= 5'd0;
                    end
                end

                // ---- the ramps advance before the generator consumes them ----
                ST_SLOT: begin
                    logic rz_amp, rz_cut, take;
                    // the completion is handed straight to the pending logic;
                    // the unit's own latch is never visibly set
                    rz_amp = ( fire0 &&  pcm[cur] && !p_amp[cur])
                          || ( fire1 && !pcm[cur] && !p_amp[cur]);
                    rz_cut =   fire0 && !pcm[cur] && !p_cut[cur];
                    take   = live[cur] && ((pass == 2'd0) ? !pcm[cur] : pcm[cur]);
                    if (take) begin
                        // an idle slot's ramps do not advance (port-contract §6.3)
                        begin rc0_pw <= 1'b1; rc0_pa <= cur; rc0_pd <= n_rc0; rc0_wt <= 1'b1; end rcd0[cur] <= n_rcd0;
                        begin rc1_pw <= 1'b1; rc1_pa <= cur; rc1_pd <= n_rc1; rc1_wt <= 1'b1; end rcd1[cur] <= n_rcd1;
                        if (rz_amp) begin p_amp[cur] <= 1'b1; begin st_amp_pw <= 1'b1; st_amp_pa <= cur; st_amp_pd <= tick_no; st_amp_wt <= 1'b1; end end
                        if (rz_cut) begin p_cut[cur] <= 1'b1; begin st_cut_pw <= 1'b1; st_cut_pa <= cur; st_cut_pd <= tick_no; st_cut_wt <= 1'b1; end end
                        // Keep the delivery head exact without sweeping: the new
                        // argmin is min(old head, this raise), which is one
                        // comparison.  Amplitude precedes cutoff when a slot
                        // raises both in a cycle — the sweep's own tie-break.
                        // Comparing rather than assuming ascending slot order is
                        // what makes the head correct under the pass schedule.
                        if (rz_amp || rz_cut) begin
                            if (sw_busy)    dirty <= 1'b1;   // an in-flight sweep may
                                                             // have passed this slot
                            else if (!dirty && (!hd_v || (tick_no < hd_t) ||
                                     ((tick_no == hd_t) &&
                                      ({cur, (rz_amp ? 2'd0 : 2'd1)} < {hd_s, hd_c})))) begin
                                hd_v <= 1'b1; hd_s <= cur; hd_t <= tick_no;
                                hd_c <= rz_amp ? 2'd0 : 2'd1;
                            end
                        end
                        state <= ST_AW1;
                    end else begin
                        // not this pass's slot (or idle, whose state never moves)
                        cur <= adv_cur; pass <= adv_pass; state <= adv_state;
                    end
                end

                // ---- the amplitude and cutoff words (math-wg.md §12) ----------
                ST_AW1: begin
                    logic [26:0] awf;
                    logic [27:0] cwi;
                    awf    = AWK - {1'b0, (pcm[cur] ? rc0__cur : rc1__cur)};
                    aw10_r <= awf[26:10];
                    cwi    = {2'b0, r_aux__cur, 18'b0} + {2'b0, rc0__cur};
                    cw_r   <= pcm[cur] ? 27'd0 : ((cwi > {1'b0, CMAX}) ? CMAX : cwi[26:0]);
                    state  <= ST_AW2;
                end

                ST_AW2: begin
                    cwlo_r  <= (cw_r < CMID);
                    cwsub_r <= 27'((CMID - cw_r) >> 9);
                    cx_r    <= (cw_r > CMID) ? 15'((cw_r - CMID) >> 10) : 15'd0;
                    // math-wg.md §8.4's cutoff-dependent resonance attenuation
                    if (cw_r < CMID)
                        cutterm_r <= 32'd31743 + 32'((CMID - cw_r) >> 9);
                    else if (cw_r < CDEC)
                        cutterm_r <= 32'({LSIN[9'((cw_r - CMID) >> 13)], 2'b00});
                    else
                        cutterm_r <= 32'd0;
                    got2 <= 1'b0;
                    state <= pcm[cur] ? ST_PW1 : ST_SY1;
                end

                // =============================================================
                // synth mode.  Each state runs one bounded step of the output
                // word formation and, in parallel, one bounded step of the
                // geometry recompute — the two are independent given the state
                // the tick started from (math-wg.md §4).
                // =============================================================
                ST_SY1: begin
                    t_m1  <= (sy_vsq < 18'd65536) ? sy_vsq[15:0] : 16'd65535;
                    t_s1  <= (seg[cur] >= 3'd3);
                    t_s2  <= (rq[cur] >= 2'd2);
                    t_saw <= r_mode__cur[6];
                    // the resonance sum, split so neither half chains more than
                    // two adds; the halves recombine mod 2^32 in ST_SY2, which
                    // is what the unguarded -4096 trim of §8.4 needs
                    t_vrea <= 32'({sy_b, 2'b00}) + 32'(aw10_r) + 32'(rao__cur);
                    t_vreb <= sy_decay + sy_win + cutterm_r - 32'd4096;
                    // geometry: the phase advance (§5)
                    t_phan <= pha__cur[19:0] + fdph({r_pith__cur, r_pitl__cur});
                    state  <= ST_SY2;
                end

                ST_SY2: begin
                    logic [31:0] vre;
                    logic [13:0] wx;
                    vre  = t_vrea + t_vreb;
                    t_m2 <= (vre < 32'd65536) ? vre[15:0] : 16'd65535;
                    // the sawtooth cosine word (§9)
                    t_cos   <= sy_z[18] ? LSIN[~sy_z[17:9]] : LSIN[sy_z[17:9]];
                    t_cosgn <= sy_z[19];
                    // geometry: the resonance length factor (§6.2) and the
                    // pulse-width offset (§6.3)
                    t_rlf  <= 20'(falog12(~cx_r[11:0])) << cx_r[14:12];
                    wx      = (r_shape__cur > 8'd128) ? {(r_shape__cur - 8'd128), 6'b0} : 14'd0;
                    t_cxw  <= cx_r - 15'(wx);
                    t_wxlt <= ({1'b0, wx} < cx_r);
                    state  <= ST_SY3;
                end

                ST_SY3: begin
                    if (t_saw) begin
                        logic [16:0] s1sum, s2sum;
                        s1sum = {1'b0, t_m1} + {2'b00, t_cos, 2'b00};
                        s2sum = {1'b0, t_m2} + {2'b00, t_cos, 2'b00};
                        t_m1 <= (s1sum < 17'd65536) ? s1sum[15:0] : 16'd65535;
                        t_m2 <= (s2sum < 17'd65536) ? s2sum[15:0] : 16'd65535;
                        t_s1 <= t_s1 ^ t_cosgn;
                        t_s2 <= t_s2 ^ t_cosgn;
                    end
                    // geometry: the high plateau (§6.3)
                    if (t_wxlt)
                        t_hpl <= (28'(falog12(~t_cxw[11:0])) << (4'd7 + {1'b0, t_cxw[14:12]}))
                                 - QL2;
                    else
                        t_hpl <= 28'd0;
                    state <= ST_SY4;
                end

                ST_SY4: begin
                    t_la <= flin(t_m1, t_s1);
                    t_lb <= flin(t_m2, t_s2);
                    // geometry: the segment boundaries (§6.4)
                    t_b1 <= QL1 + t_hpl;
                    t_b2 <= QL2 + t_hpl;
                    t_b3 <= QL3 + t_hpl;
                    t_b4 <= {t_rlf, 8'b0} - QL1;
                    state <= ST_SY5;
                end

                ST_SY5: begin
                    // the per-partial output contract (§13)
                    m1[cur]  <= t_m1;  m2[cur] <= t_m2;
                    sg1[cur] <= t_s1;  sg2[cur] <= t_s2;
                    begin ps_pw <= 1'b1; ps_pa <= cur; ps_pd <= t_la + t_lb; ps_wt <= 1'b1; end
                    saw_en[cur] <= t_saw;
                    // the ring-follow condition disables the second-tap latch
                    // in synth mode too (pinned by session.poly)
                    if (cur[0] && r_mode__cur[5]) tap_en[cur] <= 1'b0;
                    // geometry: the segment product (§6.5)
                    t_p      <= 28'(t_phan[19:8]) * 28'(t_rlf[19:4]);
                    begin pha_pw <= 1'b1; pha_pa <= cur; pha_pd <= {7'b0, t_phan}; pha_wt <= 1'b1; end
                    state    <= ST_SY6;
                end

                ST_SY6: begin
                    seg[cur]  <= ge_seg;
                    begin segp_pw <= 1'b1; segp_pa <= cur; segp_pd <= ge_segp[26:0]; segp_wt <= 1'b1; end
                    begin resp_pw <= 1'b1; resp_pa <= cur; resp_pd <= ge_resp[26:0]; resp_wt <= 1'b1; end
                    rq[cur]   <= 2'((ge_resp >> 18) + ((ge_seg > 3'd2) ? 28'd2 : 28'd0));
                    cur <= adv_cur; pass <= adv_pass; state <= adv_state;
                end

                // =============================================================
                // playback mode (math-wg.md §10).  Demand fetch, first tap then
                // second, one outstanding request, the tick stalled until each
                // is acknowledged (port-contract.md §7.3).
                // =============================================================
                // The words this slot needs were requested earlier by the issue
                // engine, in this same order.  `pcm_need2` here is evaluated on
                // the same tick-start state the engine used, so the two always
                // agree on how many words this slot owns.
                ST_PW1: if (!f_empty) begin
                    word1 <= fifo[f_rd[3:0]];
                    f_rd  <= f_rd + 5'd1;
                    if (pcm_need2) state <= ST_PW2;
                    else           state <= ST_PC1;
                end

                ST_PW2: if (!f_empty) begin
                    word2 <= fifo[f_rd[3:0]];
                    f_rd  <= f_rd + 5'd1;
                    got2  <= 1'b1;
                    state <= ST_PC1;
                end

                ST_PC1: begin
                    logic [17:0] v0, v1;
                    // the stored-sample conversion of §10.1
                    v0   = {(17'd32787 - {2'b00, word1[14:0]}), 1'b0} + {1'b0, aw10_r};
                    t_m1 <= (v0 < 18'd65536) ? v0[15:0] : 16'd65535;
                    t_s1 <= word1[15];
                    v1   = {(17'd32787 - {2'b00, word2[14:0]}), 1'b0} + {1'b0, aw10_r};
                    t_m2 <= got2 ? ((v1 < 18'd65536) ? v1[15:0] : 16'd65535) : 16'd65535;
                    t_s2 <= got2 ? word2[15] : 1'b0;
                    t_bf <= pha__cur[7:1];
                    state <= ST_PC2;
                end

                ST_PC2: begin
                    t_la  <= flin(t_m1, t_s1);
                    t_lb  <= flin(t_m2, t_s2);
                    t_phn <= {1'b0, pha__cur} + {9'b0, fstep({r_pith__cur, r_pitl__cur})};
                    state <= ST_PC3;
                end

                ST_PC3: begin
                    logic signed [23:0] bl;
                    logic signed [17:0] pssum;
                    logic [27:0] wlen8;
                    // the blend of §13: an arithmetic shift, floor rounding
                    bl    = 24'(t_lb - t_la) * 24'($signed({1'b0, t_bf}));
                    pssum = 18'(t_la) + 18'(bl >>> 7);
                    t_psv <= pssum[15:0];
                    // the advance and the single-subtraction loop wrap of §10.4
                    wlen8  = {1'b0, pcm_wlen, 8'b0};
                    t_dies <= 1'b0;
                    t_phw  <= t_phn[26:0];
                    if (t_phn >= wlen8) begin
                        if (r_conf__cur[7]) t_phw <= 27'(t_phn - wlen8);
                        else                t_dies <= 1'b1;
                    end
                    state <= ST_PC4;
                end

                ST_PC4: begin
                    m1[cur]  <= t_m1;  m2[cur] <= t_m2;
                    sg1[cur] <= t_s1;  sg2[cur] <= t_s2;
                    bf[cur]  <= t_bf;
                    begin pha_pw <= 1'b1; pha_pa <= cur; pha_pd <= t_phw; pha_wt <= 1'b1; end
                    begin ps_pw <= 1'b1; ps_pa <= cur; ps_pd <= t_psv; ps_wt <= 1'b1; end
                    tap_en[cur] <= !pcm_ringfol;
                    begin fol_first_pw <= 1'b1; fol_first_pa <= cur; fol_first_pd <= t_la; fol_first_wt <= 1'b1; end
                    if (t_dies) begin
                        // §10.4: the slot goes inactive on this same tick and
                        // its slot-end event is raised once (regport.md §6.3)
                        live[cur] <= 1'b0;
                        if (!p_end[cur]) begin
                            p_end[cur] <= 1'b1; begin st_end_pw <= 1'b1; st_end_pa <= cur; st_end_pd <= tick_no; st_end_wt <= 1'b1; end
                            if (sw_busy) dirty <= 1'b1;
                            else if (!dirty && (!hd_v || (tick_no < hd_t) ||
                                     ((tick_no == hd_t) && ({cur, 2'd2} < {hd_s, hd_c})))) begin
                                hd_v <= 1'b1; hd_s <= cur; hd_c <= 2'd2; hd_t <= tick_no;
                            end
                        end
                    end
                    cur <= adv_cur; pass <= adv_pass; state <= adv_state;
                end

                // =============================================================
                // the pair combiner and the stereo mix (engine.md §3–§5)
                // =============================================================
                ST_PR1: begin
                    t_doa <= 1'b0; t_dob <= 1'b0;
                    t_sa  <= pr_lead; t_sb <= pr_fol;
                    t_va  <= 16'sd0;  t_vb <= 16'sd0;
                    if (pr_ring) begin
                        if (live[pr_lead]) begin
                            t_doa <= 1'b1;
                            t_va  <= pr_contrib;
                        end
                    end else begin
                        if (live[pr_lead]) begin t_doa <= 1'b1; t_va <= ps__pr_lead; end
                        if (live[pr_fol])  begin t_dob <= 1'b1; t_vb <= ps__pr_fol;  end
                    end
                    state <= ST_PR2;
                end

                ST_PR2: begin
                    if (t_doa) begin
                        if (mx_dry) begin
                            acc_dl <= fsat(18'(acc_dl) + 18'(mx_pl >>> 13));
                            acc_dr <= fsat(18'(acc_dr) + 18'(mx_pr >>> 13));
                        end else begin
                            acc_sl <= fsat(18'(acc_sl) + 18'(mx_pl >>> 13));
                            acc_sr <= fsat(18'(acc_sr) + 18'(mx_pr >>> 13));
                        end
                    end
                    state <= ST_PR3;
                end

                ST_PR3: begin
                    if (t_dob) begin
                        if (mx_dry) begin
                            acc_dl <= fsat(18'(acc_dl) + 18'(mx_pl >>> 13));
                            acc_dr <= fsat(18'(acc_dr) + 18'(mx_pr >>> 13));
                        end else begin
                            acc_sl <= fsat(18'(acc_sl) + 18'(mx_pl >>> 13));
                            acc_sr <= fsat(18'(acc_sr) + 18'(mx_pr >>> 13));
                        end
                    end
                    if (cur == 5'd31) begin
                        // no settling pass is needed here: the head was kept
                        // exact through every raise this tick made
                        state <= ST_FIN;
                    end else begin
                        cur   <= cur + 5'd2;
                        state <= ST_PR1;
                    end
                end

                ST_FIN: begin
                    // engine.md §6.5 / port-contract.md §8
                    if (!gen2) begin
                        o_dry_l <= $signed(fG1(acc_dl));
                        o_dry_r <= $signed(fG1(acc_dr));
                        o_snd_l <= $signed(fG1(acc_sl));
                        o_snd_r <= $signed(fG1(acc_sr));
                        o_rvi_l <= acc_sl;
                        o_rvi_r <= acc_sr;
                        o_ret_l <= $signed(fG1(rvout_l));
                        o_ret_r <= $signed(fG1(rvout_r));
                    end else begin
                        o_dry_l <= $signed(fG2(acc_dl));
                        o_dry_r <= $signed(fG2(acc_dr));
                        o_snd_l <= $signed(fG2(acc_sl));
                        o_snd_r <= $signed(fG2(acc_sr));
                        o_rvi_l <= $signed(fG2(acc_sl));
                        o_rvi_r <= $signed(fG2(acc_sr));
                        o_ret_l <= rvout_l;
                        o_ret_r <= rvout_r;
                    end
                    s_valid <= 1'b1;
                    busy_r  <= 1'b0;
                    state   <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

    // =========================================================================
    // state read-back (port-contract.md §10) — combinational and side-effect
    // free, and driven to zero under SYNTHESIS as §10.2 allows, so none of it
    // reaches the implemented design.
    // =========================================================================
    function automatic logic [7:0] fstatus(input logic [4:0] s);
        return {p_end[s], p_cut[s], p_amp[s],
                saw_en[s], tap_en[s],
                pcm[s], live[s], live[s]};
    endfunction

    always_comb begin
        logic [4:0]  sl;
        logic [7:0]  i6;
        logic [31:0] w32;
        logic [15:0] w16;
        logic [7:0]  q, rr;
        sl = 5'd0; i6 = 8'd0; w32 = 32'd0; w16 = 16'd0; q = 8'd0; rr = 8'd0;
        dbg_rdata = 8'h00;
`ifndef SYNTHESIS
        case (dbg_sel)
            4'd0: begin
                sl = dbg_idx[7:3];
                case (dbg_idx[2:0])
                    3'd0: dbg_rdata = r_mode__sh[sl];
                    3'd1: dbg_rdata = r_conf__sh[sl];
                    3'd2: dbg_rdata = r_shape__sh[sl];
                    3'd3: dbg_rdata = r_aux__sh[sl];
                    3'd4: dbg_rdata = r_pitl__sh[sl];
                    3'd5: dbg_rdata = r_pith__sh[sl];
                    3'd6: dbg_rdata = hold0__sh[sl];
                    3'd7: dbg_rdata = hold2__sh[sl];
                endcase
            end
            4'd1: begin
                if (dbg_idx < 8'd128) begin
                    sl = dbg_idx[6:2];
                    case (dbg_idx[1:0])
                        2'd0: dbg_rdata = hold3__sh[sl];
                        2'd1: dbg_rdata = hold4__sh[sl];
                        2'd2: dbg_rdata = fstatus(sl);
                        2'd3: dbg_rdata = {5'b0, seg[sl]};
                    endcase
                end
            end
            4'd2: begin
                sl = dbg_idx[7:3];
                w32 = dbg_idx[2] ? {5'b0, segp__sh[sl]} : {5'b0, pha__sh[sl]};
                dbg_rdata = w32[8 * dbg_idx[1:0] +: 8];
            end
            4'd3: begin
                sl = dbg_idx[7:3];
                case (dbg_idx[2:0])
                    3'd0, 3'd1, 3'd2, 3'd3: begin
                        w32 = {5'b0, resp__sh[sl]};
                        dbg_rdata = w32[8 * dbg_idx[1:0] +: 8];
                    end
                    3'd4: dbg_rdata = {6'b0, rq[sl]};
                    3'd5: dbg_rdata = {1'b0, bf[sl]};
                    3'd6: dbg_rdata = {6'b0, sg2[sl], sg1[sl]};
                    3'd7: dbg_rdata = 8'h00;
                endcase
            end
            4'd4: begin
                if (dbg_idx < 8'd192) begin
                    q  = 8'((16'(dbg_idx) * 16'd171) >> 10);
                    rr = dbg_idx - 8'(q * 8'd6);
                    sl = q[4:0];
                    case (rr[2:0])
                        3'd0: dbg_rdata = m1[sl][7:0];
                        3'd1: dbg_rdata = m1[sl][15:8];
                        3'd2: dbg_rdata = m2[sl][7:0];
                        3'd3: dbg_rdata = m2[sl][15:8];
                        3'd4: dbg_rdata = live[sl] ? ps__sh[sl][7:0]  : 8'h00;
                        3'd5: dbg_rdata = live[sl] ? ps__sh[sl][15:8] : 8'h00;
                        default: dbg_rdata = 8'h00;
                    endcase
                end
            end
            4'd5: begin
                if (dbg_idx < 8'd128) begin
                    sl = dbg_idx[6:2];
                    case (dbg_idx[1:0])
                        2'd0: dbg_rdata = rao__sh[sl][7:0];
                        2'd1: dbg_rdata = rao__sh[sl][15:8];
                        2'd2: dbg_rdata = rds__sh[sl];
                        2'd3: dbg_rdata = 8'h00;
                    endcase
                end
            end
            4'd6: begin
                sl = dbg_idx[7:3];
                w32 = dbg_idx[2] ? {6'b0, rt0__sh[sl]} : {6'b0, rc0__sh[sl]};
                dbg_rdata = w32[8 * dbg_idx[1:0] +: 8];
            end
            4'd7: begin
                if (dbg_idx < 8'd128) begin
                    sl = dbg_idx[6:2];
                    case (dbg_idx[1:0])
                        2'd0: dbg_rdata = ri0__sh[sl][7:0];
                        2'd1: dbg_rdata = ri0__sh[sl][15:8];
                        2'd2: dbg_rdata = {5'b0, ri0__sh[sl][18:16]};
                        2'd3: dbg_rdata = {rif0[sl], 3'b000, rcd0[sl], rdn0[sl]};
                    endcase
                end
            end
            4'd8: begin
                sl = dbg_idx[7:3];
                w32 = dbg_idx[2] ? {6'b0, rt1__sh[sl]} : {6'b0, rc1__sh[sl]};
                dbg_rdata = w32[8 * dbg_idx[1:0] +: 8];
            end
            4'd9: begin
                if (dbg_idx < 8'd128) begin
                    sl = dbg_idx[6:2];
                    case (dbg_idx[1:0])
                        2'd0: dbg_rdata = ri1__sh[sl][7:0];
                        2'd1: dbg_rdata = ri1__sh[sl][15:8];
                        2'd2: dbg_rdata = {5'b0, ri1__sh[sl][18:16]};
                        2'd3: dbg_rdata = {rif1[sl], 3'b000, rcd1[sl], rdn1[sl]};
                    endcase
                end
            end
            4'd10: begin
                if (dbg_idx < 8'd24) dbg_rdata = grp[dbg_idx[4:0]];
                else if (dbg_idx < 8'd28) dbg_rdata = gctl[dbg_idx[1:0]];
                else if (dbg_idx == 8'd28) dbg_rdata = {7'b0, irq};
                else if (dbg_idx == 8'd29) dbg_rdata = peek;
                else if (dbg_idx < 8'd46) begin
                    i6 = dbg_idx - 8'd30;
                    case (i6[3:1])
                        3'd0: w16 = o_dry_l;
                        3'd1: w16 = o_dry_r;
                        3'd2: w16 = o_snd_l;
                        3'd3: w16 = o_snd_r;
                        3'd4: w16 = o_rvi_l;
                        3'd5: w16 = o_rvi_r;
                        3'd6: w16 = o_ret_l;
                        3'd7: w16 = o_ret_r;
                    endcase
                    dbg_rdata = i6[0] ? w16[15:8] : w16[7:0];
                end
            end
            default: dbg_rdata = 8'h00;
        endcase
`endif
    end


    // =========================================================================
    // Slot state in LUT-RAM: one write port per array (the write in
    // flight, or the reset's clear sweep), reads merged with the write in flight
    // =========================================================================
    assign busy = busy_r | ini_on;
    always_ff @(posedge clk) begin
        ini_rst_d <= rst_n;
        if (!rst_n && ini_rst_d) ini_n <= 6'd0;
        else if (ini_on)         ini_n <= ini_n + 6'd1;
    end
    always_ff @(posedge clk)
        if (ini_on)        r_mode[ini_n[4:0]] <= 8'h00;
        else if (r_mode_pw) r_mode[r_mode_pa] <= r_mode_pd;
    always_comb r_mode__cur = (r_mode_pw && r_mode_pa == cur) ? r_mode_pd : r_mode[cur];
    always_comb r_mode__icur = (r_mode_pw && r_mode_pa == icur[4:0]) ? r_mode_pd : r_mode[icur[4:0]];
    always_comb r_mode__mx_s = (r_mode_pw && r_mode_pa == mx_s) ? r_mode_pd : r_mode[mx_s];
    always_comb r_mode__pr_fol = (r_mode_pw && r_mode_pa == pr_fol) ? r_mode_pd : r_mode[pr_fol];
    always_comb r_mode__pr_lead = (r_mode_pw && r_mode_pa == pr_lead) ? r_mode_pd : r_mode[pr_lead];
    always_comb r_mode__wslot = (r_mode_pw && r_mode_pa == wslot) ? r_mode_pd : r_mode[wslot];
    always_ff @(posedge clk)
        if (ini_on)        r_conf[ini_n[4:0]] <= 8'h00;
        else if (r_conf_pw) r_conf[r_conf_pa] <= r_conf_pd;
    always_comb r_conf__cur = (r_conf_pw && r_conf_pa == cur) ? r_conf_pd : r_conf[cur];
    always_comb r_conf__icur = (r_conf_pw && r_conf_pa == icur[4:0]) ? r_conf_pd : r_conf[icur[4:0]];
    always_comb r_conf__wslot = (r_conf_pw && r_conf_pa == wslot) ? r_conf_pd : r_conf[wslot];
    always_ff @(posedge clk)
        if (ini_on)        r_shape[ini_n[4:0]] <= 8'h00;
        else if (r_shape_pw) r_shape[r_shape_pa] <= r_shape_pd;
    always_comb r_shape__cur = (r_shape_pw && r_shape_pa == cur) ? r_shape_pd : r_shape[cur];
    always_ff @(posedge clk)
        if (ini_on)        r_aux[ini_n[4:0]] <= 8'h00;
        else if (r_aux_pw) r_aux[r_aux_pa] <= r_aux_pd;
    always_comb r_aux__cur = (r_aux_pw && r_aux_pa == cur) ? r_aux_pd : r_aux[cur];
    always_comb r_aux__icur = (r_aux_pw && r_aux_pa == icur[4:0]) ? r_aux_pd : r_aux[icur[4:0]];
    always_ff @(posedge clk)
        if (ini_on)        r_pitl[ini_n[4:0]] <= 8'hFF;
        else if (r_pitl_pw) r_pitl[r_pitl_pa] <= r_pitl_pd;
    always_comb r_pitl__cur = (r_pitl_pw && r_pitl_pa == cur) ? r_pitl_pd : r_pitl[cur];
    always_ff @(posedge clk)
        if (ini_on)        r_pith[ini_n[4:0]] <= 8'hFF;
        else if (r_pith_pw) r_pith[r_pith_pa] <= r_pith_pd;
    always_comb r_pith__cur = (r_pith_pw && r_pith_pa == cur) ? r_pith_pd : r_pith[cur];
    always_ff @(posedge clk)
        if (ini_on)        hold0[ini_n[4:0]] <= 8'h00;
        else if (hold0_pw) hold0[hold0_pa] <= hold0_pd;
    always_comb hold0__wslot = (hold0_pw && hold0_pa == wslot) ? hold0_pd : hold0[wslot];
    always_ff @(posedge clk)
        if (ini_on)        hold2[ini_n[4:0]] <= 8'h00;
        else if (hold2_pw) hold2[hold2_pa] <= hold2_pd;
    always_comb hold2__wslot = (hold2_pw && hold2_pa == wslot) ? hold2_pd : hold2[wslot];
    always_ff @(posedge clk)
        if (ini_on)        hold3[ini_n[4:0]] <= 8'h00;
        else if (hold3_pw) hold3[hold3_pa] <= hold3_pd;
    always_comb hold3__wslot = (hold3_pw && hold3_pa == wslot) ? hold3_pd : hold3[wslot];
    always_ff @(posedge clk)
        if (ini_on)        hold4[ini_n[4:0]] <= 8'h00;
        else if (hold4_pw) hold4[hold4_pa] <= hold4_pd;
    always_comb hold4__wslot = (hold4_pw && hold4_pa == wslot) ? hold4_pd : hold4[wslot];
    always_ff @(posedge clk)
        if (ini_on)        pha[ini_n[4:0]] <= 27'd0;
        else if (pha_pw) pha[pha_pa] <= pha_pd;
    always_comb pha__cur = (pha_pw && pha_pa == cur) ? pha_pd : pha[cur];
    always_comb pha__icur = (pha_pw && pha_pa == icur[4:0]) ? pha_pd : pha[icur[4:0]];
    always_ff @(posedge clk)
        if (ini_on)        segp[ini_n[4:0]] <= 27'd0;
        else if (segp_pw) segp[segp_pa] <= segp_pd;
    always_comb segp__cur = (segp_pw && segp_pa == cur) ? segp_pd : segp[cur];
    always_ff @(posedge clk)
        if (ini_on)        resp[ini_n[4:0]] <= 27'd0;
        else if (resp_pw) resp[resp_pa] <= resp_pd;
    always_comb resp__cur = (resp_pw && resp_pa == cur) ? resp_pd : resp[cur];
    always_ff @(posedge clk)
        if (ini_on)        rc0[ini_n[4:0]] <= 26'd0;
        else if (rc0_pw) rc0[rc0_pa] <= rc0_pd;
    always_comb rc0__cur = (rc0_pw && rc0_pa == cur) ? rc0_pd : rc0[cur];
    always_ff @(posedge clk)
        if (ini_on)        rt0[ini_n[4:0]] <= 26'd0;
        else if (rt0_pw) rt0[rt0_pa] <= rt0_pd;
    always_comb rt0__cur = (rt0_pw && rt0_pa == cur) ? rt0_pd : rt0[cur];
    always_ff @(posedge clk)
        if (ini_on)        ri0[ini_n[4:0]] <= 19'd0;
        else if (ri0_pw) ri0[ri0_pa] <= ri0_pd;
    always_comb ri0__cur = (ri0_pw && ri0_pa == cur) ? ri0_pd : ri0[cur];
    always_ff @(posedge clk)
        if (ini_on)        rc1[ini_n[4:0]] <= 26'd0;
        else if (rc1_pw) rc1[rc1_pa] <= rc1_pd;
    always_comb rc1__cur = (rc1_pw && rc1_pa == cur) ? rc1_pd : rc1[cur];
    always_ff @(posedge clk)
        if (ini_on)        rt1[ini_n[4:0]] <= 26'd0;
        else if (rt1_pw) rt1[rt1_pa] <= rt1_pd;
    always_comb rt1__cur = (rt1_pw && rt1_pa == cur) ? rt1_pd : rt1[cur];
    always_ff @(posedge clk)
        if (ini_on)        ri1[ini_n[4:0]] <= 19'd0;
        else if (ri1_pw) ri1[ri1_pa] <= ri1_pd;
    always_comb ri1__cur = (ri1_pw && ri1_pa == cur) ? ri1_pd : ri1[cur];
    always_ff @(posedge clk)
        if (ini_on)        st_amp[ini_n[4:0]] <= 32'd0;
        else if (st_amp_pw) st_amp[st_amp_pa] <= st_amp_pd;
    always_comb st_amp__sw_s = (st_amp_pw && st_amp_pa == sw_s) ? st_amp_pd : st_amp[sw_s];
    always_ff @(posedge clk)
        if (ini_on)        st_cut[ini_n[4:0]] <= 32'd0;
        else if (st_cut_pw) st_cut[st_cut_pa] <= st_cut_pd;
    always_comb st_cut__sw_s = (st_cut_pw && st_cut_pa == sw_s) ? st_cut_pd : st_cut[sw_s];
    always_ff @(posedge clk)
        if (ini_on)        st_end[ini_n[4:0]] <= 32'd0;
        else if (st_end_pw) st_end[st_end_pa] <= st_end_pd;
    always_comb st_end__sw_s = (st_end_pw && st_end_pa == sw_s) ? st_end_pd : st_end[sw_s];
    always_ff @(posedge clk)
        if (ini_on)        ps[ini_n[4:0]] <= 16'sd0;
        else if (ps_pw) ps[ps_pa] <= ps_pd;
    always_comb ps__pr_fol = (ps_pw && ps_pa == pr_fol) ? ps_pd : ps[pr_fol];
    always_comb ps__pr_lead = (ps_pw && ps_pa == pr_lead) ? ps_pd : ps[pr_lead];
    always_ff @(posedge clk)
        if (ini_on)        rao[ini_n[4:0]] <= 16'd0;
        else if (rao_pw) rao[rao_pa] <= rao_pd;
    always_comb rao__cur = (rao_pw && rao_pa == cur) ? rao_pd : rao[cur];
    always_ff @(posedge clk)
        if (ini_on)        rds[ini_n[4:0]] <= 8'd0;
        else if (rds_pw) rds[rds_pa] <= rds_pd;
    always_comb rds__cur = (rds_pw && rds_pa == cur) ? rds_pd : rds[cur];
    always_ff @(posedge clk)
        if (ini_on)        fol_first[ini_n[4:0]] <= 16'sd0;
        else if (fol_first_pw) fol_first[fol_first_pa] <= fol_first_pd;
    always_comb fol_first__pr_fol = (fol_first_pw && fol_first_pa == pr_fol) ? fol_first_pd : fol_first[pr_fol];
`ifndef SYNTHESIS
    // the state read-back's view: every slot, merged with the write in flight
    logic [7:0] r_mode__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) r_mode__sh[k] = (r_mode_pw && r_mode_pa == 5'(k)) ? r_mode_pd : r_mode[k];
    logic [7:0] r_conf__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) r_conf__sh[k] = (r_conf_pw && r_conf_pa == 5'(k)) ? r_conf_pd : r_conf[k];
    logic [7:0] r_shape__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) r_shape__sh[k] = (r_shape_pw && r_shape_pa == 5'(k)) ? r_shape_pd : r_shape[k];
    logic [7:0] r_aux__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) r_aux__sh[k] = (r_aux_pw && r_aux_pa == 5'(k)) ? r_aux_pd : r_aux[k];
    logic [7:0] r_pitl__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) r_pitl__sh[k] = (r_pitl_pw && r_pitl_pa == 5'(k)) ? r_pitl_pd : r_pitl[k];
    logic [7:0] r_pith__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) r_pith__sh[k] = (r_pith_pw && r_pith_pa == 5'(k)) ? r_pith_pd : r_pith[k];
    logic [7:0] hold0__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) hold0__sh[k] = (hold0_pw && hold0_pa == 5'(k)) ? hold0_pd : hold0[k];
    logic [7:0] hold2__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) hold2__sh[k] = (hold2_pw && hold2_pa == 5'(k)) ? hold2_pd : hold2[k];
    logic [7:0] hold3__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) hold3__sh[k] = (hold3_pw && hold3_pa == 5'(k)) ? hold3_pd : hold3[k];
    logic [7:0] hold4__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) hold4__sh[k] = (hold4_pw && hold4_pa == 5'(k)) ? hold4_pd : hold4[k];
    logic [26:0] pha__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) pha__sh[k] = (pha_pw && pha_pa == 5'(k)) ? pha_pd : pha[k];
    logic [26:0] segp__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) segp__sh[k] = (segp_pw && segp_pa == 5'(k)) ? segp_pd : segp[k];
    logic [26:0] resp__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) resp__sh[k] = (resp_pw && resp_pa == 5'(k)) ? resp_pd : resp[k];
    logic [25:0] rc0__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) rc0__sh[k] = (rc0_pw && rc0_pa == 5'(k)) ? rc0_pd : rc0[k];
    logic [25:0] rt0__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) rt0__sh[k] = (rt0_pw && rt0_pa == 5'(k)) ? rt0_pd : rt0[k];
    logic [18:0] ri0__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) ri0__sh[k] = (ri0_pw && ri0_pa == 5'(k)) ? ri0_pd : ri0[k];
    logic [25:0] rc1__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) rc1__sh[k] = (rc1_pw && rc1_pa == 5'(k)) ? rc1_pd : rc1[k];
    logic [25:0] rt1__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) rt1__sh[k] = (rt1_pw && rt1_pa == 5'(k)) ? rt1_pd : rt1[k];
    logic [18:0] ri1__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) ri1__sh[k] = (ri1_pw && ri1_pa == 5'(k)) ? ri1_pd : ri1[k];
    logic [31:0] st_amp__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) st_amp__sh[k] = (st_amp_pw && st_amp_pa == 5'(k)) ? st_amp_pd : st_amp[k];
    logic [31:0] st_cut__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) st_cut__sh[k] = (st_cut_pw && st_cut_pa == 5'(k)) ? st_cut_pd : st_cut[k];
    logic [31:0] st_end__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) st_end__sh[k] = (st_end_pw && st_end_pa == 5'(k)) ? st_end_pd : st_end[k];
    logic signed [15:0] ps__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) ps__sh[k] = (ps_pw && ps_pa == 5'(k)) ? ps_pd : ps[k];
    logic [15:0] rao__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) rao__sh[k] = (rao_pw && rao_pa == 5'(k)) ? rao_pd : rao[k];
    logic [7:0] rds__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) rds__sh[k] = (rds_pw && rds_pa == 5'(k)) ? rds_pd : rds[k];
    logic signed [15:0] fol_first__sh [0:31];
    always_comb for (int k = 0; k < 32; k++) fol_first__sh[k] = (fol_first_pw && fol_first_pa == 5'(k)) ? fol_first_pd : fol_first[k];
    // the one case the single write port cannot hold: the tick ([cur]) and the register
    // port ([wslot]) writing one array in the same clock (mt32_la32 never writes a
    // register inside a tick; tb_irqrace's mid-tick ramp writes touch arrays the tick
    // only reads)
    always @(posedge clk) if (r_mode_wt && r_mode_wr) $error("la32: r_mode written by the tick and the register port in one clock");
    always @(posedge clk) if (r_conf_wt && r_conf_wr) $error("la32: r_conf written by the tick and the register port in one clock");
    always @(posedge clk) if (r_shape_wt && r_shape_wr) $error("la32: r_shape written by the tick and the register port in one clock");
    always @(posedge clk) if (r_aux_wt && r_aux_wr) $error("la32: r_aux written by the tick and the register port in one clock");
    always @(posedge clk) if (r_pitl_wt && r_pitl_wr) $error("la32: r_pitl written by the tick and the register port in one clock");
    always @(posedge clk) if (r_pith_wt && r_pith_wr) $error("la32: r_pith written by the tick and the register port in one clock");
    always @(posedge clk) if (hold0_wt && hold0_wr) $error("la32: hold0 written by the tick and the register port in one clock");
    always @(posedge clk) if (hold2_wt && hold2_wr) $error("la32: hold2 written by the tick and the register port in one clock");
    always @(posedge clk) if (hold3_wt && hold3_wr) $error("la32: hold3 written by the tick and the register port in one clock");
    always @(posedge clk) if (hold4_wt && hold4_wr) $error("la32: hold4 written by the tick and the register port in one clock");
    always @(posedge clk) if (pha_wt && pha_wr) $error("la32: pha written by the tick and the register port in one clock");
    always @(posedge clk) if (segp_wt && segp_wr) $error("la32: segp written by the tick and the register port in one clock");
    always @(posedge clk) if (resp_wt && resp_wr) $error("la32: resp written by the tick and the register port in one clock");
    always @(posedge clk) if (rc0_wt && rc0_wr) $error("la32: rc0 written by the tick and the register port in one clock");
    always @(posedge clk) if (rt0_wt && rt0_wr) $error("la32: rt0 written by the tick and the register port in one clock");
    always @(posedge clk) if (ri0_wt && ri0_wr) $error("la32: ri0 written by the tick and the register port in one clock");
    always @(posedge clk) if (rc1_wt && rc1_wr) $error("la32: rc1 written by the tick and the register port in one clock");
    always @(posedge clk) if (rt1_wt && rt1_wr) $error("la32: rt1 written by the tick and the register port in one clock");
    always @(posedge clk) if (ri1_wt && ri1_wr) $error("la32: ri1 written by the tick and the register port in one clock");
    always @(posedge clk) if (st_amp_wt && st_amp_wr) $error("la32: st_amp written by the tick and the register port in one clock");
    always @(posedge clk) if (st_cut_wt && st_cut_wr) $error("la32: st_cut written by the tick and the register port in one clock");
    always @(posedge clk) if (st_end_wt && st_end_wr) $error("la32: st_end written by the tick and the register port in one clock");
    always @(posedge clk) if (ps_wt && ps_wr) $error("la32: ps written by the tick and the register port in one clock");
    always @(posedge clk) if (rao_wt && rao_wr) $error("la32: rao written by the tick and the register port in one clock");
    always @(posedge clk) if (rds_wt && rds_wr) $error("la32: rds written by the tick and the register port in one clock");
    always @(posedge clk) if (fol_first_wt && fol_first_wr) $error("la32: fol_first written by the tick and the register port in one clock");
`endif

endmodule

`default_nettype wire
