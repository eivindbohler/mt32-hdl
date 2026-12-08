// SPDX-License-Identifier: GPL-2.0-or-later
//
// Copyright (C) 2026 Eivind Bøhler
//
// Derived from the LA32 emulation in Munt's mt32emu library,
// https://github.com/munt/munt, as the test bench of the specification in this
// bundle, which was written from Munt's source code:
//   Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
//   Copyright (C) 2011-2026 Dean Beeler, Jerome Fisher, Sergey V. Mikayev
//
// The two indented lines come from mt32emu/src/LA32WaveGenerator.cpp at Munt
// commit 4e5cc40cd1f70ff5fc0a37b76adf44cf23362397. WORD_BIT_ORDER and
// load_wave_rom are a translation of Munt's Synth.cpp, lines 656 to 672.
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
// Verification harness for the module contract in ../port-contract.md.
//
// It drives every pin, serves the wave-memory fetch port, issues host register
// accesses, paces the design one sample-tick at a time, replays the vector
// corpus in ../vectors/ and reports pass or fail per case.
//
// Self-contained: the JSON reader and the SHA-256 used for the state and
// stream digests are below.  Verilator 5.x and a C++17 compiler are the only
// requirements.
// =============================================================================

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cctype>
#include <string>
#include <vector>
#include <array>
#include <map>
#include <memory>
#include <algorithm>

#include "verilated.h"
#include "Vla32_chip.h"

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
    c.len -= 8;                       // the length bytes are not message data
    update(c, l, 8);
    char out[65];
    for (int i = 0; i < 8; i++) snprintf(out + i*8, 9, "%08x", c.h[i]);
    return std::string(out, 64);
}

static std::string hex(const std::vector<uint8_t>& v)
{
    Ctx c; init(c);
    if (!v.empty()) update(c, v.data(), v.size());
    return final(c);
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
    const char* p;
    const char* end;
    std::string err;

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
        v->kind = JV::NUM;
        v->num = strtod(std::string(s, p - s).c_str(), nullptr);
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
                    case 'n': out += '\n'; break;
                    case 't': out += '\t'; break;
                    case 'r': out += '\r'; break;
                    case 'b': out += '\b'; break;
                    case 'f': out += '\f'; break;
                    case 'u': {
                        if (end - p < 4) { err = "bad \\u"; return false; }
                        unsigned cp = (unsigned)strtoul(std::string(p, 4).c_str(), nullptr, 16);
                        p += 4;
                        if (cp < 0x80) out += (char)cp;
                        else if (cp < 0x800) {
                            out += (char)(0xC0 | (cp >> 6));
                            out += (char)(0x80 | (cp & 0x3F));
                        } else {
                            out += (char)(0xE0 | (cp >> 12));
                            out += (char)(0x80 | ((cp >> 6) & 0x3F));
                            out += (char)(0x80 | (cp & 0x3F));
                        }
                        break;
                    }
                    default: out += e; break;
                }
            } else out += *p++;
        }
        if (p >= end) { err = "unterminated string"; return false; }
        p++;
        return true;
    }

    JPtr array() {
        auto v = std::make_shared<JV>(); v->kind = JV::ARR;
        p++; ws();
        if (p < end && *p == ']') { p++; return v; }
        for (;;) {
            auto e = parse();
            if (!e) return nullptr;
            v->arr.push_back(e);
            ws();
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
            std::string k;
            ws();
            if (!string(k)) return nullptr;
            ws();
            if (p >= end || *p != ':') { err = "expected :"; return nullptr; }
            p++;
            auto e = parse();
            if (!e) return nullptr;
            v->obj.emplace_back(k, e);
            ws();
            if (p < end && *p == ',') { p++; continue; }
            if (p < end && *p == '}') { p++; return v; }
            err = "expected , or }"; return nullptr;
        }
    }
};

static bool jint(const JV& v, long long& out)
{
    if (v.kind == JV::NUM) { out = (long long)v.num; return true; }
    if (v.kind == JV::STR) { out = (long long)strtoll(v.str.c_str(), nullptr, 0); return true; }
    return false;
}
static long long jint(const JV& v) { long long x = 0; jint(v, x); return x; }

// -----------------------------------------------------------------------------
// the canonical state image (../vectors/README.md §5.1)
// -----------------------------------------------------------------------------

struct Region { int sel; int len; };
static const Region REGIONS[] = {
    {0, 256}, {1, 128}, {2, 256}, {3, 256}, {4, 192}, {5, 128},
    {6, 256}, {7, 128}, {8, 256}, {9, 128}, {10, 46} };
static const int NREGION = 11;
static const int IMAGE_BYTES = 2030;

// byte offsets of the regions inside the image
static int region_base(int r)
{
    int b = 0;
    for (int i = 0; i < r; i++) b += REGIONS[i].len;
    return b;
}

// -----------------------------------------------------------------------------
// harness
// -----------------------------------------------------------------------------

static const int RESET_CYCLES = 4;
static const int INIT_LIMIT   = 65536;
static const int TICK_LIMIT   = 65536;     // clk cycles per sample-tick
static const int ACK_LIMIT    = 4096;
static const int AUTOREAD_MAX = 96;        // one per slot per class

struct Options {
    std::string path;
    std::string wave1, wave2;
    int wm_latency = 0;
    int verbose = 0;
    bool stop_on_fail = false;
    bool allow_skip = false;
    long long max_ticks = 0;
};

struct Observed {
    std::vector<uint8_t> state;
    std::string state_sha, stream_sha, fetch_sha;
    long long ticks_run = 0;
    std::vector<std::array<int,4>> streams, aux;
    int irq = 0;
    long long irq_rises = 0;
    std::vector<long long> irq_at;
    std::vector<int> status_reads;
    long long fetches = 0;
    std::vector<long long> fetch_head;
    std::vector<std::string> ck_sha;
    std::vector<long long> ck_at, ck_reads, ck_fetch;
};

class Bench {
public:
    Bench(Vla32_chip* dut, const Options& o) : d(dut), opt(o) {}

    Vla32_chip* d;
    const Options& opt;
    std::vector<uint16_t> wave;
    int wm_wait = 0;
    Observed* ob = nullptr;
    sha::Ctx stream_h, fetch_h;
    std::string fault;
    bool keep_streams = false;

    void tick_clk() {
        // --- serve the wave-memory fetch port ----------------------------
        if (d->wm_req) {
            if (wm_wait >= opt.wm_latency) {
                size_t a = (size_t)d->wm_addr;
                d->wm_data = a < wave.size() ? wave[a] : 0;
                d->wm_ack = 1;
            } else {
                wm_wait++;
                d->wm_ack = 0;
            }
        } else {
            wm_wait = 0;
            d->wm_ack = 0;
        }
        bool served = d->wm_req && d->wm_ack;
        long long addr = (long long)d->wm_addr;

        d->clk = 0; d->eval();
        d->clk = 1; d->eval();

        if (served) {
            wm_wait = 0;
            ob->fetches++;
            uint8_t b[3] = { (uint8_t)(addr & 0xFF), (uint8_t)((addr >> 8) & 0xFF),
                             (uint8_t)((addr >> 16) & 0x07) };
            sha::update(fetch_h, b, 3);
            if (ob->fetch_head.size() < 32) ob->fetch_head.push_back(addr);
        }
    }

    void reset(int gen2) {
        d->gen2 = gen2 ? 1 : 0;
        d->rst_n = 0;
        d->r_req = 0; d->r_we = 0; d->r_addr = 0; d->r_wdata = 0;
        d->tick = 0; d->dbg_sel = 0; d->dbg_idx = 0;
        d->rvout_l = 0; d->rvout_r = 0;
        for (int i = 0; i < RESET_CYCLES; i++) tick_clk();
        d->rst_n = 1;
        int n = 0;
        while (d->busy && n < INIT_LIMIT) { tick_clk(); n++; }
        if (n >= INIT_LIMIT) fault = "the design did not release busy after reset";
    }

    bool reg_op(bool we, int addr, uint8_t wdata, uint8_t* rdata) {
        d->r_req = 1; d->r_we = we ? 1 : 0;
        d->r_addr = addr & 0x1FF; d->r_wdata = wdata;
        int n = 0;
        d->eval();
        while (!d->r_ack && n < ACK_LIMIT) { tick_clk(); n++; }
        if (n >= ACK_LIMIT) { fault = "the register port never acknowledged"; return false; }
        if (rdata) *rdata = d->r_rdata;
        tick_clk();
        d->r_req = 0; d->r_we = 0;
        return true;
    }

    bool run_tick() {
        int n = 0;
        while (d->busy && n < TICK_LIMIT) { tick_clk(); n++; }
        if (n >= TICK_LIMIT) { fault = "busy never released before a sample-tick"; return false; }
        d->tick = 1;
        tick_clk();
        d->tick = 0;
        n = 0;
        while (!d->s_valid && n < TICK_LIMIT) { tick_clk(); n++; }
        if (n >= TICK_LIMIT) { fault = "s_valid did not arrive within the tick watchdog"; return false; }
        int v[8] = { (int16_t)d->dry_l, (int16_t)d->dry_r,
                     (int16_t)d->send_l, (int16_t)d->send_r,
                     (int16_t)d->rvin_l, (int16_t)d->rvin_r,
                     (int16_t)d->ret_l,  (int16_t)d->ret_r };
        uint8_t rec[16];
        for (int i = 0; i < 8; i++) {
            unsigned u = (unsigned)(uint16_t)(int16_t)v[i];
            rec[2*i] = (uint8_t)(u & 0xFF); rec[2*i+1] = (uint8_t)(u >> 8);
        }
        sha::update(stream_h, rec, 16);
        if (keep_streams) {
            ob->streams.push_back({v[0], v[1], v[2], v[3]});
            ob->aux.push_back({v[4], v[5], v[6], v[7]});
        }
        tick_clk();                       // s_valid is one cycle
        ob->ticks_run++;
        sample_irq(true);
        return true;
    }

    void sample_irq(bool counting) {
        d->eval();
        int lv = d->irq ? 1 : 0;
        if (counting && lv && !ob->irq) {
            ob->irq_rises++;
            if (ob->irq_at.size() < 4096) ob->irq_at.push_back(ob->ticks_run);
        }
        ob->irq = lv;
    }

    uint8_t dbg(int sel, int idx) {
        d->dbg_sel = sel; d->dbg_idx = idx;
        d->eval();
        return d->dbg_rdata;
    }

    std::vector<uint8_t> image() {
        std::vector<uint8_t> v;
        v.reserve(IMAGE_BYTES);
        for (int r = 0; r < NREGION; r++)
            for (int i = 0; i < REGIONS[r].len; i++)
                v.push_back(dbg(REGIONS[r].sel, i));
        return v;
    }
};

// -----------------------------------------------------------------------------
// wave-store construction
// -----------------------------------------------------------------------------

// The two 8-bit halves of a wave-store image are interleaved byte by byte, and
// the sixteen bits of a stored word are assembled from them in this order
// (../vectors/README.md §7).  This table and the loop in load_wave_rom below
// reproduce Munt's Synth.cpp, lines 656 to 672.
static const int WORD_BIT_ORDER[16] = {0, 9, 1, 2, 3, 4, 5, 6,
                                       7, 10, 11, 12, 13, 14, 15, 8};

static bool load_wave_rom(const std::string& path, std::vector<uint16_t>& out,
                          std::string& why)
{
    FILE* f = fopen(path.c_str(), "rb");
    if (!f) { why = "cannot open " + path; return false; }
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz <= 0 || (sz & 1)) { fclose(f); why = "odd-sized wave image"; return false; }
    std::vector<uint8_t> raw((size_t)sz);
    if (fread(raw.data(), 1, (size_t)sz, f) != (size_t)sz) {
        fclose(f); why = "short read"; return false;
    }
    fclose(f);
    size_t words = (size_t)sz / 2;
    out.assign(words, 0);
    for (size_t i = 0; i < words; i++) {
        unsigned s = raw[2*i], c = raw[2*i + 1];
        unsigned w = 0;
        for (int u = 0; u < 16; u++) {
            int o = WORD_BIT_ORDER[u];
            int bit = o < 8 ? ((s >> (7 - o)) & 1) : ((c >> (7 - (o - 8))) & 1);
            w |= (unsigned)bit << (15 - u);
        }
        out[i] = (uint16_t)w;
    }
    return true;
}

// -----------------------------------------------------------------------------
// case execution
// -----------------------------------------------------------------------------

struct Boundary {
    std::vector<std::array<int,2>> writes;    // reg, value
    std::vector<int> reads;                   // reg
    bool checkpoint = false;
};

static bool run_case(Bench& b, const JV& c, Observed& ob, std::string& why)
{
    long long ticks = c.has("ticks") ? jint(c.at("ticks")) : 0;
    int gen2 = (c.has("gen") ? (int)jint(c.at("gen")) : 1) == 2 ? 1 : 0;
    bool autoread = c.has("autoread") && c.at("autoread").kind == JV::BOOL
                    && c.at("autoread").b;

    std::map<long long, Boundary> sched;
    if (c.has("writes"))
        for (auto& e : c.at("writes").arr) {
            long long t = jint(*e->arr[0]);
            for (auto& x : e->arr[1]->arr)
                sched[t].writes.push_back({(int)jint(*x->arr[0]), (int)jint(*x->arr[1])});
        }
    if (c.has("reads"))
        for (auto& e : c.at("reads").arr) {
            long long t = jint(*e->arr[0]);
            for (auto& x : e->arr[1]->arr) sched[t].reads.push_back((int)jint(*x));
        }
    if (c.has("checkpoint_at"))
        for (auto& e : c.at("checkpoint_at").arr) sched[jint(*e)].checkpoint = true;

    b.ob = &ob;
    b.keep_streams = ticks <= 48;
    sha::init(b.stream_h);
    sha::init(b.fetch_h);
    b.reset(gen2);
    if (!b.fault.empty()) { why = b.fault; return false; }

    if (c.has("rvout")) {
        b.d->rvout_l = (uint16_t)(int16_t)jint(*c.at("rvout").arr[0]);
        b.d->rvout_r = (uint16_t)(int16_t)jint(*c.at("rvout").arr[1]);
    }
    b.sample_irq(false);

    for (long long t = 0; t <= ticks; t++) {
        auto it = sched.find(t);
        if (it != sched.end()) {
            Boundary& e = it->second;
            for (int r : e.reads) {
                uint8_t v = 0;
                if (!b.reg_op(false, r, 0, &v)) { why = b.fault; return false; }
                ob.status_reads.push_back(v);
                b.sample_irq(false);
            }
            if (autoread) {
                int guard = 0;
                while (ob.irq && guard++ < AUTOREAD_MAX) {
                    uint8_t v = 0;
                    if (!b.reg_op(false, 0, 0, &v)) { why = b.fault; return false; }
                    ob.status_reads.push_back(v);
                    b.sample_irq(false);
                }
            }
            for (auto& w : e.writes)
                if (!b.reg_op(true, w[0], (uint8_t)w[1], nullptr)) { why = b.fault; return false; }
            b.sample_irq(false);
            if (e.checkpoint) {
                auto img = b.image();
                ob.ck_sha.push_back(sha::hex(img));
                ob.ck_at.push_back(t);
                ob.ck_reads.push_back((long long)ob.status_reads.size());
                ob.ck_fetch.push_back(ob.fetches);
            }
        } else if (autoread && ob.irq) {
            int guard = 0;
            while (ob.irq && guard++ < AUTOREAD_MAX) {
                uint8_t v = 0;
                if (!b.reg_op(false, 0, 0, &v)) { why = b.fault; return false; }
                ob.status_reads.push_back(v);
                b.sample_irq(false);
            }
        }
        if (t == ticks) break;
        if (!b.run_tick()) { why = b.fault; return false; }
    }

    ob.state = b.image();
    ob.state_sha = sha::hex(ob.state);
    sha::Ctx s1 = b.stream_h, s2 = b.fetch_h;
    ob.stream_sha = sha::final(s1);
    ob.fetch_sha = sha::final(s2);
    return true;
}

// -----------------------------------------------------------------------------
// comparison
// -----------------------------------------------------------------------------

struct Report { std::vector<std::string> bad; };

static void cmp_i(Report& r, const std::string& k, long long want, long long got)
{
    if (want != got) {
        char buf[200];
        snprintf(buf, sizeof buf, "%s: expected %lld, observed %lld", k.c_str(), want, got);
        r.bad.push_back(buf);
    }
}

static void cmp_s(Report& r, const std::string& k, const std::string& want,
                  const std::string& got)
{
    if (want != got) r.bad.push_back(k + ": expected " + want + ", observed " + got);
}

static uint32_t le32(const std::vector<uint8_t>& v, size_t o)
{
    return (uint32_t)v[o] | ((uint32_t)v[o+1] << 8) | ((uint32_t)v[o+2] << 16)
         | ((uint32_t)v[o+3] << 24);
}

static const char* KNOWN[] = {
    "state_sha256", "stream_sha256", "ticks_run", "streams", "aux_streams",
    "live", "pending_amp", "pending_cut", "pending_end", "rc0", "rc1", "regs",
    "irq", "irq_rises", "irq_at", "status_reads_zero", "status_reads",
    "status_reads_n",
    "status_reads_sha256", "fetches", "fetch_sha256", "fetch_head",
    "checkpoints", nullptr };

static void cmp_streams(Report& r, const char* key, const JV& want,
                        const std::vector<std::array<int,4>>& got)
{
    cmp_i(r, std::string(key) + " count", (long long)want.arr.size(), (long long)got.size());
    for (size_t i = 0; i < want.arr.size() && i < got.size(); i++) {
        const JV& q = *want.arr[i];
        for (size_t j = 0; j < 4 && j < q.arr.size(); j++) {
            long long w = jint(*q.arr[j]);
            if (w != got[i][j]) {
                char b[160];
                snprintf(b, sizeof b, "%s[%zu][%zu]: expected %lld, observed %d",
                         key, i, j, w, got[i][j]);
                r.bad.push_back(b);
                if (r.bad.size() > 24) return;
            }
        }
    }
}

static void compare(Report& r, const JV& exp, const Observed& ob)
{
    for (auto& e : exp.obj) {
        bool known = false;
        for (int i = 0; KNOWN[i]; i++) if (e.first == KNOWN[i]) { known = true; break; }
        if (!known) r.bad.push_back("unsupported expect key '" + e.first + "'");
    }
    if (exp.has("state_sha256"))
        cmp_s(r, "state_sha256", exp.at("state_sha256").str, ob.state_sha);
    if (exp.has("stream_sha256"))
        cmp_s(r, "stream_sha256", exp.at("stream_sha256").str, ob.stream_sha);
    if (exp.has("ticks_run"))
        cmp_i(r, "ticks_run", jint(exp.at("ticks_run")), ob.ticks_run);
    if (exp.has("streams")) cmp_streams(r, "streams", exp.at("streams"), ob.streams);
    if (exp.has("aux_streams")) cmp_streams(r, "aux_streams", exp.at("aux_streams"), ob.aux);

    // ---- derived from the state image -----------------------------------
    const int R1 = region_base(1), R6 = region_base(6), R8 = region_base(8);
    const int R0 = region_base(0), R10 = region_base(10);
    uint32_t live = 0, pa = 0, pc = 0, pe = 0;
    for (int s = 0; s < 32; s++) {
        uint8_t st = ob.state[R1 + 4*s + 2];
        if (st & 0x01) live |= 1u << s;
        if (st & 0x20) pa |= 1u << s;
        if (st & 0x40) pc |= 1u << s;
        if (st & 0x80) pe |= 1u << s;
    }
    struct { const char* k; uint32_t v; } MASKS[] = {
        {"live", live}, {"pending_amp", pa}, {"pending_cut", pc}, {"pending_end", pe} };
    for (auto& m : MASKS)
        if (exp.has(m.k)) cmp_i(r, m.k, jint(exp.at(m.k)), (long long)m.v);

    for (int which = 0; which < 2; which++) {
        const char* key = which ? "rc1" : "rc0";
        if (!exp.has(key)) continue;
        int base = which ? R8 : R6;
        std::array<long long,32> want{};
        for (auto& e : exp.at(key).obj) {
            int s = atoi(e.first.c_str());
            if (s >= 0 && s < 32) want[s] = jint(*e.second);
        }
        for (int s = 0; s < 32; s++) {
            long long got = le32(ob.state, base + 8*s);
            if (want[s] != got) {
                char b[160];
                snprintf(b, sizeof b, "%s[%d]: expected %lld, observed %lld",
                         key, s, want[s], got);
                r.bad.push_back(b);
                if (r.bad.size() > 24) break;
            }
        }
    }

    if (exp.has("regs")) {
        // exhaustive: every register the map names must match, and every
        // register it does not name must read zero
        std::map<int,int> want;
        for (auto& e : exp.at("regs").obj)
            want[(int)strtol(e.first.c_str(), nullptr, 0)] = (int)jint(*e.second);
        auto check = [&](int reg, int got) {
            auto it = want.find(reg);
            int w = it == want.end() ? 0 : it->second;
            if (w != got) {
                char b[160];
                snprintf(b, sizeof b, "regs[0x%03x]: expected 0x%02x, observed 0x%02x",
                         reg, (unsigned)w, (unsigned)got);
                r.bad.push_back(b);
            }
        };
        for (int s = 0; s < 32; s++) {
            check(256 + 2*s, ob.state[R0 + 8*s + 0]);
            check(257 + 2*s, ob.state[R0 + 8*s + 1]);
            check(64 + 2*s,  ob.state[R0 + 8*s + 2]);
            check(65 + 2*s,  ob.state[R0 + 8*s + 3]);
            check(192 + 2*s, ob.state[R0 + 8*s + 4]);
            check(193 + 2*s, ob.state[R0 + 8*s + 5]);
            if (r.bad.size() > 24) break;
        }
        for (int g = 0; g < 4; g++)
            for (int i = 0; i < 6; i++)
                check(320 + 16*g + i, ob.state[R10 + 6*g + i]);
        for (int i = 0; i < 4; i++) check(448 + i, ob.state[R10 + 24 + i]);
    }

    if (exp.has("irq")) cmp_i(r, "irq", jint(exp.at("irq")), ob.irq);
    if (exp.has("irq_rises")) cmp_i(r, "irq_rises", jint(exp.at("irq_rises")), ob.irq_rises);
    if (exp.has("irq_at")) {
        const JV& g = exp.at("irq_at");
        cmp_i(r, "irq_at count", (long long)g.arr.size(), (long long)ob.irq_at.size());
        for (size_t i = 0; i < g.arr.size() && i < ob.irq_at.size(); i++)
            if (jint(*g.arr[i]) != ob.irq_at[i]) {
                char b[128];
                snprintf(b, sizeof b, "irq_at[%zu]: expected %lld, observed %lld",
                         i, jint(*g.arr[i]), ob.irq_at[i]);
                r.bad.push_back(b);
                if (r.bad.size() > 24) break;
            }
    }
    if (exp.has("status_reads")) {
        const JV& g = exp.at("status_reads");
        cmp_i(r, "status_reads count", (long long)g.arr.size(),
              (long long)ob.status_reads.size());
        for (size_t i = 0; i < g.arr.size() && i < ob.status_reads.size(); i++)
            if (jint(*g.arr[i]) != ob.status_reads[i]) {
                char b[128];
                snprintf(b, sizeof b, "status_reads[%zu]: expected 0x%02x, observed 0x%02x",
                         i, (unsigned)jint(*g.arr[i]), (unsigned)ob.status_reads[i]);
                r.bad.push_back(b);
                if (r.bad.size() > 24) break;
            }
    }
    if (exp.has("status_reads_zero")) {
        long long nz = 0;
        for (int v : ob.status_reads) if (v == 0) nz++;
        cmp_i(r, "status_reads_zero", jint(exp.at("status_reads_zero")), nz);
    }
    if (exp.has("status_reads_n"))
        cmp_i(r, "status_reads_n", jint(exp.at("status_reads_n")),
              (long long)ob.status_reads.size());
    if (exp.has("status_reads_sha256")) {
        std::vector<uint8_t> v(ob.status_reads.begin(), ob.status_reads.end());
        cmp_s(r, "status_reads_sha256", exp.at("status_reads_sha256").str, sha::hex(v));
    }
    if (exp.has("fetches")) cmp_i(r, "fetches", jint(exp.at("fetches")), ob.fetches);
    if (exp.has("fetch_sha256"))
        cmp_s(r, "fetch_sha256", exp.at("fetch_sha256").str, ob.fetch_sha);
    if (exp.has("fetch_head")) {
        const JV& g = exp.at("fetch_head");
        cmp_i(r, "fetch_head count", (long long)g.arr.size(),
              (long long)ob.fetch_head.size());
        for (size_t i = 0; i < g.arr.size() && i < ob.fetch_head.size(); i++)
            if (jint(*g.arr[i]) != ob.fetch_head[i]) {
                char b[128];
                snprintf(b, sizeof b, "fetch_head[%zu]: expected %lld, observed %lld",
                         i, jint(*g.arr[i]), ob.fetch_head[i]);
                r.bad.push_back(b);
                if (r.bad.size() > 24) break;
            }
    }
    if (exp.has("checkpoints")) {
        const JV& g = exp.at("checkpoints");
        cmp_i(r, "checkpoint count", (long long)g.arr.size(), (long long)ob.ck_sha.size());
        for (size_t i = 0; i < g.arr.size() && i < ob.ck_sha.size(); i++) {
            const JV& k = *g.arr[i];
            char tag[48];
            snprintf(tag, sizeof tag, "checkpoint[%zu]", i);
            std::string t(tag);
            if (k.has("tick")) cmp_i(r, t + ".tick", jint(k.at("tick")), ob.ck_at[i]);
            if (k.has("reads")) cmp_i(r, t + ".reads", jint(k.at("reads")), ob.ck_reads[i]);
            if (k.has("fetches")) cmp_i(r, t + ".fetches", jint(k.at("fetches")), ob.ck_fetch[i]);
            if (k.has("state_sha256"))
                cmp_s(r, t + ".state_sha256", k.at("state_sha256").str, ob.ck_sha[i]);
            if (r.bad.size() > 24) break;
        }
    }
}

// -----------------------------------------------------------------------------
// main
// -----------------------------------------------------------------------------

static bool ends_with(const std::string& s, const char* suf)
{
    size_t n = strlen(suf);
    return s.size() >= n && s.compare(s.size() - n, n, suf) == 0;
}

static void list_files(const std::string& path, std::vector<std::string>& out)
{
    if (ends_with(path, ".jsonl")) { out.push_back(path); return; }
    static const char* NAMES[] = {
        "reset.jsonl", "wave.jsonl", "ramp.jsonl", "pcm.jsonl", "pair.jsonl",
        "mix.jsonl", "out.jsonl", "status.jsonl", "open.jsonl",
        "gen2.jsonl", "session.jsonl", nullptr };
    for (int i = 0; NAMES[i]; i++) {
        std::string p = path + "/" + NAMES[i];
        FILE* f = fopen(p.c_str(), "rb");
        if (f) { fclose(f); out.push_back(p); }
    }
}

int main(int argc, char** argv)
{
    Verilated::commandArgs(argc, argv);
    Options opt;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "--wave1" && i + 1 < argc) opt.wave1 = argv[++i];
        else if (a == "--wave2" && i + 1 < argc) opt.wave2 = argv[++i];
        else if (a == "--wm-latency" && i + 1 < argc) opt.wm_latency = atoi(argv[++i]);
        else if (a == "--max-ticks" && i + 1 < argc) opt.max_ticks = atoll(argv[++i]);
        else if (a == "--stop-on-fail") opt.stop_on_fail = true;
        else if (a == "--allow-skip") opt.allow_skip = true;
        else if (a == "-v") opt.verbose = 1;
        else if (a == "-q") opt.verbose = -1;
        else if (a.size() > 1 && a[0] == '-' && a[1] == '-') { /* verilator */ }
        else if (a.size() && a[0] == '+') { /* verilator plusarg */ }
        else if (opt.path.empty()) opt.path = a;
    }
    if (opt.path.empty()) {
        fprintf(stderr,
            "usage: Vla32_chip <vectors-dir-or-file> [--wave1 <image>] "
            "[--wave2 <image>]\n"
            "                  [--wm-latency n] [--max-ticks n] "
            "[--stop-on-fail] [--allow-skip] [-v|-q]\n");
        return 2;
    }

    std::vector<uint16_t> store1, store2;
    std::string why;
    if (!opt.wave1.empty() && !load_wave_rom(opt.wave1, store1, why)) {
        fprintf(stderr, "--wave1: %s\n", why.c_str()); return 2;
    }
    if (!opt.wave2.empty() && !load_wave_rom(opt.wave2, store2, why)) {
        fprintf(stderr, "--wave2: %s\n", why.c_str()); return 2;
    }

    std::vector<std::string> files;
    list_files(opt.path, files);
    if (files.empty()) {
        fprintf(stderr, "no vector files under %s\n", opt.path.c_str());
        return 2;
    }

    long long pass = 0, fail = 0, skip = 0, err = 0;
    for (auto& fn : files) {
        FILE* f = fopen(fn.c_str(), "rb");
        if (!f) { fprintf(stderr, "cannot open %s\n", fn.c_str()); return 2; }
        std::string all;
        char buf[1 << 16];
        size_t n;
        while ((n = fread(buf, 1, sizeof buf, f)) > 0) all.append(buf, n);
        fclose(f);

        long long fpass = 0, ffail = 0, fskip = 0, ferr = 0;
        size_t pos = 0;
        while (pos < all.size()) {
            size_t nl = all.find('\n', pos);
            if (nl == std::string::npos) nl = all.size();
            std::string line = all.substr(pos, nl - pos);
            pos = nl + 1;
            if (line.empty() || line[0] == '#') continue;

            JParser jp{line.c_str(), line.c_str() + line.size(), ""};
            JPtr root = jp.parse();
            if (!root || root->kind != JV::OBJ) {
                printf("ERROR %s: malformed case (%s)\n", fn.c_str(), jp.err.c_str());
                ferr++; continue;
            }
            const JV& c = *root;
            std::string id = c.has("id") ? c.at("id").str : "?";

            if (opt.max_ticks && c.has("ticks") && jint(c.at("ticks")) > opt.max_ticks) {
                if (opt.verbose > 0) printf("SKIP  %s (over --max-ticks)\n", id.c_str());
                fskip++; continue;
            }

            // ---- the wave store ------------------------------------------
            std::string tag = c.has("wave") ? c.at("wave").str : "synthetic";
            std::vector<uint16_t> wave;
            if (tag == "synthetic") {
                size_t sz = c.has("wavesize") ? (size_t)jint(c.at("wavesize")) : (size_t)(1 << 16);
                wave.assign(sz, 0);
                if (c.has("wavemem"))
                    for (auto& e : c.at("wavemem").obj) {
                        size_t off = (size_t)strtoul(e.first.c_str(), nullptr, 16);
                        const std::string& h = e.second->str;
                        for (size_t j = 0; j + 4 <= h.size(); j += 4) {
                            unsigned w = (unsigned)strtoul(h.substr(j, 4).c_str(), nullptr, 16);
                            size_t a = off + j / 4;
                            if (a < wave.size()) wave[a] = (uint16_t)w;
                        }
                    }
            } else if (tag == "store-g1") {
                if (store1.empty()) {
                    if (opt.verbose > 0) printf("SKIP  %s: needs --wave1\n", id.c_str());
                    fskip++; continue;
                }
                wave = store1;
            } else if (tag == "store-g2") {
                if (store2.empty()) {
                    if (opt.verbose > 0) printf("SKIP  %s: needs --wave2\n", id.c_str());
                    fskip++; continue;
                }
                wave = store2;
            } else {
                printf("ERROR %s: unknown wave tag '%s'\n", id.c_str(), tag.c_str());
                ferr++; continue;
            }

            auto dut = std::make_unique<Vla32_chip>();
            Bench b(dut.get(), opt);
            b.wave.swap(wave);
            Observed ob;
            std::string reason;
            if (!run_case(b, c, ob, reason)) {
                printf("ERROR %s: %s\n", id.c_str(), reason.c_str());
                ferr++;
                if (opt.stop_on_fail) { printf("stopping on first failure\n"); return 1; }
                continue;
            }
            Report r;
            if (c.has("expect")) compare(r, c.at("expect"), ob);
            if (r.bad.empty()) {
                fpass++;
                if (opt.verbose > 0) printf("PASS  %s\n", id.c_str());
            } else {
                ffail++;
                printf("FAIL  %s\n", id.c_str());
                for (size_t i = 0; i < r.bad.size() && i < 12; i++)
                    printf("        %s\n", r.bad[i].c_str());
                if (r.bad.size() > 12)
                    printf("        ... and %zu more\n", r.bad.size() - 12);
                if (opt.stop_on_fail) { printf("stopping on first failure\n"); return 1; }
            }
        }
        if (opt.verbose >= 0)
            printf("%-24s %5lld pass  %5lld fail  %5lld skip  %5lld error\n",
                   fn.c_str(), fpass, ffail, fskip, ferr);
        pass += fpass; fail += ffail; skip += fskip; err += ferr;
    }
    printf("TOTAL %lld pass, %lld fail, %lld skip, %lld error\n", pass, fail, skip, err);
    if (fail || err) return 1;
    if (skip && !opt.allow_skip) return 3;
    return 0;
}
