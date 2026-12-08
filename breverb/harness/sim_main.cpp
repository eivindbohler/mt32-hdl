// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler
//
// Derived from the reverb emulation in Munt's mt32emu library,
// https://github.com/munt/munt, as the test bench of the specification in this
// bundle, which was written from Munt's source code:
//   Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
//   Copyright (C) 2011-2022 Dean Beeler, Jerome Fisher, Sergey V. Mikayev
//
// The two indented lines come from mt32emu/src/BReverbModel.cpp at Munt commit
// 4e5cc40cd1f70ff5fc0a37b76adf44cf23362397. This test bench checks a design
// against output that Munt's code produced.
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
// BReverb verification harness.
//
// Drives every pin of the module contract described in README.md, paces the
// design one sample-tick per 768-clock frame, replays the vector corpus in
// ../vectors/ and reports pass or fail per case.
//
// Self-contained: the JSON reader, the stimulus generators and the SHA-256
// used for the wet-stream digest are all below.  Verilator 5.x and a C++17
// compiler are the only requirements.  Everything here was written for this
// harness.
// =============================================================================

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cctype>
#include <string>
#include <vector>
#include <map>
#include <memory>
#include <algorithm>
#include <dirent.h>

#include "verilated.h"
#include "Vbreverb.h"

// -----------------------------------------------------------------------------
// SHA-256
// -----------------------------------------------------------------------------
namespace sha {

struct Ctx { uint32_t h[8]; uint64_t len; uint8_t buf[64]; size_t n; };

static const uint32_t K[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,
    0x923f82a4u,0xab1c5ed5u,0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,
    0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,0xe49b69c1u,0xefbe4786u,
    0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,
    0x06ca6351u,0x14292967u,0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,
    0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,0xa2bfe8a1u,0xa81a664bu,
    0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,
    0x5b9cca4fu,0x682e6ff3u,0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,
    0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u };

static inline uint32_t ror(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

static void block(Ctx& c, const uint8_t* p)
{
    uint32_t w[64];
    for (int i = 0; i < 16; i++)
        w[i] = (uint32_t)p[4*i] << 24 | (uint32_t)p[4*i+1] << 16 |
               (uint32_t)p[4*i+2] << 8 | (uint32_t)p[4*i+3];
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ror(w[i-15],7) ^ ror(w[i-15],18) ^ (w[i-15] >> 3);
        uint32_t s1 = ror(w[i-2],17) ^ ror(w[i-2],19) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint32_t a=c.h[0],b=c.h[1],cc=c.h[2],d=c.h[3],e=c.h[4],f=c.h[5],g=c.h[6],h=c.h[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = ror(e,6) ^ ror(e,11) ^ ror(e,25);
        uint32_t ch = (e & f) ^ (~e & g);
        uint32_t t1 = h + S1 + ch + K[i] + w[i];
        uint32_t S0 = ror(a,2) ^ ror(a,13) ^ ror(a,22);
        uint32_t mj = (a & b) ^ (a & cc) ^ (b & cc);
        uint32_t t2 = S0 + mj;
        h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
    }
    c.h[0]+=a; c.h[1]+=b; c.h[2]+=cc; c.h[3]+=d;
    c.h[4]+=e; c.h[5]+=f; c.h[6]+=g; c.h[7]+=h;
}

static void init(Ctx& c)
{
    c.h[0]=0x6a09e667u; c.h[1]=0xbb67ae85u; c.h[2]=0x3c6ef372u; c.h[3]=0xa54ff53au;
    c.h[4]=0x510e527fu; c.h[5]=0x9b05688cu; c.h[6]=0x1f83d9abu; c.h[7]=0x5be0cd19u;
    c.len = 0; c.n = 0;
}

static void update(Ctx& c, const uint8_t* p, size_t n)
{
    c.len += n;
    while (n) {
        size_t k = std::min(n, sizeof(c.buf) - c.n);
        memcpy(c.buf + c.n, p, k);
        c.n += k; p += k; n -= k;
        if (c.n == 64) { block(c, c.buf); c.n = 0; }
    }
}

static std::string final(Ctx& c)
{
    uint64_t bits = c.len * 8;
    uint8_t pad = 0x80;
    update(c, &pad, 1);
    uint8_t z = 0;
    while (c.n != 56) update(c, &z, 1);
    uint8_t l[8];
    for (int i = 0; i < 8; i++) l[i] = (uint8_t)(bits >> (56 - 8*i));
    c.len -= 8;
    update(c, l, 8);
    char out[65];
    for (int i = 0; i < 8; i++) snprintf(out + i*8, 9, "%08x", c.h[i]);
    return std::string(out, 64);
}

}  // namespace sha

// -----------------------------------------------------------------------------
// JSON
// -----------------------------------------------------------------------------
struct JV;
using JPtr = std::shared_ptr<JV>;

struct JV {
    enum Kind { NUL, BOOL, NUM, STR, ARR, OBJ } kind = NUL;
    bool b = false;
    double num = 0;
    std::string str;
    std::vector<JPtr> arr;
    std::vector<std::pair<std::string, JPtr>> obj;

    const JPtr* find(const std::string& k) const {
        for (auto& e : obj) if (e.first == k) return &e.second;
        return nullptr;
    }
    bool has(const std::string& k) const { return find(k) != nullptr; }
    const JV& at(const std::string& k) const { return *(*find(k)); }
};

struct JParser {
    const char* p; const char* end; std::string err;
    void ws() { while (p < end && (*p==' '||*p=='\t'||*p=='\n'||*p=='\r')) p++; }
    JPtr parse() {
        ws();
        if (p >= end) { err = "empty"; return nullptr; }
        char c = *p;
        if (c == '{') return object();
        if (c == '[') return array();
        if (c == '"') { auto v = std::make_shared<JV>(); v->kind = JV::STR;
                        if (!string(v->str)) return nullptr; return v; }
        if (c == 't' || c == 'f') {
            auto v = std::make_shared<JV>(); v->kind = JV::BOOL;
            if (end - p >= 4 && !strncmp(p, "true", 4)) { v->b = true; p += 4; return v; }
            if (end - p >= 5 && !strncmp(p, "false", 5)) { v->b = false; p += 5; return v; }
            err = "bad literal"; return nullptr;
        }
        if (c == 'n') {
            if (end - p >= 4 && !strncmp(p, "null", 4)) { p += 4; return std::make_shared<JV>(); }
            err = "bad literal"; return nullptr;
        }
        return number();
    }
    JPtr number() {
        const char* s = p;
        if (p < end && (*p == '-' || *p == '+')) p++;
        while (p < end && (isdigit((unsigned char)*p) || *p=='.' || *p=='e' ||
                           *p=='E' || *p=='-' || *p=='+')) p++;
        if (s == p) { err = "bad number"; return nullptr; }
        auto v = std::make_shared<JV>();
        v->kind = JV::NUM; v->num = strtod(std::string(s, p - s).c_str(), nullptr);
        return v;
    }
    bool string(std::string& out) {
        if (p >= end || *p != '"') { err = "expected string"; return false; }
        p++;
        while (p < end && *p != '"') {
            if (*p == '\\') {
                p++;
                if (p >= end) { err = "bad escape"; return false; }
                char e = *p++;
                switch (e) {
                    case 'n': out += '\n'; break; case 't': out += '\t'; break;
                    case 'r': out += '\r'; break; case 'b': out += '\b'; break;
                    case 'f': out += '\f'; break; default: out += e; break;
                }
            } else out += *p++;
        }
        if (p >= end) { err = "unterminated string"; return false; }
        p++; return true;
    }
    JPtr array() {
        auto v = std::make_shared<JV>(); v->kind = JV::ARR;
        p++; ws();
        if (p < end && *p == ']') { p++; return v; }
        for (;;) {
            auto e = parse(); if (!e) return nullptr;
            v->arr.push_back(e); ws();
            if (p < end && *p == ',') { p++; ws(); continue; }
            if (p < end && *p == ']') { p++; return v; }
            err = "expected , or ]"; return nullptr;
        }
    }
    JPtr object() {
        auto v = std::make_shared<JV>(); v->kind = JV::OBJ;
        p++; ws();
        if (p < end && *p == '}') { p++; return v; }
        for (;;) {
            std::string k; ws();
            if (!string(k)) return nullptr;
            ws();
            if (p >= end || *p != ':') { err = "expected :"; return nullptr; }
            p++;
            auto e = parse(); if (!e) return nullptr;
            v->obj.emplace_back(k, e); ws();
            if (p < end && *p == ',') { p++; continue; }
            if (p < end && *p == '}') { p++; return v; }
            err = "expected , or }"; return nullptr;
        }
    }
};

static long long jint(const JV& v, long long dflt = 0)
{
    if (v.kind == JV::NUM) return (long long)v.num;
    if (v.kind == JV::STR) return (long long)strtoll(v.str.c_str(), nullptr, 0);
    if (v.kind == JV::BOOL) return v.b ? 1 : 0;
    return dflt;
}
static long long jget(const JV& o, const char* k, long long dflt)
{ return o.has(k) ? jint(o.at(k), dflt) : dflt; }

// -----------------------------------------------------------------------------
// stimulus generators — README.md §4 defines each of these exactly.  The
// harness reconstructs every input sample from the vector's "stimulus" object
// alone; no sample of any stimulus is stored anywhere but the vector.
// -----------------------------------------------------------------------------
struct Stim {
    std::string kind = "zero";
    long at = 0, l = 0, r = 0;
    long period = 2, high = 1, hi = 32767, lo = -32768;
    std::vector<long> pl, pr;
    uint32_t seed = 1, x = 1;
    int shift = 0;
    long bias = 0;

    static inline int16_t wrap16(int32_t v) { return (int16_t)(uint16_t)(uint32_t)v; }
    void rewind() { x = seed ? seed : 1u; }
    static inline uint32_t xs32(uint32_t& s) {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s;
    }
    bool load(const JV& s, std::string& why) {
        kind = s.has("kind") ? s.at("kind").str : std::string("zero");
        at = jget(s, "at", 0); l = jget(s, "l", 0); r = jget(s, "r", 0);
        period = jget(s, "period", 2); high = jget(s, "high", 1);
        hi = jget(s, "hi", 32767); lo = jget(s, "lo", -32768);
        seed = (uint32_t)jget(s, "seed", 1);
        shift = (int)jget(s, "shift", 0); bias = jget(s, "bias", 0);
        if (s.has("in_l")) for (auto& v : s.at("in_l").arr) pl.push_back(jint(*v));
        if (s.has("in_r")) for (auto& v : s.at("in_r").arr) pr.push_back(jint(*v));
        if (period < 1) period = 1;
        if ((kind == "pattern" || kind == "verbatim") && (pl.empty() || pr.empty())) {
            why = kind + " stimulus without in_l / in_r"; return false;
        }
        static const char* known[] = {"zero","impulse","const","step","square",
                                      "pattern","verbatim","noise", nullptr};
        for (int i = 0; known[i]; i++) if (kind == known[i]) { rewind(); return true; }
        why = "unknown stimulus kind '" + kind + "'";
        return false;
    }
    void next(long t, int16_t& L, int16_t& R) {
        if (kind == "zero")    { L = 0; R = 0; return; }
        if (kind == "impulse") { bool h = (t == at); L = h?(int16_t)l:0; R = h?(int16_t)r:0; return; }
        if (kind == "const")   { L = (int16_t)l; R = (int16_t)r; return; }
        if (kind == "step")    { bool h = (t >= at); L = h?(int16_t)l:0; R = h?(int16_t)r:0; return; }
        if (kind == "square")  { bool h = ((t % period) < high);
                                 L = R = (int16_t)(h ? hi : lo); return; }
        if (kind == "pattern") { L = (int16_t)pl[(size_t)(t % (long)pl.size())];
                                 R = (int16_t)pr[(size_t)(t % (long)pr.size())]; return; }
        if (kind == "verbatim"){ L = (int16_t)pl[(size_t)t]; R = (int16_t)pr[(size_t)t]; return; }
        if (kind == "noise") {
            uint32_t a = xs32(x), b = xs32(x);
            int16_t va = (int16_t)(uint16_t)(a & 0xFFFFu);
            int16_t vb = (int16_t)(uint16_t)(b & 0xFFFFu);
            L = wrap16(((int32_t)va >> shift) + (int32_t)bias);
            R = wrap16(((int32_t)vb >> shift) + (int32_t)bias);
            return;
        }
        L = 0; R = 0;
    }
};

// -----------------------------------------------------------------------------
// the frame contract (README.md §3)
// -----------------------------------------------------------------------------
static const int FRAME_CLOCKS  = 768;   // exactly, every frame
static const int PRM_CYCLE     = 208;   // prm_wr lands here, past the budget
static const int RESET_CLOCKS  = 8;
static int       LATENCY_BUDGET = 200;  // tick -> wet_valid, in clocks

struct Options {
    std::vector<std::string> files;
    long max_ticks = 0;
    bool verbose = false, quiet = false, stop_on_fail = false;
};

struct Event { long tick; bool reset; int mode, time_p, level; };

struct Bench {
    Vbreverb* dut;
    long clocks = 0;

    Bench() {
        dut = new Vbreverb;
        dut->clk = 0; dut->rst_n = 0; dut->cm32l = 0; dut->tick = 0;
        dut->mode = 0; dut->time_p = 0; dut->level = 0; dut->prm_wr = 0;
        dut->in_l = 0; dut->in_r = 0;
        dut->eval();
    }
    ~Bench() { dut->final(); delete dut; }

    // one clock; returns after the posedge has been evaluated
    void clk1() {
        dut->clk = 0; dut->eval();
        dut->clk = 1; dut->eval();
        clocks++;
    }
    void hard_reset(int cm) {
        dut->cm32l = cm;
        dut->rst_n = 0; dut->tick = 0; dut->prm_wr = 0;
        dut->in_l = 0; dut->in_r = 0;
        for (int i = 0; i < RESET_CLOCKS; i++) clk1();
        dut->rst_n = 1;
    }
};

struct Observed {
    std::vector<int16_t> wl, wr;
    std::string sha, stim_sha;
    long worst_latency = 0;
    long ticks_run = 0;
};

// -----------------------------------------------------------------------------
// case execution
// -----------------------------------------------------------------------------
static bool run_case(Bench& b, const JV& c, Observed& ob, std::string& why)
{
    int cm = (c.has("set") && c.at("set").str == "cm32l") ? 1 : 0;
    long ticks = jget(c, "ticks", 0);

    std::vector<Event> evs;
    if (c.has("events"))
        for (auto& e : c.at("events").arr)
            evs.push_back(Event{ jget(*e, "tick", 0), jget(*e, "reset", 0) != 0,
                                 (int)jget(*e, "mode", 0), (int)jget(*e, "time", 0),
                                 (int)jget(*e, "level", 0) });
    if (evs.empty() || evs[0].tick != 0) {
        why = "no parameter event at tick 0"; return false;
    }

    Stim st;
    if (c.has("stimulus")) { if (!st.load(c.at("stimulus"), why)) return false; }
    else st.rewind();
    if (st.kind == "verbatim" &&
        ((long)st.pl.size() != ticks || (long)st.pr.size() != ticks)) {
        why = "verbatim stimulus length != ticks"; return false;
    }

    ob.wl.assign((size_t)ticks, 0);
    ob.wr.assign((size_t)ticks, 0);
    sha::Ctx dig; sha::init(dig);
    sha::Ctx sdig; sha::init(sdig);

    // ---- power-up -------------------------------------------------------
    b.hard_reset(cm);

    size_t ei = 0;
    bool pending_param = false;
    Event pending{};

    // A parameter application always happens in the frame BEFORE the tick it
    // takes effect on, so the corpus never enters the post-recreation window
    // (topology.md 5.7.4).  The pre-frame below carries the tick-0 write.
    auto issue_frame = [&](bool with_tick, long t, bool want_param,
                           const Event& pe) -> bool {
        int16_t xl = 0, xr = 0;
        if (with_tick) {
            st.next(t, xl, xr);
            uint8_t sb[4] = { (uint8_t)((uint16_t)xl & 0xFF), (uint8_t)(((uint16_t)xl >> 8) & 0xFF),
                              (uint8_t)((uint16_t)xr & 0xFF), (uint8_t)(((uint16_t)xr >> 8) & 0xFF) };
            sha::update(sdig, sb, 4);
        }
        long vcount = 0, latency = -1;
        int16_t gl = 0, gr = 0;
        for (int cyc = 0; cyc < FRAME_CLOCKS; cyc++) {
            b.dut->tick   = (with_tick && cyc == 0) ? 1 : 0;
            b.dut->in_l   = with_tick ? xl : 0;
            b.dut->in_r   = with_tick ? xr : 0;
            b.dut->prm_wr = (want_param && cyc == PRM_CYCLE) ? 1 : 0;
            if (want_param && cyc >= PRM_CYCLE) {
                b.dut->mode   = pe.mode;
                b.dut->time_p = pe.time_p;
                b.dut->level  = pe.level;
            }
            b.clk1();
            if (b.dut->wet_valid) {
                vcount++;
                if (vcount == 1) {
                    latency = cyc;         // clocks from the tick strobe
                    gl = (int16_t)b.dut->wet_l;
                    gr = (int16_t)b.dut->wet_r;
                }
            }
        }
        b.dut->tick = 0; b.dut->prm_wr = 0;
        if (!with_tick) {
            // a pre-frame carries no tick; a design must not invent a wet_valid
            if (vcount != 0) {
                char buf[160];
                snprintf(buf, sizeof buf,
                         "wet_valid asserted %ld time(s) in a frame with no tick",
                         vcount);
                why = buf; return false;
            }
            return true;
        }
        if (vcount != 1) {
            char buf[160];
            snprintf(buf, sizeof buf,
                     "tick %ld: wet_valid asserted %ld time(s) in the frame "
                     "(exactly one is required, on every tick, including during "
                     "any mute or recreation activity)", t, vcount);
            why = buf; return false;
        }
        if (latency > LATENCY_BUDGET) {
            char buf[160];
            snprintf(buf, sizeof buf,
                     "tick %ld: wet_valid came %ld clocks after the tick "
                     "(budget %d)", t, latency, LATENCY_BUDGET);
            why = buf; return false;
        }
        if (latency > ob.worst_latency) ob.worst_latency = latency;
        if (b.dut->busy) {
            char buf[128];
            snprintf(buf, sizeof buf,
                     "tick %ld: busy still high at the end of the frame", t);
            why = buf; return false;
        }
        ob.wl[(size_t)t] = gl;
        ob.wr[(size_t)t] = gr;
        uint8_t bb[4] = { (uint8_t)((uint16_t)gl & 0xFF), (uint8_t)(((uint16_t)gl >> 8) & 0xFF),
                          (uint8_t)((uint16_t)gr & 0xFF), (uint8_t)(((uint16_t)gr >> 8) & 0xFF) };
        sha::update(dig, bb, 4);
        ob.ticks_run++;
        return true;
    };

    for (long t = 0; t < ticks; t++) {
        // any event landing on this tick is applied in the preceding frame
        pending_param = false;
        while (ei < evs.size() && evs[ei].tick == t) {
            pending = evs[ei]; pending_param = true; ei++;
        }
        if (pending_param && pending.reset) {
            b.hard_reset(cm);
        }
        if (pending_param) {
            if (!issue_frame(false, 0, true, pending)) return false;
        }
        if (!issue_frame(true, t, false, pending)) return false;
    }
    ob.sha      = sha::final(dig);
    ob.stim_sha = sha::final(sdig);
    return true;
}

// -----------------------------------------------------------------------------
// comparison
// -----------------------------------------------------------------------------
struct Report { std::vector<std::string> bad; };

static void cmp_span(Report& r, const char* what, long at, const JV& wl,
                     const JV& wr, const Observed& ob)
{
    for (size_t i = 0; i < wl.arr.size(); i++) {
        long t = at + (long)i;
        if (t >= (long)ob.wl.size()) break;
        int16_t el = (int16_t)jint(*wl.arr[i]);
        int16_t er = (int16_t)jint(*wr.arr[i]);
        if (ob.wl[(size_t)t] != el || ob.wr[(size_t)t] != er) {
            char buf[192];
            snprintf(buf, sizeof buf,
                     "%s: tick %ld  want (%d, %d)  got (%d, %d)",
                     what, t, el, er, ob.wl[(size_t)t], ob.wr[(size_t)t]);
            r.bad.push_back(buf);
            return;                        // first mismatch per span is enough
        }
    }
}

static bool STIM_ONLY = false;

static void compare(Report& r, const JV& exp, const Observed& ob)
{
    long want_ticks = jget(exp, "ticks", -1);
    if (want_ticks >= 0 && want_ticks != ob.ticks_run) {
        char buf[96];
        snprintf(buf, sizeof buf, "ticks: want %ld got %ld", want_ticks, ob.ticks_run);
        r.bad.push_back(buf);
        return;
    }
    // The stimulus digest is over the harness's OWN reconstruction of the
    // input stream from the vector's "stimulus" object.  It fails only when a
    // harness rebuilds the stimulus wrongly, so it separates "the design is
    // wrong" from "the test bench fed it the wrong samples".
    if (exp.has("stim_sha256")) {
        const std::string& want = exp.at("stim_sha256").str;
        if (want != ob.stim_sha)
            r.bad.push_back("stim_sha256: want " + want + " got " + ob.stim_sha +
                            "  (STIMULUS reconstruction is wrong, not the design)");
    }
    if (STIM_ONLY) return;
    if (exp.has("wet_l") && exp.has("wet_r"))
        cmp_span(r, "wet", 0, exp.at("wet_l"), exp.at("wet_r"), ob);
    if (exp.has("head_l") && exp.has("head_r"))
        cmp_span(r, "head", 0, exp.at("head_l"), exp.at("head_r"), ob);
    if (exp.has("windows"))
        for (auto& w : exp.at("windows").arr)
            cmp_span(r, "window", jget(*w, "at", 0), w->at("wet_l"), w->at("wet_r"), ob);
    if (exp.has("wet_sha256")) {
        const std::string& want = exp.at("wet_sha256").str;
        if (want != ob.sha)
            r.bad.push_back("wet_sha256: want " + want + " got " + ob.sha +
                            "  (the full wet stream differs somewhere outside "
                            "the verbatim spans)");
    }
}

// -----------------------------------------------------------------------------
// main
// -----------------------------------------------------------------------------
static bool ends_with(const std::string& s, const char* suf)
{
    size_t n = strlen(suf);
    return s.size() >= n && !s.compare(s.size() - n, n, suf);
}

static void list_files(const std::string& path, std::vector<std::string>& out)
{
    DIR* d = opendir(path.c_str());
    if (!d) { if (ends_with(path, ".jsonl")) out.push_back(path); return; }
    std::vector<std::string> names;
    while (struct dirent* e = readdir(d)) {
        std::string n = e->d_name;
        if (ends_with(n, ".jsonl")) names.push_back(path + "/" + n);
    }
    closedir(d);
    std::sort(names.begin(), names.end());
    out.insert(out.end(), names.begin(), names.end());
}

int main(int argc, char** argv)
{
    Verilated::commandArgs(argc, argv);
    Options o;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-v") o.verbose = true;
        else if (a == "-q") o.quiet = true;
        else if (a == "--stop-on-fail") o.stop_on_fail = true;
        else if (a == "--stim-only") STIM_ONLY = true;
        else if (a == "--max-ticks" && i + 1 < argc) o.max_ticks = atol(argv[++i]);
        else if (a == "--budget" && i + 1 < argc) LATENCY_BUDGET = atoi(argv[++i]);
        else if (a.size() && a[0] == '+') continue;       // verilator plusarg
        else if (a.size() && a[0] == '-') { fprintf(stderr, "unknown option %s\n", argv[i]); return 2; }
        else list_files(a, o.files);
    }
    if (o.files.empty()) {
        fprintf(stderr, "usage: Vbreverb <dir-or-file.jsonl> [...] "
                        "[--max-ticks N] [--budget N] [-v] [-q] [--stop-on-fail]\n");
        return 2;
    }

    long pass = 0, fail = 0, skip = 0, err = 0, worst = 0;
    std::string worst_case;
    std::vector<std::string> failures;

    for (auto& path : o.files) {
        FILE* f = fopen(path.c_str(), "rb");
        if (!f) { fprintf(stderr, "cannot open %s\n", path.c_str()); err++; continue; }
        std::string body;
        char buf[65536];
        size_t n;
        while ((n = fread(buf, 1, sizeof buf, f)) > 0) body.append(buf, n);
        fclose(f);

        size_t pos = 0;
        while (pos < body.size()) {
            size_t nl = body.find('\n', pos);
            if (nl == std::string::npos) nl = body.size();
            std::string line = body.substr(pos, nl - pos);
            pos = nl + 1;
            if (line.empty()) continue;

            JParser jp{line.c_str(), line.c_str() + line.size(), ""};
            JPtr root = jp.parse();
            if (!root || root->kind != JV::OBJ) {
                fprintf(stderr, "ERROR %s: bad JSON (%s)\n", path.c_str(), jp.err.c_str());
                err++; continue;
            }
            const JV& c = *root;
            std::string id = c.has("id") ? c.at("id").str : std::string("?");
            long ticks = jget(c, "ticks", 0);
            if (o.max_ticks && ticks > o.max_ticks) {
                if (o.verbose) printf("SKIP %-40s (%ld ticks)\n", id.c_str(), ticks);
                skip++; continue;
            }

            Bench b;
            Observed ob;
            std::string why;
            if (!run_case(b, c, ob, why)) {
                printf("FAIL %-40s  %s\n", id.c_str(), why.c_str());
                failures.push_back(id);
                fail++;
                if (o.stop_on_fail) goto done;
                continue;
            }
            if (ob.worst_latency > worst) { worst = ob.worst_latency; worst_case = id; }

            Report r;
            if (c.has("expect")) compare(r, c.at("expect"), ob);
            else r.bad.push_back("case has no \"expect\" object");

            if (r.bad.empty()) {
                pass++;
                if (o.verbose)
                    printf("PASS %-40s  %ld ticks, worst tick->wet_valid %ld clk\n",
                           id.c_str(), ob.ticks_run, ob.worst_latency);
            } else {
                fail++;
                failures.push_back(id);
                if (!o.quiet) {
                    printf("FAIL %-40s\n", id.c_str());
                    for (size_t k = 0; k < r.bad.size() && k < 4; k++)
                        printf("       %s\n", r.bad[k].c_str());
                }
                if (o.stop_on_fail) goto done;
            }
        }
    }
done:
    printf("\n%ld pass, %ld fail, %ld skip, %ld error\n", pass, fail, skip, err);
    printf("worst tick -> wet_valid latency: %ld clocks (budget %d)%s%s\n",
           worst, LATENCY_BUDGET,
           worst_case.empty() ? "" : "   in ", worst_case.c_str());
    if (fail && !o.quiet) {
        printf("failed cases:");
        for (size_t i = 0; i < failures.size() && i < 12; i++)
            printf(" %s", failures[i].c_str());
        if (failures.size() > 12) printf(" ... (%zu total)", failures.size());
        printf("\n");
    }
    return (fail || err) ? 1 : 0;
}
