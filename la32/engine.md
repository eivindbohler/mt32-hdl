<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# engine.md — slot engine, pair combiner, mixer and output streams (L2)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), files `LA32WaveGenerator.cpp`, `Partial.cpp`,
`Synth.cpp` and `PartialManager.cpp`. The pair combiner is the class
`LA32IntPartialPair` in `LA32WaveGenerator.cpp`. "Munt" below means that code.
The pair adjacency rule of §2.1 and the per-slot register fields come from the
control ROM analysis, which is a static disassembly of the MT-32 and CM-32L
control ROMs. Where the text cites captures or sample analysis, it repeats a
statement by Munt's authors in a Munt comment. Nobody checked any statement
here against physical hardware. `BUNDLE-README.md` gives the full statement.

Behavioural specification of the LA32 synthesis chip's **engine layer**:
everything between a slot's generated waveform sample and the stereo words the
chip hands its downstream converters.

Covered here: the 32-slot time-multiplexed schedule; how two slots form a slot
pair and what the three structure classes do with them; the interpolation
restriction a ring-modulated pair imposes on a PCM follow slot; the pan
multiply; the accumulation and its saturation; the three stereo output streams
and how a contribution is routed between them; and the output conditioning the
two machine generations apply to those streams.

**Not** covered here: how a slot's waveform sample is produced, including the
log-domain numerics, the wave shapes, the PCM address generator and the
interpolation weight itself — that is the wave-generator document. Nor the
ramp unit's internal arithmetic — that is the ramp document. Nor the host
register interface, which is `regport.md`. Nor the delay/reverb section behind
the reverb-send stream, which this chunk specifies only as an interface
contract (§7.4).

Every numbered claim carries a tag:

| tag | meaning |
| --- | --- |
| `[P]` | proven. A documented stimulus produces the documented result in the source named for that section. The source is Munt's code for the datapath and the engine. For the register interface it is the control ROM analysis with the register capture. Each number quoted is the output of that source for the stimulus described. Not checked against physical hardware. |
| `[C]` | corroborated. Consistent with the same source, but no directed stimulus isolates it. It is usually a role, a name, a width or an operating point that no stimulus reached. Not checked against physical hardware. |
| `[O]` | open. Not resolved. The entry states the question and names the observation that would settle it. The vectors hold the one behaviour this specification adopts. Not checked against physical hardware. |

Notation: `s16` is a 16-bit two's-complement integer; `⟨x⟩₁₆` means
"reinterpret the low 16 bits of `x` as `s16`". All right shifts are arithmetic
(`x >> n = floor(x / 2^n)`).

---

## 1. Slots, ticks and position in the datapath

**1.1 `[P]`** (SCHED-1) The engine owns **32 partial slots**, indexed
`s = 0 … 31`, and services every slot exactly once per **sample-tick**. One
sample-tick is one output frame; the native frame rate is **32 000 Hz**.

**1.2 `[P]`** (SCHED-1) A slot is either **live** or **idle**. An idle slot is
serviced but contributes nothing (§4.5). The number of live slots does not
change the tick rate, the schedule length, or any other slot's result.

```
   sample-tick boundary
   |
   |  slot 0 .. slot 31, in ascending slot order:
   |      wave generation            (wave-generator document)
   |      pair combination           -> one contribution per contributing unit   (§3)
   |      pan multiply               -> two products                             (§4.2)
   |      accumulate, saturating     -> into one of two stereo accumulators      (§4.3, §5)
   |
   |  end of tick: both accumulator pairs are presented as output streams        (§5.3)
   |               the reverb section consumes the send pair and returns
   |               the third pair                                                (§7.4)
   |               output conditioning is applied                                (§6)
   v
```

**1.3 `[C]`** Nothing in the checks against Munt's code pins **when inside a
tick** a given slot is serviced, nor how the 32 services are distributed across
the chip's master clock, nor whether the output streams are presented in the
same tick that produced them or one tick later. Every result below is a statement
about the *values*, not their placement in time. §8.2 states what an
implementation is therefore free to choose.

---

## 2. Slot pairs

**2.1 `[P]`** (PAIR-1) Slots are grouped into **16 slot pairs**. Pair `k`
consists of slot `2k` — the **lead slot** — and slot `2k+1` — the **follow
slot**. The grouping is fixed in the hardware: there is no pair-select
register, and a slot cannot be paired with any slot other than its partner.

The evidence is the control ROM analysis. The control ROM's interrupt service
path locates a slot's pair partner by toggling bit 0 of the slot number, and
never by any other means. Munt places no such constraint on which two slots may
pair. Its allocator hands out any inactive partial (`PartialManager.cpp` lines
93 to 98). Quirk **Q34** records the difference.

**2.2 `[P]`** (PAIR-1) The lead/follow relationship is **positional, not
programmable**: the even slot of a pair is always the lead. Which of the two
sounds "first" is not a property either; both are generated in the same tick
and combined by §3.

**2.3 `[C]`** A pair whose two slots carry unrelated, independently keyed
voices is a legal configuration of the register interface but is not produced
by any host firmware observed, and its mixing behaviour is the subject of
quirk **Q35**.

---

## 3. The pair combiner

Each pair owns one **combiner**. Once per tick it consumes the two slots'
**slot samples** and produces at most one **contribution**.

### 3.1 Slot sample

**3.1** The slot sample `x_s` is the `s16` linear-domain value the wave
generator presents for slot `s`. Its production — the log-domain conversion,
the two components a synth slot produces, the two-point interpolation a PCM
slot performs — belongs to the wave-generator document. This chunk takes `x_s`
as given, with one exception it owns: §3.5.

**3.1.1 `[P]`** (PAIR-2) An idle slot presents `x_s = 0`.

### 3.2 Structure classes

**3.2 `[P]`** (PAIR-3) A pair operates in exactly one of three **structure
classes**. Two pair-scope control bits select it:

| class | `RING` | `LEADMIX` | contribution |
| --- | :---: | :---: | --- |
| `SUM`     | 0 | – | the lead slot and the follow slot each contribute separately (§3.3) |
| `RING`    | 1 | 0 | one contribution: the ring product alone (§3.4) |
| `RINGSUM` | 1 | 1 | one contribution: the ring product plus the lead slot's own sample (§3.4) |

`LEADMIX` is meaningless when `RING` is clear and is ignored. **`[P]`**
(PAIR-3). A run of Munt's code on a pair with `RING = 0, LEADMIX = 1` gives the
`SUM` result.

### 3.3 Class `SUM`

**3.3.1 `[P]`** (PAIR-4) In class `SUM` the combiner performs no combination.
Each live slot of the pair presents its own sample as its own contribution,
carrying its own pan legs (§4.1) and its own stream routing (§5.2). A `SUM`
pair with both slots live therefore places **two** contributions into the
accumulators, in ascending slot order.

**3.3.2 `[C]`/`[O]`** Munt's code defines, for a non-ring pair with both slots
live, a *single* contribution `⟨x_lead + x_follow⟩₁₆` carrying the lead slot's
pan legs (`LA32WaveGenerator.cpp` line 403). That path is **unreachable in
Munt**. In every non-ring pair the follow slot is held idle, over 226
configuration events counted across every scene run through Munt's code `[P]`.
Munt's own initialisation also deactivates the follow slot of a non-ring pair
(`Partial.cpp` lines 251 to 253). The register
interface, by contrast, gives **every** slot its own pan field and its own
output-suppress bit (`regport.md` §4.1), which is only consistent with the
per-slot mixing of **3.3.1**. This spec therefore adopts per-slot mixing and
records the divergence as quirk **Q35**.
**Observation that would settle it:** key two unrelated voices onto slots `2k`
and `2k+1` with sharply different pan settings and no ring class, and measure
whether each appears at its own stereo position or both at the lead's.

### 3.4 Classes `RING` and `RINGSUM`

**3.4.1 `[P]`** (PAIR-5) Both ring classes produce **one** contribution for the
pair. The follow slot contributes nothing of its own: its sample reaches the
mixer only through the ring product.

**3.4.2 `[P]`** (PAIR-5) The contribution is

```
    W14(v)   = (v & 0x2000) == 0 ? ⟨v & 0x1FFF⟩₁₆ : ⟨v | ~0x1FFF⟩₁₆

    ring     = ⟨ ( W14(x_lead) · W14(y_follow) ) >> 13 ⟩₁₆

    contrib  = LEADMIX ? ⟨x_lead + ring⟩₁₆ : ring
```

with `y_follow` from §3.5. Every step is exact:

* **`W14`** re-interprets the low 14 bits of an operand as a 14-bit
  two's-complement value: an operand of magnitude 8192 or more **wraps** rather
  than clipping. It is applied to both operands, independently.
* the product is exact (28 bits at most) before the shift;
* the shift is arithmetic;
* both `⟨·⟩₁₆` reductions **wrap** modulo 2^16. Neither the ring product nor the
  lead mix-in saturates. Quirk **Q40**.

**3.4.3 `[P]`** (PAIR-5) The lead mix-in of `RINGSUM` is a plain `s16` add of
the lead slot's *own* sample — the same value that feeds `W14` — not of the
wrapped operand.

**3.4.4 `[P]`** (PAIR-6) When the follow slot is idle, `y_follow = 0`, so
`ring = 0` and the pair contributes `x_lead` in class `RINGSUM` and exactly
zero in class `RING`. A `RING` pair whose follow slot has fallen silent is
therefore **completely silent**, even though its lead slot is still generating.
Quirk **Q38**.

**3.4.5 `[P]`** (PAIR-6) When the lead slot is idle, `x_lead = 0`, and both ring
classes contribute exactly zero regardless of the follow slot.

**3.4.6 `[C]`** The `W14` wrap is what makes ring modulation audibly non-linear
at high slot amplitudes. A run of Munt's code reached it on **756 of 1824**
directed pair ticks, on both operands and on both signs `[P]`. Munt's authors
derived this wrap from sample analysis. Their comment marks it "SEMI-CONFIRMED:
Ring modulation model derived from sample analysis of specially constructed
patches which exploit distortion" (`LA32WaveGenerator.cpp` lines 415 to 421).
The same comment says "It looks like an integer overflow happens in this case".
This spec inherits that standing (§8.1).

### 3.5 The PCM follow-slot interpolation restriction

**3.5.1 `[P]`** (PAIR-7) A PCM slot normally presents the **interpolated**
reading of two adjacent wave words. In a ring class, the **follow** slot does
not: the combiner consumes that slot's **first** (un-interpolated) wave word
alone.

```
    y_follow =  first(x_follow)     if RING = 1 and the follow slot is PCM
             =  x_follow            otherwise
```

`first(·)` is the slot sample computed with the interpolation weight forced to
zero. The wave-generator document owns the weight; this chunk owns only the
fact that the ring path bypasses it.

**3.5.2 `[P]`** (PAIR-7) The restriction is specific to the **follow** position
and to the **ring** classes. A PCM lead slot interpolates normally in every
class, and a PCM follow slot in class `SUM` interpolates normally. A program
ran Munt's code with the same PCM configuration in both positions and both
classes. The interpolated and un-interpolated readings differ on **47 of 48**
ticks of the directed case, and the ring contribution matches the
un-interpolated reading exactly while the class-`SUM` contribution matches the
interpolated one exactly.

**3.5.3** This spec reads the restriction as a **resource statement**. That
reading is an assumption by Munt's authors. Their comment says "It's assumed
that the multiplication circuitry intended to perform the interpolation on the
slave PCM partial is borrowed by the ring modulation circuit (or the LA32 chip
has a similar lack of resources assigned to each partial pair)"
(`LA32WaveGenerator.cpp` lines 408 to 412). On that assumption a ring pair uses
its multiplier for the product, so it has none left for the follow slot's
interpolation, and it fetches one wave word for that slot instead of two. An
implementation that shares one multiplier and one fetch port per pair
reproduces the restriction by construction. Both consequences — the arithmetic
and the halved fetch — are normative.

**3.5.4 `[P]`** (PAIR-7) Munt's code enforces the restriction **twice**: once
by configuring the follow slot's generator not to interpolate
(`LA32WaveGenerator.cpp` line 373), and again by the combiner reading the first
component directly (`LA32WaveGenerator.cpp` line 413). The two are not
equivalent — the first alone would leave a *decaying* residue rather than the
first word, because the absent second component reads as silence and the
interpolation still runs. Only the second determines the result. Quirk **Q39**.

**3.5.5 `[C]`** Munt's authors derived this restriction from sample analysis.
Their comment marks it "SEMI-CONFIRMED from sample analysis"
(`LA32WaveGenerator.cpp` lines 408 to 412). This spec inherits that standing
(§8.1).

---

## 4. Pan and the per-contribution mix stage

Executed once per contribution, immediately after §3.

### 4.1 Pan legs

**4.1.1 `[P]`** (MIX-1) Each slot carries two signed pan coefficients, the
**pan legs** `cL_s` and `cR_s`. A contribution uses the pan legs of the slot it
is attributed to: its own slot for a `SUM`-class contribution, the **lead**
slot's for a ring-class contribution. The follow slot's pan legs are never
consulted in a ring class.

**4.1.2 `[P]`** (MIX-2) The magnitude of a pan leg is one of fifteen values
`PANMAG[i] = round(i · 8192 / 14)`, `i = 0 … 14`:

| `i` | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| `PANMAG[i]` | 0 | 585 | 1170 | 1755 | 2341 | 2926 | 3511 | 4096 |

| `i` | 8 | 9 | 10 | 11 | 12 | 13 | 14 |
|---|---|---|---|---|---|---|---|
| `PANMAG[i]` | 4681 | 5266 | 5851 | 6437 | 7022 | 7607 | 8192 |

**4.1.3 `[P]`** (MIX-2) The two legs of a slot are always complementary: with a
pan position `i`, `|cL| = PANMAG[i]` and `|cR| = PANMAG[14 - i]`. The index
sum is 14 in **every** configuration a run of Munt's code reached, over all
eight reachable leg pairs. Munt's code computes the right index as 14 minus the
left index (`Partial.cpp` lines 183 to 184).
`PANMAG[14] = 8192` is unity at the §4.2 shift, so the pan law is linear and
the two legs sum to unity gain.

**4.1.4 `[P]`** (MIX-2) Only **even** indices `i ∈ {0, 2, 4, 6, 8, 10, 12, 14}`
occur — eight pan positions — because the register interface carries a 3-bit
pan field (`regport.md` §4.1.2). The odd entries of `PANMAG` are structurally
addressable by the multiplier but are not reachable from the host. Munt's code
masks the pan setting with `0x0E`, and its comment says "CONFIRMED by Mok:
exactly bytes like this (right shifted) are sent to the LA32" (`Partial.cpp`
lines 177 to 180). `[O]` for whether any host firmware or hardware path reaches
them.
**Observation that would settle it:** drive the pan field's full encoding space
and look for an output level between two adjacent even positions.

### 4.2 Pan sign inversion by slot index

**4.2.1 `[P]`** (MIX-3) **Both** pan legs of a slot are negated when bit 2 of
the slot index is set:

```
    cL_s = (s & 4) ? -PANMAG[i]      : +PANMAG[i]
    cR_s = (s & 4) ? -PANMAG[14 - i] : +PANMAG[14 - i]
```

Slots 0–3, 8–11, 16–19 and 24–27 mix additively; slots 4–7, 12–15, 20–23 and
28–31 mix **subtractively**. A program ran Munt's code with 32 simultaneously
live slots. Every slot with bit 2 set carried the negated pair of legs and
every slot without it carried the positive pair.

**4.2.2** This is not a defect to be normalised away. Two voices of the same
timbre sounding at nearly the same frequency cancel or reinforce depending on
which quarter-groups the host's allocator happened to give them, and the
difference is plainly audible. An implementation that omits the inversion is
not bit-exact and does not sound the same.

**4.2.3 `[C]`** The inversion is a property of the **slot index**, not of the
contribution: a ring pair inherits the lead slot's legs and therefore the lead
slot's sign, and the follow slot's own index is irrelevant even when it falls
in the other quarter-group. This follows from **4.1.1** and **4.2.1**. No
scene checked against Munt's code placed a ring pair astride a quarter
boundary, which the fixed pairing of §2.1 makes impossible anyway (`2k` and
`2k+1` always share bit 2).

**4.2.4 `[C]`** Munt's authors derived the inversion from sample analysis of
special timbres. Their comment is marked "SEMI-CONFIRMED: From sample analysis"
and says "It seems that partials are grouped into quarters and if the partial
pairs are allocated in different quarters the subtraction happens"
(`Partial.cpp` lines 191 to 203). This spec inherits that standing (§8.1).

### 4.3 The pan multiply and the accumulate

**4.3.1 `[P]`** (MIX-4) For a contribution `v` attributed to slot `s`, entering
accumulator pair `A` (§5.2):

```
    A_L  <-  SAT16( A_L + ( (⟨v⟩₁₆ · cL_s) >> 13 ) )
    A_R  <-  SAT16( A_R + ( (⟨v⟩₁₆ · cR_s) >> 13 ) )

    SAT16(x) = +32767   if x > +32767
             = -32768   if x < -32768
             = x        otherwise
```

The product is exact before the shift; the shift is arithmetic; **the
saturation is applied on every add, to the running accumulator**, not once at
the end of the tick. Munt's code computes the product exactly, but Munt's FIXME
at `Partial.cpp` lines 357 to 362 says "LA32 may produce distorted sound in
case if the absolute value of maximal amplitude of the input exceeds 8191 when
the panning value is non-zero".

**4.3.2 `[P]`** (MIX-4, MIX-5) The accumulators are `s16`. There is no wider
internal sum: a partially accumulated value that has hit a rail stays at that
rail unless a later contribution moves it back.

**4.3.3 `[P]`** (MIX-5) Because the saturation is per-add, **the order of
accumulation is observable** once a rail is reached. It is the ascending slot
order of §1.2. Below the rails the sum is order-independent; at or beyond them
a different order gives a different result. An implementation must accumulate
in ascending slot order, not in a tree.

**4.3.4 `[P]`** **Both rails are reached, and both are reached through the
register interface.** A program checked the positive rail and the per-add
saturation against Munt's code. Over 274 000 sample-ticks of Munt's output the
reconstruction is bit-exact, and it includes ticks with an unclipped excursion
of 35 426 against a rail of 32 767. Those ticks hold twelve saturating adds,
all on the positive rail. A directed case in the LA32 vectors reaches the
negative rail. The case is written entirely through the window. It drives
sixteen loud slots in the subtracting quarter groups of §4.2, panned hard to
one channel. It holds that channel at −32768 and, on one tick where the
unsaturated sum falls just short, at −32698. The vector generator computes the
pan multiply and the saturation with a model written from this document, not
with Munt's code.
Quirk **Q42** is the entry, and it also records what the two rails look like
once §6's conditioning has been applied to them — which is not the same on the
two generations, because both rails are out of range for it and are therefore
folded.

**4.3.5** `SAT16` is **asymmetric**: the negative rail is one LSB further from
zero than the positive one. A symmetric clamp is not bit-exact. Quirk **Q41**.

**4.3.6 `[P]`** (MIX-6) Both accumulator pairs are cleared to zero at the start
of every sample-tick, before the first slot is serviced.

### 4.4 No global gain

**4.4** There is **no master volume, output attenuator or global gain in the
engine's datapath.** Between the pan legs and the output conditioning of §6 the
only operations are the accumulate of §4.3 and the conditioning itself, neither
of which is a level control. All level scaling — master volume, part volume,
expression — is applied by the host, inside the amplitude ramp target it writes
per slot (`regport.md` §5.1).

### 4.5 Silent slots

**4.5.1 `[P]`** (PAIR-2) An idle slot presents zero and produces no
contribution at all: no pan multiply, no accumulate. Its pan legs and routing
flag are not consulted.

**4.5.2 `[P]`** (PAIR-6) A ring pair with an idle lead slot produces no
contribution even if the follow slot is live.

---

## 5. Output streams

### 5.1 The three stereo pairs

**5.1 `[P]`** (STRM-1) The engine maintains **two** stereo accumulator pairs and
the chip presents **three** stereo streams per sample-tick:

| stream pair | source | role |
| --- | --- | --- |
| **DRY** | accumulator pair 0 | contributions not routed to the reverb section |
| **SEND** | accumulator pair 1 | contributions routed to the reverb section; also the reverb section's input |
| **RETURN** | the reverb section | the reverb section's output |

All three are `s16` per channel. The DRY and SEND pairs are the engine's own
product; the RETURN pair is produced outside this chunk (§7.4).

**5.1.1** How the three pairs are summed into whatever a particular instrument
drives its converters with — including any level trim on the RETURN pair — is a
property of the instrument, not of the engine. It is out of scope here.

### 5.2 Routing

**5.2.1 `[P]`** (STRM-2) Each slot carries one **reverb-send flag** `rev_s`. A
contribution enters the SEND accumulator pair when the flag of the slot it is
attributed to is set, and the DRY pair otherwise. A contribution enters exactly
one pair; nothing is split between them and nothing is duplicated.

**5.2.2 `[P]`** (STRM-2) A ring-class pair routes by the **lead** slot's flag.
The follow slot's flag is not consulted. A program ran Munt's code with ring
pairs on both a flagged and an unflagged host part. In both runs the
contribution entered the pair that the lead slot's flag selects.

**5.2.3 `[O]`** No run of Munt's code reached a pair whose two slots carry
**disagreeing** flags. The host derives both slots' flags from one patch, so
they always match. The register interface nevertheless carries an independent
flag per slot (`regport.md` §4.1.3), so the configuration is expressible. This
spec's rule is that the lead wins and the follow's flag is dead. Munt's code
does the same (`Synth.cpp` lines 2661 to 2667, `Partial.cpp` lines 323 to 326),
and it is the only rule consistent with "one contribution per ring pair". No
stimulus tests it. Quirk **Q44**.
**Observation that would settle it:** program a ring pair with the lead
unflagged and the follow flagged, and see which stream the product appears in —
or whether it appears in both.

**5.2.4 `[C]`** The flag is a plain register bit and is sampled every tick, so
changing it mid-note moves that slot's contribution between streams on the next
tick, without a click beyond the discontinuity the reverb tail itself produces.
Structural; no scene changed the flag while a slot was sounding.

### 5.3 Presentation

**5.3.1 `[P]`** (STRM-1) At the end of a sample-tick each accumulator pair's
value is the stream value for that tick. There is no post-accumulation
rounding, shifting or offset in the engine.

**5.3.2 `[C]`** Whether the streams a tick produces are handed downstream in the
same tick or one tick later is not pinned by anything in this chunk (§1.3).
Munt's code has no such delay. A pipelined implementation that adds one is
indistinguishable except for a uniform one-frame latency on all three pairs.

---

## 6. Output conditioning — the two machine generations

The engine's `s16` streams do not reach the converters unaltered. Both machine
generations insert a **fixed bit permutation** — a doubling of the signal built
out of wiring, with the bit that falls off the top handled differently — and the
two generations put that permutation at **different points in the chain**.

**6.1 `[P]`** (OUT-1) **Generation 1.** Every one of the sixteen output bits is
taken from the stream word `w` as follows, MSB first:

```
    bit 15  <- w[15]        (the sign bit passes straight through)
    bit  k  <- w[k-1]       for k = 14 … 1
    bit  0  <- 0

    G1(w) = ⟨ (w & 0x8000) | ((w << 1) & 0x7FFE) ⟩₁₆
```

`w[14]` is **discarded**.

**6.2 `[P]`** (OUT-1) **Generation 2.** Identical except that the discarded bit
is rotated into the vacated LSB:

```
    bit 15  <- w[15]
    bit  k  <- w[k-1]       for k = 14 … 1
    bit  0  <- w[14]

    G2(w) = ⟨ (w & 0x8000) | ((w << 1) & 0x7FFE) | ((w >> 14) & 1) ⟩₁₆
```

**6.3 `[P]`** (OUT-1) Behaviour of both, stated in value terms. Let
`in-range` mean `w[15] == w[14]`, i.e. `-16384 ≤ w ≤ 16383`.

| | in range | out of range |
| --- | --- | --- |
| `G1(w)` | exactly `2w` | `2w ∓ 32768`, **keeping `w`'s sign bit** |
| `G2(w)` | `2w` for `w ≥ 0`, `2w + 1` for `w < 0` | `2w ∓ 32768 ± 1`, keeping `w`'s sign bit |

The out-of-range case is a **fold, not a clip**: a stream word of +20000 leaves
generation 1 as +7232, not as +32767. This is the machine's overload
behaviour and it is loud. Quirk **Q46**.

Generation 2's in-range `+1` on negative words is a direct consequence of the
rotation: for an in-range word the rotated bit *is* the sign bit. Quirk **Q47**.

**6.4 `[P]`** (OUT-1) Both formulas come from Munt's code. `G1` is `Synth.cpp`
line 2598 and `G2` is `Synth.cpp` line 2579. A program checked both
permutations against Munt's code over **80 000** stream samples per generation,
13 814 distinct stream values spanning −29 929 … +30 078, with all four
combinations of `w[15]` and `w[14]` present. The check therefore covers both
the in-range and the folding cases, on both signs. Munt's comments in
`Enumerations.h` state the ground for each bit order. The generation 1 comment
says "as in early generation MT-32s (according to Wikipedia)" (lines 92 to 96).
The generation 2 comment says "as in later generations (personally confirmed on
my CM-32L - KG)" (lines 99 to 103).

**6.5 `[P]`** (OUT-2) **Where the permutation sits differs between the
generations, and it is audible.**

| | applied to the reverb section's **input** | applied to the DRY and SEND output pairs | applied to the RETURN pair |
| --- | :---: | :---: | :---: |
| generation 1 | no | yes | **yes** |
| generation 2 | **yes** | yes | no |

Equivalently, with `raw_dry` and `raw_send` the engine's own accumulator values
and `Rev(·)` the reverb section:

```
   generation 1:   DRY = G1(raw_dry)   SEND = G1(raw_send)   RETURN = G1( Rev(raw_send) )
   generation 2:   DRY = G2(raw_dry)   SEND = G2(raw_send)   RETURN =     Rev( G2(raw_send) )
```

Munt's code places the two conversions this way (`Synth.cpp` lines 2669 to
2693). Its comment says "In GENERATION2 units, the output from LA32 goes to the
Boss chip already bit-shifted" (`Synth.cpp` line 2572).

**6.6 `[P]`** (OUT-2) The consequence is not cosmetic: on generation 2 the
reverb section hears the folded signal, so an overloading passage puts the fold
*into the reverb tail*; on generation 1 the reverb hears the clean signal and
the fold is applied to its output afterwards. A program ran Munt's code on
identical stimulus for both generations. The RETURN pair is bit-identical to
`G1(RETURN_untransformed)` on generation 1 (0 mismatches in 40 000 samples), and
differs from `G2(RETURN_untransformed)` on generation 2 in **17 474 of 27 572**
non-silent samples. Quirk **Q48**.

**6.7 `[C]`** Nothing in this chunk determines whether the permutation is inside
the LA32 or in the board wiring around it. As a datapath it is in the same place
for both generations relative to the *converters*; only its position relative to
the reverb section moves. An implementation may put it wherever it likes as long
as §6.5's table holds.

---

## 7. Interfaces

### 7.1 To the wave generator (per slot, per tick)

**7.1** The engine presents each slot's generator with the three per-tick words
the wave-generator and ramp documents define — an amplitude word, a pitch word
and a cutoff word — and receives one `s16` slot sample, plus, for a PCM slot,
the un-interpolated first component §3.5 needs. The engine does not modify any
of the three words; their derivation from the register interface, including the
constant offset on the amplitude word and the suppression of cutoff for PCM
slots, is `regport.md` §5.1, §5.6 and the ramp document.

### 7.2 To the ramp unit

**7.2** The engine carries no envelope state. Each slot has two ramps whose
outputs become two of the three words of §7.1 and whose completions become
interrupt events; both are the ramp document's, and their host-visible
addressing and reporting are `regport.md` §5.1 and §6.

### 7.3 To the PCM wave store

**7.3 `[P]`** (PAIR-7) The engine issues at most **two** wave-word reads per PCM
slot per tick, and exactly **one** for a PCM slot in the follow position of a
ring pair (§3.5.3). Worst case is therefore `2 × 32 = 64` reads per tick,
2.048 M reads/s at the native rate; a full complement of ring pairs with PCM
follow slots reduces that to 48.

### 7.4 To the reverb section

**7.4** Per sample-tick the reverb section:

* **consumes** the SEND pair — two `s16` samples — conditioned per §6.5;
* **produces** the RETURN pair — two `s16` samples;
* runs once per sample-tick.

An implementation that stubs the section to `RETURN = (0, 0)` is bit-exact for
the DRY and SEND pairs and silent on the RETURN pair. Nothing else about the
section is this chunk's.

---

## 8. What nothing pins

### 8.1 Standing inherited from Munt

Munt's authors derived three of this chunk's mechanisms from sample analysis.
Munt's comments mark each one "SEMI-CONFIRMED". This document reproduces them
exactly as Munt's code computes them, and the checks against Munt's code pass,
but their *derivation* is weaker than the rest:

| mechanism | §  | Munt comment |
| --- | --- | --- |
| the `W14` operand wrap in the ring product | 3.4.2 | `LA32WaveGenerator.cpp` lines 415 to 421 |
| the PCM follow-slot interpolation restriction | 3.5 | `LA32WaveGenerator.cpp` lines 408 to 412 |
| the pan-leg sign inversion on slot bit 2 | 4.2 | `Partial.cpp` lines 191 to 203 |

Munt's comment on the pan mapping reads "FIXME: Sample analysis suggests that
the use of panSetting is linear, but there are some quirks that still need to
be resolved" (`Partial.cpp` lines 39 to 41). **4.1.2**'s table is the mapping
as Munt's code computes it (`Partial.cpp` line 50), and a program checked the
table against Munt's code.

### 8.2 Free choices

Nothing in this chunk observes, and an implementation may choose freely:

* **the intra-tick schedule** — which master-clock cycles service which slot,
  how deep the pipeline is, whether slots are serviced strictly serially. Only
  the ascending-slot accumulation order of **4.3.3** is normative, and only
  because saturation makes it observable;
* **presentation latency** — whether the streams appear in the producing tick
  or a fixed number of ticks later (**5.3.2**), provided it is the same for all
  three pairs;
* **where the §6 permutation is implemented**, provided §6.5's table holds;
* **how the pair combiner's multiplier is shared**, provided §3.5's arithmetic
  and fetch count hold.

### 8.3 Open items

| id | § | what is unresolved |
| --- | --- | --- |
| Q34 | 2.1 | Munt imposes no pair-adjacency constraint; the control ROM's arithmetic does |
| Q35 | 3.3.2 | two independent voices on one pair: own pans or the lead's? |
| Q38 | 3.4.4 | whether a host ever leaves a `RING` pair's lead live after its follow dies — the behaviour is proven, its reachability is not |
| Q44 | 5.2.3 | a ring pair whose two slots carry disagreeing reverb-send flags |
| 4.1.4 | 4.1.4 | whether the odd pan magnitudes are ever reachable — they are not, through this interface: `vectors/README.md` §8.4 and §10.2 |
| 6.7 | 6.7 | whether the output permutation is on-chip or in the board wiring — `vectors/README.md` §10.11 states the same gap from the corpus's side |
| 5.3.2 | 5.3.2 | stream presentation latency — free here, pinned to zero *at the pins* by `port-contract.md` §5.1 |

`quirks.md` carries the full anomaly ledger; the `Qnn` references above
are its entries.

**Closed since this list was first written.** §4.3.4's negative rail was open
end-to-end and is now reached by a directed case written through the window
(quirk **Q42**); it is `[P]` and it is no longer in this table.

---

## 9. Claim ledger

A program checked every `[P]` claim against Munt's code, except PAIR-1's
pairing rule, which rests on the control ROM analysis. Method per group:

| id | claim | method |
| --- | --- | --- |
| SCHED-1 | §1.1, §1.2 slot count and per-tick service | contribution census per tick across every scene |
| PAIR-1 | §2.1, §2.2 pair grouping | host arithmetic, from the control ROM analysis; Munt's divergence counted in a run of Munt's code, Q34 |
| PAIR-2 | §3.1.1, §4.5.1 idle slots | directed pair cases with each slot in turn idle |
| PAIR-3 | §3.2 class selection incl. the ignored `LEADMIX` | directed: all four `(RING, LEADMIX)` combinations |
| PAIR-4 | §3.3.1 class `SUM` | directed pair cases + per-slot census in every scene |
| PAIR-5 | §3.4.2, §3.4.3 ring arithmetic | 1824 directed pair ticks, 22 configurations, closed-form comparison |
| PAIR-6 | §3.4.4, §3.4.5, §4.5.2 dead-slot cases | directed pair cases with a dead lead and a dead follow |
| PAIR-7 | §3.5, §7.3 PCM follow restriction | directed: same PCM configuration in both positions and both classes |
| MIX-1 | §4.1.1 leg attribution | per-contribution reconstruction, all scenes |
| MIX-2 | §4.1.2–§4.1.4 leg magnitudes | pan sweep over the full host-reachable field |
| MIX-3 | §4.2.1 sign inversion | 32 simultaneously live slots |
| MIX-4 | §4.3.1, §4.3.2 pan multiply and accumulate | 274 000-tick bit-exact reconstruction of Munt's output |
| MIX-5 | §4.3.3, §4.3.4 order and saturation | same, on ticks whose unclipped excursion passes the rail |
| MIX-6 | §4.3.6 per-tick clear | same |
| STRM-1 | §5.1, §5.3.1 stream identity | same reconstruction, both accumulator pairs |
| STRM-2 | §5.2.1, §5.2.2 routing and pair inheritance | scenes with flagged and unflagged parts sounding together, and ring pairs on each |
| OUT-1 | §6.1–§6.4 both permutations | 80 000 samples per generation against the unconditioned stream |
| OUT-2 | §6.5, §6.6 placement relative to the reverb section | the same stimulus rendered with the reverb section live in both variants |

The program that ran these checks against Munt's code prints the coverage it
reached. Read that before trusting a `[C]`.
