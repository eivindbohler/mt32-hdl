<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# BReverb vector corpus — the authority

**Sources.** The vectors in this directory hold the recorded output of Munt
(`mt32emu`, commit `4e5cc40c`), file `BReverbModel.cpp`, the integer renderer
in the build without the precise mode. "The device" below means that renderer.
A generator program ran Munt's `BReverbModelImpl<IntSample>`, drove the model
class directly and recorded its output. Nobody checked any vector against
physical hardware. `BUNDLE-README.md` gives the full statement.

This directory holds the golden-vector corpus for the **BReverb** device. The
device is Munt's integer model of the Boss reverb chip, with the settings sets
of the MT-32 and CM-32L / LAPC-I personas. **Wherever the prose of
`math-elements.md`, `topology.md`, `settings.md` or `quirks.md` is ambiguous,
incomplete or wrong, these files decide.** An implementation is correct when it
reproduces every recorded `expect` object exactly.

Nothing in a vector is idealised or hand-authored. Each case is a settings-set
selection, a schedule of parameter events at named tick boundaries, a
self-describing input stream and a tick count. The recorded values are what
Munt's `BReverbModelImpl<IntSample>` produced in response to exactly that
stimulus, starting from power-up.

| file | family | cases | MT-32 | CM-32L | sample-ticks |
| --- | --- | ---: | ---: | ---: | ---: |
| `impulse.jsonl`  | impulse responses: structure, geometry, both personas | 40 | 20 | 20 | 240 366 |
| `step.jsonl`     | steps and held constants: inversion, the entrance IIR, DC, the rails | 46 | 23 | 23 | 288 000 |
| `noise.jsonl`    | wideband PRNG noise, full-scale, attenuated and DC-biased | 32 | 16 | 16 | 304 000 |
| `sweep.jsonl`    | **every** `(time, level)` point, every mode, both sets | 512 | 256 | 256 | 5 321 728 |
| `timing.jsonl`   | every tap's read placement, and the mode-3 echo geometry | 66 | 33 | 33 | 398 133 |
| `wrap.jsonl`     | the wrap-point inventory, both saturation rails, mode 3's freedom from both | 19 | 9 | 10 | 153 000 |
| `param.jsonl`    | mid-stream parameter changes, the feedback tables, the selector, the quirk | 96 | 51 | 45 | 1 229 438 |
| `kill.jsonl`     | the kill case, its drain, and the drain's re-aim | 32 | 16 | 16 | 376 000 |
| `recreate.jsonl` | mode change and reset | 40 | 20 | 20 | 640 000 |
| **total** | | **883** | **444** | **439** | **8 950 665** |

Two further files live with the harness rather than here, because they pin the
harness's own plumbing rather than the device:
`../harness/selftest.jsonl` (20 cases, silent by construction) and
`../harness/selftest-echo.jsonl` (20 cases, one per stimulus generator).
Counting those, the corpus is **923 cases over 8 959 753 sample-ticks**.

The harness in `../harness/` replays these files against a design under test
and reports pass or fail per case; see `../harness/README.md`.

---

## 1. Line format

One JSON object per line, no trailing commas, no comments:

```json
{"id":"timing.mt32.m0.entlink",
 "family":"timing",
 "note":"impulse; the window straddles the entrance period ...",
 "set":"mt32",
 "ticks":2368,
 "events":[{"tick":0,"mode":0,"time":4,"level":7}],
 "stimulus":{"kind":"impulse","at":0,"l":32767,"r":32767},
 "expect":{"ticks":2368,
           "stim_sha256":"...","wet_sha256":"...",
           "head_l":[...],"head_r":[...],
           "windows":[{"at":572,"wet_l":[...],"wet_r":[...]}]}}
```

| field | meaning |
| --- | --- |
| `id` | unique, stable, hierarchical: `family.set.mode.what` |
| `family` | the file's family name |
| `note` | why the case exists, in one sentence |
| `set` | `"mt32"` or `"cm32l"` — the settings set, **constant for the whole case** (`settings.md` §1.1) |
| `ticks` | number of sample-ticks to run |
| `events` | parameter applications, in tick order; see §2 |
| `stimulus` | the input stream, fully described; see §4 |
| `expect` | what the device produced; see §5 |

### 1.1 Sample-ticks and time

A **sample-tick** is one input pair in, one output pair out — the device's only
notion of time (`topology.md` §1.1). Tick numbering starts at 0. Every tick of
a case is run; there is no notion of a tick that produces nothing, and a
conforming device presents a wet pair on **every** tick, including ticks on
which a recreation mute happens.

---

## 2. Parameter events

`events` is a list, in strictly increasing `tick` order, of

```json
{"tick": T, "mode": m, "time": t, "level": l}          // a parameter application
{"tick": T, "reset": true, "mode": m, "time": t, "level": l}   // a reset, then the application
```

An event **takes effect at the start of tick `T`** — that is, tick `T` and
every tick after it see the new coefficients. This is the working assumption
`quirks.md` Q21 records: *a parameter write takes effect at the next tick
boundary.* Q21 is an `[O]`. Munt's `BReverbModel` never observes the question,
so the corpus deliberately does not contain a vector that would pin an
arbitrary phase. Every event in this corpus lands on a tick boundary and never
inside a tick, so no vector depends on the choice.

**Every case has an event at tick 0.** That is not decoration: it is how the
corpus stays out of the indeterminate window of `topology.md` §5.7.4 and
`quirks.md` Q22. The generator program refuses a case without one.

* An event whose `mode` differs from the mode in force is a **recreation**
  (`topology.md` §6.1, Q20): every ring is zeroed, every index is zeroed, the
  element inventory is rebuilt, and the parameters in the same event are then
  applied. All of that completes before tick `T` is processed.
* An event with `"reset": true` is a reset (`topology.md` §6.3): the same
  zeroing, without an inventory change, followed by the application.
* An event whose `mode` is unchanged is **never** a recreation, however far
  `time` and `level` move (`topology.md` §6.5). The tail survives.

---

## 3. What the corpus does not contain, and why

Three deliberate holes. Each is a positive finding, not a gap:

1. **No tick between a recreation and the first parameter application**
   (`topology.md` §8 vector 23, Q22). Coefficients — and in mode 3 the output
   tap positions — are indeterminate there; any vector covering it would pin an
   accident.
2. **No vector that pins the parameter-write phase within a tick** (Q21). See
   §2.
3. **No "mode change to the same mode"** (`topology.md` §8 vector 21). The port
   interface `../harness/README.md` defines expresses a parameter write and a
   mode as one event, so a write with an unchanged mode is *by construction* a
   parameter application, never a recreation. The case is unreachable in this
   interface. What the corpus does instead is pin the contrapositive:
   `recreate.*.m*.samemode` moves `time` and `level` as far as they go with
   `mode` unchanged and shows the tail surviving intact, and
   `recreate.*.m*.reset` covers "the same mode rebuilt from nothing" through
   the reset path.

---

## 4. The stimulus generators

A vector's input stream is **fully described by its own line**. Either the
samples are listed verbatim, or they come from one of the generators below,
each defined here exactly enough to reproduce bit-for-bit. `t` is the tick
index, `0 ≤ t < ticks`; all values are `s16`.

| `kind` | parameters | definition |
| --- | --- | --- |
| `zero` | — | `in_l[t] = in_r[t] = 0` |
| `impulse` | `at`, `l`, `r` | `in_l[t] = l if t == at else 0`; likewise `in_r` with `r` |
| `const` | `l`, `r` | `in_l[t] = l`, `in_r[t] = r` |
| `step` | `at`, `l`, `r` | `in_l[t] = l if t >= at else 0`; likewise `in_r` |
| `square` | `period`, `high`, `hi`, `lo` | `in_l[t] = in_r[t] = hi if (t mod period) < high else lo` |
| `pattern` | `in_l[]`, `in_r[]` | `in_l[t] = in_l[t mod len(in_l)]`, likewise `in_r` — the two arrays may differ in length |
| `verbatim` | `in_l[]`, `in_r[]` | `in_l[t]`, `in_r[t]`; both arrays are exactly `ticks` long |
| `noise` | `seed`, `shift`, `bias` | see §4.1 |

Defaults if a parameter is absent: `at`/`l`/`r`/`bias`/`shift` = 0,
`period` = 2, `high` = 1, `hi` = 32767, `lo` = −32768, `seed` = 1.

### 4.1 The noise generator, exactly

The PRNG is **Marsaglia's xorshift32** with the shift triple `(13, 17, 5)`,
operating on a 32-bit unsigned register `x`:

```
uint32_t next(uint32_t &x) {
    x ^= x << 13;          // all shifts on uint32, wrapping, no sign extension
    x ^= x >> 17;          // logical right shift
    x ^= x << 5;
    return x;
}
```

The recurrence corresponds to the primitive trinomial-based full-period
`xorshift` of period 2³² − 1 over GF(2); `x` is never allowed to be zero.

* `x` is initialised to `seed` at tick 0 of the case, and to `1` if `seed` is
  zero. It is **not** re-seeded on a parameter event, a mode change or a reset:
  a case's noise stream is one continuous sequence over its whole tick range.
* Per tick, **two** words are drawn, the LEFT channel's first:

```
a = next(x);   b = next(x);
va = (int16_t)(uint16_t)(a & 0xFFFF);      // reinterpret the low 16 bits as s16
vb = (int16_t)(uint16_t)(b & 0xFFFF);
in_l[t] = wrap16( (va >> shift) + bias );  // arithmetic right shift, then
in_r[t] = wrap16( (vb >> shift) + bias );  // reduce mod 2^16 into s16
```

`wrap16` is the same `⟨·⟩₁₆` as `math-elements.md` §2.1 — the low sixteen bits
reinterpreted as two's complement, never a clamp. With the default `shift = 0`
and `bias = 0` it is a no-op.

### 4.2 Checking your reconstruction before you blame your design

Every `expect` carries **`stim_sha256`**: SHA-256 over the input stream the
generator above produces, encoded as, per tick in order, `in_l` then `in_r`,
each a 16-bit little-endian two's-complement value — four bytes per tick.

A harness that computes this digest over its own reconstruction and compares it
before comparing any wet sample separates *"my design is wrong"* from *"my test
bench fed it the wrong samples"*. The harness in `../harness/` does exactly
that and reports the two failures differently.

---

## 5. The expectation object

| key | present when | meaning |
| --- | --- | --- |
| `ticks` | always | must equal the case's `ticks`; a design that produced a different number of wet pairs has already failed |
| `stim_sha256` | always | §4.2 |
| `wet_sha256` | always | SHA-256 over the **full** wet stream, same encoding as §4.2: per tick, `wet_l` then `wet_r`, 16-bit little-endian, four bytes per tick |
| `wet_l`, `wet_r` | short cases only | the complete streams, verbatim |
| `head_l`, `head_r` | long cases | the first N ticks, verbatim (N is 8…48 depending on the case) |
| `windows` | most long cases | a list of `{"at": A, "wet_l":[...], "wet_r":[...]}`; the arrays are the wet values for ticks `A, A+1, …` |

The digest is the authority; the verbatim spans exist so that a failure is
*diagnosable* rather than merely detected. Windows are placed where the case's
point is: on an echo arrival, on a lap boundary, on the tick a parameter change
lands, on the tick a kill lifts.

A design passes a case when the digest matches **and** every verbatim span
matches. The two cannot disagree on a conforming design; when they do disagree
on yours, the span tells you where to look and the digest tells you the damage
is not confined to the spans.

---

## 6. Coverage map

Every "what the vectors must pin" item of the three normative documents, and
every `quirks.md` entry with an observable, mapped to the vectors that pin it.
Where a mutation-coverage column appears, it names the deliberately-wrong
implementation that the listed vectors catch and the number of the corpus's 923
cases that catch it (§7).

### 6.1 `math-elements.md` §7

| # | what must be pinned | vectors | mutant / count |
| --- | --- | --- | --- |
| 1 | advance-before-read | `timing.*.m*.entlink`, `impulse.*.m*.full` | `ent_post` 617, `taps_pre` 617 |
| 2 | a full lap of every ring, twice | `impulse.*.m*.full` (every case runs `2 × longest ring + 200` ticks) | — |
| 3 | a tap at offset 1; a tap at offset `N` | offset 1: `timing.mt32.m2.tap1`, `timing.cm32l.m2.tap1`, `impulse.mt32.m0.full`. Offset `N`: **unreachable — see §8.1** | — |
| 4 | the scaled multiply on negative operands | `impulse.*.m*.neg`, `step.*.m*.dcneg`, `step.*.m*.oddpair` | `smul_trunc` 842 |
| 5 | the absent carry term (DC through a long feedback path) | `step.*.m*.dcneg`, `noise.*.m*.bias` | `smul_trunc` 842 |
| 6 | `smul(s, 0)` exact on negatives | `wrap.*.m2.smulzero`, `impulse.*.m2.neg` (189 500 witnessed zero-multiplies of a negative operand) | — |
| 7 | the quarter on odd negative inputs | `wrap.*.m0.quarter`, `step.*.m*.oddpair`, `step.*.m*.dcneg` | `quarter_div` 47 |
| 8 | each reachable row of §6.1 past its rail *(revised 2026-08-30: **four** rows, and sites 5 and 6 need not be separated — §8.4)* | rows 3 & 4: `wrap.{cm32l.m2,cm32l.m1,mt32.m0,mt32.m1}.allpass`. Site 5 alone: `wrap.cm32l.m2.comb5` (242 comb steps where site 5 wrapped and site 6 did not). Site 6 alone: `wrap.*.m0.comb6` (3 265 such steps). Rows 1 and 2 are provably no-ops; **row 7 is unreachable — see §8.2** | `no_clip` 25 |
| 9 | the allpass's re-read of its own reduced stored cell | `wrap.{cm32l.m2,cm32l.m1,mt32.m0,mt32.m1}.allpass` | `ap_fused` **4** |
| 10 | `mix3` clipping on both rails, well past each | `wrap.*.m0.mixrails`, `step.*.m0.pos`/`.neg` — 31 927 positive and 30 613 negative clips, peak unclipped sum 120 755 | `no_clip` 25 |
| 11 | `mix3` at a sum that passes a rail and returns inside one expression | `wrap.*.m0.mixcascade`, `wrap.*.allpass` — 18 378 ticks where the single terminal clip and the per-addition cascade disagree | `mix_cascade` 13 |
| 12 | a mode-3 tick whose taps would clip if the mix existed | `wrap.cm32l.m3.nosat` — 1 023 mode-3 store wraps. **The MT-32 set cannot reach one — see §8.3** | `mode3_clip` **1** |
| 13 | the comb's sign inversion | `step.*.m*.pos`/`.neg`, and essentially everything | `comb_plus` 859 |
| 14 | the comb's two distinct reads | `impulse.*.m*.full`, `timing.*` | `comb_same_idx` 845 |
| 15 | the entrance's discarded advance value | `timing.mt32.m1.entlink` (factor 0x90, ring 962 — the strongest case), all modes 0–2 | `ent_use_next` 407 |
| 16 | the mode-3 feedback tap's post-advance evaluation | `timing.*.m3.echo.t*` (all eight `time` values, both sets) | `md3_fb_pre` 194 |

### 6.2 `topology.md` §8

| # | what must be pinned | vectors | mutant / count |
| --- | --- | --- | --- |
| 1 | an impulse in each of the four modes, two laps of the longest ring | `impulse.*.m{0,1,2,3}.full` | — |
| 2 | left-only and right-only impulses agree | `impulse.*.m*.left` and `impulse.*.m*.right` — **the two must have identical `wet_sha256`** | — |
| 3 | an asymmetric odd input pair | `step.*.m*.oddpair` (−32767 / −32765) | `sum_then_shift` 829 |
| 4 | mode 3 against modes 0–2 at the same amplitude and parameters | `step.*.gap.m2` and `step.*.gap.m3` | `mode3_quarter` 229 |
| 5 | the entrance link read before the entrance update, in every mode 0–2 | `timing.*.m{0,1,2}.entlink` | `ent_post` 617 |
| 6 | comb 1's left tap where `P_L[0] == N_c[1]` | `timing.*.m0.oL1`, `timing.*.m2.oL1` | `oL1_post` 417 |
| 7 | the same tap where `P_L[0] < N_c[1]` | `timing.mt32.m1.oL1`, `timing.cm32l.m1.oL1` — mode 1 is the only place it exists, and there the two forms **agree**, so these cases pass either way; that is the point | — |
| 8 | the other five taps read after their comb's update | `timing.*.m*.tapL{2,3}`, `timing.*.m*.tapR{1,2,3}` | `taps_pre` 617 |
| 9 | the mode-3 feedback tap and both output taps | `timing.*.m3.echo.t*` | `md3_fb_pre` 194 |
| 10 | the mode-3 tap offsets' delay constants (`T+2`, feedback period `T_R+1`) | `timing.*.m3.echo.t*` — windows sit on `T_L+2`, `T_R+2`, `T_R+1+T_L+2` and `2(T_R+1)+2` | `md3_fb_pre` 194 |
| 11 | `mix3` argument order | `impulse.*.m*.full`, `timing.*.m*.tap*` | `mix_swap` 612 |
| 12 | independent clipping of the two channels on one tick | `wrap.*.m0.mixrails`, `step.*.m0.pos` — 35 558 ticks where exactly one channel clipped | — |
| 13 | the wet multiply after the clip | `wrap.*.m0.wetclip` (clipping mix at `level = 3`) | `wet_before_clip` 25 |
| 14 | **every** `(time, level)` pair in every mode | `sweep.*` — 8 × 8 × 4 modes × 2 sets = 512 cases | — |
| 15 | the mode-3 selector's corner `(5,3) (6,2) (6,3) (7,7)` | `param.*.m3.sel.t5l3`, `.t6l2`, `.t6l3`, `.t7l7` (plus `(5,7) (7,2) (6,7) (7,3)`) | `sel_flip` 194 |
| 16 | the mode-3 dry-amp quirk at all eight displaced points and their neighbours, in both sets | `param.*.m3.quirk.t0l{1..7}`, `param.*.m3.quirk.t1l1`, `param.*.m3.undisplaced.t2l{1..7}`, plus the whole `sweep.*.m3.*` grid | `quirk_off` **13, all MT-32** — the CM-32L half is a positive no-op result |
| 17 | `FB` indexed by comb **and** `time`, not by `time` alone | `param.mt32.m{0,1,2}.percomb.t{3,4,5}`, `param.cm32l.m1.percomb.t{3,4,5}` | `fb_flat` 161, `fb_row0` 530 |
| 18 | the kill with a tail in flight, then restored | `kill.*.m*.drain`, `kill.*.m*.long` | `kill_freeze` 14, `kill_keepfb` 16 |
| 19 | the kill entered from each of the four modes | `kill.*.m{0,1,2,3}.drain` | as above |
| 20 | a mode change with a tail in flight | `recreate.*.m{a}to{b}` — eight ordered pairs per set | `recreate_keepbuf` 16 |
| 21 | a mode change to the same mode | **unreachable in this port interface — see §3 item 3** | — |
| 22 | reset from a non-zero state | `recreate.*.m*.reset`, `recreate.*.m*.resettail` | `recreate_keepbuf` 16 |
| 23 | never a tick in the post-recreation window | structural: every case carries an event at tick 0 and the harness applies it in the frame before that tick | — |

### 6.3 `settings.md` §11

| # | what must be pinned | vectors |
| --- | --- | --- |
| 1 | every length in both sets | `impulse.*.m*.full` (windows on each of the six tap arrivals plus the entrance period) |
| 2 | the entrance length's summed `Δ_proc`, all three modes, both sets | `timing.*.m{0,1,2}.entlink` — the window straddles `N_ent`, so an off-by-one lands outside it |
| 3 | mode 3's triple-summed length at `time = 7` | `timing.*.m3.echo.t7` — 40 000 ticks, windows at 8002, 16002 and 32003 |
| 4 | mode 2's 117-cell entrance, both sets | `timing.*.m2.entlink` (468 ticks, four laps), `timing.*.m2.tap1` |
| 5 | the zero entrance filter factor in mode 2, both sets | `wrap.*.m2.smulzero`, `impulse.*.m2.neg` |
| 6 | the entrance output amp's two values | `impulse.mt32.m0.full` vs `impulse.cm32l.m0.full` (0x80 vs 0x60), same in mode 1 |
| 7 | CM-32L mode 2's 0x20 comb filter factor against the MT-32's 0x60 | `sweep.mt32.m2.*` vs `sweep.cm32l.m2.*` at equal `(time, level)` |
| 8 | comb 1's pre-step left tap in a load-bearing row | `timing.{mt32,cm32l}.m{0,2}.oL1` |
| 9 | the same tap in a non-load-bearing row | `timing.{mt32,cm32l}.m1.oL1` |
| 10 | a tap at offset 1 | `timing.{mt32,cm32l}.m2.tap1`, and MT-32 mode 0 via `impulse.mt32.m0.full` |
| 11 | the six mode-0 tap positions in each set separately | `impulse.mt32.m0.full` vs `impulse.cm32l.m0.full`; `timing.*.m0.tap{L,R}*` |
| 12 | per-comb indexing at `time ∈ {3,4,5}` | `param.mt32.m{0,1,2}.percomb.t{3,4,5}`, `param.cm32l.m1.percomb.t{3,4,5}` |
| 13 | the dead row not applied to a live element | `param.*.m{0,1,2}.deadrow` (`time = 0`, where comb 1's factor is 0x28 and the dead row is 0x00) |
| 14 | CM-32L mode 2's whole-table feedback substitution | `sweep.cm32l.m2.*` against `sweep.mt32.m2.*` |
| 15 | right-equals-twice-left at all eight `time` values | `timing.*.m3.echo.t{0..7}` — a sweep, so `t7` is checked as part of it and not alone |
| 16 | the selector's corner | `param.*.m3.sel.*` |
| 17 | the selector's polarity (decay *shorter* inside the region) | `param.*.m3.sel.t6l3` against `param.*.m3.sel.t6l2`, same `time`, decay measured over `3(T_R+1)` ticks |
| 18 | the quirk at its five observable MT-32 points | `param.mt32.m3.quirk.t0l{1,3,5,7}`, `param.mt32.m3.quirk.t1l1`, against `param.mt32.m3.undisplaced.t2l{1,3,5,7}` |
| 19 | the three unobservable displaced MT-32 points | `param.mt32.m3.quirk.t0l{2,4,6}` — recorded, and documented as not distinguishing |
| 20 | the same eight points in the CM-32L set | `param.cm32l.m3.quirk.*` — all eight unobservable, a positive result |
| 21 | the MT-32 set's constant modes-0-to-2 dry amp | `sweep.mt32.m{0,1,2}.t4l{0..7}` vs `sweep.cm32l.m{0,1,2}.t4l{0..7}` |
| 22 | the CM-32L wet row's repeated top entry | `sweep.cm32l.m{0,1,2}.t*l6` vs `…l7` |
| 23 | the mode-3 wet level-0 delta | `sweep.mt32.m3.t*l0` vs `sweep.cm32l.m3.t*l0` |
| 24 | all 64 points in every mode of both sets | `sweep.*` |
| 25 | the kill's decay geometry, not just its silence | `kill.*.m*.drain` with `kill.*.m*.reaim` as the audible companion |

### 6.4 `quirks.md` — the "Pinned by" column

| quirk | vectors | mutant / count |
| --- | --- | --- |
| Q1 comb 1's left tap read before the update | `timing.*.m{0,2}.oL1` (load-bearing) **and** `timing.*.m1.oL1` (equivalent) | `oL1_post` 417 |
| Q2 the comb inverts on store | `step.*.m*.pos`/`.neg` | `comb_plus` 859 |
| Q3 **RETIRED 2026-08-30** — the comb's two reductions | **not pinnable — the two forms are identical. See §8.4** | `comb_fused` **0** |
| Q4 the comb's two distinct reads | `impulse.*.m*.full` | `comb_same_idx` 845 |
| Q5 the allpass re-reads its own reduced cell | `wrap.*.allpass` (four cases) | `ap_fused` 4 |
| Q6 mode 3 has no saturation | `wrap.cm32l.m3.nosat`; MT-32 unreachable, §8.3 | `mode3_clip` 1 |
| Q7 the entrance's dead feedback field | negative fact; the observable consequence is Q8's | — |
| Q8 the dead feedback row is all zeroes | `param.*.m{0,1,2}.deadrow` | `fb_row0` 530 |
| Q9 the entrance discards its advance-and-read value | `timing.mt32.m1.entlink` | `ent_use_next` 407 |
| Q10 the entrance's one-sample recursion | `timing.*.m{0,1}.entlink`, `impulse.*.m{0,1}.full` | `ent_no_recursion` 407 |
| Q11 mode 2's entrance filter factor is an exact zero | `wrap.*.m2.smulzero` | `smul_trunc` 842 |
| Q12 the kill drains **and re-aims** | `kill.*.m*.drain` + `kill.*.m*.long` + `kill.*.m*.reaim` | `kill_freeze` 14, `kill_keepfb` **16** |
| Q13 the mode-3 dry-amp displacement | `param.*.m3.quirk.*`, `param.*.m3.undisplaced.*`, `sweep.*.m3.*` | `quirk_off` 13 |
| Q14 mode 3 is 6 dB louder; zero margin at the negative rail | `step.*.gap.m{2,3}`, `step.*.m3.negrail` (88 390 exact-rail ticks) | `mode3_quarter` 229, `sum_then_shift` 829 |
| Q15 mode 3's delay constants counted twice | `timing.*.m3.echo.t*` | `md3_fb_pre` 194 |
| Q16 the mode-3 right tap is exactly twice the left | `timing.*.m3.echo.t{0..7}` as a sweep | — |
| Q17 the mode-3 feedback selector | `param.*.m3.sel.*`, `sweep.*.m3.*` | `sel_flip` 194, `tapfb_fold` 22 |
| Q18 the mode-3 entrance-amp field is zero and fatal if applied | any mode-3 vector with nonzero output | `md3_ent_amp` 235 |
| Q19 a tap offset of 1 | `timing.*.m2.tap1`, `impulse.mt32.m0.full` | — |
| Q20 a mode change destroys and rebuilds | `recreate.*.m{a}to{b}`, `recreate.*.m*.reset`; the "same mode" half is §3 item 3 | `recreate_keepbuf` 16 |
| Q21 the parameter-write phase | deliberately **not** pinned; §2 | — |
| Q22 the post-recreation window | deliberately **never entered**; §3 item 1 | — |
| Q23 the multiply's dead second argument | `step.*.m*.dcneg`, `noise.*.m*.bias` | `smul_trunc` 842 |
| Q24 four Munt alternatives that are not this device | quarter: `wrap.*.m0.quarter`; mix: `wrap.*.m0.mixcascade`; multiply: `step.*.m*.dcneg`; dither and DC bias: determinism — every vector, twice | `quarter_div` 47, `mix_cascade` 13, `smul_trunc` 842 |
| Q25 the redundant re-mask of `time` | `timing.*.m3.echo.t{0..7}` | — |
| Q26 Munt's activity threshold | not in the audio path; nothing to pin | — |
| Q27 the personas are geometrically identical in modes 1 and 2 | `impulse.mt32.m0.full` vs `impulse.cm32l.m0.full` — mode 0 is the only mode whose geometry differs | — |

---

## 7. Mutation coverage

The corpus is *generated* from Munt's `BReverbModel`. It is also *checked*
against 29 deliberately-wrong implementations, one per plausible mistake the
documents warn about. Those implementations are variants of the second model
that §10 describes, and they are not part of this repository. Each mutant is
run over all 923 cases and the number of cases whose `wet_sha256` changes is
recorded. A mutant no vector catches is a hole in the corpus — or, as it turns
out twice here, a claim in the documents that is not observable at all.

| mutant | what it does wrong | cases that catch it | first |
| --- | --- | ---: | --- |
| `oL1_post` | reads comb 1's left tap after the step at `P_L[0]` | 417 | `impulse.mt32.m0.full` |
| `taps_pre` | reads the other five taps before their comb's step | 617 | `impulse.mt32.m0.full` |
| `ent_post` | reads the entrance link after the entrance step | 617 | `impulse.mt32.m0.full` |
| `comb_plus` | comb stores `+ f` instead of `− f` | 859 | `impulse.mt32.m0.full` |
| `comb_same_idx` | comb reads both cells from the same index | 845 | `impulse.mt32.m0.full` |
| `comb_fused` | evaluates the comb store wide, reducing once | **0** | — (§8.4) |
| `ap_fused` | allpass returns the fused wide value | 4 | `wrap.cm32l.m2.allpass` |
| `ent_use_next` | entrance uses its discarded advance-and-read value | 407 | `impulse.mt32.m0.full` |
| `ent_no_recursion` | entrance drops its one-sample recursion | 407 | `impulse.mt32.m0.full` |
| `fb_row0` | indexes the feedback table from row 0 | 530 | `impulse.mt32.m0.full` |
| `fb_flat` | gives all three combs one feedback row | 161 | `impulse.mt32.m0.full` |
| `mode3_clip` | clips instead of wrapping on the mode-3 path | 1 | `wrap.cm32l.m3.nosat` |
| `mode3_quarter` | quarters mode 3's inputs like modes 0–2 | 229 | `impulse.mt32.m3.full` |
| `md3_fb_pre` | reads mode 3's feedback tap before the advance | 194 | `impulse.mt32.m3.full` |
| `md3_ent_amp` | applies mode 3's dead entrance amp | 235 | `impulse.mt32.m3.full` |
| `tapfb_fold` | folds `TAPFB(0)` into `F_td` (both 0x68) | 22 | `sweep.mt32.m3.t6l3` |
| `sel_flip` | inverts the mode-3 feedback selector | 194 | `impulse.mt32.m3.full` |
| `quirk_off` | drops the mode-3 dry-amp displacement | 13 | `sweep.mt32.m3.t0l1` |
| `mix_cascade` | clips after each of the four additions | 13 | `wrap.cm32l.m2.allpass` |
| `mix_swap` | permutes `mix3`'s first and third arguments | 612 | `impulse.mt32.m0.full` |
| `no_clip` | wraps instead of clipping in `mix3` | 25 | `step.mt32.m0.pos` |
| `wet_before_clip` | applies the wet level before the clip | 25 | `step.mt32.m0.pos` |
| `quarter_div` | quarter as `(s >> 1) / 2` | 47 | `step.mt32.m0.dcneg` |
| `smul_trunc` | scaled multiply rounds toward zero | 842 | `impulse.mt32.m0.full` |
| `sum_then_shift` | shifts the input sum instead of each input | 829 | `impulse.mt32.m0.full` |
| `kill_freeze` | gates the tick while the kill is in force | 14 | `kill.mt32.m0.drain` |
| `kill_keepfb` | keeps the pre-kill feedback factors and tap positions | 16 | `kill.mt32.m0.drain` |
| `recreate_keepidx` | zeroes the cells on recreation but keeps the indexes | **0** | — (§8.5) |
| `recreate_keepbuf` | reconfigures in place, keeping ring contents | 16 | `recreate.mt32.m0to1` |

`kill_keepfb` is the one that matters most for `quirks.md` Q12: it is a kill
that silences correctly, drains correctly *in every respect except the decay
re-aim*, and recovers correctly-shaped audio. Sixteen vectors catch it —
`kill.*.m*.drain` and `kill.*.m*.long` in all four modes of both sets. A
corpus that only checked "silence, then something comes back" would pass it.

---

## 8. Negative space — what a vector cannot show

These are findings, recorded here because the alternative is a reader assuming
the corpus forgot.

### 8.1 A tap at offset `N` is never read

`math-elements.md` §3.3.2 admits offsets `0 ≤ i ≤ N`, and §7 vector 3 asks for
a tap at offset `N`. `settings.md` §10.4.1 already observes that no such tap
exists: the only table value that equals a ring length is `P_L[0]` in the four
rows where `P_L[0] == N_c[1]`, and it is always used with the `−1` adjustment.
The corpus confirms it — the largest offset actually read anywhere is 16002,
mode 3's right output at `time = 7`, and it is `N_td − 1`. Offset `N` is
unreachable, and that is a positive finding.

### 8.2 The entrance's `w` (row 7 of the wrap inventory) cannot wrap

`math-elements.md` §6.1 gives row 7, `smul(l, F) + u`, a reachable range of
`[−65408, 65406]`, and §7 vector 8 asks for each reachable row to be driven
past its rail. **Row 7 cannot be, with any `s16` input pair, in any mode of
either set.** The bound follows from the settings tables alone:

```
|u|max = |d|max = 16384 · A_dry_max / 256          (quarter of each input, summed)
|w|max = |u|max / (1 − F_ent · A_ent / 65536)      (the entrance's one-pole fixed point)
```

| set | mode | `A_dry` max | `F_ent · A_ent / 65536` | `\|w\|` bound |
| --- | --- | --- | --- | --- |
| MT-32 | 0 | 0x80 | 0.34375 | 12 483 |
| MT-32 | 1 | 0x80 | 0.28125 | 11 398 |
| MT-32 | 2 | 0x80 | 0 | 8 192 |
| CM-32L | 0 | 0xD0 | 0.234375 | 17 387 |
| CM-32L | 1 | 0xE0 | 0.1875 | **17 644** |
| CM-32L | 2 | 0xE0 | 0 | 14 336 |

The largest bound is 17 644, comfortably inside `s16`. Across all 923 cases the
observed peak `|smul(l, F_ent) + u|` is **17 645** — the bound plus one count of
floor rounding — reached by `step.cm32l.m1.neg`. Row 7's reduction is a no-op
in this device; the corpus cannot exercise it and no implementation can be
wrong about it. Rows 1 and 2 are already stated as provable no-ops by §6.2.

**Recommendation:** `math-elements.md` §7 vector 8 should say *four* reachable
rows, not five, and §6.1 should mark row 7 the way it marks rows 1 and 2 —
"cannot wrap given the settings", as distinct from "cannot wrap over the
operand plane". The range column is right about the operand plane; it just is
not reachable from the device's inputs.

**Applied** as errata 2026-08-30: `math-elements.md` §6.1 row 7, §6.5 (the
bound table above, restated there) and §7 vector 8.

### 8.3 Mode 3 can only be shown saturation-free in the CM-32L set

`quirks.md` Q6 asks for "a mode-3 tick whose taps would clip if the mix
existed". Mode 3's only wrappable site is the tap-delay store, and whether it
is reachable depends on the dry amp:

```
|d|max = 32768 · A_dry / 256          (mode 3 HALVES, so d0 reaches ±32768)
|store| ≤ 2 · (0x68/256) · |cell|max + |d|max ,   |cell|max ≤ 32767
```

* **CM-32L**: `A_dry` reaches 0x50, so `|d| ≤ 10240` and the recursion's fixed
  point is 54 613 — well past the rail. `wrap.cm32l.m3.nosat` reaches it, 1 023
  times, and `mode3_clip` is caught.
* **MT-32**: `A_dry` never exceeds 0x20, so `|d| ≤ 4096` and the fixed point is
  **21 845**. Nothing on the MT-32 mode-3 path can leave `s16`. A search over
  square waves at every feedback period and a coordinate ascent on the store
  magnitude both stall at 20 307. Both searches ran in the generator program.

So in the MT-32 persona, mode 3 with a clip inserted on the store is
**bit-identical** to the specification. `wrap.mt32.m3.nosat` is kept in the
corpus as the record of that negative result. Q6's hazard is real, but it is
only observable in one of the two personas.

**Applied** as errata 2026-08-30: `quirks.md` Q6 ("Where it is observable") and
`math-elements.md` §7 vector 12.

### 8.4 The comb's two reductions are not two — Q3 and §5.2.4 are wrong

`math-elements.md` §5.2.4 says:

> `⟨smul(l,F) − f⟩₁₆` is not the same as `⟨smul(l,F) − u − smul(v,G)⟩₁₆`
> evaluated wide; where `u + smul(v,G)` wraps, the two differ.

and `quirks.md` Q3 builds a whole entry on it, demanding "two *separate*
vectors, one wrapping at the intermediate and one wrapping only at the store".

**This is false, and no vector can pin it.** Reduction modulo 2¹⁶ is a ring
homomorphism for addition and subtraction:

```
⟨ a − ⟨b⟩₁₆ ⟩₁₆  =  ⟨ a − b ⟩₁₆      for every a, b
```

so the sequential form and the fused wide form are *identically equal*, at
every operand, wrapping or not. The corpus demonstrates it empirically as well
as algebraically: the `comb_fused` mutant — which evaluates
`⟨smul(l,F) − (u + smul(v,G))⟩₁₆` in one wide expression — is caught by **0 of
923 cases**, including the 376 comb steps where site 5 genuinely wraps and the
242 where site 5 wraps and site 6 does not.

The same is *not* true of the allpass (Q5, §5.1.2), where the intermediate is
consumed by a **shift** before it is added — and shifts do not commute with the
reduction. Q5 is load-bearing and is pinned (four vectors, mutant caught).
Nor is it true of the entrance's `w`, which is consumed by a **multiply**
(§5.3.1) — though that site is unreachable for a different reason (§8.2).

**Recommendation:** `math-elements.md` §5.2.4 should be corrected to say that
`f`'s reduction is unobservable because its only consumer is a subtraction, and
that an implementation may carry it at any width. `math-elements.md` §7 vector
8's demand that sites 5 and 6 be exercised separately should be dropped, and
`quirks.md` Q3 should be rewritten or retired. The corpus still *contains* the
separating vectors (`wrap.cm32l.m2.comb5`, `wrap.*.m0.comb6`) because they are
useful stress cases, but they do not distinguish anything at this site.

**Applied** as errata 2026-08-30: `math-elements.md` §5.2.4 (claim retired in
place), §2.2.4, §6.6 and §7 vector 8; `quirks.md` Q3 **retired at its number**,
with Q5 named as the live case.

### 8.5 A recreation's index reset is unobservable given the zeroing

`topology.md` §6.1 requires a recreation to zero every cell **and** every
index. The `recreate_keepidx` mutant — cells zeroed, indexes left where they
were — is caught by **0 of 923 cases**, and cannot be caught by any: every ring
operation is expressed relative to the ring's own index, so a uniformly-zero
ring behaves identically whatever the index is. The requirement is therefore
implied by the zeroing rather than independent of it.

This is worth knowing because Munt has a host-side configuration in which a
mode change reuses preallocated per-mode models and calls a mute that zeroes
cells without touching indexes (`Synth.cpp`, lines 2011 to 2014). That
configuration is *not* a divergence from `topology.md` §6.1's observable
content. The `recreate_keepbuf`
mutant — a genuine "reconfigure in place", contents preserved — is caught by 16
vectors, which is the real content of Q20.

**Applied** as errata 2026-08-30: `topology.md` §6.1, §6.6 and §8 vector 20;
`quirks.md` Q20.

### 8.6 The dead feedback row's off-by-one kill signature

`quirks.md` Q8 warns that indexing the feedback table from row 0 rather than
row 1 gives comb 1 a factor of 0x00 at every `time`, which by
`math-elements.md` §4.1.5 is an exact kill. The harness cannot *force* an
implementation to make that mistake, so there is no vector for the bug itself —
only vectors that catch it. What the symptom looks like, so it is recognisable
without a debugger:

* The device still makes sound. Comb 1's two taps still carry the direct
  allpass-chain signal, so the first arrival at `oL1` and `oR1` is present and
  correct.
* What is missing is comb 1's **recirculation**: no second arrival at
  `N_c[1]` ticks after the first, no third at `2·N_c[1]`, and no contribution
  from comb 1 anywhere in the tail. Combs 2 and 3 are unaffected.
* Because `mix3` weights comb 1 by 3/2 on both channels, the tail loses its
  heaviest-weighted early component and the result reads as **thin and short**
  rather than as an obvious fault — a mix problem, not an index problem.
* The tell in this corpus is `param.*.m{0,1,2}.deadrow`: at `time = 0` comb 1's
  true factor is 0x28 and the dead row's is 0x00, so a correct device shows a
  comb-1 tail and the faulty one shows none. The `fb_row0` mutant is caught by
  530 cases, but the `deadrow` vectors are the ones that say *why*.

A second, subtler form of the same off-by-one applies the dead row to comb 1
while shifting combs 2 and 3 up by one — which in the MT-32 set silently gives
comb 2 comb 1's distinct row at `time ∈ {3,4,5}`. `param.mt32.m*.percomb.t{3,4,5}`
is placed exactly there.

---

## 9. Determinism

The device is deterministic: no dither, no noise, no denormal guard, nothing
time-dependent beyond the tick count (`quirks.md` Q24). That is a property of
the renderer this bundle specifies, Munt's integer renderer in the build
without the precise mode. It is not a statement about the chip. Munt's comment
at `BReverbModel.cpp` line 248 reads: "This introduces reverb noise which
actually makes output from the real Boss chip nondeterministic". Two runs of
the same vector must produce identical output, bit for bit. Every case in this
corpus was run twice, once when generated and once when replayed from the
`.jsonl` alone, and all 923 reproduced identically.

---

## 10. Provenance

A generator program ran Munt's `BReverbModelImpl<IntSample>` (`mt32emu`, commit
`4e5cc40c`, the build without the precise mode) and recorded its output for
every case here. The generator program drove the model class directly, with
exactly the stimulus and the event schedule the case's own line describes,
starting from power-up. Nothing is idealised and nothing is hand-authored.

Alongside it, a second model written **purely from the four normative
documents** — `math-elements.md`, `topology.md`, `settings.md` and `quirks.md`,
with no other input — was run over the same cases and compared tick by tick.
The corpus is only written if that second model agrees bit-exactly on every
tick of every case, which it does: **923 cases, 8 959 753 ticks, zero
divergences.** That agreement shows that the documents say what Munt's code
does, subject to the four corrections in §8. It shows nothing about physical
hardware.

The witness counts quoted in §6 come from the same second model. They are the
number of times each wrap site was crossed, the number of times `mix3` clipped
at each rail, and the peak pre-reduction magnitude at every reduction site. A
claim that a vector *exercises* a site is therefore a count taken in a run of
the second model. The mutation matrix of §7 is produced the same way: 29
deliberately-wrong variants of that model, each run over all 923 cases, with
the number of cases whose `wet_sha256` moves recorded per variant.

The generator program, the second model and its 29 variants are not part of
this repository.
