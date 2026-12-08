<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# math-elements.md — BReverb element mathematics (B1)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), file `BReverbModel.cpp`, the integer renderer
in the build without the precise mode. "Munt" below means that code. Where the
text cites sample analysis or the chip's RAM lines, it repeats a statement by
Munt's authors in a Munt comment. Nobody checked any statement here against
physical hardware. `BUNDLE-README.md` gives the full statement.

Normative. This document specifies the arithmetic of the **BReverb** device —
the Boss reverb chip modelled by the MT-32 and CM-32L personas — at the level
of its individual storage-and-filter elements: the ring, the four element
kinds built on it, and the scalar primitives they share.

Covered here: every integer operation the device performs, in closed form over
16-bit two's-complement integers, with its width, its signedness, and its
wrap or saturation behaviour stated at the point of use.

**Not** covered here:

* how the elements are wired together, which element consumes which, and — the
  point that this document repeatedly forward-references — **the order of a
  tap read relative to its own element's update**. That ordering is not a
  property of an element; it is a property of the dataflow, and it is
  specified per use site in `topology.md`.
* the numeric values of buffer lengths, filter factors, feedback factors,
  amplitudes and tap positions. Those are the **settings document**'s subject.
  This document names them symbolically and states only the constraints the
  arithmetic imposes on them.
* pins, handshakes, cycle budgets and the surrounding machine — the
  **port-contract document**.

Every numbered claim carries a tag:

| tag | meaning |
| --- | --- |
| `[R]` | reference-exact. Transcribed from Munt's `BReverbModel.cpp`. Not checked against physical hardware. |
| `[D]` | derived. A proved consequence of one or more `[R]` claims, such as a bound, an equivalence or a reachability argument. It adds no assumption. Not checked against physical hardware. |
| `[O]` | open. Munt's `BReverbModel.cpp` does not determine it. The text says what an implementation must choose. Not checked against physical hardware. |

Claim ids `[E-nn]` index the ledger in §8. `topology.md` uses `[T-nn]` in the
same scheme and the two documents share all terminology defined here.

---

## 1. Munt's `BReverbModel`

**1.1 `[R]`** (E-01) The device specified by this bundle is the **integer**
renderer of Munt's reverb model in its **non-precise** configuration. That
renderer is `BReverbModelImpl<IntSample>` in `BReverbModel.cpp`, built without
`MT32EMU_BOSS_REVERB_PRECISE_MODE`, which is Munt's default (`internals.h`).
Munt's code offers alternative arithmetic at four points: a bit-serial
multiplier, a divide-based quarter, a per-step saturating mix and an allpass
dither term. At each point the non-precise alternative is the one specified,
and the other is **not part of this device**. Munt's comment on the precise
mode's bit-serial multiplier says "This algorithm tries to emulate exactly
Boss multiplication operation (at least this is what we see on reverb RAM data
lines)" (`BReverbModel.cpp`, line 197). Each such point is called out where it
occurs (§4.1, §4.2, §4.3, §5.1).

**1.2 `[R]`** (E-01) A second renderer of the same model works in floating
point. It is a different device with different results and is out of scope
entirely; nothing in this bundle describes it.

**1.3 `[R]`** (E-01) The device carries **two complete settings sets** — one
for the MT-32 persona, one for the CM-32L / LAPC-I persona. The topology and
every equation in this document are **identical** across the two sets; only
numbers differ. The settings document owns that difference.

---

## 2. Notation, widths, and the two global rules

### 2.1 Integer types

```
s16   16-bit two's complement,  -32768 .. 32767
s32   32-bit two's complement
u8     8-bit unsigned,               0 .. 255
u3     3-bit unsigned,                0 .. 7
u2     2-bit unsigned,                0 .. 3
```

`⟨x⟩₁₆` means "reduce `x` modulo 2^16 into `s16`" — the low sixteen bits of
`x` reinterpreted as a 16-bit two's-complement value. It is a **wrap**, never
a clamp.

`x >> n` is an **arithmetic** right shift, i.e. `floor(x / 2^n)`, on a signed
operand. It rounds toward negative infinity, not toward zero. This is the only
right shift that appears anywhere in the device.

`x mod N` on ring indexes is the non-negative residue.

### 2.2 The global wrap rule

**2.2.1 `[R]`** (E-02) **Every value the device stores or names is `s16`, and
every assignment to such a value reduces modulo 2^16 into `s16`.** Nothing
saturates, nothing clamps, nothing is checked for range. This holds for every
buffer cell, every element output, every named intermediate, and both channels
of the device's output. Munt's comment above `mixCombs` says that the adder in
the chip "is found to perform addition with saturation to avoid integer
overflow" and that "despite this isn't actually accurate, we only add the
check here for performance reasons" (`BReverbModel.cpp`, lines 259 to 263). By
that comment the chip saturates at additions where this device wraps.

**2.2.2 `[R]`** (E-02) The reduction happens at **every** named assignment,
not only at the end of an expression. Where an element computes a named
intermediate and then consumes it — §5.2's `f`, §5.3's `w`, and the allpass's
re-read of its own freshly stored cell in §5.1 — the intermediate is reduced
to `s16` **first**, and the wider value is not available afterwards. §6 is the
complete inventory of the points where this is observable.

**2.2.3 `[D]`** (E-02) Consequently an implementation may carry any width it
likes inside a single expression, provided it reduces to `s16` at exactly the
points §6 lists. Carrying a wider accumulator across one of those points
produces a different device.

**2.2.4 `[D]`** (E-02) *(errata 2026-08-30.)* Of the three named intermediates
2.2.2 lists, only **one** is observable. §5.2's `f` is consumed by a
subtraction, and the reduction commutes with it, so carrying `f` wide is the
same device (§5.2.4). §5.3's `w` is consumed by a scaled multiply, which does
**not** commute with the reduction — but that site cannot be driven past the
rail by any input the device can be given (§6.5), so it too is unobservable.
The allpass's re-read of its own stored cell (§5.1.2) is consumed by a
**shift**, which does not commute either, and that site **is** reachable: it is
the one place in the device where 2.2.2 has observable content.

### 2.3 The single saturation point

**2.3.1 `[R]`** (E-03) **There is exactly one saturating operation in the
whole device: the three-way output mix of §4.3.** It is evaluated wide and
clipped once, to `s16`. It is the sole exception to §2.2.1.

**2.3.2 `[D]`** (E-03) The mix is used only on the modes-0-to-2 output path.
The mode-3 path does not use it (`topology.md` §4.5), so **in mode 3 the
device contains no saturation at all** and §2.2.1 holds without exception.

### 2.4 Symbols this document introduces

| symbol | type | meaning |
| --- | --- | --- |
| `N` | integer ≥ 1 | a ring's length in samples |
| `p` | 0 .. N−1 | a ring's index, **before** the current step's advance |
| `p'` | 0 .. N−1 | the same ring's index **after** the advance: `p' = (p+1) mod N` |
| `B[·]` | s16 | a ring's storage |
| `F` | u8 | an element's **filter factor** (its lowpass coefficient) |
| `G` | u8 | an element's **feedback factor** |
| `A` | u8 | an **amplitude**: the entrance output amp, the dry amp, the wet level |

All of `F`, `G`, `A` are unsigned 8-bit factors in units of 1/256, applied by
the scaled multiply of §4.1. They are never negative and never exceed 255.

---

## 3. The ring

Every element in the device is a ring buffer plus a fixed rule for what to
store into it. This section specifies the ring; §5 specifies the four rules.

### 3.1 State

**3.1.1 `[R]`** (E-04) A ring of length `N` holds `N` cells `B[0 .. N−1]`, each
`s16`, and one index `p` with `0 ≤ p < N`.

**3.1.2 `[R]`** (E-04) Initial state: every cell zero, `p = 0`. This is also
the state a mute produces (§3.5).

**3.1.3 `[O]`** (E-04) `N` is bounded by the settings document, not by this
one. An implementation sizes `p` to that bound.

### 3.2 Advance and read

**3.2.1 `[R]`** (E-05) The ring's one primitive is **advance-and-read**:

```
advance_and_read():
    p  ←  (p + 1) mod N
    return B[p]
```

The advance happens **first**. The value returned is therefore the cell at the
*new* index — which is, in every element of §5, the very cell that element is
about to overwrite. **The element about to be overwritten is read first.**
That is the whole point of the primitive and it is the source of the device's
delay structure.

**3.2.2 `[R]`** (E-05) The primitive has a side effect (the advance) and a
value (the read). Two of the four elements — the entrance delay (§5.3) and the
tap-delay comb (§5.4) — invoke it for the side effect alone and **discard the
value**. They still perform the advance.

**3.2.3 `[D]`** (E-05) `p' = (p + 1) mod N` for every element on every tick,
unconditionally. No element skips its advance, and no element advances twice.
A ring therefore holds exactly `N` samples of delay and its index is a pure
function of the tick count: `p = (tick_count) mod N` from the initial state.

### 3.3 Tap addressing

**3.3.1 `[R]`** (E-06) A **tap** reads a cell at a given offset behind the
ring's *current* index, without side effects:

```
tap(i)  =  B[ (N + q − i) mod N ]
```

where `q` is the ring's index at the moment of the read. Tap reads never
advance the index and never write.

**3.3.2 `[R]`** (E-06) Legal offsets are `0 ≤ i ≤ N`. Within that range the
single modular reduction shown is sufficient — `N + q − i ≥ 0` always — and no
implementation needs a second reduction or a signed intermediate. `i = 0`
reads the cell at the index itself; `i = N` also reads it, one full lap
behind.

**3.3.3 `[D]`** (E-06) Every tap offset used by the device satisfies
`1 ≤ i ≤ N − 1`, so no tap ever reads the cell at the current index, **once
the read is placed correctly in time**. Placing it wrongly is precisely what
§3.4 is about.

### 3.4 Read timing is topology — forward reference

**3.4.1 `[R]`** (E-07) `tap(i)` is defined relative to whatever the index
happens to be when it is evaluated. Because an element step advances the index
and then writes, **the same offset names two different cells depending on
whether the tap is read before or after the step**. This document does not say
which; `topology.md` says it, per use site, and the reader must not assume
either.

**3.4.2 `[D]`** (E-07) The relationship is exact. Let a tap be read at offset
`i` with the index at `p` (before the step), and let the same ring be read at
offset `i + 1` with the index at `p'` (after the step). Both address

```
(N + p − i) mod N   =   (N + p' − (i+1)) mod N
```

— **the same cell**. So a pre-step read at offset `i` and a post-step read at
offset `i + 1` return the same value **unless that cell is the one the step
wrote**, which happens exactly when

```
i  ≡  0   (mod N)
```

i.e. when `i = 0` or `i = N`. In that one case the pre-step read returns the
outgoing value and the post-step read returns the incoming one, and the two
differ.

**3.4.3 `[D]`** (E-07) This is why the device reads two of its taps before the
step that would destroy them, and it is why an implementation that "tidies"
one of those reads into a post-step read at offset `i + 1` is correct in some
settings sets and wrong in others. `topology.md` §3.3 and §3.6.2 identify the
two sites and say which of them is load-bearing in which set.

### 3.5 Mute

**3.5.1 `[R]`** (E-08) A **mute** sets every cell of every ring to zero. It
does not touch the index.

**3.5.2 `[R]`** (E-08) The device mutes on construction and on mode change,
and in both of those events the indexes are at their initial value anyway,
because the whole model is rebuilt. `topology.md` §6 owns that event.

---

## 4. Scalar primitives

### 4.1 The scaled multiply

**4.1.1 `[R]`** (E-09) The device's only multiply is by an unsigned 8-bit
factor in units of 1/256. Call it the **scaled multiply**:

```
smul(s, m)   s : s16 ,  m : u8

    smul(s, m)  =  ⟨ (s · m) >> 8 ⟩₁₆
```

The product `s · m` is formed exactly, the shift is arithmetic, and the result
is `s16`.

**4.1.2 `[R]`** (E-09) **The precise-mode carry term does not exist in this
model.** Munt's alternative formulation walks the eight bits of `m`,
shifting `s` right one place per bit and, for a negative `s`, adding back the
bit shifted out where a second mask permits. Munt's comment on that
formulation says "This algorithm tries to emulate exactly Boss multiplication
operation (at least this is what we see on reverb RAM data lines)"
(`BReverbModel.cpp`, line 197). That bit-serial form and its second mask (its
carry mask) are **absent from this device**. Every call site of the multiply
carries a second mask argument in Munt's `BReverbModel`. In the non-precise
build nothing consumes it and it has no effect on any result. An
implementation must not carry it, must not model it, and must not attempt to
reproduce the rounding it would cause.

**4.1.3 `[D]`** (E-09) **The scaled multiply never wraps.** With
`s ∈ [−32768, 32767]` and `m ∈ [0, 255]` the exact product lies in
`[−8355840, 8355585]`, which fits `s24`; after the arithmetic shift the result
lies in

```
-32640  ≤  smul(s, m)  ≤  32639
```

which is strictly inside `s16`. The `⟨·⟩₁₆` in 4.1.1 is therefore a no-op and
is written only to keep §2.2.1 uniform. An implementation may size the product
at 24 bits.

**4.1.4 `[D]`** (E-09) The shift rounds toward negative infinity, so
`smul(s, m)` is **not** symmetric about zero: `smul(-1, 128) = -1` while
`smul(1, 128) = 0`. This asymmetry is a DC term the device genuinely carries;
round-to-nearest at this operation changes a large fraction of all samples.

**4.1.5 `[D]`** (E-09) `smul(s, 0) = 0` for every `s`, including negative `s`,
because `0 >> 8 = 0`. A zero factor is an exact kill, not an attenuation.

### 4.2 Halve and quarter

**4.2.1 `[R]`** (E-10) Two fixed attenuations, both arithmetic shifts on `s16`:

```
halve(s)    =  s >> 1
quarter(s)  =  s >> 2
```

Both round toward negative infinity. Neither can leave `s16`, so neither
wraps.

**4.2.2 `[R]`** (E-10) The quarter is a **single two-place arithmetic shift**.
Munt's precise-mode alternative is a one-place shift followed by a division by
two, which truncates toward zero on the second step. It is **not** this
device. The two differ for odd negative operands: for `s = −5` the shift
gives `−2` and the divide-based form gives `−1`.

**4.2.3 `[D]`** (E-10) The halve is the same operation in both formulations
and needs no such caveat.

### 4.3 The output mix, and clip16

**4.3.1 `[R]`** (E-11) The clip:

```
clip16(v)   v : s32

    clip16(v)  =  -32768        if v < -32768
                =  v            if -32768 ≤ v ≤ 32767
                =   32767       if v > 32767
```

**4.3.2 `[R]`** (E-11) The **output mix** of three `s16` values weights the
first two by 3/2 and the third by 1:

```
mix3(a, b, c)  =  clip16( a + (a >> 1) + b + (b >> 1) + c )
```

**The whole sum is evaluated wide and clipped exactly once, at the end.** Each
`>> 1` is an arithmetic shift applied to the `s16` operand before it enters the
sum; the sum itself does not wrap and is not reduced at any intermediate
point.

**4.3.3 `[R]`** (E-11) Munt's precise-mode alternative clips after
**each** of the four additions. That cascade is **not** this device. Where the
sum passes a rail and comes back, the single-clip form returns the true sum
and the cascade does not; the two are not interchangeable.

**4.3.4 `[D]`** (E-11) Bound on the pre-clip sum: with all three operands at
their `s16` extremes it lies in `[−131072, 131067]`, which needs 18 bits
signed. `s32` is ample and is what Munt's `BReverbModel` uses, as the type
`IntSampleEx`. Any width of 18 bits or more gives identical results.

**4.3.5 `[D]`** (E-11) The clip is reachable. `a + (a>>1) + b + (b>>1) + c`
exceeds the positive rail whenever the three taps agree in sign at moderate
amplitude, which is the ordinary condition at the peak of a dense reverb tail.
This is not a corner case and an implementation that omits the clip will
diverge audibly, not marginally.

### 4.4 Two identity stages

**4.4.1 `[R]`** (E-12) Munt's code calls two adjustment functions that are
**exactly zero-effect** in this model and are therefore not part of the
device. The first, `addDCBias`, adds a DC bias to the dry sum before the dry
amp multiply. It is a denormal guard and only the floating-point renderer
applies it. The second, `addAllpassNoise`, adds `−1` at the first allpass's
input, and only the precise mode applies it. Munt's comment on that term says
"This introduces reverb noise which actually makes output from the real Boss
chip nondeterministic" (`BReverbModel.cpp`, line 248). In this device the dry
sum reaches the multiply unchanged and the first allpass sees its input
unchanged. An implementation must not add either term.

---

## 5. The elements

Four element kinds. All four are a ring (§3) plus a store rule. In every rule
below, `p` is the index on entry, `p'` is `(p + 1) mod N`, and the element
writes exactly one cell — `B[p']` — per invocation.

### 5.1 The allpass step

**5.1.1 `[R]`** (E-13) Given input `u : s16`, ring length `N`:

```
allpass_step(u):
    v        ←  advance_and_read()              v = B[p'] , outgoing
    B[p']    ←  ⟨ u − halve(v) ⟩₁₆              store: input − feedback/2
    y        ←  ⟨ v + halve(B[p']) ⟩₁₆          return: outgoing + feedforward/2
    return y
```

The allpass carries no factors: no filter factor, no feedback factor, no
amplitude. Its coefficients are the two fixed halves. Munt's comment on this
step says "This model corresponds to the allpass filter implementation of the
real CM-32L device found from sample analysis" (`BReverbModel.cpp`, lines 333
to 334).

**5.1.2 `[R]`** (E-13) **The feedforward term is taken from the freshly stored
cell, after that cell has been reduced to `s16`.** The two reductions are
sequential and are not fusable: `y` is `v + halve(⟨u − halve(v)⟩₁₆)` and **not**
`v + halve(u − halve(v))` evaluated wide. Where the store wraps, the two differ.

**5.1.3 `[D]`** (E-13) Both reductions are reachable. `u − halve(v)` ranges
over `[−49151, 49151]` and `v + halve(B[p'])` over `[−49152, 49150]`; both
leave `s16` on a large part of the operand plane, not at a corner of it.

**5.1.4 `[D]`** (E-13) The allpass reads its ring at exactly one place — the
cell it is about to overwrite — and never through `tap()`. It has no output
taps and its only output is its return value.

### 5.2 The comb step

**5.2.1 `[R]`** (E-14) Given input `u : s16`, filter factor `F : u8`, feedback
factor `G : u8`, ring length `N`:

```
comb_step(u):
    l        ←  B[p]                            the outgoing cell, read BEFORE the advance
    v        ←  advance_and_read()              v = B[p'] , the feedback sample
    f        ←  ⟨ u + smul(v, G) ⟩₁₆            input plus feedback
    B[p']    ←  ⟨ smul(l, F) − f ⟩₁₆            store, INVERTED
```

The comb step returns nothing. Its output is taken by the topology as taps
(§3.3) on its ring. Munt's comment on this step says "This model corresponds
to the comb filter implementation of the real CM-32L device"
(`BReverbModel.cpp`, line 355).

**5.2.2 `[R]`** (E-14) **Note the minus.** The stored value is the lowpassed
previous cell **minus** the input-plus-feedback, not plus. The comb inverts on
store, once per lap of the ring, and that inversion is what makes the element's
own recirculation alternate in sign. It is not a transcription slip and it must
not be "corrected".

**5.2.3 `[R]`** (E-14) **Two distinct cells are read.** `l` is `B[p]`, read
*before* the advance — the cell one place behind the one about to be written,
which is the ring's *newest* stored sample. `v` is `B[p']`, the cell about to
be written, which is the ring's *oldest*. `l` supplies the one-sample lowpass;
`v` supplies the `N`-sample feedback. Reading both from the same index is the
single easiest way to get this element wrong.

**5.2.4 `[R]`+`[D]`** (E-14) *(revised — errata 2026-08-30.)* `f` is a **named
`s16` intermediate** in Munt's `BReverbModel`, the variable `filterIn` of
`CombFilter::process`. Munt's code performs the reduction there, and §6.1
row 5 keeps it. **It is not observable, and an implementation may carry `f` at
any width.**

> *Retired claim.* This clause previously stated that `⟨smul(l,F) − f⟩₁₆` is
> not the same as `⟨smul(l,F) − u − smul(v,G)⟩₁₆` evaluated wide, and that the
> two differ wherever `u + smul(v, G)` wraps. **That is false.** Reduction
> modulo 2^16 is a ring homomorphism for addition and subtraction, so
>
> ```
> ⟨ a − ⟨b⟩₁₆ ⟩₁₆  =  ⟨ a − b ⟩₁₆        for every a, b
> ```
>
> and the sequential and fused forms are *identically equal at every operand*,
> wrapping or not. `f`'s only consumer is the subtraction of 5.2.1, so nothing
> downstream can tell them apart. A run of the vector generator confirms it
> empirically as well as algebraically (`vectors/README.md` §8.4).

**5.2.5 `[D]`** (E-14) Both sites still leave `s16` over the operand plane:
`u + smul(v, G)` ranges over `[−65408, 65406]` and the difference over
`[−65407, 65407]`. Site 6's reduction is observable — it is the stored cell.
Site 5's is not, per 5.2.4.

**5.2.6 `[D]`** (E-14) *(errata 2026-08-30.)* The fusability of 5.2.4 is
special to this element and does **not** generalise. The allpass's intermediate
(§5.1.2) is consumed by a shift and the entrance's `w` (§5.3.1) by a scaled
multiply; neither operation commutes with the reduction, and neither
intermediate may be carried wide. Only a `+` or `−` consumer licenses the
fusion.

### 5.3 The entrance delay-with-lowpass step

**5.3.1 `[R]`** (E-15) The device's entrance element is a delay with a
one-pole lowpass and an output amplitude, and **no feedback path**. Given
input `u : s16`, filter factor `F : u8`, entrance output amp `A : u8`, ring
length `N`:

```
entrance_step(u):
    l        ←  B[p]                            the outgoing cell, read BEFORE the advance
    advance_and_read()                          value DISCARDED; the advance still happens
    w        ←  ⟨ smul(l, F) + u ⟩₁₆            lowpass output
    B[p']    ←  smul(w, A)                      store, scaled
```

**5.3.2 `[R]`** (E-15) The differences from §5.2, all four of them, are
load-bearing:

* the advance-and-read's **value is discarded** — this element has no feedback
  term and never consumes the outgoing cell as feedback;
* the combination is a **plus**, not a minus — this element does not invert;
* the stored value is scaled by an **output amplitude** the comb does not have;
* the element's audible output is not its ring's recirculation but a **single
  tap** the topology reads, at a placement `topology.md` §3.3 owns.

**5.3.3 `[D]`** (E-15) The store needs no explicit reduction: by 4.1.3 the
scaled multiply already lands inside `s16`. `w` does need one — `smul(l,F) + u`
ranges over `[−65408, 65406]`.

**5.3.4 `[R]`** (E-15) The entrance element is built on the same construction
as the comb and therefore *has* a feedback-factor field. **It is never
written and never read.** The settings document's feedback table reserves a
row for it; that row is dead. An implementation should not provide the field
at all.

### 5.4 The tap-delay comb step (mode 3)

**5.4.1 `[R]`** (E-16) Mode 3's single element is a comb whose feedback is
taken from a **movable tap** rather than from the cell about to be
overwritten. Given input `u : s16`, filter factor `F : u8`, feedback factor
`G : u8`, ring length `N`, and a right-output tap position `T_R` (a parameter,
`topology.md` §5.3):

```
tapdelay_step(u):
    l        ←  B[p]                            the outgoing cell, read BEFORE the advance
    advance_and_read()                          value DISCARDED; the advance still happens
    z        ←  tap(T_R + Δ_fb)                 evaluated with the index at p' — AFTER the advance
    f        ←  ⟨ u + smul(z, G) ⟩₁₆
    B[p']    ←  ⟨ smul(l, F) − f ⟩₁₆            store, INVERTED — as §5.2.2
```

`Δ_fb = 1` is the feedback delay constant; `topology.md` §4.2 states its
provenance and the rest of the delay-constant budget.

**5.4.2 `[R]`** (E-16) **The feedback tap is evaluated after the advance.**
The advance-and-read runs first, its value is thrown away, and `tap()` then
sees the advanced index. Evaluating `tap(T_R + Δ_fb)` before the advance
addresses a cell one place further back and is a different device (§3.4.2).

**5.4.3 `[D]`** (E-16) The feedback tap never reads the cell the step is about
to write: that would require `T_R + Δ_fb ≡ 0 (mod N)`, and the settings
document's largest right-tap position leaves `T_R + Δ_fb ≤ N − 2`. The value
`z` is therefore always a genuinely delayed sample and the read may be placed
anywhere between the advance and the store.

**5.4.4 `[R]`** (E-16) The element's audible output is not its return value —
it has none — but two taps the topology reads after the step. `topology.md`
§4.4 owns their offsets.

---

## 6. Inventory of wrap points

**6.1 `[D]`** (E-17) The complete list of places where a value can leave
`s16` and is reduced modulo 2^16. Nothing else in the device can wrap, and
nothing in this list saturates.

| # | site | expression reduced | reachable range before reduction |
| --- | --- | --- | --- |
| 1 | dry sum, modes 0–2 | `quarter(xL) + quarter(xR)` | `[−16384, 16382]` — **cannot** wrap |
| 2 | dry sum, mode 3 | `halve(xL) + halve(xR)` | `[−32768, 32766]` — **cannot** wrap |
| 3 | allpass store | `u − halve(v)` | `[−49151, 49151]` |
| 4 | allpass return | `v + halve(B[p'])` | `[−49152, 49150]` |
| 5 | comb / tap-delay `f` | `u + smul(v, G)` | `[−65408, 65406]` — reachable, but the reduction is **unobservable** (§5.2.4, §6.6) |
| 6 | comb / tap-delay store | `smul(l, F) − f` | `[−65407, 65407]` |
| 7 | entrance `w` | `smul(l, F) + u` | `[−65408, 65406]` over the operand plane — **unreachable in-device** (§6.5) |

**6.2 `[D]`** (E-17) Sites 1 and 2 are listed for completeness: both are
provably inside `s16` for every legal input pair, so the reduction there is a
no-op and an implementation may omit the check. They are *not* omitted from
the rule — §2.2.1 has no exceptions on the wrap side.

**6.3 `[D]`** (E-17) The scaled multiply (4.1.3), both fixed shifts (4.2.1),
the entrance store (5.3.3) and every tap read are provably inside `s16` and
appear nowhere in this table.

**6.4 `[D]`** (E-17) Exactly one operation in the device saturates instead of
wrapping: `mix3` (§4.3.2), on the modes-0-to-2 output path only. It is absent
from this table because it is not a wrap point. Every other row above wraps,
and every row above is the complete story: if an implementation clamps at any
of these seven sites it is a different device — observably so at rows 3, 4 and
6 (*errata 2026-08-30*: rows 1, 2 and 7 never reach their rails here, §6.5, and
row 5's reduction is invisible either way, §6.6; the rule stands unchanged, but
those four sites cannot be caught by a vector).

**6.5 `[D]`** (E-17) *(errata 2026-08-30.)* **Row 7 cannot be driven past its
rail by any `s16` input pair, in any mode of either settings set.** The range
column above is a statement about the *operand plane*; the entrance's own
one-pole recursion bounds `w` far below it. With `|u|max = 16384 · A_dry / 256`
(a quarter of each input, summed, through the dry amp) and the element's
fixed point `|w|max = |u|max / (1 − F_ent · A_ent / 65536)`:

| set | mode | `A_dry` max | `F_ent · A_ent / 65536` | `\|w\|` bound |
| --- | --- | --- | --- | --- |
| MT-32 | 0 | 0x80 | 0.34375 | 12 483 |
| MT-32 | 1 | 0x80 | 0.28125 | 11 398 |
| MT-32 | 2 | 0x80 | 0 | 8 192 |
| CM-32L | 0 | 0xD0 | 0.234375 | 17 387 |
| CM-32L | 1 | 0xE0 | 0.1875 | **17 644** |
| CM-32L | 2 | 0xE0 | 0 | 14 336 |

The bound is self-consistent: it lies inside `s16`, so no wrap occurs, so the
linear recursion the bound assumes is the one the device performs. The largest
value is 17 644. A run of the vector generator counted a peak of 17 645, which
is the bound plus one count of floor rounding (`vectors/README.md` §8.2).
**Four rows — 3, 4, 5 and 6 — are reachable in-device, not five.** Row 7 joins
rows 1 and 2 as a
reduction that never fires here, with one distinction worth keeping: rows 1 and
2 cannot wrap over the operand plane at all, while row 7 merely cannot be
driven there from the device's inputs. Both are no-ops in this device.

**6.6 `[D]`** (E-17) *(errata 2026-08-30.)* Reachable is not the same as
observable. Of the four reachable rows, **three are observable** — rows 3, 4
and 6 all feed a stored cell or a return value directly. **Row 5 is not**: its
only consumer is row 6's subtraction, which the reduction commutes with
(§5.2.4). An implementation that carries site 5 wide is conformant; one that
carries site 3, 4 or 6 wide is not.

---

## 7. What the vectors must pin

The later corpus task should not consider this document checked against Munt's
code until at least one vector exercises each of the following, with the
device's observable output distinguishing the specified behaviour from the
named alternative.

**Ring and taps**

1. **Advance-before-read** — a first-tick impulse whose response placement
   distinguishes reading `B[p]` from reading `B[p']`; the two differ by exactly
   one sample of delay in every element.
2. **A full lap of every ring** — enough ticks for the shortest and the longest
   element of each mode to wrap its index at least twice, so an off-by-one
   modulus shows up.
3. **A tap at offset `N`** and **a tap at offset `1`**, if any settings set
   reaches them, to pin the single-reduction form of §3.3.1.

**Scalar primitives**

4. **The scaled multiply on negative operands** — at minimum a case where
   `s < 0` and `(s · m) mod 256 ≠ 0`, so a truncate-toward-zero shift gives a
   different answer than the specified floor shift.
5. **The absent carry term** — a sustained negative-mean signal through a
   long feedback path, where the precise-mode multiply's rounding would
   accumulate into a visible DC offset within a few hundred ticks.
6. **`smul(s, 0)`** at a parameter setting that zeroes an amplitude, confirming
   an exact zero and not a sign-dependent `−1`.
7. **The quarter on odd negative inputs** — `xL` or `xR` congruent to
   1, 2 or 3 modulo 4 and negative, distinguishing `s >> 2` from
   `(s >> 1) / 2`.

**Wrap points**

8. *(revised — errata 2026-08-30.)* **Each of the four reachable rows of
   §6.1 — rows 3, 4, 5 and 6** — driven past its rail individually, so a
   spec-conformant implementation and a saturate-everywhere implementation
   disagree at a known tick. Rows 1 and 2 are provable no-ops and **row 7 is
   unreachable in-device** (§6.5). The former demand that sites 5 and 6 be
   exercised *separately* is **withdrawn**: by §5.2.4 the sequential and fused
   forms at that pair are identically equal, so no vector can separate them and
   none is asked for. (The corpus keeps its site-5-only cases as stress
   stimuli; `vectors/README.md` §8.4 says why they no longer distinguish
   anything.)
9. **The allpass's re-read of its own stored cell** (§5.1.2) at an input where
   the store wraps — this is the one place a fused evaluation is most
   tempting and it is observable within a single tick.

**The saturation**

10. **`mix3` clipping on both rails**, positive and negative, with the
    unclipped sum well past each — enough that a `wrap` implementation is
    off by tens of thousands of counts, not by ones.
11. **`mix3` at a sum that passes a rail and returns within the same
    expression**, distinguishing the single terminal clip from a per-addition
    cascade. Constructing this needs two taps of one sign and the third of the
    other.
12. **A mode-3 tick whose taps would clip if the mix existed**, confirming that
    mode 3 does not clip (§2.3.2). *(errata 2026-08-30: reachable in the
    **CM-32L** set only. The MT-32 set's mode-3 dry amp never exceeds 0x20, so
    nothing on that persona's mode-3 path can leave `s16` and a clip inserted
    there is bit-identical to this specification. The corpus keeps the MT-32
    case as the record of that negative result from a run of the vector
    generator (`quirks.md` Q6, `vectors/README.md` §8.3).)*

**Element identity**

13. **The comb's sign inversion** (§5.2.2) — a constant-input run whose
    steady state is bounded and alternating rather than divergent.
14. **The comb's two distinct reads** (§5.2.3) — an impulse whose lowpass
    contribution at tick 1 and feedback contribution at tick `N` are separated
    in time.
15. **The entrance's discarded advance value** (§5.3.1) — a settings set where
    a stray feedback term would be audible, i.e. a nonzero entrance filter
    factor and a long entrance ring.
16. **The mode-3 feedback tap's post-advance evaluation** (§5.4.2), by a
    one-sample shift in the first feedback echo.

---

## 8. Claim ledger

| id | § | claim | class |
| --- | --- | --- | --- |
| E-01 | 1 | the device is the integer, non-precise renderer of Munt's `BReverbModel`, with two settings sets and identical arithmetic | [R] |
| E-02 | 2.2 | the global 16-bit wrap rule, reduction at every named assignment | [R], [D] on the width freedom |
| E-03 | 2.3 | exactly one saturation point in the device; none at all in mode 3 | [R], [D] on mode 3 |
| E-04 | 3.1 | ring state, initial state, length bounded elsewhere | [R], [O] on the index width |
| E-05 | 3.2 | advance-and-read: advance first, return the cell about to be overwritten; two elements discard the value | [R], [D] on the index being a pure function of tick count |
| E-06 | 3.3 | tap addressing, legal offset range, single reduction sufficient | [R], [D] on offsets used |
| E-07 | 3.4 | pre-step offset `i` ≡ post-step offset `i+1`, and the one case where they differ | [D] |
| E-08 | 3.5 | mute zeroes cells and leaves the index | [R] |
| E-09 | 4.1 | the scaled multiply; absence of the precise-mode carry term; never wraps; floor asymmetry | [R], [D] on the bound |
| E-10 | 4.2 | halve and quarter as arithmetic shifts; the quarter is a single two-place shift | [R] |
| E-11 | 4.3 | clip16; the single-terminal-clip output mix; 18-bit sum bound; reachability | [R], [D] on the bound |
| E-12 | 4.4 | the two identity stages contribute nothing and are not part of the device | [R] |
| E-13 | 5.1 | the allpass step, including the re-read of the reduced stored cell | [R] |
| E-14 | 5.2 | the comb step, the sign inversion, the two distinct reads, the reduced `f` — whose reduction is real but **unobservable**, errata 2026-08-30 | [R], [D] on 5.2.4–5.2.6 |
| E-15 | 5.3 | the entrance step, its four differences from the comb, the dead feedback field | [R] |
| E-16 | 5.4 | the tap-delay step, the post-advance feedback tap | [R], [D] on the tap never hitting the written cell |
| E-17 | 6 | the complete wrap-point inventory; **four** rows reachable in-device and three of those observable (errata 2026-08-30) | [D] |
