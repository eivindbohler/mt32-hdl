<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# L1 — Per-partial wave-generator datapath (LA32)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), files `LA32WaveGenerator.cpp`,
`LA32WaveGenerator.h`, `Tables.cpp` and the amplitude and cutoff lines of
`Partial.cpp`. "Munt" below means that code. Where the text cites captures or
sample analysis, it repeats a statement by Munt's authors in a Munt comment.
Nobody checked any statement here against physical hardware.
`BUNDLE-README.md` gives the full statement.

Normative. Every equation below is bit-exact. A program compared each
equation with the output of Munt's code. Claim tags `[W-nn]` name the check
that covers each statement; §16 is the ledger. Confidence tags
`[P]` / `[C]` / `[O]` are
defined in the bundle front matter and used here with exactly that meaning.

Notation follows the bundle notation section. Additionally:

- All arithmetic in this chunk is on **unsigned integers** unless a quantity
  is explicitly called signed. The two places where a signed value appears —
  the linear sample and the sample-blend difference — say so.
- **Nothing in this datapath saturates in the linear domain.** Saturation
  exists only in the log domain, at one value (§2.3), and it means *silence*,
  not *loudest*.
- `min(v, 65535)` written against a log magnitude is a **saturating commit**:
  the accumulator that feeds it is wider than 16 bits and any value at or
  above 65536 commits as 65535.

The names below (`PHA`, `SEGP`, `LSIN`, …) are local to the L1 documents.
The engine chunk owns partial pairing, mixing, ring modulation, panning,
stream routing and the host register map; where a value produced here is
consumed there, this document states the producer's contract and stops.

---

## 1. What one partial is

The chip synthesises 32 partials, time-multiplexed, at a sample-tick rate of
32 000 Hz. One partial is one wave generator plus two hardware ramp units
(`math-ramp.md`). Per sample-tick a partial consumes three live inputs

| input | width | source |
|---|---|---|
| `AW` — amplitude word | u27 | composed from the amplitude ramp, §12.1 |
| `PITCH` — pitch word | u16 | written directly by the control processor |
| `CWin` — cutoff word | u27 | composed from the cutoff-modifier ramp, §12.2 |

and produces one **partial sample** `PS` (§13), a signed linear value.

A partial is in one of two mutually exclusive modes, fixed at note start:

- **synth mode** — a square/pulse wave with an added decaying resonance sine,
  optionally multiplied by a synchronous cosine to make a sawtooth (§5–§9);
- **playback mode** — a stored waveform read out of the sample store with
  interpolation (§10).

Note-start configuration, all latched once and never re-derived while the
partial sounds:

| field | width | mode | meaning |
|---|---|---|---|
| `SAW` | 1 | synth | multiply by the synchronous cosine (§9) |
| `PW` | u8 | synth | pulse width, 0..255; 0..128 are all symmetric (§6.3) |
| `RES` | u5 | synth | resonance, 1..31 |
| `WBASE` | — | playback | start address in the sample store |
| `WLEN` | u19 | playback | length in samples |
| `LOOP` | 1 | playback | loop at the end instead of stopping |
| `INTERP` | 1 | playback | enable the second tap and the blend (§10.3) |

`RES` is consumed **only** at note start, to derive the two resonance
constants of §8.2;
the stored resonance value is not read again. `PW` and `SAW`, by contrast,
are read live on every sample-tick, so a mid-note change to either takes
effect on the next tick. `[W-19] [P]`

---

## 2. The log-domain number representation

The generator works almost entirely in a base-2 logarithmic domain, which is
why it needs no general multiplier: a product is an addition.

### 2.1 The log word

A **log word** is a pair `{M, S}`:

```
M   u16   log-magnitude: an ATTENUATION in log2 units, u4.12
          (4 integer bits, 12 fraction bits)
S    1    sign of the linear value it stands for: 0 = positive, 1 = negative
```

`M` is a *decrement*, never an increment: it counts octaves of attenuation
below full scale. The linear value a log word stands for is

```
value  =  (S ? -1 : +1) · 2^(13 - M/4096)
```

so `M = 0` is full scale (nominally 2^13) and larger `M` is quieter. The
sign is carried outside the magnitude; there is no signed log arithmetic.
`[W-01] [P]`

### 2.2 Silence

```
SIL = 65535
```

`M = 65535` is the silence code. It is not merely "very quiet": it is the
value every saturating commit produces, and it converts to linear **exactly
zero** (§2.4). Every place in this document that saturates lands here.
`[W-01] [P]`

Note the consequence, which is the single most counter-intuitive property of
the whole datapath: **the log domain runs the wrong way round.** Adding to a
log magnitude makes a partial quieter, and the amplitude input `AW` enters as
an addend (§7). An accumulator that overflows produces silence; an
accumulator that *underflows* past zero also produces silence, because it
wraps up past 65536 and saturates (§8.4).

### 2.3 The log-domain product

Two log words multiply by adding their magnitudes and XOR-ing their signs:

```
lprod({Ma,Sa}, {Mb,Sb}):
    m = Ma + Mb                      exact 17-bit sum
    return { m < 65536 ? m : 65535 , Sa XOR Sb }
```

`[W-03] [P]`

### 2.4 Log to linear

```
lin({M, S}):
    v = alog12(M & 4095) >> (M >> 12)        logical shift, 0..15 places
    return S ? -v : +v
```

`alog12` is §3.1. The magnitude of the result is bounded by

```
0  <=  |lin(w)|  <=  8189
```

with 8189 reached only at `M = 0`, and 0 reached for every `M >= 53248`
(the shift then exceeds the value's width) as well as for `M = SIL`. `[W-01] [P]`

---

## 3. The two constant tables

The chip carries exactly two constant tables on the wave-generator datapath,
plus one eight-entry constant used by the resonance path. All three are
specified here **as generation formulas**, so an implementer can produce them
without ever being handed table data, and pinned by hash so a produced table
can be checked before it is used.

### 3.1 `ALOG[512]` — the antilog table

Dimensions: **512 entries, 13-bit unsigned**, indexed 0..511.

```
ALOG[i]  =  floor( 8191.5 - 2^(13 - (i+1)/512) )                   i = 0..511
```

The formula gives values in the range 10 .. 4095. `ALOG[0] = 10` and
`ALOG[511] = 4095`. The table
stores the **residue** `8191.5 - 2^x`, not the antilog itself; the consumer
subtracts it from 8191. `[W-04] [P]`

The antilog primitive reads it with three-bit linear interpolation between
adjacent entries:

```
alog12(f):                                       f = 0..4095
    i  = f >> 3                                  table index, 0..511
    k  = (~f) & 7                = 7 - (f & 7)   interpolation weight
    e2 = 8191 - ALOG[i]
    e1 = (i == 0) ? 8191 : 8191 - ALOG[i - 1]
    return e2 + ( ((e1 - e2) · k) >> 3 )
```

`alog12(f)` approximates `2^(13 - f/4096)` and its exact range is
**4096 .. 8189**: `alog12(4095) = 4096`, `alog12(0) = 8189`. The multiply is
a 13-bit by 3-bit multiply; `(e1 - e2)` never exceeds 12. `[W-02] [P]`

The index-0 case is not a boundary guard, it is a **table entry that does not
exist**. The interpolation always needs the entry one below the index, so at
`i = 0` the value the chip supplies is the constant 8191 — the 13-bit
saturation of the true 2^13 = 8192 that would sit at a virtual index −1. An
implementation that instead reuses `ALOG[0]`, wraps to `ALOG[511]`, or skips
the interpolation for `i = 0` produces a different antilog for seven of the
eight fractions `f = 0..7`. `[W-02] [P]` (see `quirks.md` Q02)

### 3.2 `LSIN[512]` — the log-sine table

Dimensions: **512 entries, 13-bit unsigned**, indexed 0..511.

```
LSIN[0]  =  8191
LSIN[i]  =  floor( 0.5 - 1024 · log2( sin( pi·(i+0.5)/1024 ) ) )   i = 1..511
```

The table covers the first quarter period of a sine at half-sample offsets:
index `i` is the sine argument `pi·(i+0.5)/1024` radians. Entry 0 is a
**clamp, not the formula's value** — the formula diverges there — and it is
clamped to the 13-bit maximum 8191, one count above the largest value the
formula ever produces at `i >= 1` (`LSIN[1] = 7950`). The table is
monotonically non-increasing and reaches 0 at index 504, staying 0 for
indices 504..511. `[W-05] [P]`

The log-sine is read out with **no interpolation** anywhere in the datapath.
Wherever a falling quarter is wanted, the *index* is complemented rather than
the table being read backwards:

```
rising quarter    LSIN[  (p >> 9) & 511 ]
falling quarter   LSIN[ (~(p >> 9)) & 511 ]        = LSIN[511 - ((p>>9)&511)]
```

`[W-05] [P]`

### 3.3 `RDEC[8]` — the resonance decay slopes

Dimensions: **8 entries, 8-bit unsigned**.

```
RDEC = { 31, 16, 12, 8, 5, 3, 2, 1 }
```

No closed form. These are eight literal constants in Munt's `Tables.cpp`. The
comment above them there says only "found from sample analysis". Note that
every entry except the first has at most two set bits, which is what lets the
decay multiply (§8.2) be built from shifted additions. `[C]` on the entries
being exactly these values, `[P]` on the datapath consuming them as written.
`[W-06]`

### 3.4 Pinning the generated tables

Canonical dump format, defined here so an implementer can check a generated
table before wiring it in: one line per entry, ascending index order, the
entry's value in **lowercase hexadecimal zero-padded to the table's nibble
width** (4 for `ALOG` and `LSIN`, 2 for `RDEC`), each line LF-terminated, no
header and no trailing blank line.

| table | entries | nibbles | dump bytes | SHA-256 of the dump |
|---|---|---|---|---|
| `ALOG` | 512 | 4 | 2560 | `bcee56a1cd575bfda3c5e92795f9a0df520373b1eed5b2194835c032b902d4b1` |
| `LSIN` | 512 | 4 | 2560 | `aa2636f8da1f1efce54286ecf60064e9c5f8134bf4cd08f7025e3c0bf6ea7a28` |
| `RDEC` | 8 | 2 | 24 | `7b35bdb5d428195e790a3039c80f222c3cc931a93a6039701180a0a4fb8713cb` |

The two formulas are **insensitive to the arithmetic width they are evaluated
in**: evaluating them entirely in IEEE-754 binary32 and entirely in binary64
gives byte-identical dumps. The truncation in `floor()` is therefore the only
rounding decision that matters, and it is a truncation toward zero of a value
that is positive at every index. `[W-04] [W-05] [P]`

Storage, for scale: `ALOG` and `LSIN` are 512 × 13 bits each. Rounded to
16-bit words that is 2 KiB total for both.

---

## 4. Constants and the per-tick order of operations

```
QL    = 2^18  =    262144        one quarter-sine segment, in position units
CMID  = 128 · 2^18 =  33554432   cutoff midpoint
CDEC  = 144 · 2^18 =  37748736   resonance sinusoidal-decay threshold
CMAX  = 240 · 2^18 =  62914560   cutoff ceiling
SIL   = 65535
```

A synth-mode sample-tick executes in exactly this order:

1. latch `AW` and `PITCH`;
2. clamp and latch the cutoff: `CW = min(CWin, CMAX)`  `[W-08]`;
3. produce the square log word `LSQ` from the **current** `SEG`, `SEGP`
   (§7);
4. produce the resonance log word `LRE` from the **current** `RQ`, `RESP`,
   `SEG`, `SEGP` (§8);
5. if `SAW`: form the cosine log word from the **current** `PHA` and
   log-multiply it into both `LSQ` and `LRE` (§9);
6. advance: `PHA = (PHA + DPH(PITCH)) mod 2^20`, then recompute the whole
   geometry and the segment walk from the cutoff latched in step 2 (§5, §6).

**The geometry a tick uses was computed at the end of the previous tick.** A
change to the cutoff therefore reaches the audible waveform one sample-tick
after it reaches the pitch/position machinery, and the very first tick after
a note start uses the reset geometry (`PHA = SEGP = RESP = 0`, `SEG = 0`,
`RQ = 0`) regardless of what cutoff is presented. `[W-26] [P]`

For a partial in playback mode, steps 2..6 are replaced wholesale by §10;
the cutoff input is not consumed at all.

---

## 5. Phase accumulator and phase increment

```
DPH  =  ( ( alog12( (~PITCH) & 4095 ) << (PITCH >> 12) ) >> 8 )  AND  ~1
PHA  =  ( PHA + DPH )  mod  2^20
```

`PITCH` is u16 and is used as a **4.12 log-frequency**: `DPH` approximates
`2^(PITCH/4096 + 4)`. Its exact range is 16 (at `PITCH = 0`) to 1 048 192
(at `PITCH = 0xFFFF`), always **even** because of the low-bit clear.
`[W-07] [P]`

Two consequences an implementer should not "clean up":

- Because `PHA` starts at 0 and every increment is even, **bit 0 of the phase
  accumulator is dead for the entire life of a synth note.** It exists in the
  20-bit width and never carries information.
- The maximum increment 1 048 192 is just under the 2^20 = 1 048 576 modulus,
  so exactly one modular reduction per tick is always sufficient, and the
  wave period can never be shorter than one sample-tick.

`PHA` is u20 in synth mode. The complete wave period is `PHA = 0 .. 2^20 - 1`
whatever the cutoff. `[W-07] [P]`

---

## 6. Wave geometry

The square wave is built by phase distortion: four quarter-sine segments with
two flat plateaus inserted between them. The geometry is recomputed **from
scratch every sample-tick** — nothing is cached across ticks.

### 6.1 Cutoff excess

```
CX  =  ( CW > CMID ) ? ( (CW - CMID) >> 10 ) : 0
```

`CX` is a u15 log-frequency in the same 12-bit-fraction units as `PITCH`,
range 0..28672 (i.e. exponent 0..7). `[W-08] [P]`

### 6.2 Resonance length factor

```
RLF  =  alog12( (~CX) & 4095 )  <<  (CX >> 12)
```

`RLF` approximates `2^(12 + CX/4096)`, range 4096 .. 524 288. It is the
period of the resonance sine, and it also **sets the total length of the
square wave in position units**: see §6.4. `[W-09] [P]`

### 6.3 Pulse width and the high plateau

```
WX   =  ( PW > 128 ) ? ( (PW - 128) << 6 ) : 0                    0 .. 8128

HPL  =  ( WX < CX )
        ? ( ( alog12( (~(CX - WX)) & 4095 ) << (7 + ((CX - WX) >> 12)) ) - 2·QL )
        : 0
```

`HPL` approximates `2^(19 + (CX - WX)/4096) - 2^19`. Three properties are
load-bearing:

- The comparison is **strict**: `WX == CX` gives `HPL = 0`, not a one-unit
  plateau. `[W-10] [P]`
- The subtraction of `2·QL` can never underflow, because `alog12` is bounded
  below by 4096 and the shift is at least 7, so the shifted term is at least
  `2^19 = 2·QL` exactly. At `CX - WX = 0` the two cancel exactly and
  `HPL = 0`. `[W-10] [P]`
- **Pulse-width codes 0..128 are indistinguishable.** They all give
  `WX = 0`. Only 129..255 asymmetrise the wave, and the asymmetry grows with
  the code. `[W-10] [P]`

### 6.4 The low plateau, and the total period

```
LPL  =  (RLF << 8)  -  4·QL  -  HPL
TOT  =  4·QL + HPL + LPL  =  RLF << 8
```

So the whole square wave occupies exactly `RLF << 8` position units, split as
quarter-sine, high plateau, quarter-sine, quarter-sine, low plateau,
quarter-sine. `LPL` cannot underflow for any legal `PW`, `CX`. `[W-11] [P]`

Two operating points worth naming:

- **`CX = 0` (cutoff at or below the midpoint): `RLF = 4096`, `HPL = LPL = 0`,
  `TOT = 4·QL` — both plateaus vanish and the "square" is a pure sine.**
  This is the whole low-cutoff behaviour of the part, and it happens for every
  `CW <= CMID`, i.e. for the entire lower half of the cutoff range.
  `[W-11] [P]`
- `PW = 255` with `CX <= 8128` gives `HPL = 0` again but a large `LPL`: the
  wave is a single narrow positive excursion in a long negative plateau.
  `[W-10] [P]`

### 6.5 The segment walk

```
P     = (PHA >> 8) · (RLF >> 4)                     u12 · u16 -> u28
SEGP  = RESP = P

if SEGP <  QL  :                        SEG = 0 ; goto done
SEGP -= QL
if SEGP <  HPL :                        SEG = 1 ; goto done
SEGP -= HPL
if SEGP <  QL  :                        SEG = 2 ; goto done
SEGP -= QL
RESP  = SEGP                            <-- re-based here and ONLY here
if SEGP <  QL  :                        SEG = 3 ; goto done
SEGP -= QL
if SEGP <  LPL :                        SEG = 4 ; goto done
SEGP -= LPL
                                        SEG = 5
done:
RQ    = ( (RESP >> 18) + (SEG > 2 ? 2 : 0) )  AND  3
```

The six segments are

| `SEG` | segment | square sign | `SEGP` runs over |
|---|---|---|---|
| 0 | rising quarter-sine, positive half | + | 0 .. QL−1 |
| 1 | high plateau | + | 0 .. HPL−1 |
| 2 | falling quarter-sine, positive half | + | 0 .. QL−1 |
| 3 | falling quarter-sine, negative half | − | 0 .. QL−1 |
| 4 | low plateau | − | 0 .. LPL−1 |
| 5 | rising quarter-sine, negative half | − | 0 .. QL−1 |

`[W-12] [P]`

The product is formed from the **top 12 bits of the phase** and the **top 16
bits of `RLF`** — both operands are truncated before multiplying, and neither
truncation is recovered afterwards. Building `P` as `(PHA · RLF) >> 12`
instead gives different low bits and therefore a different log-sine index
near every segment boundary. Munt's code multiplies these truncated operands.
The comment above the multiply in `LA32WaveGenerator.cpp` (`computePositions`)
says only "Assuming 12-bit multiplication used here". The operand widths are
`[C]` and the resulting values are `[P]`. `[W-12]`

`RESP` is the position within the **current half period**, not within the
current segment: it keeps the un-decremented product across segments 0, 1 and
2, and is re-based exactly once, at the top of the negative half. It can
therefore be far larger than `QL` — its ceiling is `2·QL + max(HPL, LPL)`,
which at maximum cutoff is about 1.2 · 10^8. `[W-12] [P]`

`RQ` is the resonance quadrant. Because `RESP` counts in units where one
resonance quarter period is exactly `QL`, `RESP >> 18` is the number of
resonance quarters elapsed in this half period, and adding 2 in the negative
half continues the resonance sine's own phase across the half-period
boundary. `[W-13] [P]`

Because `PHA <= 2^20 - 1`, `P` is strictly less than `TOT` at every phase, so
the ladder always terminates inside segment 5 with `SEGP < QL`. No segment
position can ever alias into a wrong log-sine index. `[W-12] [P]`

---

## 7. The square log word

```
a  =  ( SEG == 0 or SEG == 3 )  ?  LSIN[  (SEGP >> 9) & 511  ]
   :  ( SEG == 2 or SEG == 5 )  ?  LSIN[ (~(SEGP >> 9)) & 511 ]
   :                               0                              (plateaus)

v  =  (a << 2)  +  (AW >> 10)
if CW < CMID :  v += (CMID - CW) >> 9

LSQ.M = min(v, 65535)
LSQ.S = (SEG < 3) ? 0 : 1
```

`[W-14] [P]`

Points that matter:

- **The log-sine is scaled by 4 on the way out of the table.** `LSIN` holds
  13-bit values in units of 1/1024 of an octave; the log word wants 1/4096,
  hence `<< 2`. This scaling appears at *every* log-sine read in this
  document, and once more at `<< 3` in one resonance window (§8.3).
- The plateaus contribute log-sine 0, i.e. **full scale** — the flat top of
  the pulse is at the wave's maximum amplitude, attenuated only by `AW`.
- `AW >> 10` is the amplitude. It enters as an additive attenuation, so a
  larger `AW` is *quieter*; see §12.1 for the composition that makes the
  amplitude ramp read the natural way round.
- **Below the cutoff midpoint the square is progressively attenuated** by
  `(CMID - CW) >> 9`, up to 65 536 at `CW = 0` — which on its own saturates
  the word to silence. This is how the part closes down toward zero cutoff.
  `[W-14] [P]`
- The commit saturates at 65535; the sum before it needs 17 bits.

---

## 8. The resonance log word

A decaying sine at the cutoff frequency is added — in the linear domain
(§13) — to the square. It is generated as its own log word.

### 8.1 Base term

```
b  =  ( RQ == 1 or RQ == 3 )  ?  LSIN[ (~(RESP >> 9)) & 511 ]
   :                             LSIN[  (RESP >> 9) & 511  ]

v  =  (b << 2)  +  (AW >> 10)
```

`[W-15] [P]`

### 8.2 Resonance amplitude and decay

```
RAO  =  (32 - RES) << 10                     note-start constant, 1024..31744
RDS  =  RDEC[RES >> 2] << 2                  note-start constant, 4..124

d    =  (SEG < 3) ? RDS : RDS + 1            asymmetric: +1 on the negative half
v   +=  RAO  +  ( ( (RESP >> 4) · d ) >> 8 )
```

`RAO` is a flat attenuation that **shrinks as resonance rises**: at `RES = 1`
the resonance sine sits 31 744/4096 ≈ 7.75 octaves below the square; at
`RES = 31` it is only 0.25 octaves down, i.e. comparable to the square
itself. `[W-15] [P]`

The decay term grows linearly with the position inside the half period, so
the resonance sine **decays over each half period and restarts at the start
of the next one**. The multiply is 24-bit by 8-bit; the `>> 4` before it and
the `>> 8` after it are both truncations and are not interchangeable with a
single `>> 12`.

The `+1` on the negative half makes the negative half of the resonance decay
faster than the positive half. Munt's authors derived it from sample analysis.
Their comment in `LA32WaveGenerator.cpp` (`generateNextResonanceWaveLogSample`)
reads "From the digital captures, the decaying speed of the resonance sine is
found a bit different for the positive and the negative segments".
`[W-15] [P]`

Munt's code uses the *half-period position* as the decay ramp, and Munt's
authors are unsure of it. Their comment on that line of
`LA32WaveGenerator.cpp` reads "Unsure about resonanceSinePosition here. It's
possible that dedicated counter & decrement are used. Although, cutoff is
finely ramped, so maybe not." `[C]` `[W-15]`

### 8.3 The segment windows

To keep the resonance sine from stepping discontinuously where the square's
own quarter-sines are, a window is applied on the quarter-sine segments only:

```
if SEG == 0 or SEG == 3 :  v += LSIN[  (SEGP >> 9) & 511  ] << 2
if SEG == 2 or SEG == 5 :  v += LSIN[ (~(SEGP >> 9)) & 511 ] << 3
if SEG == 1 or SEG == 4 :  (no window)
```

Note the **different shift on the two windows**: the rising windows are a
synchronous sine (`<< 2`), the falling windows a synchronous *squared* sine
(`<< 3`, i.e. twice the attenuation, i.e. the square of the linear value).
`[W-16] [P]`

### 8.4 Cutoff-dependent resonance attenuation, and the trim

```
if      CW <  CMID :  v += 31743 + ((CMID - CW) >> 9)
else if CW <  CDEC :  v += LSIN[ (CW - CMID) >> 13 ] << 2

v = (v - 4096)  mod  2^32                        <-- see below
LRE.M = (v < 65536) ? v : 65535
LRE.S = (RQ < 2) ? 0 : 1
```

Below the midpoint the resonance is killed exponentially — the constant 31743
alone is nearly half of the silence code. Munt's comment on this branch in
`LA32WaveGenerator.cpp` reads "For the cutoff values below the cutoff middle
point, it seems the amp of the resonance wave is exponentially decayed".
Between the midpoint and `CDEC` it
is attenuated *sinusoidally*, the index `(CW - CMID) >> 13` covering exactly
0..511 over that 16-unit cutoff window. Above `CDEC` there is no
cutoff-dependent attenuation at all. `[W-17] [P]`

**The final `- 4096` is a modular subtraction on the wide accumulator, and it
is not guarded.** When the accumulated attenuation is below 4096 — which
happens at high resonance and high amplitude, exactly at the loudest point of
the resonance sine — the subtraction borrows, the result lands far above
65536, and the saturating commit turns it into **silence**. The resonance
sine does not clip at its peak: it *notches out*. `[W-18] [P]`

A run of Munt's code shows that this is not a corner case. At `RES = 31`, full
amplitude, cutoff `200·2^18` and a mid-range pitch, 185 of 600 consecutive
sample-ticks come out of the resonance path as silence. The transition is
abrupt — tick 27 reads `LRE.M = 195`, tick 28 reads 65535
(`quirks.md` Q11 quotes the trace).

That Munt's code wraps here rather than clamping at zero is `[P]`. That the
silicon does the same is `[O]`. Munt's comment on the subtraction in
`LA32WaveGenerator.cpp` reads "After all the amp decrements are added, it
should be safe now to adjust the amp of the resonance wave to what we see on
captures". The comment does not discuss the borrow. An implementation that
clamps to zero instead is audibly different at high resonance and would
diverge from every vector in the corpus.

---

## 9. Sawtooth

With `SAW` set, the whole generator output is multiplied by a cosine at the
fundamental — which in the log domain is one addition applied to **both**
components.

```
Z  =  PHA + QL                                    u21, no wrap

c  =  ( Z AND QL ) ? LSIN[ (~(Z >> 9)) & 511 ]
                   : LSIN[  (Z >> 9) & 511  ]

LCOS = { c << 2 , (Z AND 2^19) ? 1 : 0 }

LSQ = lprod(LSQ, LCOS)
LRE = lprod(LRE, LCOS)
```

`[W-20] [P]`

- The cosine is taken from the **raw phase accumulator**, not from the segment
  position, so it stays locked to the fundamental however the cutoff distorts
  the square's geometry.
- The `+ QL` quarter-turn is what makes it a cosine; it is added **without
  wrapping**, so `Z` is a 21-bit quantity and its bit 19 — the sign — behaves
  correctly across the `PHA` wrap without any extra masking.
- Both log words are multiplied, so the resonance sine is swept by the same
  cosine as the square. Each `lprod` saturates independently at 65535.

---

## 10. Playback mode

A playback partial reads a stored waveform whose samples are themselves in a
log format. Neither the cutoff input nor any part of §5..§9 is used.

### 10.1 Stored sample format

Each stored sample is a 16-bit word: bit 15 is the sign, bits 14..0 are a log
magnitude.

```
w2log(w):
    v = ( (32787 - (w AND 32767)) << 1 )  +  (AW >> 10)
    return { v < 65536 ? v : 65535 ,  (w AND 0x8000) ? 1 : 0 }
```

`[W-21] [P]`

The offset is **32787**, nineteen counts above 32768, and the result is scaled
by 2 — so the stored magnitude is in units of 1/2048 of an octave and the
loudest representable stored sample (`0x7FFF`) converts to a log magnitude of
40 before the amplitude term. A stored magnitude of 0 gives 65 574, which
saturates: **stored value `0x0000` and `0x8000` are both exactly silent.**
`[W-21] [P]`

### 10.2 Position and addressing

```
PHA  is u27 in playback mode:  the sample index in the top 19 bits,
                               an 8-bit fraction in the bottom 8.

IX  =  PHA >> 8
BF  =  (PHA AND 255) >> 1                   the blend factor, 7 bits
```

The blend factor is **one bit coarser than the position fraction**. Two
consecutive positions share a blend factor. Munt's authors chose this width to
reproduce a staircase in their captures. Their comment in
`LA32WaveGenerator.cpp` (`generateNextPCMWaveLogSamples`) reads "This should
emulate the ladder we see in the PCM captures for pitches 01, 02, 07, etc. The
most probable cause is the factor in the interpolation formula is one bit less
accurate than the sample position counter". The 8-bit position fraction is an
assumption by Munt's authors, which §10.4 quotes. Do not "fix" the blend
factor to 8 bits. `[W-22] [P]`

### 10.3 The two taps

```
LP0 = w2log( STORE[IX] )

if INTERP:
    IX2 = IX + 1
    if      IX2 <  WLEN :  LP1 = w2log( STORE[IX2] )
    else if LOOP        :  LP1 = w2log( STORE[IX2 - WLEN] )
    else                :  LP1 = {SIL, 0}
else:
    LP1 = {SIL, 0}
```

`[W-22] [P]`

- The **first tap is never bounds-checked**; only the second is. §10.4
  explains why that is reachable.
- With `INTERP` clear the second tap is silence rather than a copy of the
  first, and the blend in §13 then scales the partial's output down by
  `(128 - BF)/128` as the position advances between samples. Which partial of
  a pair has `INTERP` clear is the engine chunk's subject; the effect of the
  bit is specified here. `[W-22] [P]`

### 10.4 Advance, looping and end of sample

```
STEP =  ( alog12( (~PITCH) & 4095 ) << (PITCH >> 12) )  >>  9
PHA  =  PHA + STEP
if PHA >= (WLEN << 8):
    if LOOP :  PHA -= WLEN << 8              exactly one subtraction
    else    :  the partial goes inactive
```

`STEP` approximates `2^(PITCH/4096 + 3)`. It is **exactly the synth-mode
increment shifted right one place** — `STEP = DPH >> 1` holds for all 65 536
pitch words — because the playback position carries an 8-bit fraction where
the synth phase effectively carries 9. The 8-bit fraction is an assumption by
Munt's authors. Their comment above the shift in `LA32WaveGenerator.cpp`
reads "Seeing the actual lengths of the PCM wave for pitches 00..12, the
pcmPosition counter can be assumed to have 8-bit fractions". Range
8 .. 524 096, and unlike the synth increment it is **not** forced even.
`[W-23] [P]`

The loop wrap subtracts the loop length **once**, not repeatedly. If
`STEP > WLEN << 8` — a short loop played at high pitch — one subtraction is
not enough, the position stays past the end, and it grows without bound from
that tick on, reading further and further past the stored waveform on both
taps. The position is not otherwise masked. `[W-23] [P]` (`quirks.md` Q17)

A one-shot partial that reaches the end goes inactive on that same tick, and
because the output contract (§13) is gated on the active flag, **the sample
that tick computed is discarded**: the partial's last emitted sample is the
one before it. The tap values are latched and remain latched — they simply
stop being presented. Every tick afterwards emits nothing and the position is
frozen. `[W-23] [P]` (`quirks.md` Q33)

---

## 11. Note start and reset state

`initialise for synth mode` sets

```
PHA = 0 ,  SEGP = 0 ,  RESP = 0 ,  SEG = 0 ,  RQ = 0
RAO = (32 - RES) << 10 ,  RDS = RDEC[RES >> 2] << 2
active = 1
```

`initialise for playback mode` sets `PHA = 0` and `active = 1` and leaves the
synth-mode geometry alone.

Neither initialisation clears `LSQ`/`LRE`/`LP0`/`LP1`. The output log words
are whatever the previous note left in them until the first sample-tick
overwrites them, so **a partial's output is defined only from its first
sample-tick onward**, not from the instant it is armed. `[W-19] [P]`
(`quirks.md` Q20)

---

## 12. How amplitude and cutoff enter

Both hardware ramps produce a u26 accumulator `RC` in the range
`0 .. 255·2^18` (`math-ramp.md`). They enter the wave generator through two
fixed compositions.

### 12.1 Amplitude

```
AW  =  0x4002000  -  RC(amplitude)              = 67117056 - RC
```

The constant is `2^26 + 2^13 = 67 117 056`. The subtraction **inverts the
sense**: the amplitude ramp counts up toward loud while the log domain counts
up toward quiet.

| `RC / 2^18` | `AW` | `AW >> 10` | effect |
|---|---|---|---|
| 0 | `0x4002000` | 65 544 | above the silence code — **fully silent** |
| 128 | `0x2002000` | 32 776 | 8 octaves down |
| 254 | `0x0082000` | 520 | |
| 255 | `0x0042000` | 264 | loudest |

`AW >> 10` is therefore never smaller than 264: **the part cannot reach its
own full scale.** Its loudest attainable magnitude is
`alog12(264) = 7832`, not 8189. And at ramp value 0 the amplitude term alone
exceeds the silence code, so a partial at the bottom of its amplitude ramp is
digitally silent rather than merely quiet, whatever else is in the sum.
`[W-24] [P]`

The extra `2^13` in the constant is what puts the top of the range at 264
rather than 0; without it the loudest setting would be 256. Munt's code holds
the constant as the literal `67117056` in `Partial.cpp` (`getAmpValue`). The
comment above it does not explain the `2^13` term. The comment marks the
composition "SEMI-CONFIRMED: From sample analysis" and ends "TODO: The tests
above were performed using the float model, to be refined". §15 quotes the
tests.

### 12.2 Cutoff

```
CW_in  =  ( CBASE << 18 )  +  RC(cutoff-modifier)      synth partials
CW_in  =  0                                            playback partials
CW     =  min( CW_in , CMAX )
```

`CBASE` is an 8-bit per-note base cutoff. The datapath accepts the whole
8-bit range. A comment in Munt's `LA32WaveGenerator.h` describes the cutoff
value as "Composed of the base cutoff in range [78..178] left-shifted by 18
bits and the TVF modifier". The range 78..178 is `[C]` context, not a
constraint the chip enforces. The sum can reach `510·2^18` and is clamped to
`CMAX = 240·2^18`. `[W-24] [P]`

Munt's authors derived the ceiling of 240 from sample analysis. Their comment
in `LA32WaveGenerator.cpp` (`generateNextSample`) reads "The 240 cutoffVal
limit was determined via sample analysis (internal Munt capture IDs: glop3,
glop4). More research is needed to be sure that this is correct, however."
The exact value 240 is `[C]`. That Munt's code clamps at that value is `[P]`.
Everything above 240 behaves identically to 240. `[W-08]`

Playback partials present cutoff 0 and never consume it; §10 has no cutoff
term anywhere.

---

## 13. The per-partial output contract

This is the boundary between L1 and the engine chunk. Once per sample-tick a
partial presents exactly one value:

```
PS  ( partial sample, s16, two's complement )
```

```
if the partial is inactive:
    PS = 0                                       -- and both log words read {SIL, 0}
else:
    A = lin( first )                             s16
    B = lin( second )                            s16
    synth mode    :  PS = A + B
    playback mode :  PS = A + ( ( (B - A) · BF ) >>> 7 )
```

where `(first, second)` is `(LSQ, LRE)` in synth mode and `(LP0, LP1)` in
playback mode. **The active flag gates the output, not the computation**: an
inactive partial's log words read as `{SIL, 0}` whatever is latched in them,
and the gate takes effect on the same tick the flag clears (§10.4).
`[W-25] [P]`

Widths and limits, all of which the engine chunk relies on:

- `|A|, |B| <= 8189` (§2.4), so the synth-mode sum is bounded by **±16 378**
  and cannot overflow the 16-bit signed result. A run of Munt's code over a
  wide sweep of resonance, cutoff and pitch gave the extremes
  **−15 846 .. +15 981**.
  `[W-25] [P]`
- The playback blend is bounded by ±8189 for any `BF`, since it interpolates
  between two values of that magnitude.
- **There is no saturation and no rounding at this boundary.** The blend's
  `>>> 7` is an arithmetic shift with floor rounding on a signed product; a
  round-to-nearest here changes the low bit of a large fraction of playback
  samples.
- The synth-mode sum is a plain add of two linear values: the square and the
  resonance are combined **in the linear domain, not the log domain**. They
  are separate log words precisely because they cannot be added logarithmically.
  `[W-25] [P]`

Everything downstream of `PS` — how two partials of a pair are mixed or ring
modulated, the 13-bit wrap that ring modulation and panning share, panning,
the accumulators and the three output stream pairs — belongs to the engine
chunk. Note for that chunk: `PS` **exceeds 13 bits in magnitude** at high
resonance, which is the precondition for the distortion behaviour the pair
stage exhibits.

---

## 14. Worked micro-vectors

All traces below are single-partial, driven one sample-tick at a time, and
reproduce exactly. `LSQ`/`LRE` are shown as `magnitude` followed by the sign.

### 14.1 Square, `PW = 128`, `RES = 1`, `SAW = 0`, `CW = 200·2^18`, `PITCH = 0xC000`, amplitude ramp at 255

`DPH = 65 536`, so sixteen ticks make one period. The geometry columns are the
values **entering** that tick (i.e. computed at the end of the previous one).

```
  n | SEG   SEGP(in)  RQ   RESP(in) |   LSQ      LRE    |    PS
  1 |  0          0    0          0 | 33028 +  65535 +  |     30
  2 |  1    1220864    1    1483008 |   264 +  65535 +  |   7832
  3 |  1    2703872    3    2966016 |   264 +  65535 -  |   7832
  4 |  1    4186880    0    4449024 |   264 +  65535 +  |   7832
  5 |  1    5669888    2    5932032 |   264 +  65535 -  |   7832
  6 |  1    7152896    0    7415040 |   264 +  65535 +  |   7832
  7 |  1    8635904    1    8898048 |   264 +  65535 +  |   7832
  8 |  1   10118912    3   10381056 |   264 +  65535 -  |   7832
  9 |  3          0    2          0 | 33028 -  65535 -  |    -30
 10 |  4    1220864    3    1483008 |   264 -  65535 -  |  -7832
 ...
 17 |  0          0    0          0 | 33028 +  65535 +  |     30
```

Everything visible here is in the document: the plateau samples at
`LSQ = 264` are the amplitude term alone (log-sine 0 = full scale); the
quarter-sine sample at `SEGP = 0` is `LSIN[0] << 2 + 264 = 33 028`, i.e. very
nearly silent because the sine is at its zero crossing; and the resonance is
saturated to silence throughout because `RES = 1` puts `RAO = 31 744` into
every sum. `[W-14] [W-15] [P]`

### 14.2 The same configuration with `SAW = 1`

```
  n | PHA(in) |   LSQ      LRE    |    PS
  1 |       0 | 33028 +  65535 +  |     30
  2 |   65536 |   736 +  65535 +  |   7231
  3 |  131072 |  2320 +  65535 -  |   5531
  4 |  196608 |  5964 +  65535 +  |   2985
  5 |  262144 | 33028 -  65535 +  |    -30
  6 |  327680 |  5920 -  65535 -  |  -3007
  7 |  393216 |  2304 -  65535 -  |  -5546
  8 |  458752 |   728 -  65535 +  |  -7240
  9 |  524288 | 33028 +  65535 +  |     30
```

The plateau's flat 7832 has become a cosine-shaped ramp, and the sign now
flips at the quarter-turn rather than the half-turn — the sawtooth's
characteristic asymmetry. Tick 1 shows the `+ QL` quarter-turn landing exactly
on `LSIN[511] = 0`, leaving `LSQ` unchanged. `[W-20] [P]`

### 14.3 The resonance notch, `RES = 31`, amplitude 255, `CW = 200·2^18`, `PITCH = 0x4000`

```
  n | RESP(in) |  LSQ  |  LRE
 24 |   133239 |  2232 |   1258
 25 |   139032 |  2044 |    887
 26 |   144825 |  1868 |    541
 27 |   150618 |  1692 |    195
 28 |   156411 |  1540 |  65535     <-- the pre-trim accumulator fell below 4096
 29 |   162204 |  1396 |  65535
 30 |   167997 |  1256 |  65535
```

`[W-18] [P]`

### 14.4 Playback, `WLEN = 16`, looped, interpolated, `PITCH = 0x3000`, amplitude 255

Stored waveform (a full sine, sign-magnitude):

```
0000 30FB 5A81 7640 7FFF 7640 5A81 30FB 8000 B0FB DA81 F640 FFFF F640 DA81 B0FB
```

`STEP = 64`, so four ticks per stored sample:

```
  n | PHA(in)  IX  BF |   LP0      LP1    |   PS
  1 |      0    0   0 | 65535 +  40760 +  |     0
  2 |     64    0  32 | 65535 +  40760 +  |     2
  3 |    128    0  64 | 65535 +  40760 +  |     4
  4 |    192    0  96 | 65535 +  40760 +  |     6
  5 |    256    1   0 | 40760 +  19500 +  |     8
  6 |    320    1  32 | 40760 +  19500 +  |    81
  7 |    384    1  64 | 40760 +  19500 +  |   155
  8 |    448    1  96 | 40760 +  19500 +  |   228
  9 |    512    2   0 | 19500 +   5294 +  |   302
 10 |    576    2  32 | 19500 +   5294 +  |  1062
```

Stored sample 0 (`0x0000`) converts to silence, so the first four output
values are the blend climbing away from zero; the blend factor takes the
values 0, 32, 64, 96 rather than 0, 32, 64, 96, 128 — there is no 128,
because `BF` is 7 bits. `[W-21] [W-22] [P]`

---

## 15. What is not settled

Everything in this section is called out because an implementer who assumes
it is settled will make a decision that no observation supports.

**[O] The resonance trim's borrow (§8.4).** The datapath subtracts 4096 from
an unsigned accumulator with no guard. Munt's code wraps and therefore emits
silence at the resonance peak. Munt's comment on the subtraction does not
discuss the borrow. Nothing here determines whether the silicon wraps, clamps
at zero, or saturates the subtractor. Implement the wrap. The vectors were
generated with it, and clamping is audibly different.

**[O] The completion-interrupt delay** — see `math-ramp.md` §7. The seven
sample-ticks are Munt's `INTERRUPT_TIME`. Munt's comment in `LA32Ramp.cpp`
marks the value FIXME and SEMI-CONFIRMED.

**[C] The segment-position multiplier's operand widths (§6.5).** Munt's code
multiplies 12 bits by 16 bits. Its comment in `LA32WaveGenerator.cpp`
(`computePositions`) says only "Assuming 12-bit multiplication used here". A
wider multiplier gives different low bits, as §6.5 describes.

**[C] The resonance decay ramp's source (§8.2).** Munt's code uses the
half-period position. Munt's comment says "Unsure about resonanceSinePosition
here" and names a dedicated counter and decrement as the other possibility.

**[C] The cutoff ceiling of 240 (§12.2).** Munt's comment in
`LA32WaveGenerator.cpp` (`generateNextSample`) says the limit "was determined
via sample analysis". It adds "More research is needed to be sure that this is
correct, however."

**[C] The resonance decay slopes (§3.3).** Munt's comment above the table in
`Tables.cpp` says only "found from sample analysis". It gives no detail about
any entry.

**[C] The amplitude composition constant (§12.1).** Munt's comment in
`Partial.cpp` (`getAmpValue`) marks the constant "SEMI-CONFIRMED: From sample
analysis" and describes two tests by Munt's authors. The first played a single
partial with PCM wave 77 and gave "results within +/- 2 at the output" when
sustaining at levels 156 to 255. The second played a square wave partial at
TVA envelope levels 155 to 255 and gave "deltas between -1 and 0 compared to
the real output". The comment says that partial "only produces positive amps,
so negative still needs to be explored, as well as lower levels". It adds
"Also still partially unconfirmed is the behaviour when ramping between
levels, as well as the timing." It ends "TODO: The tests above were performed
using the float model, to be refined".

**[C] The blend factor's 7-bit width (§10.2).** Munt's authors chose it to
"emulate the ladder we see in the PCM captures for pitches 01, 02, 07, etc."
Their comment in `LA32WaveGenerator.cpp` (`generateNextPCMWaveLogSamples`)
calls a factor "one bit less accurate than the sample position counter" the
"most probable cause".

**Not covered here at all:** partial pairing and ring modulation, the shared
13-bit wrap of the ring modulator and the panner, panning and its
quantisation, the mix accumulators, the reverb send, the three output stream
pairs, the host-side register map and write timing, and the slot schedule.
All of that is the engine chunk's subject.

---

## 16. Claim ledger

| tag | claim | confidence |
|---|---|---|
| W-01 | log word format, silence code, log-to-linear conversion and its ±8189 bound | [P] |
| W-02 | `alog12` including the three-bit interpolation and the index-0 constant 8191 | [P] |
| W-03 | log-domain product: 16-bit saturating add, XOR of signs | [P] |
| W-04 | `ALOG` closed form, dimensions, and dump hash | [P] |
| W-05 | `LSIN` closed form, the index-0 clamp, dump hash, and index complementation for falling quarters | [P] |
| W-06 | `RDEC` contents and dump hash | [C] on the values, [P] on their use |
| W-07 | phase increment formula, even-forcing, 2^20 modulus | [P] |
| W-08 | cutoff clamp at `CMAX` and the cutoff excess | [P] clamp behaviour, [C] the value 240 |
| W-09 | resonance length factor | [P] |
| W-10 | width offset, high plateau, strict inequality, no underflow, codes 0..128 equivalent | [P] |
| W-11 | low plateau, total period `RLF << 8`, the pure-sine degenerate case | [P] |
| W-12 | segment product and the six-way ladder, `RESP` re-basing, termination | [P] values, [C] operand widths |
| W-13 | resonance quadrant derivation | [P] |
| W-14 | square log word: index selection, `<< 2`, amplitude term, below-midpoint boost, saturation, sign | [P] |
| W-15 | resonance log word: base term, `RAO`, decay term, negative-half `+1` | [P], [C] on the decay ramp's source |
| W-16 | the two segment windows and their different shifts | [P] |
| W-17 | cutoff-dependent resonance attenuation, both regions | [P] |
| W-18 | the `- 4096` trim and its wrap to silence | [P] against Munt's code, [O] on the silicon |
| W-19 | note-start derivation of `RAO`/`RDS`; `RES` dead afterwards while `PW`/`SAW` are live | [P] |
| W-20 | sawtooth cosine word and its application to both components | [P] |
| W-21 | stored-sample to log conversion, offset 32787, `0x0000`/`0x8000` silent | [P] |
| W-22 | playback addressing, 7-bit blend factor, second-tap bounds/loop/one-shot rules, `INTERP` clear | [P] |
| W-23 | playback step, single-subtraction loop wrap, one-shot deactivation ordering | [P] |
| W-24 | amplitude and cutoff composition constants and their consequences | [P] arithmetic, [C] the amplitude constant's calibration |
| W-25 | the per-partial output contract, both modes, widths, no saturation | [P] |
| W-26 | per-tick order: outputs from the previous tick's geometry | [P] |
