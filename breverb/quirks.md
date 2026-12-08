<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# quirks.md — BReverb anomaly ledger (B4)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), file `BReverbModel.cpp`, the integer renderer
in the build without the precise mode. "The device" below means that renderer.
Nobody checked any statement here against physical hardware.
`BUNDLE-README.md` gives the full statement.

Informative-by-intent, normative-by-content. Every entry below restates
something already specified in `math-elements.md`, `topology.md` or
`settings.md`. Nothing here is new behaviour and nothing here overrides those
three documents. What this document adds is **salience**: it collects, in one
place, every point where the device does something a competent implementer
would reasonably assume it does not do — and says what a vector must show to
prove the implementation got it right.

The test applied for inclusion is: *would a careful engineer, writing this
device from the other three documents but skimming, plausibly write something
else here?* If yes, it is a quirk. Several entries are things whose only defect
is that they look like transcription errors; those are the most important ones,
because the natural reaction to a transcription error is to fix it.

Every entry carries:

* **Behaviour** — what the device does.
* **Why it is surprising** — the wrong thing an implementer would otherwise do.
* **Evidence** — `[R]` reference-exact, `[D]` derived, `[O]` open, in the
  scheme of `math-elements.md`; with the owning claim id in the other
  documents.
* **Pinned by** — the observable that distinguishes the specified behaviour
  from the named alternative.

The three evidence tags mean the following:

* `[R]` reference-exact. Transcribed from Munt's `BReverbModel.cpp`. Not
  checked against physical hardware.
* `[D]` derived. A proved consequence of one or more `[R]` claims, such as a
  bound, an equivalence or a reachability argument. It adds no assumption. Not
  checked against physical hardware.
* `[O]` open. Munt's `BReverbModel.cpp` does not determine it. The text says
  what an implementation must choose. Not checked against physical hardware.

Quirks are numbered Q1..Q27 and the numbering is stable. §28 is a summary
index. **One entry — Q3 — was retired by the errata of 2026-08-30 and is kept
in place, at its number, with the reason**: a retired number is never reused
and never renumbered, so an old cross-reference lands on the retraction instead
of on someone else's quirk.

---

## Q1 — Comb 1's left output tap is read before comb 1 updates, unconditionally

**Behaviour.** Of the six output taps in modes 0–2, five are read after their
comb's step. The sixth — comb 1's left tap — is read **before** comb 1's step,
and at an offset one smaller than the table value: `P_L[0] − 1` rather than
`P_L[0]`. This is not a per-mode choice made from the numbers; it is
unconditional in every mode of both personas.
(`topology.md` §3.6.2, T-10.)

**Why it is surprising.** The pre-step read is equivalent to a post-step read at
`P_L[0]` in *some* configurations, so the asymmetry looks gratuitous, and
folding it into the post-step group looks like a tidy-up with no cost. It has a
cost in two thirds of the configurations.

**The lemma that makes it load-bearing — and where.** By `math-elements.md`
§3.4.2 the two forms address the same cell unless `P_L[0] ≡ 0 (mod N_c[1])`,
i.e. unless the left tap position equals comb 1's own length. From
`settings.md` §10.1.1:

| persona | mode 0 | mode 1 | mode 2 |
| --- | --- | --- | --- |
| MT-32 | `P_L[0] = N_c[1] = 2040` — **load-bearing** | `2618 < 2619` — equivalent | `2259 = 2259` — **load-bearing** |
| CM-32L | `2349 = 2349` — **load-bearing** | `2618 < 2619` — equivalent | `2259 = 2259` — **load-bearing** |

**The split is by mode, not by persona.** Modes 0 and 2 need the pre-step read
in both personas; mode 1 does not need it in either. An implementation that
folds the tap is right in four of the twelve mode-and-persona combinations and
one full comb-lap wrong in the other eight — which is not a subtle error, it is
the wrong sample entirely, from the far end of a 2000-plus-cell ring.

**Evidence.** `[R]` on the ordering (T-10); `[D]` on the case split (S-27).

**Pinned by.** Two vectors, both required: an impulse in mode 0 or 2 of either
persona, where a post-step read returns the value comb 1 just wrote; **and** an
impulse in mode 1, where the two forms agree. Vector one alone lets an
implementer "discover" the pre-read as a special case of modes 0 and 2; vector
two alone lets them delete it. (`topology.md` §8 vectors 6 and 7.)

---

## Q2 — The comb inverts its input on store

**Behaviour.** The comb stores the lowpassed previous cell **minus** the
input-plus-feedback. Not plus. The tap-delay element of mode 3 does the same.
(`math-elements.md` §5.2.2, §5.4.1, E-14, E-16.)

**Why it is surprising.** Every textbook feedback comb adds. A minus sign in a
transcribed filter equation reads as a slip, and it is the single most likely
thing in this bundle to be "corrected" during a code review. It is not a slip:
the inversion is what makes the element's own recirculation alternate in sign
once per lap of the ring, and it is audible as a distinct timbre rather than as
a polarity detail.

**Evidence.** `[R]` (E-14).

**Pinned by.** A constant-input run whose steady state is bounded and
alternating rather than monotonically converging. A comb built with a plus does
not merely sound different — at the larger feedback factors it approaches a
different fixed point.

---

## Q3 — RETIRED (errata 2026-08-30) — the comb's two reductions ARE fusable

**This entry is withdrawn. It described a hazard that does not exist.** The
number is retained and not reused, so that every cross-reference to Q3 lands
here and reads why.

**What it used to claim.** That the comb's two 16-bit reductions — the named
intermediate `f = ⟨u + smul(v, G)⟩₁₆` and the store `⟨smul(l, F) − f⟩₁₆` — are
sequential and **not** fusable, so that evaluating the pair wide and reducing
once gives a different device wherever the first sum leaves `s16`; and it
demanded two *separate* vectors, one wrapping at each site.

**Why it is wrong.** Reduction modulo 2^16 is a ring homomorphism for addition
and subtraction:

```
⟨ a − ⟨b⟩₁₆ ⟩₁₆  =  ⟨ a − b ⟩₁₆        for every a, b
```

`f`'s **only** consumer is the subtraction of `math-elements.md` §5.2.1, so the
sequential and the fused wide forms are identically equal at every operand,
wrapping or not. Nothing downstream can distinguish them, and no vector can:
the corpus's `comb_fused` mutant — the whole store evaluated wide, reduced once
— is caught by **0 of its 923 cases**, including the comb steps where the
intermediate genuinely wraps (`vectors/README.md` §8.4). An implementation may
carry `f` at any width. The mutant counts in this document come from runs of
the generator program, which is not part of this repository. The 923 cases are
the 883 cases in `vectors/` plus 20 cases in each of `harness/selftest.jsonl`
and `harness/selftest-echo.jsonl`.

**What survives, and where the real hazard lives.** The general instinct this
entry warned against — "fuse the intermediate, reduce once" — is a genuine
defect at the two sites where the intermediate's consumer is **not** an
addition or a subtraction:

* **Q5**, the allpass, where the intermediate is consumed by a **shift**. It is
  load-bearing, it is reachable, and it is pinned by four vectors. **That is
  the entry to read.**
* the entrance's `w` (`math-elements.md` §5.3.1), consumed by a **scaled
  multiply**, which does not commute with the reduction either — but that site
  cannot be driven past its rail by any input the device accepts, so it is
  unobservable for a different reason (`math-elements.md` §6.5).

**Evidence.** `[D]` — the retirement is a proof, not an observation
(`math-elements.md` §5.2.4 as revised, `vectors/README.md` §8.4).

**Pinned by.** Nothing, and nothing can be. `math-elements.md` §7 vector 8's
demand that sites 5 and 6 be exercised separately is withdrawn with this entry.

---

## Q4 — The comb reads two different cells, one before its advance and one after

**Behaviour.** The comb reads the cell at the index *before* advancing — the
ring's newest stored sample, which supplies the one-sample lowpass term — and
then reads the cell at the index *after* advancing, which is the ring's oldest
sample and supplies the `N`-sample feedback. Two reads, two different cells,
from the same ring, in one step.
(`math-elements.md` §5.2.3, E-14.)

**Why it is surprising.** Both reads are naturally written as "the buffer at the
index", and the index moves between them. Reading both from the same index —
either both before or both after — is the single easiest way to get this
element wrong, and it produces a plausible-sounding filter, so it survives
casual listening.

**Evidence.** `[R]` (E-14).

**Pinned by.** An impulse whose lowpass contribution appears at tick 1 and whose
feedback contribution appears at tick `N`, separated in time. If both reads use
the same index the two contributions collapse onto one arrival.

---

## Q5 — The allpass re-reads the cell it has just stored, after that cell was reduced

**Behaviour.** The allpass stores `input − half of the outgoing cell`, reducing
to `s16`, and then computes its return value from **the stored cell as
reduced** — not from the wide value it was about to store.
(`math-elements.md` §5.1.2, E-13.)

**Why it is surprising.** The value is right there in a register. Reusing it
instead of re-reading the cell is the obvious optimisation, costs nothing, and
is wrong wherever the store wrapped — which happens over a ±49 000 range, i.e.
on a large part of the operand plane. This is the point in the device where a
fused evaluation is most tempting and where the difference is observable inside
a **single tick**, with no propagation delay to hide behind.

**Evidence.** `[R]` (E-13).

**Pinned by.** An allpass input at which the store wraps, with the return value
checked on that same tick. (`math-elements.md` §7 vector 9.)

---

## Q6 — Mode 3 contains no saturation anywhere

**Behaviour.** The device has exactly one saturating operation — the three-way
output mix on the modes-0-to-2 path. Mode 3 has one tap per channel, uses no
mix, and therefore **never clips**. Every value on the mode-3 path either wraps
modulo 2^16 or is provably in range.
(`math-elements.md` §2.3.2 E-03; `topology.md` §4.5 T-17.)

**Why it is surprising.** A shared output stage is the natural implementation,
and a clip left in that stage is invisible until the signal is large. Worse, a
clip *feels* safer than a wrap, so the wrong behaviour is the one an engineer
would defend. In mode 3 the wrap is the specified behaviour and a clip is a
different device.

**Where it is observable — errata 2026-08-30.** The behaviour above is
unchanged and normative in **both** personas. Its *observability* is not: mode
3's only wrappable site is the tap-delay store, and whether that site can be
driven past the rail depends on the persona's mode-3 dry amp.

* **CM-32L** — `A_dry` reaches 0x50, so `|d| ≤ 10 240` and the store's fixed
  point is 54 613, well past the rail. The wrap happens, and a clip inserted
  there is caught.
* **MT-32** — `A_dry` never exceeds 0x20, so `|d| ≤ 4 096` and the fixed point
  is **21 845**. *Nothing on the MT-32 mode-3 path can leave `s16`*, and a
  design that clips the mode-3 store is **bit-identical to this specification
  in that persona**. A directed search over the stimulus space, run in the
  generator program, stalled at 20 307. That value is consistent with the
  bound.

So Q6's hazard is real and worth avoiding — an implementation is not entitled
to the MT-32 accident, and the CM-32L persona catches it immediately — but it
is only *observable* in one of the two settings sets. The corpus records the
MT-32 case as a negative result rather than dropping it
(`vectors/README.md` §8.3).

**Evidence.** `[R]` on the single saturation point (E-03); `[D]` on mode 3's
freedom from it (T-17); `[D]` on the per-persona reachability above (S-19,
S-20 for the dry amps, `math-elements.md` §5.4.1 for the recursion).
The single saturation point is a property of Munt's code. Munt's comment above
`mixCombs` (`BReverbModel.cpp`, lines 259 to 263) says the adder in the chip
saturates, and that Munt checks for overflow at the comb mix only: "despite
this isn't actually accurate, we only add the check here for performance
reasons".

**Pinned by.** A mode-3 tick whose taps would clip if the mix existed,
confirming the output wraps instead — **in the CM-32L set**
(`math-elements.md` §7 vector 12, as revised). Note
that mode 3's input conditioning has **zero margin** at the negative rail — two
inputs at the minimum sum to exactly the minimum — so a clip inserted "for
safety" at the input is also wrong, and wrong at a reachable point
(`topology.md` §4.1.2).

---

## Q7 — The entrance element carries a feedback-factor field that is never written and never read

**Behaviour.** The entrance delay is built on the same construction as the comb
and therefore inherits a feedback-factor slot. Nothing ever assigns it and
nothing ever reads it. The feedback table reserves a row for it; that row is
dead.
(`math-elements.md` §5.3.4 E-15; `topology.md` §2.3.1 T-04;
`settings.md` §5.1.2 S-08.)

**Why it is surprising.** The field exists, the table row exists, and the row is
full of legitimate-looking zeroes. An implementation that mirrors the data
layout of Munt's code will carry both, and then someone will wire them up
because they are there.

**Evidence.** `[R]` (E-15, S-08).

**Pinned by.** Nothing at the output — this is a *negative* fact, and the
correct response is to omit the field rather than to test it. The observable
consequence of getting it wrong is Q8's.

---

## Q8 — The dead feedback row is all zeroes, and therefore plausible

**Behaviour.** The reserved entrance row of the feedback table holds 0x00 at all
eight `time` values, in every mode of both personas. The live rows are indexed
from 1.
(`settings.md` §5.1.2–5.1.3, S-08.)

**Why it is surprising.** A dead row full of zeroes is indistinguishable from a
live row that happens to be zero. An implementation that indexes the table by a
comb number starting at 0 gives **comb 1** a feedback factor of 0x00 at every
`time`. By `math-elements.md` §4.1.5 that is an exact kill, not an attenuation:
comb 1 stops recirculating and degenerates to a lowpassed delay with a single
tap. The device still makes sound — comb 1's taps still carry the direct
signal — so the fault presents as a thin, short first comb rather than as
silence or as an obvious index error.

**Evidence.** `[D]` (S-08).

**Pinned by.** Comb 1 must exhibit a tail at every `time`, including `time = 0`
where its factor is 0x28 and not 0x00. A stimulus that separates the three
combs' tails localises the fault to comb 1.

---

## Q9 — The entrance discards the value of its own advance-and-read

**Behaviour.** The entrance element performs the advance-and-read primitive and
**throws the value away**. It still performs the advance. The value it does use
comes from a separate read taken before the advance.
(`math-elements.md` §3.2.2, §5.3.1, E-05, E-15.)

**Why it is surprising.** A primitive that returns a value and a caller that
discards it reads as dead code, and deleting the call deletes the advance with
it — which stops the ring dead. Conversely, *using* the discarded value gives
the entrance an `N`-sample feedback path it must not have, turning a delay into
a comb.

**Evidence.** `[R]` (E-05, E-15).

**Pinned by.** A persona and mode with a nonzero entrance filter factor and a
long entrance ring — MT-32 mode 1 (factor 0x90, ring 962) is the strongest —
where a stray feedback term would be plainly audible as a repeating echo at the
entrance period. (`math-elements.md` §7 vector 15.) The permitted fusion of
`topology.md` §3.3.5 — sharing this read with the topology's own entrance-link
tap, which names the same cell — is the *only* fusion the device allows and
does not conflict with this quirk.

---

## Q10 — The entrance's recursion is one sample long — it is an IIR, not a delay line with a static filter

**Behaviour.** The entrance element has no `N`-sample feedback (Q9), but it does
have a **one-sample** recursion: the value it stores is derived from the cell
written on the previous tick, scaled by the entrance filter factor, plus the
input, all scaled by the entrance output amp. That is a one-pole infinite
impulse response, with an effective pole of (filter factor × output amp) /
65536.
(`math-elements.md` §5.3.1, E-15; factors from `settings.md` §4.1.1, §4.2.1.)

**Why it is surprising.** `math-elements.md` describes the element as having "no
feedback path", which is true of the `N`-sample path and false of the
one-sample one. An implementation that reads "no feedback" as "no recursion"
and computes the stored value from the input alone loses the entrance lowpass
entirely.

The poles, for reference:

| persona | mode 0 | mode 1 | mode 2 |
| --- | --- | --- | --- |
| MT-32 | 0xB0 × 0x80 / 65536 ≈ 0.344 | 0x90 × 0x80 / 65536 ≈ 0.281 | 0 (see Q11) |
| CM-32L | 0xA0 × 0x60 / 65536 ≈ 0.234 | 0x80 × 0x60 / 65536 ≈ 0.188 | 0 (see Q11) |

These are the ideal-linear poles; the real element floors at both multiplies, so
it also carries a small DC term the linear model does not show.

**Evidence.** `[D]` from E-15 and the settings factors.

**Pinned by.** A single-sample impulse into the entrance in mode 0 or 1 of
either persona, observed over the following few entrance periods: the stored
history must decay geometrically at the pole above, not appear once and vanish.

---

## Q11 — Mode 2's entrance filter factor is zero in both personas

**Behaviour.** In mode 2, the entrance filter factor is 0x00 in the MT-32 set
and in the CM-32L set. By `math-elements.md` §4.1.5 the scaled multiply by zero
is an exact zero for every operand, negatives included. The entrance's one-pole
term therefore vanishes and the element degenerates to a pure delay with an
output gain.
(`settings.md` §4.1.1, §4.2.1, §4.3.2, S-07.)

**Why it is surprising.** Three ways. First, a zero coefficient in a filter table
reads as an uninitialised entry. Second, an implementation that special-cases a
zero factor with a shortcut — or that rounds the multiply toward zero instead of
toward negative infinity — produces `−1` for negative operands where the device
produces `0`, and that `−1` recirculates. Third, this is the one place where the
whole one-pole structure of Q10 is inert, so a bug in Q10's implementation is
*invisible in mode 2* and appears only in modes 0 and 1.

**Evidence.** `[R]` on the value (S-05, S-06); `[D]` on the consequence (S-07).

**Pinned by.** A sustained negative-mean input through mode 2's entrance, where
a sign-dependent zero would accumulate a DC offset within a few hundred ticks.
(`math-elements.md` §7 vector 6.)

---

## Q12 — The kill zeroes the amplitudes but leaves the device running — and re-aims its decay

**Behaviour.** When `time` and `level` are both zero, the dry amp and the wet
level are both set to 0x00 and neither table is consulted. But the device is
**not** muted, frozen or bypassed. Every element still takes its step, on a dry
signal of exactly zero, every tick. A tail already in flight keeps circulating
and decaying, entirely inaudibly.
(`topology.md` §5.5, T-23.)

This is what Munt's `BReverbModelImpl::setParameters` does when a caller passes
time 0 and level 0. Munt as a whole never makes that call.
`Synth::refreshSystemReverbParameters` (`Synth.cpp`, lines 2003 to 2006) sets
the model pointer to `NULL` in that case and stops calling the model. Its
comment reads: "Setting both time and level to 0 effectively disables wet
reverb output on real devices. Take a shortcut in this case to reduce CPU
load." When the parameters leave (0, 0), the same function opens or mutes the
model (lines 2010 to 2023), and that zeroes every ring cell. In Munt as a
whole, no tail survives the kill. The vectors drive the model class directly,
so they record the draining tail described here.

**Why it is surprising — the part `topology.md` states.** "Both amplitudes are
zero" reads as "the device is off", and an implementation that gates the tick,
mutes the rings, or latches the last output is wrong. If `time` or `level` is
raised again before the tail has decayed away, what is left of it reappears —
at the state it *drained to*, not the state it was at when killed.

**Why it is surprising — the part that is easy to miss.** The amplitudes are
killed **after** the rest of parameter application has already run. The
feedback factors, and in mode 3 the tap positions, are updated to their
`time = 0` values first, and the kill does not undo that. So entering the kill
does not merely silence the device — it **re-aims the decay of the tail that is
still draining**:

* in modes 0–2, all three combs drop to the `time = 0` feedback factor (0x28 in
  the MT-32 set and in CM-32L modes 0 and 1, 0x30 in CM-32L mode 2), which is
  the shortest decay the table offers, so the tail drains faster than it was;
* in mode 3, the tap positions jump to `time = 0`'s pair (400 and 800), which
  moves the feedback tap as well as the echoes, so the draining tail's
  **period** changes too.

The tail that reappears when the kill is lifted is therefore not simply an
attenuated version of the one that went in.

**Evidence.** `[R]` on the kill and on the buffers draining (T-23); `[R]` on the
application order, `[D]` on the consequence (this document, from T-23 and
`settings.md` §5, §6.3, §7.1.2).

**Pinned by.** `topology.md` §8 vector 18, **extended**: sound a tail, enter the
kill, confirm exactly zero output, lift the kill after a known number of ticks,
and confirm the tail reappears at the state it drained to *at the `time = 0`
decay rate* — not at the rate in force before the kill, and in mode 3 not at
the previous echo period. A vector that only checks "output is zero, then
something comes back" passes against a wrong implementation.

---

## Q13 — The mode-3 low-`time` dry-amp displacement, and the persona where it is a no-op

**Behaviour.** In **mode 3 only**, outside the kill, the dry-amp index is
displaced by 8 when `time == 0`, or when `time == 1` and `level == 1`. The
mode-3 dry-amp table is accordingly sixteen entries: a base half and a quirk
half. Modes 0–2 have eight entries and never form a displaced index.
(`topology.md` §5.6, T-24; `settings.md` §7.1, §7.4, §7.5, S-19, S-20.)

**Why it is surprising.** It has no musical rationale. The output level of the
tap-delay mode changes with `time` at some odd `level` values and not at the
even ones. Munt's comment at `BReverbModel.cpp` lines 535 to 536 reads: "Looks
like MT-32 implementation has some minor quirks in this mode: for odd level
values, the output level changes sometimes depending on the time value which
doesn't seem right." Munt's authors give no further evidence for it. This
specification transcribes the condition and both tables from Munt's code.

**Where it is observable.** The displaced set is eight points —
`{(0, 1..7)} ∪ {(1, 1)}`; `(0, 0)` is pre-empted by the kill. In the **MT-32
set** the two halves differ at the four **odd** levels, so the quirk is
observable at exactly five points:

```
(time 0, level 1)   (0, 3)   (0, 5)   (0, 7)   (time 1, level 1)
```

with `(0, 2)`, `(0, 4)` and `(0, 6)` displacing to an equal value. The direction
is not uniform: at level 1 the displacement makes the input **louder**
(0x10 → 0x20); at levels 3, 5 and 7 it makes it **quieter** (0x20 → 0x10).

**In the CM-32L set the two halves are element-wise equal, so the quirk is a
complete no-op** — unobservable at all eight points.

**The trap.** The condition is evaluated **identically in both personas**. The
quirk lives in the numbers, not in the control flow. An implementation must not
make the displacement conditional on the persona, must not collapse the
sixteen-entry table to eight for the CM-32L set, and must not delete the second
half as "duplicate data". Any of those is correct today only by accident of the
CM-32L table's contents.

**Evidence.** `[R]` on the condition and both tables (T-24, S-19, S-20); `[D]`
on the five observable points and on the no-op status (S-19, S-20).

**Pinned by.** The five observable MT-32 points against their undisplaced
neighbours; the three unobservable MT-32 points, recorded as such; and all eight
points in the CM-32L set, where unobservability is a **positive result**, not a
skipped case. (`topology.md` §8 vector 16; `settings.md` §11 items 18–20.)

---

## Q14 — Mode 3 is 6 dB louder at the input than the other three modes

**Behaviour.** Modes 0–2 quarter each input before summing. Mode 3 halves them.
Same device, same input pair, twice the level into the datapath.
(`topology.md` §4.1.1, T-13.)

**Why it is surprising.** It looks like a transcription convenience — two
shifts, one written as a halve and one as a quarter, in code paths that
otherwise mirror each other. It is a genuine gain difference, and it compounds
with mode 3's own dry-amp row and its own wet row, so mode 3's gain structure
is not comparable to the other modes' term by term.

**A second, sharper point.** Mode 3's sum has **zero margin at the negative
rail**: two inputs at the minimum halve to the minimum-half each and sum to
exactly the minimum. Halving *after* the addition, or summing at full scale and
halving the result, overflows at that exact point. Each input must be shifted
**before** the addition — which is also true of the quartering in modes 0–2,
where it changes the low bit on odd inputs.

**Evidence.** `[R]` (T-13); `[D]` on the bound (T-13).

**Pinned by.** A mode-3 case and a modes-0-to-2 case at the same input amplitude
and the same nominal parameters (`topology.md` §8 vector 4), plus an asymmetric
odd-valued input pair distinguishing shift-then-sum from sum-then-shift
(vector 3), plus the exact negative-rail pair.

---

## Q15 — Mode 3's unit delay constants are counted twice, on purpose

**Behaviour.** Mode 3's three unit constants — the process delay, the feedback
delay and the additional delay — appear **twice**: once folded into the ring's
allocated length, and again as additions to the tap offsets. The two
occurrences are independent, and Munt's code has both.
(`topology.md` §4.2, T-14; `settings.md` §2, S-02.)

In Munt the three constants are `PROCESS_DELAY`, `MODE_3_ADDITIONAL_DELAY` and
`MODE_3_FEEDBACK_DELAY` (`BReverbModel.cpp`, lines 31 to 38). Each equals 1.
Munt's comment explains `PROCESS_DELAY` as a modelling shortcut for the chip
processing the previously latched LA-32 output: "the right way would be to use
a dedicated variable for this, but our reverb model is way higher level, so we
can simply increase the input buffer size". Munt gives no reason for the other
two.

**Why it is surprising.** Seeing the same three constants in the length and in
the offsets reads as double-counting, and removing either occurrence looks like
a simplification. Removing either is a one-sample error in the echo spacing —
small, systematic, and very hard to find by ear.

**The presentation hazard this creates.** `settings.md` tabulates **allocated**
lengths, constants already summed in, and **nominal** tap positions, constants
added at the use site. Two different conventions in one document, deliberately,
because that is how the quantities are used. The nominal-length columns in
`settings.md` §3 and §6.1 are provenance only. Adding a constant to a
`settings.md` length is the error this whole arrangement exists to prevent.

**Evidence.** `[R]` on both occurrences (T-14); `[D]` on their independence
(T-14) and on the presentation (S-02).

**Pinned by.** The build-time identity of `settings.md` §2.5 —
`max(T_R) + 2 == N_td − 1` and `max(T_R) + 1 == N_td − 2` — which fails if any
constant is doubled or dropped; and at run time an echo placed at `T + 2` and
not at `T`, with a feedback period of `T_R + 1` and not `T_R`
(`topology.md` §8 vector 10).

---

## Q16 — Mode 3's right output tap is exactly twice the left, at every setting

**Behaviour.** For all eight `time` values, in **both** personas, the right tap
position is exactly two times the left tap position. The largest pair,
`(8000, 16000)`, satisfies the identity like every other pair.
(`settings.md` §6.3.1–6.3.2, S-13.)

**Why it is surprising.** The top right-hand value, 16000, sits one below the
ring's usable maximum and reads as a ceiling that the doubling ran into. **It is
not a clamp.** No saturation, no limit, no special case at the top entry. It is
`2 × 8000` and nothing constrained it. Any description that says the doubling
holds "up to 16000" is wrong about this table, and an implementation that
inserts a clamp — even a clamp that never fires today — has encoded a
constraint the device does not have.

**A consequence worth stating.** Because the feedback tap is derived from the
**right** position, the recirculation period tracks the right channel. The left
echo is an intermediate tap on a loop whose period the right tap sets, so the
left channel's echoes are not an independent series.

**Evidence.** `[D]` on the identity, from the `[R]` tables (S-13).

**Pinned by.** A `time` sweep measuring both echo positions at all eight
settings. The `time = 7` point is where a clamp implementation and the true
doubling give the same number, so it must be checked as part of the sweep, not
alone.

---

## Q17 — Mode 3's feedback selector reduces the feedback in its hot corner

**Behaviour.** The mode-3 feedback factor is chosen by a two-way threshold on
both parameters at once: entry 1 is taken only when `level ≥ 3` **and**
`time ≥ 6` — ten of the sixty-four parameter points — and entry 0 otherwise.
Entry 0 is 0x68 and entry 1 is **0x60**, in both personas.
(`topology.md` §5.3.2, T-21; `settings.md` §6.4, S-14.)

**Why it is surprising.** Three separate ways.

*The connective.* The selector as written is a disjunction choosing entry 0;
its complement is a conjunction. Transcribing it with the wrong connective or
the wrong polarity gives a different factor at **every one** of the 64 points,
not just near the corner.

*The polarity of the values.* Entry 1 is the **smaller** factor. The
longest-delay, highest-level corner gets *less* feedback, not more. The
selector is a runaway guard, and reading it backwards produces the worst error
exactly where the loop is longest and the level highest — the setting most
likely to be demonstrated and least likely to be tolerated.

*The coincidence.* Entry 0 and the mode-3 filter factor are both 0x68. They are
separate fields feeding separate multiplies and must not be folded.

**Evidence.** `[R]` on the threshold and the values (T-21, S-14); `[D]` on the
polarity observation (S-14).

**Pinned by.** The four corner points `(5, 3)`, `(6, 2)`, `(6, 3)`, `(7, 7)`
(`topology.md` §8 vector 15), with decay rate measured over a few hundred ticks
so the two factors are distinguishable, and with the direction of the change
checked, not just its presence.

---

## Q18 — Mode 3's entrance-amp field is present, zero, and fatal if applied

**Behaviour.** The mode-3 settings row carries an entrance output amp field with
the value 0x00 in both personas. Mode 3 has no entrance element and nothing
reads the field.
(`settings.md` §6.5, S-15.)

**Why it is surprising.** An implementation that shares one output or one store
stage across all four modes will have the field to hand, and 0x00 looks like a
table entry rather than a sentinel. Applying it in mode 3 gives **exact
silence** — by `math-elements.md` §4.1.5 a zero factor kills every operand
including negatives — so the failure mode is total rather than subtle. Easy to
find; also easy to introduce.

**Evidence.** `[R]` on the value (S-15); `[D]` on the consequence (S-15).

**Pinned by.** Any mode-3 vector with nonzero output. This one is cheap
insurance rather than a hard case.

---

## Q19 — A tap offset of 1: comb 3's right contribution is essentially undelayed

**Behaviour.** Three configurations use a tap position of **1**: MT-32 modes 0
and 2, and CM-32L mode 2, all on comb 3's right channel. Read after the comb's
step with the index advanced, an offset of 1 addresses the cell written on the
**previous** tick.
(`settings.md` §4.1.2, §4.2.2, §4.3.4, S-07.)

**Why it is surprising.** A "tap position" of 1 on a 3539-cell ring looks like a
placeholder or a truncated value, and the natural instinct is to check whether
it should have been 1000-something. It is 1, and the effect is real: comb 3's
right contribution in those three configurations is a nearly undelayed copy of
that comb's newest output, weighted 1 in the output mix. It is also the smallest
offset in the device and it exercises the wrap arm of the tap-address reduction
on a large fraction of ticks.

**Evidence.** `[R]` on the values (S-05, S-06); `[D]` on the addressing (S-07).

**Pinned by.** An impulse in MT-32 mode 0 or 2: comb 3's right-channel
contribution must appear one tick after the comb stores, not `N_c[3]` ticks
after.

---

## Q20 — A mode change destroys the device and rebuilds it

**Behaviour.** A parameter write that changes `mode` is not a parameter
application. It is a **recreation**: every ring is zeroed in full, every index
is reset to zero, the element inventory itself changes (seven rings in modes
0–2, one in mode 3), all coefficients are re-derived, and the parameters must be
re-applied. All of it completes before any further audio is processed. A reset
is the same thing without the inventory change. Munt's `BReverbModel` has no
reset function, so the reset rule is this specification's choice. A write that
leaves `mode` unchanged is never a recreation, however far `time` and `level`
move.
(`topology.md` §6, T-26; `math-elements.md` §3.5, E-08.)

**Why it is surprising.** Reconfiguring the existing elements is the obvious
implementation and it is wrong: the tail that was sounding is **gone**, with no
crossfade, no residue and no index carry-over. There is no tick that sees a
half-rebuilt device. An implementation that cannot zero its storage
instantaneously must present **silence** while it does so — not a partially
cleared device's output, and not the old mode's tail fading.

**What is observable, and what is implied — errata 2026-08-30.** Of the two
zeroing requirements, only the **cells** are observable. Every ring operation
is expressed relative to that ring's own index, so a uniformly-zero ring
behaves identically whatever its index is, and the index reset is a consequence
of the cell zeroing rather than an independent obligation: the corpus's
`recreate_keepidx` mutant — cells zeroed, indexes left where they were — is
caught by **0 of its 923 cases** and cannot be caught by any
(`topology.md` §6.6, `vectors/README.md` §8.5). The requirement stands as
written; what an implementer should take from it is that the **content** is the
thing to get right. `recreate_keepbuf` — a genuine reconfigure-in-place with
the ring contents preserved — is caught by 16 vectors, and that is the real
content of this quirk.

**Evidence.** `[R]` (T-26); `[D]` on the silence requirement (T-26) and on the
index reset's unobservability (T-26, errata 2026-08-30).

**Pinned by.** A mode change with a tail in flight, confirming the tail is
completely gone on the first tick of the new mode; a mode change to the *same*
mode, confirming it is not a recreation (or a corpus note that the surrounding
machine cannot express it); and a reset from a non-zero state.
(`topology.md` §8 vectors 20–22.)

---

## Q21 — `[O]` The phase of a parameter write within a tick is undefined

**Behaviour.** Nothing in Munt's `BReverbModel` fixes whether a parameter write
landing part-way through a tick's evaluation affects that tick or the next.
Munt applies parameters between whole ticks and never observes the question.
(`topology.md` §5.7.2, T-25.)

**Why it is surprising.** It is not surprising in itself — it is a genuine gap.
It becomes a quirk because the gap is invisible: an implementation that picks a
phase and never documents it will match the vectors and then disagree with
another implementation that picked the other phase, at exactly the moments a
sequencer changes reverb parameters under a sustained note.

**The working assumption this bundle makes.** **A parameter write takes effect
at the next tick boundary.** This is the safe choice and the one the vectors
assume. It is a *choice*, recorded here and owned by the port-contract document,
not a property of the device.

**Evidence.** `[O]` (T-25).

**Pinned by.** Nothing — and that is the point. The corpus must state the
assumption in its README rather than encode it as a passing vector, since a
vector here would pin an arbitrary choice as though it were Munt's behaviour.
What the port-contract document must record is which phase the implementation
chose.

---

## Q22 — `[O]` After a recreation, coefficients are indeterminate until the first parameter application

**Behaviour.** Munt's `BReverbModel` allocates its coefficient storage on
recreation and does not initialise it. Between a recreation and the first
parameter application, the coefficients hold whatever the allocation left there.
(`topology.md` §5.7.4, T-25.)

**Which coefficients — an addition to `topology.md` §5.7.4.** That section names
the feedback factors and both amplitudes. A reading of Munt's
`BReverbModel.cpp` shows the window is **wider than that**. In mode 3, the
**output tap positions** are also uninitialised, because they too are set only
by parameter application.
So in the pre-application window a mode-3 device has indeterminate *geometry*,
not merely indeterminate gain — it can address anywhere in its ring, including
positions that would violate the offset bounds of `settings.md` §6.3.4. The ring
**contents** are not affected: the recreation's mute zeroes every cell and every
index (Q20), so the storage is well-defined even while the coefficients are not.

**Why it is surprising.** A freshly created device looks like it should be in a
defined state, and the ring contents *are* defined, which makes the coefficient
window easy to miss. An implementation that defaults its coefficients to zero is
not conformant — it is merely making a different arbitrary choice — but it is at
least a *safe* one, and it is what an implementation with hardware registers
will naturally do.

**The requirement.** Apply parameters before the first tick following a
recreation, and rely on no particular pre-application value. In particular, do
not let a mode-3 tap offset be used before it has been written.

**Evidence.** `[O]` (T-25), extended here to the mode-3 tap positions.

**Pinned by.** Nothing, deliberately. The corpus must **never** contain a tick
in this window (`topology.md` §8 vector 23); any vector covering it would pin an
accident. Implementations should treat a tick in this window as a defect to
assert on, not a case to define.

---

## Q23 — The multiply's second argument is dead at every call site

**Behaviour.** The device's scaled multiply takes an unsigned 8-bit factor.
Munt's function `weirdMul` also takes a second mask argument, `carryMask`, and
**every call site in the device passes one**. In this model it is consumed by
nothing and affects no result.
(`math-elements.md` §4.1.2, E-09.)

**Why it is surprising.** The argument varies across call sites — different
sites pass different masks — which makes it look meaningful. Only Munt's
alternative bit-serial multiply reads the argument, and this specification
leaves that multiply out (Q24). Munt's comment at `BReverbModel.cpp` line 197
describes the bit-serial form: "This algorithm tries to emulate exactly Boss
multiplication operation (at least this is what we see on reverb RAM data
lines)." Munt's authors treat that form as closer to the chip. An
implementation must not carry it, must not model it, and must not try
to reproduce the rounding it would cause.

**Evidence.** `[R]` (E-09).

**Pinned by.** A sustained negative-mean signal through a long feedback path,
where the alternative multiply's rounding would accumulate into a visible DC
offset within a few hundred ticks. (`math-elements.md` §7 vector 5.)

---

## Q24 — Four Munt alternatives that are not this device

**Behaviour.** Munt's code offers alternative arithmetic at four points, under
the build option `MT32EMU_BOSS_REVERB_PRECISE_MODE`. **None
of the alternatives is part of this device**, and two of the four are
zero-effect stages that must simply not be implemented:

| point | the alternative that is NOT this device | this device |
| --- | --- | --- |
| the scaled multiply | a bit-serial form with a carry mask | one exact product, one arithmetic shift (E-09) |
| the quarter | a one-place shift then a divide by two, truncating toward zero | a single two-place arithmetic shift (E-10) |
| the output mix | a clip after **each** of the four additions | one wide sum, clipped **once** at the end (E-11) |
| the first allpass's input | a `−1` dither, deliberately nondeterministic | no term added (E-12) |

and separately, a DC bias added to the dry sum before the dry-amp multiply — a
denormal guard belonging to a floating-point renderer that is out of scope
entirely — which is also **not** added here (E-12).

Munt's `internals.h` describes the two settings of the build option. Setting 0,
the default, is "Maximum speed at the cost of a bit lower emulation accuracy".
Setting 1 is "Maximum achievable emulation accuracy". This specification
follows setting 0. Munt's authors treat the alternatives as closer to the chip.
The comment on the bit-serial multiply (`BReverbModel.cpp`, line 197) reads:
"This algorithm tries to emulate exactly Boss multiplication operation (at
least this is what we see on reverb RAM data lines)." The comment on the
allpass term (line 248) reads: "This introduces reverb noise which actually
makes output from the real Boss chip nondeterministic". In Munt's code that
term is the constant `−1`, so Munt's own output is deterministic with either
setting.

**Why it is surprising.** All five look like accuracy improvements, and three of
them are guarded behind a switch named for precision. Enabling any of them
produces a different device. The quarter's two forms differ on odd negative
operands; the mix's two forms differ wherever the sum passes a rail and comes
back within the same expression.

**Evidence.** `[R]` (E-09, E-10, E-11, E-12).

**Pinned by.** The quarter, by inputs congruent to 1, 2 or 3 modulo 4 and
negative (`math-elements.md` §7 vector 7). The mix, by a sum that passes a rail
and returns inside one expression — two taps of one sign and the third of the
other (vector 11). The multiply, by Q23's vector. The dither and the bias, by
determinism: two identical runs must produce identical output, bit for bit.

---

## Q25 — One mode-3 table lookup re-masks a value that is already masked

**Behaviour.** Parameter application masks `time` and `level` to three bits on
entry. Mode 3's left tap table is then indexed with `time`; the right tap table
is indexed with `time` masked to three bits **again**.
(`topology.md` §5.1.1, T-19; the tables at `settings.md` §6.3.1.)

**Why it is surprising.** The asymmetry between the two lookups suggests the two
indices differ, and an implementer chasing it may conclude that one of the
tables is indexed differently from the other. It is a redundant operation with
no effect: both lookups use the same three-bit value. Both tables are eight
entries and both are indexed by the same masked `time`.

**Evidence.** `[D]` from T-19 and the table shapes (S-13).

**Pinned by.** The `time` sweep of Q16 already covers it: both tap positions
must track the same index at all eight settings.

---

## Q26 — Munt's activity test uses a threshold, and is not part of the device

**Behaviour.** Munt's `BReverbModel` exposes a query, `isActive`, for whether
the reverb is still producing anything. Munt implements it by scanning every
cell of every ring and
treating a cell as empty when its magnitude does not exceed **8 counts**. This
is a host-side scheduling convenience. It is **not** in the audio path, it
affects no sample, and it is not part of this device.

**Why it is surprising.** It is the only threshold anywhere near this model, and
an implementer porting Munt's code wholesale will carry it across and may
mistake it for a noise gate in the datapath. There is no noise gate. Every
sample the device produces is produced by the arithmetic of
`math-elements.md`, unconditioned.

A second hazard: an implementation that uses such a test to decide whether to
*run* the device will silently violate Q12 — the kill's draining tail sits below
audibility long before it sits below 8 counts everywhere, and gating the tick on
"inactive" changes what reappears when the kill lifts.

**Evidence.** `[R]` on Munt's threshold; `[D]` on its exclusion from
the device (it appears nowhere in `math-elements.md` §6 or `topology.md` §3–§4).

**Pinned by.** Nothing in the audio corpus, by construction. If an
implementation exposes such a query, the port-contract document owns it; it must
not gate the tick.

---

## Q27 — The two personas are geometrically identical in modes 1 and 2

**Behaviour.** Across the two settings sets, mode 0 differs in every length,
every tap position, the entrance filter factor and the entrance output amp.
Modes 1 and 2 differ in **no length and no tap position at all** — only in
factors and amplitudes. Mode 3 differs only in the dry-amp table and one wet
entry.
(`settings.md` §9.1, §9.2, S-23, S-24.)

**Why it is surprising.** It makes a persona-selection bug **mode-dependent**.
An implementation that wires the wrong settings set, or that fails to switch
sets at all, produces correct geometry in modes 1, 2 and 3 and merely wrong
gains and decay times — which sounds like a mix problem, not a table problem —
while mode 0 is structurally wrong. A test suite that exercises the personas
only in mode 1 will not distinguish them geometrically.

**Evidence.** `[D]` (S-23, S-24).

**Pinned by.** The mode-0 impulse response in each persona separately: it is the
only mode whose tap geometry differs, so a vector that passes in one set and
fails in the other localises the fault to the persona selection rather than to
the datapath.

---

## 28. Index

| # | quirk | class | owning claim |
| --- | --- | --- | --- |
| Q1 | comb 1's left tap read before the update, unconditionally | [R]+[D] | T-10, S-27 |
| Q2 | the comb inverts on store | [R] | E-14 |
| Q3 | ~~the comb's two non-fusable reductions~~ — **RETIRED, errata 2026-08-30**: they are fusable; see Q5 for the live case | [D] | E-14 |
| Q4 | the comb's two distinct reads, one per side of its advance | [R] | E-14 |
| Q5 | the allpass re-reads its own freshly stored, reduced cell | [R] | E-13 |
| Q6 | mode 3 has no saturation anywhere — observable in the CM-32L set only (errata 2026-08-30) | [R]+[D] | E-03, T-17 |
| Q7 | the entrance's dead feedback field | [R] | E-15, T-04, S-08 |
| Q8 | the dead feedback row is all zeroes and therefore plausible | [D] | S-08 |
| Q9 | the entrance discards its advance-and-read value | [R] | E-05, E-15 |
| Q10 | the entrance's recursion is one sample, not `N` — it is an IIR | [D] | E-15 |
| Q11 | mode 2's entrance filter factor is an exact zero, both personas | [R]+[D] | S-07 |
| Q12 | the kill drains the buffers **and** re-aims their decay | [R]+[D] | T-23 |
| Q13 | the mode-3 low-`time` dry-amp displacement; live in MT-32, no-op in CM-32L | [R]+[D] | T-24, S-19, S-20 |
| Q14 | mode 3 is 6 dB louder at the input; zero margin at the negative rail | [R]+[D] | T-13 |
| Q15 | mode 3's delay constants are counted twice, on purpose | [R]+[D] | T-14, S-02 |
| Q16 | the mode-3 right tap is exactly twice the left — not a clamp | [D] | S-13 |
| Q17 | the mode-3 feedback selector's connective, polarity, and value coincidence | [R]+[D] | T-21, S-14 |
| Q18 | the mode-3 entrance-amp field is zero and fatal if applied | [R]+[D] | S-15 |
| Q19 | a tap offset of 1 — comb 3's right contribution is essentially undelayed | [R]+[D] | S-07 |
| Q20 | a mode change destroys and rebuilds the device | [R]+[D] | T-26, E-08 |
| Q21 | the parameter-write phase is undefined; the bundle assumes the next tick boundary | [O] | T-25 |
| Q22 | the post-recreation window is indeterminate — including mode 3's tap positions | [O] | T-25 |
| Q23 | the multiply's second argument is dead at every call site | [R] | E-09 |
| Q24 | four Munt alternatives that are not this device | [R] | E-09..E-12 |
| Q25 | one mode-3 lookup re-masks an already-masked index | [D] | T-19, S-13 |
| Q26 | Munt's activity threshold is not part of the device | [R]+[D] | — |
| Q27 | the personas are geometrically identical in modes 1 and 2 | [D] | S-23, S-24 |
