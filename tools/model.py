#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Copyright (C) 2026 Eivind Bøhler
#
# Derived from the LA32 emulation in Munt's mt32emu library,
# https://github.com/munt/munt, as a Python model of the specification in
# la32/, which was written from Munt's source code:
#   Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
#   Copyright (C) 2011-2026 Dean Beeler, Jerome Fisher, Sergey V. Mikayev
#
# The two indented lines come from mt32emu/src/LA32WaveGenerator.cpp at Munt
# commit 4e5cc40cd1f70ff5fc0a37b76adf44cf23362397. KNOWN-ARTIFACTS.md lists the
# code in this file whose statements follow Munt's statements one for one.
#
# Munt's license is the GNU Lesser General Public License, version 2.1 or
# later. Its section 3 permits distribution under the GNU General Public
# License, version 2 or later. This file uses that permission, and the notice
# below is Munt's notice with the license name altered as section 3 requires.
#
#  This program is free software: you can redistribute it and/or modify
#  it under the terms of the GNU General Public License as published by
#  the Free Software Foundation, either version 2 of the License, or
#  (at your option) any later version.
#
#  This program is distributed in the hope that it will be useful,
#  but WITHOUT ANY WARRANTY; without even the implied warranty of
#  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#  GNU General Public License for more details.
#
#  You should have received a copy of the GNU General Public License
#  along with this program.  If not, see <http://www.gnu.org/licenses/>.
"""Python oracle of the LA32 bundle spec — mirrors rtl/la32_chip.sv byte for byte.
Runs vector cases and reports which expect fields (and which state-image bytes)
match, so RTL failures localize without waveform digging.

Usage: model.py <file.jsonl> [id-substring] [--dump-state id]
"""
import json, math, hashlib, sys

ALOG = [math.floor(8191.5 - 2.0 ** (13 - (i + 1) / 512)) for i in range(512)]
LSIN = [8191] + [math.floor(0.5 - 1024 * math.log2(math.sin(math.pi * (i + 0.5) / 1024)))
                 for i in range(1, 512)]
RDEC = [31, 16, 12, 8, 5, 3, 2, 1]
PANMAG2 = [0, 1170, 2341, 3511, 4681, 5851, 7022, 8192]

CMID = 128 << 18
CDEC = 144 << 18
CMAX = 240 << 18
AWK = (1 << 26) + (1 << 13)
RCMAX = 255 << 18
QL = 1 << 18
SIL = 65535


def alog12(f):
    i = f >> 3
    k = (~f) & 7
    e2 = 8191 - ALOG[i]
    e1 = 8191 if i == 0 else 8191 - ALOG[i - 1]
    return e2 + (((e1 - e2) * k) >> 3)


def lin(m, s):
    v = alog12(m & 4095) >> (m >> 12)
    return -v if s else v


def s16(x):
    x &= 0xFFFF
    return x - 0x10000 if x & 0x8000 else x


def sat16(x):
    return 32767 if x > 32767 else (-32768 if x < -32768 else x)


def w14(v):
    v &= 0x3FFF
    return v - 0x4000 if v & 0x2000 else v


def fri(inc):
    if inc == 0:
        return 0
    e = inc & 0x7F
    base = 8191 - ALOG[511 - ((e & 7) << 6)]
    r = ((base << (e >> 3)) + 64) >> 9
    if inc & 0x80:
        r += 1
    return r


def fdph(pitch):
    return (((alog12((~pitch) & 4095) << (pitch >> 12)) >> 8) & ~1) & 0xFFFFF


def fstep(pitch):
    return ((alog12((~pitch) & 4095) << (pitch >> 12)) >> 9) & 0x7FFFF


def g1(w):
    w &= 0xFFFF
    return (w & 0x8000) | ((w << 1) & 0x7FFE)


def g2(w):
    w &= 0xFFFF
    return (w & 0x8000) | ((w << 1) & 0x7FFE) | ((w >> 14) & 1)


class Ramp:
    def __init__(self):
        self.rc = 0; self.rt = 0; self.ri = 0
        self.rdn = 0; self.rcd = 0; self.rif = 0

    def command(self, inc, tgt):
        self.ri = fri(inc)
        self.rdn = (inc >> 7) & 1
        self.rt = tgt << 18
        self.rcd = 0
        self.rif = 0

    def step(self):
        """Returns True when the completion latches this tick."""
        if self.rcd > 0:
            self.rcd -= 1
            if self.rcd == 0:
                return True
        elif self.ri != 0:
            if self.rdn:
                if self.ri > self.rc:
                    self.rc = self.rt; self.rcd = 7
                else:
                    self.rc -= self.ri
                    if self.rc <= self.rt:
                        self.rc = self.rt; self.rcd = 7
            else:
                if (RCMAX - self.rc) < self.ri:
                    self.rc = self.rt; self.rcd = 7
                else:
                    self.rc += self.ri
                    if self.rc >= self.rt:
                        self.rc = self.rt; self.rcd = 7
        return False


class Chip:
    def __init__(self, gen2, wave):
        self.gen2 = gen2
        self.wave = wave
        self.mode = [0] * 32; self.conf = [0] * 32
        self.shape = [0] * 32; self.aux = [0] * 32
        self.pitl = [0xFF] * 32; self.pith = [0xFF] * 32
        self.h0 = [0] * 32; self.h2 = [0] * 32; self.h3 = [0] * 32; self.h4 = [0] * 32
        self.grp = [0] * 24; self.gctl = [0] * 4
        self.live = [0] * 32; self.pcm = [0] * 32
        self.pha = [0] * 32; self.seg = [0] * 32; self.segp = [0] * 32
        self.resp = [0] * 32; self.rq = [0] * 32; self.bf = [0] * 32
        self.m1 = [0] * 32; self.m2 = [0] * 32; self.sg1 = [0] * 32; self.sg2 = [0] * 32
        self.ps = [0] * 32
        self.rao = [0] * 32; self.rds = [0] * 32
        self.tap_en = [0] * 32; self.saw_en = [0] * 32
        self.r0 = [Ramp() for _ in range(32)]
        self.r1 = [Ramp() for _ in range(32)]
        self.pa = [0] * 32; self.pc = [0] * 32; self.pe = [0] * 32
        self.sa = [0] * 32; self.sc = [0] * 32; self.se = [0] * 32
        self.tick_no = 0
        self.out = [0] * 8   # dry_l dry_r snd_l snd_r rvi_l rvi_r ret_l ret_r
        self.fetch_log = []

    # ---- completion delivery ----
    def best(self):
        b = None
        for s in range(32):
            for c, (p, st) in enumerate(((self.pa, self.sa), (self.pc, self.sc),
                                         (self.pe, self.se))):
                if p[s] and (b is None or st[s] < b[0]):
                    b = (st[s], s, c)
        return b

    def peek(self):
        b = self.best()
        if b is None:
            return 0
        _, s, c = b
        return (0xA0 | s) if c == 0 else (0x80 | s) if c == 1 else (s + 1)

    def irq(self):
        return 1 if any(self.pa) or any(self.pc) or any(self.pe) else 0

    def read0(self):
        v = self.peek()
        b = self.best()
        if b is not None:
            _, s, c = b
            if c == 0:
                self.pa[s] = 0
                u = self.r0[s] if self.pcm[s] else self.r1[s]
                u.rif = 0
            elif c == 1:
                self.pc[s] = 0
                self.r0[s].rif = 0
            else:
                self.pe[s] = 0
        return v

    # ---- register writes ----
    def write(self, addr, val):
        bank = addr >> 6; slot = (addr >> 1) & 31; lane = addr & 1
        if bank == 0:
            if not lane:
                self.h0[slot] = val
            else:
                self.r0[slot].command(self.h0[slot], val)
                if self.pcm[slot]:
                    self.pa[slot] = 0
                else:
                    self.pc[slot] = 0
        elif bank == 1:
            if not lane:
                self.shape[slot] = val
            else:
                self.aux[slot] = val
        elif bank == 2:
            if not lane:
                self.h2[slot] = val
            else:
                self.r1[slot].command(self.h2[slot], val)
                if not self.pcm[slot]:
                    self.pa[slot] = 0
        elif bank == 3:
            if not lane:
                self.h3[slot] = val
            else:
                pv = (val << 8) | self.h3[slot]
                self.pitl[slot] = self.h3[slot]
                self.pith[slot] = val
                if (pv >> 12) == 0xF and self.live[slot]:
                    self.live[slot] = 0
                    self.pa[slot] = self.pc[slot] = self.pe[slot] = 0
                elif not self.live[slot] and (pv >> 12) != 0xF:
                    self.live[slot] = 1
                    self.pcm[slot] = (self.mode[slot] >> 7) & 1
                    self.pa[slot] = self.pc[slot] = self.pe[slot] = 0
                    for u in (self.r0[slot], self.r1[slot]):
                        u.rc = 0; u.rcd = 0; u.rif = 0
                    self.pha[slot] = 0
                    if not self.pcm[slot]:
                        self.seg[slot] = 0; self.segp[slot] = 0
                        self.resp[slot] = 0; self.rq[slot] = 0
                        res = self.conf[slot] & 31
                        self.rao[slot] = (32 - res) << 10
                        self.rds[slot] = RDEC[res >> 2] << 2
        elif bank == 4:
            if not lane:
                self.h4[slot] = val
            else:
                self.mode[slot] = self.h4[slot]
                self.conf[slot] = val
        elif bank == 5:
            off = addr & 63
            g = off >> 4; i = off & 15
            if i < 6:
                self.grp[g * 6 + i] = val
        elif bank == 7:
            off = addr & 63
            if off < 4:
                self.gctl[off] = val

    # ---- one sample-tick ----
    def raise_ev(self, p, st, s):
        if not p[s]:
            p[s] = 1
            st[s] = self.tick_no

    def tick(self, rvout):
        self.tick_no += 1
        acc = [0, 0, 0, 0]   # dry_l dry_r snd_l snd_r
        fol_first = 0
        for s in range(32):
            if not self.live[s]:
                pass
            else:
                f0 = self.r0[s].step()
                f1 = self.r1[s].step()
                if f0:
                    if self.pcm[s]:
                        self.raise_ev(self.pa, self.sa, s)
                    else:
                        self.raise_ev(self.pc, self.sc, s)
                if f1 and not self.pcm[s]:
                    self.raise_ev(self.pa, self.sa, s)

                pitch = (self.pith[s] << 8) | self.pitl[s]
                if not self.pcm[s]:
                    aw10 = (AWK - self.r1[s].rc) >> 10
                    cw = min((self.aux[s] << 18) + self.r0[s].rc, CMAX)
                    self.synth_tick(s, pitch, aw10, cw)
                else:
                    aw10 = (AWK - self.r0[s].rc) >> 10
                    fol_first = self.pcm_tick(s, pitch, aw10, fol_first)
            if s & 1:
                self.pair(s >> 1, acc, fol_first)
        # conditioning
        if not self.gen2:
            self.out = [s16(g1(acc[0])), s16(g1(acc[1])), s16(g1(acc[2])),
                        s16(g1(acc[3])), acc[2], acc[3],
                        s16(g1(rvout[0])), s16(g1(rvout[1]))]
        else:
            self.out = [s16(g2(acc[0])), s16(g2(acc[1])), s16(g2(acc[2])),
                        s16(g2(acc[3])), s16(g2(acc[2])), s16(g2(acc[3])),
                        rvout[0], rvout[1]]
        return list(self.out)

    def synth_tick(self, s, pitch, aw10, cw):
        self.saw_en[s] = 1 if (self.mode[s] & 0x40) else 0
        if (s & 1) and (self.mode[s] & 0x20):
            self.tap_en[s] = 0
        seg, segp, resp, rq = self.seg[s], self.segp[s], self.resp[s], self.rq[s]
        isq = (segp >> 9) & 511
        a = LSIN[isq] if seg in (0, 3) else (LSIN[511 - isq] if seg in (2, 5) else 0)
        v = (a << 2) + aw10
        if cw < CMID:
            v += (CMID - cw) >> 9
        msq = min(v, SIL)
        ssq = 1 if seg >= 3 else 0

        ib = (resp >> 9) & 511
        b = LSIN[511 - ib] if rq in (1, 3) else LSIN[ib]
        d = self.rds[s] + (0 if seg < 3 else 1)
        v = (b << 2) + aw10 + self.rao[s] + (((resp >> 4) * d) >> 8)
        if seg in (0, 3):
            v += LSIN[isq] << 2
        if seg in (2, 5):
            v += LSIN[511 - isq] << 3
        if cw < CMID:
            v += 31743 + ((CMID - cw) >> 9)
        elif cw < CDEC:
            v += LSIN[(cw - CMID) >> 13] << 2
        v = (v - 4096) & 0xFFFFFFFF
        mre = v if v < 65536 else SIL
        sre = 1 if rq >= 2 else 0

        if self.mode[s] & 0x40:
            z = self.pha[s] + QL
            idx = (z >> 9) & 511
            c = LSIN[511 - idx] if z & QL else LSIN[idx]
            csgn = 1 if z & (1 << 19) else 0
            msq = min(msq + (c << 2), SIL); ssq ^= csgn
            mre = min(mre + (c << 2), SIL); sre ^= csgn

        A = lin(msq, ssq)
        B = lin(mre, sre)
        self.m1[s], self.sg1[s], self.m2[s], self.sg2[s] = msq, ssq, mre, sre
        self.ps[s] = s16(A + B)

        pha = (self.pha[s] + fdph(pitch)) & 0xFFFFF
        self.pha[s] = pha
        cx = (cw - CMID) >> 10 if cw > CMID else 0
        rlf = alog12((~cx) & 4095) << (cx >> 12)
        pw = self.shape[s]
        wx = (pw - 128) << 6 if pw > 128 else 0
        if wx < cx:
            hpl = (alog12((~(cx - wx)) & 4095) << (7 + ((cx - wx) >> 12))) - 2 * QL
        else:
            hpl = 0
        lpl = (rlf << 8) - 4 * QL - hpl
        p = (pha >> 8) * (rlf >> 4)
        rem = p
        respn = p
        if rem < QL:
            segn = 0
        else:
            rem -= QL
            if rem < hpl:
                segn = 1
            else:
                rem -= hpl
                if rem < QL:
                    segn = 2
                else:
                    rem -= QL
                    respn = rem
                    if rem < QL:
                        segn = 3
                    else:
                        rem -= QL
                        if rem < lpl:
                            segn = 4
                        else:
                            rem -= lpl
                            segn = 5
        self.seg[s], self.segp[s], self.resp[s] = segn, rem, respn
        self.rq[s] = ((respn >> 18) + (2 if segn > 2 else 0)) & 3

    def fetch(self, addr):
        addr &= 0x7FFFF
        self.fetch_log.append(addr)
        return self.wave[addr] if addr < len(self.wave) else 0

    def pcm_tick(self, s, pitch, aw10, fol_first):
        wlen = 0x800 << ((self.conf[s] >> 4) & 7)
        loop = (self.conf[s] >> 7) & 1
        ix = self.pha[s] >> 8
        ringfol = (s & 1) and (self.mode[s] & 0x20)
        w1 = self.fetch((self.aux[s] << 11) + ix)
        ix2 = ix + 1
        got2 = False
        if not ringfol and (ix2 < wlen or loop):
            a2 = (self.aux[s] << 11) + (ix2 if ix2 < wlen else ix2 - wlen)
            w2 = self.fetch(a2)
            got2 = True
        self.tap_en[s] = 0 if ringfol else 1
        v0 = ((32787 - (w1 & 32767)) << 1) + aw10
        m0, sg0 = min(v0, SIL), (w1 >> 15) & 1
        if got2:
            v1 = ((32787 - (w2 & 32767)) << 1) + aw10
            mL, sgL = min(v1, SIL), (w2 >> 15) & 1
        else:
            mL, sgL = SIL, 0
        A = lin(m0, sg0)
        B = lin(mL, sgL)
        bfv = (self.pha[s] & 255) >> 1
        psv = s16(A + (((B - A) * bfv) >> 7))
        self.m1[s], self.sg1[s], self.m2[s], self.sg2[s] = m0, sg0, mL, sgL
        self.bf[s] = bfv

        phn = self.pha[s] + fstep(pitch)
        dies = False
        if phn >= (wlen << 8):
            if loop:
                phn -= wlen << 8
            else:
                dies = True
        self.pha[s] = phn & 0x7FFFFFF
        self.ps[s] = psv
        if dies:
            self.live[s] = 0
            self.raise_ev(self.pe, self.se, s)
        return A if (s & 1) else fol_first

    def pair(self, k, acc, fol_first):
        lead, fol = 2 * k, 2 * k + 1
        ringc = self.mode[fol] & 0x20
        contribs = []
        if ringc:
            if self.live[lead]:
                x = self.ps[lead]
                y = (fol_first if self.pcm[fol] else self.ps[fol]) if self.live[fol] else 0
                ring = s16((w14(x) * w14(y)) >> 13)
                contrib = s16(x + ring) if not (self.mode[lead] & 0x20) else ring
                contribs.append((contrib, lead))
        else:
            if self.live[lead]:
                contribs.append((self.ps[lead], lead))
            if self.live[fol]:
                contribs.append((self.ps[fol], fol))
        for v, s in contribs:
            p = self.mode[s] & 7
            cl, cr = PANMAG2[p], PANMAG2[7 - p]
            if s & 4:
                cl, cr = -cl, -cr
            if self.mode[s] & 8:      # NOREV set -> dry
                acc[0] = sat16(acc[0] + ((v * cl) >> 13))
                acc[1] = sat16(acc[1] + ((v * cr) >> 13))
            else:
                acc[2] = sat16(acc[2] + ((v * cl) >> 13))
                acc[3] = sat16(acc[3] + ((v * cr) >> 13))

    # ---- state image ----
    def status_byte(self, s):
        return (self.live[s] | (self.live[s] << 1) | (self.pcm[s] << 2)
                | (self.tap_en[s] << 3) | (self.saw_en[s] << 4)
                | (self.pa[s] << 5) | (self.pc[s] << 6) | (self.pe[s] << 7))

    def image(self):
        im = bytearray()
        for s in range(32):
            im += bytes([self.mode[s], self.conf[s], self.shape[s], self.aux[s],
                         self.pitl[s], self.pith[s], self.h0[s], self.h2[s]])
        for s in range(32):
            im += bytes([self.h3[s], self.h4[s], self.status_byte(s), self.seg[s]])
        for s in range(32):
            im += self.pha[s].to_bytes(4, "little") + self.segp[s].to_bytes(4, "little")
        for s in range(32):
            im += self.resp[s].to_bytes(4, "little")
            im += bytes([self.rq[s], self.bf[s], self.sg1[s] | (self.sg2[s] << 1), 0])
        for s in range(32):
            im += self.m1[s].to_bytes(2, "little") + self.m2[s].to_bytes(2, "little")
            im += ((self.ps[s] if self.live[s] else 0) & 0xFFFF).to_bytes(2, "little")
        for s in range(32):
            im += self.rao[s].to_bytes(2, "little") + bytes([self.rds[s], 0])
        for bank in (self.r0, self.r1):
            for s in range(32):
                im += bank[s].rc.to_bytes(4, "little") + bank[s].rt.to_bytes(4, "little")
            for s in range(32):
                im += bank[s].ri.to_bytes(3, "little")
                im += bytes([bank[s].rdn | (bank[s].rcd << 1) | (bank[s].rif << 7)])
        im += bytes(self.grp) + bytes(self.gctl)
        im += bytes([self.irq(), self.peek()])
        for v in self.out:
            im += (v & 0xFFFF).to_bytes(2, "little")
        assert len(im) == 2030, len(im)
        return bytes(im)


def build_wave(case, roms):
    tag = case.get("wave", "synthetic")
    if tag == "synthetic":
        size = case.get("wavesize", 1 << 16)
        wave = [0] * size
        for k, hx in case.get("wavemem", {}).items():
            off = int(k, 16)
            for j in range(0, len(hx) - 3, 4):
                a = off + j // 4
                if a < size:
                    wave[a] = int(hx[j:j + 4], 16)
        return wave
    return roms.get(tag)


def run_case(case, roms):
    gen2 = 1 if case.get("gen", 1) == 2 else 0
    wave = build_wave(case, roms)
    if wave is None:
        return None
    chip = Chip(gen2, wave)
    rvout = case.get("rvout", [0, 0])
    ticks = case.get("ticks", 0)
    autoread = bool(case.get("autoread", False))
    wr = {}
    for t, lst in case.get("writes", []):
        wr.setdefault(t, []).extend(lst)
    rd = {}
    for t, lst in case.get("reads", []):
        rd.setdefault(t, []).extend(lst)
    cks = set(case.get("checkpoint_at", []))

    ob = {"status_reads": [], "irq_rises": 0, "irq_at": [], "irq": 0,
          "streams": [], "aux": [], "cks": []}
    stream_h = hashlib.sha256()
    last_irq = 0
    for t in range(ticks + 1):
        for r in rd.get(t, []):
            ob["status_reads"].append(chip.read0() if r == 0 else 0)
            last_irq = chip.irq()
        if autoread:
            guard = 0
            while last_irq and guard < 96:
                ob["status_reads"].append(chip.read0())
                last_irq = chip.irq()
                guard += 1
        for reg, val in wr.get(t, []):
            chip.write(reg, val)
        last_irq = chip.irq()
        if t in cks:
            img = chip.image()
            ob["cks"].append({"tick": t, "reads": len(ob["status_reads"]),
                              "fetches": len(chip.fetch_log),
                              "state_sha256": hashlib.sha256(img).hexdigest()})
        if t == ticks:
            break
        vals = chip.tick(rvout)
        rec = b"".join((v & 0xFFFF).to_bytes(2, "little") for v in vals)
        stream_h.update(rec)
        if ticks <= 48:
            ob["streams"].append(vals[0:4])
            ob["aux"].append(vals[4:8])
        lv = chip.irq()
        if lv and not last_irq:
            ob["irq_rises"] += 1
            ob["irq_at"].append(t + 1)
        last_irq = lv
    ob["irq"] = last_irq
    img = chip.image()
    ob["image"] = img
    ob["state_sha256"] = hashlib.sha256(img).hexdigest()
    ob["stream_sha256"] = stream_h.hexdigest()
    fh = hashlib.sha256()
    for a in chip.fetch_log:
        fh.update(a.to_bytes(3, "little"))
    ob["fetch_sha256"] = fh.hexdigest()
    ob["fetches"] = len(chip.fetch_log)
    ob["fetch_head"] = chip.fetch_log[:32]
    return ob


REGION_NAMES = [(0, 256, "r0:cfg"), (256, 128, "r1:hold/status/seg"),
                (384, 256, "r2:pha/segp"), (640, 256, "r3:resp/rq/bf/sgn"),
                (896, 192, "r4:m1/m2/ps"), (1088, 128, "r5:rao/rds"),
                (1216, 256, "r6:rc0/rt0"), (1472, 128, "r7:ri0/flag0"),
                (1600, 256, "r8:rc1/rt1"), (1856, 128, "r9:ri1/flag1"),
                (1984, 46, "r10:glob")]


def main():
    fn = sys.argv[1]
    want = sys.argv[2] if len(sys.argv) > 2 else ""
    roms = {}
    import os
    # ROM_DIR names the directory that holds the Roland PCM ROM images.
    # The repository does not contain them.  Without ROM_DIR the session
    # cases run with no wave store.
    romdir = os.environ.get("ROM_DIR", "")
    # The bit order below translates Munt's Synth.cpp, lines 656 to 672.
    def loadrom(path):
        raw = open(path, "rb").read()
        order = [0, 9, 1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 13, 14, 15, 8]
        out = []
        for i in range(len(raw) // 2):
            s, c = raw[2 * i], raw[2 * i + 1]
            w = 0
            for u in range(16):
                o = order[u]
                bit = (s >> (7 - o)) & 1 if o < 8 else (c >> (7 - (o - 8))) & 1
                w |= bit << (15 - u)
            out.append(w)
        return out
    p1 = os.path.join(romdir, "MT32_PCM.ROM")
    p2 = os.path.join(romdir, "CM32L_PCM.ROM")
    if romdir and os.path.exists(p1):
        roms["store-g1"] = loadrom(p1)
    if romdir and os.path.exists(p2):
        roms["store-g2"] = loadrom(p2)

    npass = nfail = 0
    for line in open(fn):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        c = json.loads(line)
        if want and want not in c["id"]:
            continue
        ob = run_case(c, roms)
        if ob is None:
            print("SKIP", c["id"])
            continue
        e = c["expect"]
        bad = []
        def geti(x):
            return int(x, 0) if isinstance(x, str) else int(x)
        for k in ("state_sha256", "stream_sha256", "fetch_sha256"):
            if k in e and e[k] != ob[k]:
                bad.append(k)
        if "fetches" in e and geti(e["fetches"]) != ob["fetches"]:
            bad.append("fetches(%d vs %d)" % (geti(e["fetches"]), ob["fetches"]))
        if "fetch_head" in e and [geti(x) for x in e["fetch_head"]] != ob["fetch_head"]:
            bad.append("fetch_head")
        if "streams" in e and [[geti(v) for v in row] for row in e["streams"]] != ob["streams"]:
            bad.append("streams")
        if "aux_streams" in e and [[geti(v) for v in row] for row in e["aux_streams"]] != ob["aux"]:
            bad.append("aux_streams")
        if "irq" in e and geti(e["irq"]) != ob["irq"]:
            bad.append("irq")
        if "irq_rises" in e and geti(e["irq_rises"]) != ob["irq_rises"]:
            bad.append("irq_rises(%d vs %d)" % (geti(e["irq_rises"]), ob["irq_rises"]))
        if "irq_at" in e and [geti(x) for x in e["irq_at"]] != ob["irq_at"]:
            bad.append("irq_at(%s vs %s)" % (e["irq_at"][:8], ob["irq_at"][:8]))
        if "status_reads" in e and [geti(x) for x in e["status_reads"]] != ob["status_reads"]:
            bad.append("status_reads(%s vs %s)" % ([geti(x) for x in e["status_reads"]][:8],
                                                    ob["status_reads"][:8]))
        if "status_reads_n" in e and geti(e["status_reads_n"]) != len(ob["status_reads"]):
            bad.append("status_reads_n(%d vs %d)" % (geti(e["status_reads_n"]),
                                                      len(ob["status_reads"])))
        if "status_reads_sha256" in e:
            h = hashlib.sha256(bytes(ob["status_reads"])).hexdigest()
            if e["status_reads_sha256"] != h:
                bad.append("status_reads_sha256")
        if "checkpoints" in e:
            for i, ck in enumerate(e["checkpoints"]):
                if i >= len(ob["cks"]):
                    bad.append("ck%d missing" % i)
                    break
                for k in ("tick", "reads", "fetches"):
                    if k in ck and geti(ck[k]) != ob["cks"][i][k]:
                        bad.append("ck%d.%s(%d vs %d)" % (i, k, geti(ck[k]), ob["cks"][i][k]))
                if "state_sha256" in ck and ck["state_sha256"] != ob["cks"][i]["state_sha256"]:
                    bad.append("ck%d.state" % i)
        if bad:
            nfail += 1
            print("FAIL", c["id"], "|", "; ".join(bad[:6]))
        else:
            npass += 1
            if want:
                print("PASS", c["id"])
    print("model: %d pass, %d fail" % (npass, nfail))


if __name__ == "__main__":
    main()
