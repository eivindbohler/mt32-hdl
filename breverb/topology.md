<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# topology.md — BReverb per-sample dataflow (B2)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), file `BReverbModel.cpp`, the integer renderer
in the build without the precise mode. §5.5 and §6 also use the reverb calls
in `Synth.cpp`. "Munt" below means that code. Where the text cites what the
chip does, it repeats a statement by Munt's authors in a Munt comment. Nobody
checked any statement here against physical hardware. `BUNDLE-README.md` gives
the full statement.

Normative. This document specifies how the BReverb device's elements are
wired, in what order they are evaluated within one sample tick, where each
output tap is read relative to its own element's update, and how the three
parameters reach the datapath.

It is the companion to `math-elements.md`, which owns the arithmetic. Every
operation named here — `smul`, `halve`, `quarter`, `mix3`, `clip16`,
`advance_and_read`, `tap`, and the four element steps — is defined there and is
used here with exactly that meaning. The global 16-bit wrap rule
(`math-elements.md` §2.2) and the single saturation exception
(`math-elements.md` §2.3) apply throughout and are not restated.

Covered here: the external shape of the device; the modes-0-to-2 dataflow with
its before/after tap timing; the mode-3 dataflow with its delay-constant
budget; parameter application per mode; the kill case; and mode-change and
reset semantics.

**Not** covered here:

* the numeric value of any length, factor, amplitude or tap position. Those
  are the **settings document**'s subject. Everything this document needs is
  named symbolically in §2.3 and the settings document supplies the numbers,
  once per settings set.
* pins, handshakes, strobes, cycle budgets, memory organisation, and anything
  about the machine the device is embedded in. Those are the **port-contract
  document**'s subject. §7 states what this document deliberately leaves free.
* the arithmetic itself — `math-elements.md`.

Claim tags are as in `math-elements.md`:

* `[R]` reference-exact. Transcribed from Munt's `BReverbModel.cpp`. Not
  checked against physical hardware.
* `[D]` derived. A proved consequence of one or more `[R]` claims, such as a
  bound, an equivalence or a reachability argument. It adds no assumption. Not
  checked against physical hardware.
* `[O]` open. Munt's `BReverbModel.cpp` does not determine it. The text says
  what an implementation must choose. Not checked against physical hardware.

Claim ids `[T-nn]` index the ledger in §9.

---

## 1. External shape

**1.1 `[R]`** (T-01) The device is a **stereo-in, stereo-out, tick-synchronous**
block. Per **sample tick** it consumes one input pair and produces one output
pair:

```
in     xL , xR      s16   the dry stereo pair presented to the device
out    wL , wR      s16   the wet stereo pair the device returns
```

There is exactly one input pair and exactly one output pair per tick, always,
with no notion of a tick that produces nothing.

**1.2 `[R]`** (T-01) Three parameters configure it:

```
mode    u2    0 .. 3      selects the topology and the settings row
time    u3    0 .. 7      "reverb time"
level   u3    0 .. 7      "reverb level"
```

`time` and `level` are masked to three bits on application (§5.1); `mode`
selects between the two topologies of §3 and §4.

**1.3 `[D]`** (T-01) **The device is monophonic internally.** In every mode
the two inputs are summed to one signal before anything else happens (§3.2,
§4.1), and the stereo image of the output is produced **entirely** by reading
the same rings at different tap positions. There is no second signal path, no
cross-feed, and no per-channel state. An implementation that duplicates the
datapath per channel is wasting exactly half of it.

**1.4 `[D]`** (T-01) The two output channels are computed from side-effect-free
tap reads (`math-elements.md` §3.3.1) taken after the same element updates.
Producing one channel, both, or neither therefore leaves the device's state
identical. Munt's code permits suppressing either channel, and the suppression
changes nothing. This specification always produces both.

**1.5 `[O]`** (T-01) Nothing here fixes **when** within a tick the input is
sampled or the output is presented, nor how many machine cycles a tick takes.
That is the port-contract document's subject; §7 lists it among the free
choices.

---

## 2. Structure and symbols

### 2.1 Modes 0–2: the series-parallel topology

**2.1.1 `[R]`** (T-02) In modes 0, 1 and 2 the device is

```
      xL ─┐
          ├─ input sum ─→ dry amp ─→ [ ENT ]                  (entrance delay + lowpass)
      xR ─┘                             │
                                        │ one tap, read BEFORE ENT updates
                                        ▼
                              [ AP0 ]→[ AP1 ]→[ AP2 ]         (three series allpasses)
                                        │
                          ┌─────────────┼─────────────┐        the SAME value to all three
                          ▼             ▼             ▼
                       [ C1 ]        [ C2 ]        [ C3 ]     (three parallel feedback combs)
                          │             │             │
                       2 taps        2 taps        2 taps      (six taps, §3.6)
                          └──────┬──────┴──────┬──────┘
                            mix3 → wet amp   mix3 → wet amp
                                 wL               wR
```

Seven ring elements: one entrance delay, three allpasses, three combs.

**2.1.2 `[R]`** (T-02) The three combs are **parallel**: each receives the same
allpass-chain output, and their outputs never meet except in the two output
mixes. No comb feeds another.

**2.1.3 `[R]`** (T-02) The allpasses are **series**: each consumes the
previous one's return value, in the fixed order `AP0`, `AP1`, `AP2`.

**2.1.4 `[R]`** (T-02) The entrance element's output does **not** reach the
allpasses through a return value — the entrance step has none
(`math-elements.md` §5.3.1). It reaches them through a **tap** the topology
reads, and that tap is read *before* the entrance updates (§3.3).

### 2.2 Mode 3: the tap-delay topology

**2.2.1 `[R]`** (T-03) In mode 3 the device is a single element:

```
      xL ─┐
          ├─ input sum ─→ dry amp ─→ [ TD ]  ←── feedback tap, offset T_R + Δ_fb
      xR ─┘                            │
                                       ├─ left  tap, offset T_L + Δ_out ─→ wet amp ─→ wL
                                       └─ right tap, offset T_R + Δ_out ─→ wet amp ─→ wR
```

There are **no allpasses and no entrance delay in mode 3**. The device holds
one ring.

**2.2.2 `[D]`** (T-03) Consequently mode 3 uses no `mix3`, and — per
`math-elements.md` §2.3.2 — **mode 3 contains no saturation whatever**.

### 2.3 Symbols supplied by the settings document

Every quantity below is a per-settings-set, per-mode constant except where the
"selected by" column says otherwise. The settings document supplies all of
them; this document uses only their names.

| symbol | type | applies to | selected by |
| --- | --- | --- | --- |
| `N_ap[j]`, j = 0,1,2 | length | modes 0–2 | mode |
| `N_ent` | length | modes 0–2 | mode — see §3.1.2 |
| `N_c[i]`, i = 1,2,3 | length | modes 0–2 | mode |
| `N_td` | length | mode 3 | — see §4.2 |
| `F_ent` | u8 | entrance filter factor | mode |
| `F_c[i]`, i = 1,2,3 | u8 | comb filter factors | mode |
| `F_td` | u8 | tap-delay filter factor | — |
| `A_ent` | u8 | entrance output amp | mode |
| `P_L[k]`, `P_R[k]`, k = 0,1,2 | offsets | output taps, modes 0–2 | mode |
| `FB(i, t)` | u8 | comb feedback factor | mode, comb index, `time` |
| `TAPL(t)`, `TAPR(t)` | offsets | mode-3 tap positions | `time` |
| `TAPFB(sel)` | u8 | mode-3 feedback factor | a two-way selector, §5.3.2 |
| `DRY(idx)` | u8 | dry amp | mode, an index, §5.4 |
| `WET(v)` | u8 | wet level | mode, `level` |

Three unit delay constants are topology, not settings, and are fixed at 1 for
every mode and every settings set (§4.2):

```
Δ_proc = 1      the process delay
Δ_fb   = 1      the mode-3 feedback delay
Δ_add  = 1      the mode-3 additional delay
Δ_out  = Δ_proc + Δ_add = 2
```

In Munt's code the three constants are `PROCESS_DELAY`,
`MODE_3_FEEDBACK_DELAY` and `MODE_3_ADDITIONAL_DELAY` (`BReverbModel.cpp`,
lines 35 to 38). Munt's comment explains `PROCESS_DELAY` (§3.1.2). Munt gives
no reason for the two mode-3 constants (§4.2.2).

**2.3.1 `[D]`** (T-04) The entrance element's feedback-factor slot
(`math-elements.md` §5.3.4) has no symbol above because it does not exist as a
live quantity. The settings document reserves a row of its feedback table for
it; that row is dead and nothing in this document reads it.

---

## 3. Modes 0–2: the tick

### 3.1 Element instantiation

**3.1.1 `[R]`** (T-05) The mode's seven elements are: three allpasses of
lengths `N_ap[0..2]`; one entrance delay of length `N_ent` with filter factor
`F_ent` and output amp `A_ent`; three combs of lengths `N_c[1..3]` with filter
factors `F_c[1..3]`. Feedback factors reach the combs by parameter
application (§5.2).

**3.1.2 `[R]`** (T-05) **The entrance ring's length carries the process
delay.** Munt's comment above `PROCESS_DELAY` reads "Because LA-32 chip makes
it's output available to process by the Boss chip with a significant delay,
the Boss chip puts to the buffer the LA32 dry output when it is ready and
performs processing of the _previously_ latched data. Of course, the right way
would be to use a dedicated variable for this, but our reverb model is way
higher level, so we can simply increase the input buffer size."
(`BReverbModel.cpp`, lines 31 to 34). Munt's code therefore represents that
one-tick latency by lengthening the entrance ring, with no separate register:

```
N_ent  =  D_ent  +  Δ_proc
```

where `D_ent` is the entrance delay's nominal length. The settings document
states which of the two it tabulates; if it tabulates `N_ent` directly, this
relation is its provenance and not an additional addition to perform.

**3.1.3 `[D]`** (T-05) No other length in modes 0–2 carries a delay constant.
The allpass and comb lengths are nominal.

### 3.2 Input conditioning

**3.2.1 `[R]`** (T-06) The tick begins by **quartering** each input and summing:

```
d₀  =  ⟨ quarter(xL) + quarter(xR) ⟩₁₆
```

Each input is shifted **before** the addition; the sum of the shifted values is
not the shift of the sum, and swapping the order changes the low bit on odd
inputs.

**3.2.2 `[R]`** (T-06) The dry amp is then applied:

```
d  =  smul(d₀, A_dry)
```

`d` is the one mono signal the whole device processes this tick.

**3.2.3 `[D]`** (T-06) `d₀` cannot leave `s16` (`math-elements.md` §6.1 row 1),
so the reduction is a no-op here; and `smul` never wraps
(`math-elements.md` §4.1.3), so `d` is exact.

### 3.3 The entrance link — read BEFORE the entrance updates

**3.3.1 `[R]`** (T-07) **Before** the entrance element takes its step, the
topology reads one tap on it:

```
ℓ₀  =  ENT.tap(N_ent − 1)              index at p — BEFORE ENT's update
```

**3.3.2 `[R]`** (T-07) Only then does the entrance take its step with the dry
signal:

```
ENT.entrance_step(d)                   see math-elements.md §5.3.1
```

**3.3.3 `[D]`** (T-07) **This ordering is mandatory, not stylistic.** With the
index at `p`, `tap(N_ent − 1)` addresses cell `(p + 1) mod N_ent = p'`
(`math-elements.md` §3.3.1) — which is *exactly the cell the entrance step is
about to overwrite*. Reading it after the step returns the incoming value
instead of the outgoing one, in every settings set and on every tick. There is
no configuration in which the post-step read is equivalent; this is the `i ≡ 0
(mod N)` case of `math-elements.md` §3.4.2.

**3.3.4 `[D]`** (T-07) `ℓ₀` is therefore the entrance ring's **oldest** sample:
the value stored `N_ent` ticks ago. The entrance element is a pure delay of
`N_ent` ticks with a lowpass and an output scaling applied on the way in.

**3.3.5 `[D]`** (T-07) `ℓ₀` is numerically identical to the value the
entrance step's own advance-and-read returns and discards
(`math-elements.md` §5.3.1): both name cell `p'`, and nothing writes between
the two reads. An implementation may fuse them into a single access. This is
the only such fusion the device permits.

### 3.4 The allpass chain

**3.4.1 `[R]`** (T-08) The link passes through the three allpasses in order,
each consuming the previous return value:

```
ℓ₁  =  AP0.allpass_step(ℓ₀)
ℓ₂  =  AP1.allpass_step(ℓ₁)
ℓ₃  =  AP2.allpass_step(ℓ₂)
```

**3.4.2 `[R]`** (T-08) `ℓ₀` reaches `AP0` unmodified. Munt's precise mode adds
`−1` here, and Munt's comment says the term "introduces reverb noise which
actually makes output from the real Boss chip nondeterministic"
(`BReverbModel.cpp`, line 248). The precise mode is not this device
(`math-elements.md` §4.4.1), and this device adds no term.

**3.4.3 `[D]`** (T-08) The three allpasses have no taps and no parameters.
Nothing in `time`, `level` or the settings tables reaches them except their
three lengths.

### 3.5 The three combs

**3.5.1 `[R]`** (T-09) `ℓ₃` — the same value, not three copies of a running
sum — drives all three combs:

```
C1.comb_step(ℓ₃)        with  F_c[1] , G_c[1]
C2.comb_step(ℓ₃)        with  F_c[2] , G_c[2]
C3.comb_step(ℓ₃)        with  F_c[3] , G_c[3]
```

**3.5.2 `[D]`** (T-09) The three steps are mutually independent: each touches
only its own ring, and each reads only cells of that ring. Their relative
order is therefore unobservable and an implementation may evaluate them in any
order or concurrently. What is **not** free is their order relative to the
taps of §3.6.

### 3.6 The six output taps, and their timing

**3.6.1 `[R]`** (T-10) The device takes six taps, three per output channel,
one per comb per channel:

| tap | ring | offset | when |
| --- | --- | --- | --- |
| `oL1` | `C1` | `P_L[0] − 1` | **BEFORE** `C1`'s step |
| `oL2` | `C2` | `P_L[1]` | after `C2`'s step |
| `oL3` | `C3` | `P_L[2]` | after `C3`'s step |
| `oR1` | `C1` | `P_R[0]` | after `C1`'s step |
| `oR2` | `C2` | `P_R[1]` | after `C2`'s step |
| `oR3` | `C3` | `P_R[2]` | after `C3`'s step |

**3.6.2 `[R]`** (T-10) **`oL1` is the exception and it is read first, at an
offset one smaller than the others.** The complete ordering of §3.5 and §3.6
is:

```
oL1  =  C1.tap(P_L[0] − 1)            index at p — BEFORE C1's step

C1.comb_step(ℓ₃)  ;  C2.comb_step(ℓ₃)  ;  C3.comb_step(ℓ₃)

oL2  =  C2.tap(P_L[1])                all five, index at p' — AFTER the steps
oL3  =  C3.tap(P_L[2])
oR1  =  C1.tap(P_R[0])
oR2  =  C2.tap(P_R[1])
oR3  =  C3.tap(P_R[2])
```

**3.6.3 `[D]`** (T-10) By `math-elements.md` §3.4.2, the pre-step read of
`oL1` at offset `P_L[0] − 1` addresses the same cell as a post-step read at
offset `P_L[0]` **unless** `P_L[0] ≡ 0 (mod N_c[1])`, i.e. unless the left tap
position on comb 1 equals that comb's own length. In that case — and only in
that case — the post-step read would return the value `C1`'s step has just
written, and the pre-step read is the only way to obtain the outgoing sample
before it is destroyed.

**3.6.4 `[D]`** (T-10) **Both cases occur in practice**, across modes and
across the two settings sets: some `(mode, settings set)` pairs place
`P_L[0]` exactly at `N_c[1]`, and others place it one short of it. This is
why the pre-step read must be implemented **unconditionally** rather than as a
special case discovered from the numbers. An implementation that folds `oL1`
into the post-step group is correct for some modes of some personas and
silently wrong for others. `math-elements.md` §3.4.3 is this hazard stated
generically; the settings document's tables are where the two cases become
visible.

**3.6.5 `[D]`** (T-10) The other five taps have no such hazard: their offsets
are strictly between 1 and their ring's length, so `math-elements.md` §3.3.3
applies and none of them can address the cell just written. Reading them
before their comb's step would nevertheless be wrong — it would shift each by
one tick — so "after" is normative for all five.

**3.6.6 `[D]`** (T-10) The six taps are the device's **entire** stereo
mechanism (§1.3). Left and right differ only in six offsets.

### 3.7 The mix and the wet level

**3.7.1 `[R]`** (T-11) Each channel's three taps are combined by the output
mix and scaled by the wet level:

```
wL  =  smul( mix3(oL1, oL2, oL3) , A_wet )
wR  =  smul( mix3(oR1, oR2, oR3) , A_wet )
```

**3.7.2 `[R]`** (T-11) **The tap order inside the mix is normative.** `mix3`
is not symmetric: it weights its first two arguments by 3/2 and its third by 1
(`math-elements.md` §4.3.2). Comb 1's tap is the first argument, comb 2's the
second, comb 3's the third, on both channels. Permuting them changes the
output.

**3.7.3 `[D]`** (T-11) `mix3` is the device's **only** saturation, and both
channels reach it independently: one channel can clip on a tick where the
other does not.

**3.7.4 `[D]`** (T-11) The wet-level multiply is applied **after** the clip,
to an already-`s16` value, and cannot itself wrap
(`math-elements.md` §4.1.3). A large wet level does not un-clip a clipped mix
and a small one does not prevent the clip.

### 3.8 The tick, in one place

**3.8.1 `[R]`** (T-12) The complete modes-0-to-2 tick, normatively ordered:

```
1.  d₀  =  ⟨ quarter(xL) + quarter(xR) ⟩₁₆
2.  d   =  smul(d₀, A_dry)
3.  ℓ₀  =  ENT.tap(N_ent − 1)                    BEFORE step 4
4.  ENT.entrance_step(d)
5.  ℓ₁  =  AP0.allpass_step(ℓ₀)
6.  ℓ₂  =  AP1.allpass_step(ℓ₁)
7.  ℓ₃  =  AP2.allpass_step(ℓ₂)
8.  oL1 =  C1.tap(P_L[0] − 1)                    BEFORE step 9
9.  C1.comb_step(ℓ₃) ; C2.comb_step(ℓ₃) ; C3.comb_step(ℓ₃)
10. oL2 =  C2.tap(P_L[1])   ;  oL3 = C3.tap(P_L[2])
    oR1 =  C1.tap(P_R[0])   ;  oR2 = C2.tap(P_R[1])   ;  oR3 = C3.tap(P_R[2])
11. wL  =  smul( mix3(oL1, oL2, oL3), A_wet )
    wR  =  smul( mix3(oR1, oR2, oR3), A_wet )
```

**3.8.2 `[D]`** (T-12) Steps whose relative order is **free**: the three combs
within step 9; the five taps within step 10; the two channels of step 11; and
steps 3–4 relative to step 8, since they touch disjoint rings. Everything else
is a data or an aliasing dependency and is fixed.

---

## 4. Mode 3: the tick

### 4.1 Input conditioning

**4.1.1 `[R]`** (T-13) Mode 3 **halves** its inputs where modes 0–2 quarter
them:

```
d₀  =  ⟨ halve(xL) + halve(xR) ⟩₁₆
d   =  smul(d₀, A_dry)
```

**This is a genuine 6 dB difference in input gain between mode 3 and the other
three modes**, not a transcription convenience, and it compounds with mode 3's
own dry-amp row. Each input is shifted before the addition, as in §3.2.1.

**4.1.2 `[D]`** (T-13) `d₀` cannot leave `s16`: the two halved terms lie in
`[−16384, 16383]` and their sum in `[−32768, 32766]`
(`math-elements.md` §6.1 row 2). The reduction is a no-op, but with **zero
margin at the negative rail** — two inputs at `−32768` sum to exactly `−32768`.
Halving *after* the addition instead of before it, or summing at full scale and
halving the result, both overflow at that point.

### 4.2 The ring length and the delay-constant budget

**4.2.1 `[R]`** (T-14) Mode 3's single ring carries **all three** unit delay
constants in its length:

```
N_td  =  D_td  +  Δ_fb  +  Δ_proc  +  Δ_add
      =  D_td  +  3
```

where `D_td` is the nominal tap-delay length the settings document tabulates.

**4.2.2 `[R]`** (T-14) The same constants appear **again**, as tap offsets:

| offset | value | why |
| --- | --- | --- |
| feedback tap | `T_R + Δ_fb` | the feedback sample is taken from the position just below the right output |
| left output | `T_L + Δ_out` = `T_L + Δ_proc + Δ_add` | the process delay plus the additional delay |
| right output | `T_R + Δ_out` = `T_R + Δ_proc + Δ_add` | as above |

The reason in the first row is from Munt's comment in
`TapDelayCombFilter::process`, which says "the feedback sample is taken from
the position just below the right output" (`BReverbModel.cpp`, line 416).
`MODE_3_FEEDBACK_DELAY` and `MODE_3_ADDITIONAL_DELAY` carry no comment
(`BReverbModel.cpp`, lines 37 to 38), so Munt gives no reason for these two
constants.

**4.2.3 `[D]`** (T-14) The constants therefore appear twice — once in the
length, once in the offsets — and the two occurrences are independent. Folding
either into the settings document's numbers is a presentation choice; dropping
either is a one-sample error in the echo spacing.

**4.2.4 `[R]`** (T-14) **The ring is never resized.** The `time` parameter
moves `T_L` and `T_R`, which changes the *effective* delay the device
exhibits, but `N_td` is a constant of the mode and the ring's contents and
index survive a `time` change untouched (§5.6). Munt's comment says of the
chip "Actually, the size of the filter varies with the TIME parameter, the
feedback sample is taken from the position just below the right output"
(`BReverbModel.cpp`, line 416). The fixed ring with a movable feedback tap is
how Munt's code implements that.

**4.2.5 `[D]`** (T-14) With `T_R` at its largest settings value, `T_R + Δ_out`
reaches `N_td − 1` exactly, and `T_R + Δ_fb` reaches `N_td − 2`. No mode-3 tap
can address the cell just written (`math-elements.md` §5.4.3) and none exceeds
the legal offset range of `math-elements.md` §3.3.2.

### 4.3 The step

**4.3.1 `[R]`** (T-15) One step per tick, with the feedback tap read **after**
the step's own advance:

```
TD.tapdelay_step(d)          with  F_td , G_td , and feedback offset T_R + Δ_fb
```

The internal ordering — outgoing cell read before the advance, feedback tap
read after it, single store — is `math-elements.md` §5.4.1 and is not restated.

### 4.4 The output taps

**4.4.1 `[R]`** (T-16) Both output taps are read **after** the step:

```
oL  =  TD.tap(T_L + Δ_out)               index at p' — AFTER the step
oR  =  TD.tap(T_R + Δ_out)

wL  =  smul(oL, A_wet)
wR  =  smul(oR, A_wet)
```

**4.4.2 `[D]`** (T-16) There is no exception here of the §3.6.2 kind: by 4.2.5
neither offset can be congruent to zero modulo `N_td`, so neither post-step
read can collide with the freshly written cell, in any settings set at any
`time`.

### 4.5 No mix, no saturation

**4.5.1 `[R]`** (T-17) Mode 3 has one tap per channel and therefore no output
mix: `mix3` is not evaluated and `clip16` is not reached.

**4.5.2 `[D]`** (T-17) Mode 3 is consequently **saturation-free end to end**.
Every value in the mode-3 path either wraps (`math-elements.md` §6.1 rows 2, 5,
6) or is provably in range. An implementation that reuses a shared output stage
must ensure the clip is bypassed in mode 3, not merely made unlikely.

### 4.6 The tick, in one place

**4.6.1 `[R]`** (T-18) The complete mode-3 tick:

```
1.  d₀  =  ⟨ halve(xL) + halve(xR) ⟩₁₆
2.  d   =  smul(d₀, A_dry)
3.  TD.tapdelay_step(d)
4.  oL  =  TD.tap(T_L + Δ_out)   ;   oR = TD.tap(T_R + Δ_out)
5.  wL  =  smul(oL, A_wet)       ;   wR = smul(oR, A_wet)
```

---

## 5. Parameter application

### 5.1 Inputs and masking

**5.1.1 `[R]`** (T-19) Parameter application takes `time` and `level`, masks
each to its low three bits, and derives every mode-dependent coefficient from
the masked values together with the current `mode`. Nothing else is an input;
in particular the device's buffer state plays no part.

**5.1.2 `[R]`** (T-19) Application is **idempotent and side-effect-free on the
rings**: it writes coefficients only. Re-applying the same `(time, level)`
changes nothing, and applying a different pair does not disturb a tail in
flight.

**5.1.3 `[R]`** (T-19) Application selects **either** the modes-0-to-2 branch
(§5.2) **or** the mode-3 branch (§5.3), never both, and then applies the
amplitudes of §5.4 in every mode.

### 5.2 Modes 0–2: what `time` selects

**5.2.1 `[R]`** (T-20) `time` selects the three combs' feedback factors, one
per comb, from a table indexed by **both** the comb index and `time`:

```
G_c[i]  =  FB(i, time)          i = 1, 2, 3
```

The three combs generally take **different** factors at the same `time`; the
table is two-dimensional and must not be collapsed to one row.

**5.2.2 `[R]`** (T-20) `time` selects **nothing else** in modes 0–2. Lengths,
filter factors, the entrance output amp and the six tap positions are all
fixed by `mode` alone.

**5.2.3 `[D]`** (T-20) The entrance element receives no feedback factor
(§2.3.1). The settings table's row for it is dead, and an implementation that
indexes the table by a comb number starting at the entrance must be careful
that the dead row is never applied to a live element.

### 5.3 Mode 3: what `time` and `level` select

**5.3.1 `[R]`** (T-21) `time` selects both tap positions:

```
T_L  =  TAPL(time)
T_R  =  TAPR(time)
```

These feed the two output offsets of §4.2.2 **and** the feedback offset, so a
`time` change moves the feedback tap as well as the echoes.

**5.3.2 `[R]`** (T-21) The mode-3 feedback factor is selected by a **two-way
threshold on both parameters at once**:

```
sel     =  ( level < 3  OR  time < 6 )  ?  0  :  1
G_td    =  TAPFB(sel)
```

Entry 1 is reached **only** when `level ≥ 3` **and** `time ≥ 6` — the top two
`time` settings crossed with the top five `level` settings, **10 of the 64
parameter points**. All other 54 take entry 0. Note the disjunction in the
selector as written and the conjunction in its complement: an implementation
that transcribes the condition with the wrong connective or the wrong polarity
gets a different factor at every one of the 64 points.

**5.3.3 `[D]`** (T-21) This is the only place in the device where `level`
reaches anything other than an amplitude. In modes 0–2 `level` is purely an
output-and-input gain; in mode 3 it also sets the decay.

### 5.4 The dry amp and the wet level

**5.4.1 `[R]`** (T-22) Outside the kill case of §5.5, the two amplitudes are

```
A_wet  =  WET(level)
A_dry  =  DRY(idx)
```

where the dry index `idx` is normally `level` and is displaced by the quirk of
§5.6 in one mode under one condition.

**5.4.2 `[R]`** (T-22) The wet level is **never** displaced: `A_wet = WET(level)`
in every mode, at every `time`, with no quirk.

**5.4.3 `[D]`** (T-22) `A_dry` scales the device's input (§3.2.2, §4.1.1) and
`A_wet` its output (§3.7.1, §4.4.1). They are not interchangeable even at
equal values: `A_dry` is inside every feedback loop and `A_wet` is outside all
of them, so a change to `A_dry` takes effect over the tail's own time constant
while a change to `A_wet` takes effect on the next tick.

### 5.5 The kill case

**5.5.1 `[R]`** (T-23) When **`time == 0` and `level == 0`** simultaneously:

```
A_dry  =  0
A_wet  =  0
```

Both tables are bypassed; neither `DRY` nor `WET` is consulted, and the quirk
of §5.6 does not apply.

**5.5.2 `[D]`** (T-23) The kill is exact at both ends, because `smul(s, 0) = 0`
for every `s` including negative `s` (`math-elements.md` §4.1.5). No input
reaches the rings and no tap reaches the outputs.

**5.5.3 `[R]`** (T-23) **The kill does not mute, freeze or bypass the device.**
Every element still takes its step, on a dry signal of exactly zero, every
tick. **The buffers keep draining**: a tail already in flight continues to
circulate, decay and — in modes 0–2 — recirculate through the comb feedback
paths, entirely inaudibly, for as long as the kill lasts. If `time` or `level`
is raised again before the tail has decayed below the arithmetic's noise floor,
what is left of it reappears at the output. This is what `BReverbModelImpl`
does when `setParameters` receives time 0 and level 0. Munt as a whole never
makes that call. `Synth::refreshSystemReverbParameters` stops calling the
model instead, under the comment "Setting both time and level to 0 effectively
disables wet reverb output on real devices. Take a shortcut in this case to
reduce CPU load." (`Synth.cpp`, lines 2003 to 2006). When time or level rises
again that function opens or mutes the model, so in Munt as a whole the rings
restart from zero and no tail reappears (`Synth.cpp`, lines 2010 to 2023).

**5.5.4 `[D]`** (T-23) Distinguishing the kill from a mute is therefore
observable at the output, and the vectors must do it (§8).

### 5.6 The mode-3 low-time dry-amp quirk

**5.6.1 `[R]`** (T-24) In **mode 3 only**, and outside the kill case, the dry
index is displaced by 8 when

```
time == 0     OR     ( time == 1  AND  level == 1 )
```

so that

```
idx  =  level + 8      when the condition holds
idx  =  level          otherwise
```

The mode-3 dry-amp table is accordingly **sixteen** entries: a base half at
indices 0–7 and a **quirk half** at indices 8–15. Modes 0–2 have an
eight-entry table and never form a displaced index.

**5.6.2 `[R]`** (T-24) Munt's comment on this branch reads "Looks like MT-32
implementation has some minor quirks in this mode: for odd level values, the
output level changes sometimes depending on the time value which doesn't seem
right." (`BReverbModel.cpp`, lines 535 to 536). The comment says "Looks like"
and names no cause. In the settings set where the quirk is live, the
output level of the tap-delay mode changes with `time` at some odd `level`
values. This specification includes the quirk because Munt's code performs it
and it is audible.

**5.6.3 `[R]`** (T-24) **A settings set may make the quirk a no-op.** Where a
set's two dry-amp halves are element-wise equal, the displaced index selects
the same value as the undisplaced one and the quirk is unobservable in that
persona. The condition of 5.6.1 is nevertheless evaluated identically in both
sets — the quirk lives in the settings numbers, not in the control flow, and
an implementation must not make the displacement conditional on the persona.
The settings document states which of its two sets makes it live.

**5.6.4 `[D]`** (T-24) The condition's two clauses have different reach:
`time == 0` displaces the index at **all eight** `level` values, while the
second clause reaches exactly one `(time, level)` point. Together with §5.5.1
— which pre-empts `(0, 0)` entirely — the displaced set is
`{ (0, v) : v = 1..7 } ∪ { (1, 1) }`, eight points of the sixty-four.

### 5.7 When parameters take effect

**5.7.1 `[R]`** (T-25) A parameter application changes coefficients only; it
never advances a ring, never writes a cell, and never resets an index. The new
coefficients are in force from the next element step that reads them.

**5.7.2 `[O]`** (T-25) Nothing in Munt's `BReverbModel` fixes the **phase**
relationship between a parameter write and a tick. The question is whether a
write landing part-way through a tick's evaluation affects that tick or the
next. Munt's code applies parameters between whole ticks, so the question
never arises there. An implementation must choose, and the port-contract
document is where that choice is recorded and where the vectors' assumption is
stated.
The safe choice, and the one this bundle assumes, is that a write takes effect
at the next tick boundary.

**5.7.3 `[R]`** (T-25) A parameter application that **changes `mode`** is not
a parameter application at all — it is the recreation of §6.

**5.7.4 `[O]`** (T-25) Before the first parameter application after a
recreation, the feedback factors and both amplitudes are **indeterminate** in
Munt's `BReverbModel`. Munt's code allocates them and does not initialise
them. This document requires an implementation to apply parameters before the
first tick following a recreation, and forbids relying on any particular
pre-application value. The vectors must never enter this window.

---

## 6. Mode change and reset

**6.1 `[R]`** (T-26) A **mode change recreates the device.** Munt's code does
not reconfigure the existing elements. In Munt's default configuration
`Synth::refreshSystemReverbParameters` closes the old mode's model, which
deletes its elements, and opens the new mode's model, which builds its
elements and zeroes them (`Synth.cpp`, lines 2010 to 2023). Munt's comment at
the system-area write that reaches this code begins "FIXME: We haven't
properly confirmed any of this behaviour" (`Synth.cpp`, lines 1919 to 1923).
The observable consequences are exactly:

* every ring is **zeroed in full** — all cells, all elements
  (`math-elements.md` §3.5.1). *This is the observable content of a
  recreation;* see §6.6;
* every ring index is **reset to 0** (`math-elements.md` §3.1.2) — *which is
  implied by the zeroing rather than independent of it, errata 2026-08-30, §6.6*;
* the element inventory itself changes — modes 0–2 have seven rings, mode 3
  has one;
* all coefficients are re-derived from the new mode's settings row, and the
  parameters must be re-applied (§5.7.4).

**6.2 `[R]`** (T-26) **All of this completes before any further audio is
processed.** There is no partial state, no crossfade, no tail carried across
the boundary, and no tick that sees a half-rebuilt device. The tail that was
sounding is gone.

**6.3 `[R]`** (T-26) **Reset behaves identically**: zero every cell, zero every
index, re-apply parameters. A reset differs from a mode change only in that the
element inventory does not change. Munt's `BReverbModel` has no reset
function. Munt's `Synth::reset` leaves the rings untouched when the reset does
not change which model is in use (`Synth.cpp`, lines 2083 to 2104 and 2010).
The reset rule is this specification's choice.

**6.4 `[D]`** (T-26) A mode change is therefore **not** a smooth operation and
was never intended to be. An implementation that cannot zero its storage
instantaneously must present a silent output while it does so, and must not
present a partially-cleared device's output as audio. How long that takes and
what the surrounding machine sees during it are the port-contract document's
subject, not this one's — but *what* the audio must be during it is settled
here: silence, followed by a device in the state 6.1 describes.

**6.5 `[D]`** (T-26) A parameter write that leaves `mode` unchanged is never a
recreation, however much `time` and `level` move. §5.7.1 governs it and the
tail survives. Munt's `Synth` follows this rule except at the kill of §5.5.3,
where it stops calling the model. Munt's comment says of the chip "the real
thing could be resetting things even when they aren't touched by the write at
all" (`Synth.cpp`, lines 1922 to 1923).

**6.6 `[D]`** (T-26) *(errata 2026-08-30.)* **The index reset of 6.1 is not
observable; the cell zeroing is.** A ring is addressed only relative to its own
index — the advance-and-read returns `B[p']` and every tap is an offset back
from the current index (`math-elements.md` §3.2, §3.3) — so two rings that are
uniformly zero produce identical values and identical subsequent trajectories
whatever their indexes are. Formally, a rotation of a ring's storage together
with its index is an isomorphism of the ring's behaviour, and the all-zero
state is a fixed point of the rotation, so no experiment separates the two.
A run of the vector generator confirms it. The `recreate_keepidx` mutant
zeroes the cells and leaves the indexes untouched, and **0 of the 923 cases**
catch it (`vectors/README.md` §8.5).

Two consequences:

* **The requirement of 6.1 stands** and an implementation should still zero its
  indexes — it is free, it makes the state canonical, and it makes a state dump
  comparable. But an implementation that cannot, or that reuses per-mode
  storage and clears only the cells, is **conformant**; the vectors cannot and
  will not fail it.
* **What is not free is the content.** Reconfiguring in place with the ring
  contents preserved is a different device, caught by 16 vectors. When
  §6.4 says an implementation must not present a partially-cleared device's
  output, it is the *cells* it is talking about.

---

## 7. What this document deliberately leaves free

Nothing in Munt's `BReverbModel` observes any of the following, and an
implementation may choose freely:

* **the intra-tick schedule** — how many machine cycles a tick takes, in what
  order the free steps of §3.8.2 are evaluated, how deeply the datapath is
  pipelined, and whether the two output channels are computed together;
* **storage organisation** — whether the elements' rings occupy separate
  memories, one shared pool with per-element base offsets, or anything else,
  provided each ring behaves as `math-elements.md` §3 specifies and the
  per-mode inventory of §6.1 is honoured on recreation;
* **the fusion permitted by §3.3.5**, and no other;
* **intermediate arithmetic widths**, subject only to reducing to `s16` at
  exactly the sites `math-elements.md` §6.1 lists;
* **input sampling and output presentation timing** (§1.5), and the phase
  question of §5.7.2 — both belong to the port-contract document;
* **how a recreation's zeroing is sequenced** (§6.4), provided the audio
  during it is silence and the device that emerges is in the specified state.

---

## 8. What the vectors must pin

The later corpus task should not consider this document checked against Munt's
code until a vector exercises each of the following. These are in addition to
the element-level checklist in `math-elements.md` §7.

**Structure**

1. **An impulse in each of the four modes**, run long enough for the longest
   ring of that mode to wrap at least twice, with per-tick output captured.
   This pins the element inventory, every length, and the whole tap geometry
   at once.
2. **Left-only and right-only impulses**, confirming that both produce the
   same internal signal (§1.3) and that the stereo image comes from the tap
   offsets alone. A device with any cross-feed or per-channel state fails here.
3. **An asymmetric input pair with odd values**, distinguishing
   `quarter(xL) + quarter(xR)` from `quarter(xL + xR)` (§3.2.1) and likewise
   for the mode-3 halving.
4. **A mode-3 case and a modes-0-to-2 case at the same input amplitude and the
   same nominal parameters**, pinning the 6 dB input-gain difference of §4.1.1.

**Tap timing — the load-bearing part**

5. **The entrance link read before the entrance update** (§3.3.3), by an
   impulse whose first arrival at the allpass chain is `N_ent` ticks later
   rather than one tick earlier or later. This must be checked in every mode
   0–2, since `N_ent` differs.
6. **Comb 1's left tap read before comb 1's update** (§3.6.2), in a mode and
   settings set where `P_L[0] == N_c[1]` — where the pre-step read is
   mandatory and a post-step read at `P_L[0]` returns the just-written value.
7. **The same tap in a mode and settings set where `P_L[0] < N_c[1]`**
   (§3.6.4) — where the pre-step and post-step forms agree. Both cases are
   needed: vector 6 alone lets an implementer "discover" that the pre-read is
   a special case, and vector 7 alone lets them delete it.
8. **Each of the other five taps read after its comb's update** (§3.6.5), by a
   one-tick displacement in the impulse response of each.
9. **The mode-3 feedback tap's post-advance evaluation** (§4.3.1) and **both
   mode-3 output taps read after the step** (§4.4.1), by the placement of the
   first and second echoes at a `time` where they are well separated.
10. **The mode-3 tap offsets' delay constants** (§4.2.2) — an echo placed at
    `T + 2` and not at `T`, and a feedback period of `T_R + 1` and not `T_R`.

**The mix**

11. **`mix3` argument order** (§3.7.2), by a stimulus that reaches exactly one
    comb at a time, so the 3/2, 3/2, 1 weighting is separable per comb.
12. **Independent clipping of the two channels** on the same tick (§3.7.3).
13. **The wet multiply after the clip** (§3.7.4) — a clipped mix at a wet level
    below full, confirming the product of the clipped value and not a clip of
    the product.

**Parameters**

14. **Every `(time, level)` pair in every mode** at a fixed stimulus, 64 points
    per mode. This is small enough to be exhaustive and it pins `FB`, `WET`,
    `DRY`, both mode-3 tap tables and the mode-3 feedback selector in one
    sweep. It is the single highest-value vector family in the corpus.
15. **The mode-3 feedback selector's threshold** (§5.3.2), specifically the
    four points `(time, level) = (5, 3), (6, 2), (6, 3), (7, 7)` which
    surround the corner of the `level ≥ 3 AND time ≥ 6` region.
16. **The mode-3 dry-amp quirk** (§5.6.1) at all eight displaced points
    `{(0, 1..7), (1, 1)}` and at their undisplaced neighbours, **in the
    settings set where the two halves differ**. In the set where they are equal
    the same vectors must show the quirk to be unobservable — that is a
    positive result, not a skipped case.
17. **A per-comb feedback check** confirming that `FB` is indexed by comb *and*
    `time` (§5.2.1) and not by `time` alone: a stimulus at a `time` where the
    three combs' factors differ, with the three comb tails separable.

**The kill and the tail**

18. **The kill case with a tail in flight** (§5.5.3): sound a tail, set
    `(time, level) = (0, 0)`, confirm the output is exactly zero, then restore
    a nonzero `level` after a known number of ticks and confirm the tail
    **reappears at the state it drained to** — not at the state it was at when
    killed, and not at zero. This vector is what separates the kill from a
    mute and from a bypass; nothing else in the corpus does.
19. **The kill entered from each of the four modes**, since the drain rate
    differs.

**Recreation**

20. **A mode change with a tail in flight** (§6.1), confirming the tail is
    gone completely on the first tick of the new mode, with no residue.
    *(errata 2026-08-30: the "no index carry-over" this item also used to ask
    for is not checkable — §6.6. What the vector pins is the content.)*
21. **A mode change to the same mode**, if the surrounding machine can express
    it, confirming it is *not* a recreation (§6.5) — or, if it cannot, a note
    in the corpus README saying the case is unreachable.
22. **Reset from a non-zero state** (§6.3), confirming the same end state as a
    mode change to the same mode's fresh device.

**Not to be entered**

23. The corpus must **never** contain a tick between a recreation and the first
    parameter application (§5.7.4). Coefficients are indeterminate there and
    any vector covering it would pin an accident.

---

## 9. Claim ledger

| id | § | claim | class |
| --- | --- | --- | --- |
| T-01 | 1 | external shape: stereo in, stereo out, three parameters; internally monophonic; channel suppression is state-neutral | [R], [D] on 1.3/1.4, [O] on tick phase |
| T-02 | 2.1 | modes 0–2 structure: entrance, three series allpasses, three parallel combs | [R] |
| T-03 | 2.2 | mode 3 structure: one tap-delay ring, no allpasses, no entrance | [R], [D] on the absence of saturation |
| T-04 | 2.3 | the symbol inventory; the entrance's dead feedback slot | [D] |
| T-05 | 3.1 | element instantiation; `N_ent = D_ent + Δ_proc`; no other length carries a constant | [R] |
| T-06 | 3.2 | modes 0–2 input: quarter each, sum, dry amp | [R], [D] on the bounds |
| T-07 | 3.3 | the entrance link read before the entrance update; why it is mandatory; the permitted fusion | [R], [D] on 3.3.3–3.3.5 |
| T-08 | 3.4 | the three-allpass series chain; no dither term; no parameters | [R] |
| T-09 | 3.5 | the same value drives all three combs; their mutual independence | [R], [D] on the order freedom |
| T-10 | 3.6 | the six taps, their offsets, and the before/after timing of each; both `P_L[0]` cases occur | [R], [D] on 3.6.3–3.6.6 |
| T-11 | 3.7 | the two mixes, the normative argument order, the wet multiply after the clip | [R], [D] on 3.7.3–3.7.4 |
| T-12 | 3.8 | the complete modes-0-to-2 tick order, and which steps are free | [R], [D] on 3.8.2 |
| T-13 | 4.1 | mode 3 halves rather than quarters; the 6 dB difference | [R], [D] on the bound |
| T-14 | 4.2 | `N_td = D_td + 3`; the three constants appear again as offsets; the ring is never resized | [R], [D] on 4.2.3, 4.2.5 |
| T-15 | 4.3 | one tap-delay step per tick | [R] |
| T-16 | 4.4 | both mode-3 output taps read after the step, at `T + Δ_out` | [R], [D] on 4.4.2 |
| T-17 | 4.5 | no mix and no saturation anywhere in mode 3 | [R], [D] |
| T-18 | 4.6 | the complete mode-3 tick order | [R] |
| T-19 | 5.1 | parameter masking, idempotence, branch selection | [R] |
| T-20 | 5.2 | modes 0–2: `time` selects three comb feedback factors from a two-dimensional table, and nothing else | [R], [D] on the dead row |
| T-21 | 5.3 | mode 3: `time` selects both tap positions; the feedback selector's `level ≥ 3 AND time ≥ 6` threshold | [R], [D] on 5.3.3 |
| T-22 | 5.4 | dry amp and wet level; the wet level is never displaced | [R], [D] on 5.4.3 |
| T-23 | 5.5 | `time == 0 && level == 0` zeroes both amplitudes; the buffers keep draining | [R], [D] on exactness and observability |
| T-24 | 5.6 | the mode-3 low-`time` dry-amp displacement, its sixteen-entry table, its eight reachable points, and that a settings set may make it a no-op | [R], [D] on 5.6.4 |
| T-25 | 5.7 | parameters change coefficients only; mode changes are recreations; the pre-application window is indeterminate | [R], [O] on write phase and on the pre-application window |
| T-26 | 6 | mode change recreates: all cells zeroed, all indexes zeroed, inventory rebuilt, before any further audio; reset is the same; the cell zeroing is the observable content and the index reset is implied by it (errata 2026-08-30) | [R], [D] on 6.4, 6.5, 6.6 |
