<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# quirks.md — the anomaly ledger

**Sources.** The datapath entries (Q01 to Q33) and the engine entries were
written from the source code of Munt (`mt32emu`, commit `4e5cc40c`), files
`LA32WaveGenerator.cpp`, `LA32Ramp.cpp`, `Tables.cpp`, `Partial.cpp`,
`Synth.cpp` and `PartialManager.cpp`. "Munt" below means that code. Munt has no
host register interface. The register interface entries rest on the control
ROM analysis, which is a static disassembly of the MT-32 and CM-32L control
ROMs, and on the register capture, which is a log of every write to the LA32
register window taken from a simulation of the instrument's CPU board executing
the control ROM. Where the text cites captures or sample analysis, it repeats a
statement by Munt's authors in a Munt comment. Nobody checked any statement
here against physical hardware. `BUNDLE-README.md` gives the full statement.

Fifty-eight numbered places where the LA32 does something other than the
obvious thing: the behaviours a "reasonable" synthesis chip would get wrong.
Every entry states an **input and the observable output it produces**, with
enough context to reproduce it.

**Nothing here is optional.** Every entry is reachable, and the vector corpus
fails if any one of them is missed.

Read it once before you start and again when a vector fails.

The ledger covers the whole part, in two groups:

* **§1 – §7, the per-partial datapath** — number representation and the
  constant tables, the square-wave geometry, resonance, the sawtooth multiply,
  playback addressing and blending, the two hardware ramp units, and the
  amplitude / cutoff / output boundary. `math-wg.md` and `math-ramp.md` are the
  documents these entries annotate.
* **§8 – §13, the engine and the host interface** — pairing and structure
  classes, the pair combiner's arithmetic, the stereo mix and its rails, stream
  routing, the output conditioning of the two machine generations, and the
  register window. `engine.md` and `regport.md` are the documents these
  entries annotate.

Numbering is a single sequence, `Q01 … Q58`, and an id never moves. §14 is the
index; §15 is the tally.

The id Q59 names a rule that has no entry in this ledger. `regport.md` §5.7.2
states it: every F-family pitch value is terminal, and on a live slot it parks
the slot. Q51 describes the write that the rule applies to.

## Confidence tags

The same three tags every document in this bundle uses.

- **[P] proven.** A documented stimulus produces the documented result in the
  source named for that section. The source is Munt's code for the datapath
  and the engine. For the register interface it is the control ROM analysis
  with the register capture. Each number quoted is the output of Munt's code,
  or a count taken from the register capture, for the stimulus described. Not
  checked against physical hardware.
- **[C] corroborated.** Consistent with the same source, but no directed
  stimulus isolates it. It is usually a role, a name, a width or an operating
  point that no stimulus reached. Not checked against physical hardware.
- **[O] open.** Not resolved. The entry states the question and names the
  observation that would settle it. The vectors hold the one behaviour this
  specification adopts. Not checked against physical hardware.

Three entries carry two tags, because part of their content is proven and part
is not: read the entry, not the heading.

## Two bodies of evidence

They do not cover the same ground, and the engine-and-interface half says which
one it rests on:

- **Munt.** Munt's code is an integer model of the part's datapath. Programs
  ran it and compared these documents with its output bit for bit. It covers
  the per-partial datapath and the engine layer in full, and the host
  interface **not at all**.
- **The control ROM analysis and the register capture.** The control ROM
  analysis is a static disassembly of the MT-32 and CM-32L control ROMs. The
  register capture is a log of every write to the LA32 register window. The
  log comes from a logic simulation in which a model of the instrument's CPU
  board executes the control ROM while MIDI data is fed in. No physical
  instrument was involved. Together they cover the host interface in full and
  the engine layer only where the interface's fields expose it.

Where the two disagree, this specification follows the control ROM analysis
and the register capture, and the divergence gets an entry here (Q57, Q58).
The session vectors do not follow that rule for Q57 and Q58. Their register
writes come from Munt's control layer, so they carry Munt's abort form and
Munt's amplitude targets.

## Notation

As `math-wg.md`, `math-ramp.md`, `engine.md` and `regport.md`. The names used
most below:

| name | meaning |
|---|---|
| `M`, `S` | log word magnitude / sign; `SIL = 65535` |
| `ALOG`, `LSIN`, `RDEC` | the three constant tables (`math-wg.md` §3) |
| `alog12(f)` | the interpolated antilog primitive |
| `PHA` | phase accumulator (u20 synth, u27 playback) |
| `SEG`, `SEGP` | square segment index 0..5 and position within it |
| `RQ`, `RESP` | resonance quadrant 0..3 and position within the half period |
| `AW`, `CW` | amplitude word, cutoff word |
| `RC`, `RT`, `RI` | ramp accumulator, target, decoded step |
| `PS` | the per-partial output sample |
| `SAT16` | the accumulator's saturating add, `+32767` / `−32768` |
| `W14` | the 14-bit two's-complement wrap of the ring product's operands |
| `NOOUT` | a slot's output-suppress bit (`regport.md` §4.1.4) |

"Tick" = one sample-tick, one output frame at 32 000 Hz.

---

## 1. Number representation and the constant tables

### Q01 [P] The log domain runs the wrong way round, and its maximum is silence

Everything in the generator is an **attenuation**. `M = 0` is full scale and
`M = 65535` is silent, so every additive term in `math-wg.md` §7 and §8 makes
the partial *quieter*, and the amplitude input is added, not multiplied.

Two consequences that catch implementations out:

- an accumulator that **overflows** past 65535 saturates to silence, which is
  the quiet end — a "clipping" event produces nothing, not a loud artefact;
- an accumulator that **underflows** past zero wraps up past 65536 and also
  saturates to silence (Q11).

`math-wg.md` §2.2 `[W-01]`

### Q02 [P] The antilog table has a phantom entry one below index 0

`alog12(f)` interpolates between `ALOG[i]` and `ALOG[i-1]`. At `i = 0` the
entry one below does not exist, and the chip supplies the constant **8191** —
not `ALOG[0]`, not `ALOG[511]`, and not a skipped interpolation. 8191 is the
13-bit saturation of the true 2^13 = 8192 that would live at a virtual index
−1.

Stimulus: any log magnitude whose low twelve bits are 0..7. Observable: with
the eight fractions `f = 0..7`, `alog12` returns 8189, 8188, 8186, 8185, 8183,
8182, 8180, 8179; reusing `ALOG[0]` for the missing entry returns 8181 for
all eight.

`math-wg.md` §3.1 `[W-02]`

### Q03 [P] The antilog can never reach full scale

`alog12(f)` spans exactly **4096 .. 8189**, never 8192 and never 4095. So a
log word of magnitude 0 — nominally unity — converts to 8189, and one octave
down converts to 4096, not 4096.5 or 4095.

A partial's loudest attainable magnitude is smaller still: the amplitude
composition floors `AW >> 10` at 264, so `alog12(264) = 7832` is the largest
single component any partial can produce (Q29).

`math-wg.md` §2.4, §3.1 `[W-01] [W-02]`

### Q04 [P] The log-sine table's first entry is a clamp, and its last eight are zero

`LSIN[0] = 8191` is **not** the generating formula's value — the formula
diverges at the sine's zero crossing. It is the 13-bit ceiling, and it sits
241 counts above `LSIN[1] = 7950`, so the table's first step is by far its
largest.

At the other end the formula rounds down to zero eight entries early:
`LSIN[504..511]` are all 0, so **eight distinct phases share the peak
value**. The peak is genuinely flat, not merely rounded.

`math-wg.md` §3.2 `[W-05]`

### Q05 [P] Falling quarters complement the index; every read is scaled

Nowhere does the datapath read the log-sine table backwards or negate an
entry. A falling quarter is `LSIN[(~(p >> 9)) & 511]`, i.e. `LSIN[511 - i]`,
which is *not* the mirror of the rising read about the same point — it is
offset by one index, because the table's entries sit at half-sample offsets.

Every read is then left-shifted to reach the log word's 12-bit fraction:
`<< 2` everywhere, except in one place — the falling-quarter resonance window
of `math-wg.md` §8.3, which uses `<< 3`. That single different shift makes
that window a squared sine rather than a sine (Q13).

`math-wg.md` §3.2, §8.3 `[W-05] [W-16]`

### Q06 [P] A stored playback sample of 0x0000 or 0x8000 is exactly silent, and the offset is 32787

Stored playback samples are sign-magnitude with the magnitude itself in a log
format:

```
M = ((32787 - (w AND 32767)) << 1) + (AW >> 10) , saturating
S = w[15]
```

The offset is **32787**, nineteen counts above 32768 — not a power of two, and
not the 32767 an implementer would guess from the field width. Two
consequences:

- a stored magnitude of 0 gives `(32787) << 1 = 65 574`, above the silence
  code before the amplitude term is even added, so `0x0000` and `0x8000` are
  both **digitally silent**;
- the loudest stored sample, `0x7FFF`, gives `M = 40` before the amplitude
  term — so a full-scale stored sample is 40/4096 of an octave below the
  representation's own ceiling, not at it.

`math-wg.md` §10.1 `[W-21]`

---

## 2. Square-wave geometry

### Q07 [P] Pulse-width codes 0..128 are indistinguishable

The width offset is `WX = (PW > 128) ? ((PW - 128) << 6) : 0`. All 129 codes
from 0 to 128 give `WX = 0` and therefore identical, symmetric waves. Only
129..255 asymmetrise. A control program that maps a 0..100 user parameter onto
0..255 spends more than half its range doing nothing.

`math-wg.md` §6.3 `[W-10]`

### Q08 [P] At or below the cutoff midpoint the "square wave" is a pure sine

For `CW <= CMID` the cutoff excess is 0, so `RLF = 4096` and both plateaus are
exactly zero length. The wave is then four quarter-sines back to back — a
sine, not a square, at every cutoff setting in the lower half of the range.

Stimulus: `CW = 128·2^18`, any pitch, any pulse width. Observable: the segment
walk visits only segments 0, 2, 3 and 5, each for exactly `QL` position units,
and the total period is `4·QL`.

The plateaus appear as soon as `CW` exceeds `CMID` by one count: at
`CW = 129·2^18` a period at `PITCH = 0xC000` splits 1 : 1 : 1 : 1 into the
sines and 1 : 1 into the plateaus.

`math-wg.md` §6.4 `[W-11]`

### Q09 [P] Bit 0 of the synth phase accumulator is dead

The phase increment is forced even (`AND ~1`) and the accumulator starts at 0,
so it is even at every tick of a note's life. The bottom bit exists in the
20-bit width and never carries information — but it must still be *present*,
because the increment's low bit is cleared **after** the shift, so clearing it
earlier changes the increment at large pitch values.

`math-wg.md` §5 `[W-07]`

### Q10 [P] The segment product truncates both operands, and the resonance position is a half-period counter

```
P = (PHA >> 8) · (RLF >> 4)
```

Both operands are truncated **before** the multiply and neither truncation is
recovered. Forming `P` as `(PHA · RLF) >> 12` — the same value at infinite
precision — gives different low bits and therefore a different log-sine index
within a few counts of every segment boundary.

Separately, the resonance position `RESP` is re-based **exactly once** per
period, at the top of the negative half. Across segments 0, 1 and 2 it keeps
the un-decremented product, so it is a *half-period* counter, not a
per-segment one, and it routinely exceeds `QL` by two orders of magnitude —
its ceiling is about 1.17 · 10^8. An implementation that re-bases it per
segment gets the resonance frequency wrong by the ratio of the plateau length
to the quarter length.

`math-wg.md` §6.5 `[W-12]` — `[C]` on the 12 × 16 operand widths, `[P]` on the
values they produce.

---

## 3. Resonance

### Q11 [P] The resonance sine notches out at its own peak

The last step of the resonance computation is an unguarded subtraction of 4096
from an unsigned accumulator. When the accumulated attenuation is *below*
4096 — which is exactly the condition "the resonance sine is at its loudest" —
the subtraction borrows, the result lands far above 65536, and the saturating
commit turns it into `SIL`. The resonance does not clip at its peak; it
disappears.

Stimulus: `RES = 31`, amplitude ramp at 255, `CW = 200·2^18`,
`PITCH = 0x4000`, from note start. Observable, at ticks 25..31:

```
 tick | RESP(in) |  LSQ  |  LRE
   25 |   139032 |  2044 |    887
   26 |   144825 |  1868 |    541
   27 |   150618 |  1692 |    195
   28 |   156411 |  1540 |  65535     <-- borrow
   29 |   162204 |  1396 |  65535
```

Over 600 consecutive ticks of that stimulus, **185 come out silent**. At
`RES = 1` the same count is 431, but by the opposite mechanism: there the
resonance offset `RAO = 31 744` pushes the sum over 65535 and it saturates
from above.

That Munt wraps rather than clamping is `[P]`. That the silicon does is `[O]`.
Munt's comment on the subtraction (`LA32WaveGenerator.cpp` line 204) says only
that "it should be safe now to adjust the amp of the resonance wave to what we
see on captures". The comment does not say what the hardware does when the
subtraction borrows. Implement the wrap. The vectors were generated with it.

`math-wg.md` §8.4 `[W-18]`

### Q12 [P] The resonance decays faster on the negative half

The decay slope is `RDS` on segments 0..2 and `RDS + 1` on segments 3..5. One
count out of 4 to 124, applied to a term that is multiplied by the half-period
position, so it compounds across the half period. Munt's authors took the
asymmetry from digital captures. Their comment (`LA32WaveGenerator.cpp` line
181) reads "From the digital captures, the decaying speed of the resonance
sine is found a bit different for the positive and the negative segments". The
extra count is a separate term in Munt's code, not a rounding artefact.

`math-wg.md` §8.2 `[W-15]`

### Q13 [P] The two resonance windows use different shifts

```
segments 0 and 3 (rising quarters) :  += LSIN[  (SEGP >> 9) & 511 ] << 2
segments 2 and 5 (falling quarters):  += LSIN[ (~(SEGP >> 9)) & 511 ] << 3
segments 1 and 4 (plateaus)        :  no window at all
```

`<< 3` is twice the attenuation of `<< 2`, i.e. the *square* of the same
linear window. Using `<< 2` in both places leaves an audible step at the two
falling-quarter boundaries. The plateaus get no window because the square is
flat there and there is nothing to blend into.

`math-wg.md` §8.3 `[W-16]`

### Q14 [P] Below the cutoff midpoint the resonance is killed by a bare constant

```
CW <  CMID :  += 31743 + ((CMID - CW) >> 9)
CW <  CDEC :  += LSIN[(CW - CMID) >> 13] << 2
otherwise  :  nothing
```

31 743 is nearly half the silence code applied in one lump, before the
cutoff-proportional term. The middle region's index `(CW - CMID) >> 13`
covers exactly 0..511 over the 16-unit cutoff window between `CMID` and
`CDEC`: the last reachable index is 511, and one more cutoff count would
address entry 512, which does not exist. The bound is exact, not comfortable.

`math-wg.md` §8.4 `[W-17]`

---

## 4. Sawtooth, and the order of operations

### Q15 [P] The sawtooth cosine is taken from the raw phase, added without wrapping, and applied to both components

Three separate traps in one line of behaviour:

- the cosine index comes from `PHA`, **not** from the segment position, so it
  stays locked to the fundamental however the cutoff distorts the square's
  geometry;
- the quarter-turn is `Z = PHA + QL` with **no modular reduction** — `Z` is a
  21-bit quantity, and it is bit 19 of that un-wrapped value that gives the
  sign. Wrapping `Z` back into 20 bits inverts the sign over a quarter of
  every period;
- the resulting log word is multiplied into **both** the square and the
  resonance words, each saturating independently.

Observable at note start, `PW = 128`, `RES = 1`, `CW = 200·2^18`,
`PITCH = 0xC000`: with `SAW` clear the first eight ticks give `LSQ` =
33028, 264, 264, 264, 264, 264, 264, 264 (all positive); with `SAW` set they
give 33028+, 736+, 2320+, 5964+, 33028−, 5920−, 2304−, 728−.

`math-wg.md` §9 `[W-20]`

### Q16 [P] The geometry a tick uses was computed on the previous tick

A tick latches its cutoff, emits its log words **from the geometry left by the
previous tick**, and only then advances the phase and recomputes the geometry
using the cutoff it just latched. So a cutoff change reaches the segment walk
on the tick it is written and the audible waveform on the tick after, and the
first tick of a note always runs on the reset geometry
(`PHA = SEGP = RESP = 0`, `SEG = 0`, `RQ = 0`) whatever cutoff is presented.

An implementation that recomputes the geometry at the *top* of a tick is one
sample early, everywhere, forever.

`math-wg.md` §4 `[W-26]`

---

## 5. Playback

### Q17 [P] The loop wrap subtracts the length exactly once — a short loop played fast runs away

```
PHA += STEP
if PHA >= (WLEN << 8):
    if LOOP: PHA -= WLEN << 8          <-- once, not until it fits
```

When `STEP > WLEN << 8` one subtraction does not bring the position back in
range, and from that tick on the position grows without bound. The address is
not masked anywhere.

Stimulus: `WLEN = 4`, looped, `PITCH = 0x9000` (`STEP = 4096`, loop span
1024). Observable, sample index `PHA >> 8` on successive ticks:

```
  12, 24, 36, 48, 60, 72, ...
```

— walking straight out of the waveform and onward through the sample store
forever.

`math-wg.md` §10.4 `[W-23]`

### Q18 [P] Only the second playback tap is bounds-checked

The first tap is read at `PHA >> 8` with no comparison against the length. The
second tap is the one that gets the `IX2 < WLEN` test and the loop-back
subtraction. In normal operation the position is inside the waveform and the
asymmetry is invisible; combined with Q17 it means a runaway partial reads out
of range on **both** taps, with only the second one's arithmetic pretending
otherwise.

`math-wg.md` §10.3 `[W-22]`

### Q19 [P] The blend factor is seven bits, and disabling interpolation droops instead of holding

```
BF = (PHA AND 255) >> 1        0..127 — there is no 128
```

Two consecutive positions share a blend factor. Munt's comment
(`LA32WaveGenerator.cpp` lines 230-232) says the seven-bit factor "should
emulate the ladder we see in the PCM captures for pitches 01, 02, 07, etc." It
gives as "the most probable cause" that the factor "is one bit less accurate
than the sample position counter". Observable at `STEP = 64`: `BF` takes the
values 0, 32, 64, 96 across the four ticks that span one stored sample, and
positions 256/257 both give 0 while 258/259 both give 1.

With `INTERP` clear the second tap is **silence**, not a copy of the first, so
the blend does not hold the sample — it fades it out between stored samples.
On a constant full-scale waveform at `STEP = 64`:

```
INTERP = 1 :  PS = 7779, 7779, 7779, 7779, 7779, ...
INTERP = 0 :  PS = 7779, 5834, 3889, 1944, 7779, 5834, 3889, 1944, ...
```

A steady tone becomes a buzz at four times the sample-advance rate. Which
partial of a pair has `INTERP` clear is the engine chunk's subject; that the
bit does *this* is specified here.

`math-wg.md` §10.2, §10.3, §13 `[W-22] [W-25]`

### Q20 [P] Note start does not clear the output log words

Initialising a partial resets the position, the segment state and the two
resonance constants — but not `LSQ`, `LRE`, `LP0` or `LP1`. A partial that has
been armed but has not yet been given a sample-tick presents **whatever the
previous note left in those registers**.

Observable: arm a partial for synth mode immediately after a playback note and
read its output before stepping it; the value is the previous note's, not
zero and not silence. Every tick from the first onward overwrites both words,
so this is only reachable in the gap between arming and the first tick.

`math-wg.md` §11 `[W-19]`

---

## 6. The ramp units

The seven-tick delay between arrival and interrupt in Q24 to Q28 is
`INTERRUPT_TIME = 7` in Munt's `LA32Ramp.cpp` (lines 62-70). Munt's comment
says "We simulate the delay in handling "target was reached" interrupts by
waiting this many samples". The comment marks the value FIXME and
SEMI-CONFIRMED. It says the value "matches observed behaviour on a few digital
captures I had handy, and should be double-checked", and that "a good value is
hard to pin down". `math-ramp.md` §6.2 tags the delay `[O]` and says to keep
it a parameter.

### Q21 [P] Increment 0x00 freezes the ramp; increment 0x80 does not

The freeze test is on the **whole increment byte**; the rate decode uses only
its low seven bits. So `0x00` is a freeze and `0x80` — the same rate code with
the direction bit set — is an ordinary descending ramp at 9 accumulator units
per tick, the slowest rate the unit can run. Folding the two together, or
testing `increment[6:0] == 0`, loses the entire slow-release range.

Observable, from `RC = 0` with target 255:

```
RINC = 0x00 :  RC = 0, 0, 0, ...                 frozen forever, never interrupts
RINC = 0x80 :  RC = 66846720 on the first tick   (via Q23)
```

`math-ramp.md` §3.1, §5.4 `[R-04] [R-12]`

### Q22 [P] The increment's rounding constant is added after the exponent shift

```
RI = ( (base << (e >> 3)) + 64 ) >> 9
```

The `+ 64` is a round-to-nearest at the ninth bit and it lands **after** the
exponent shift. Applying it before the shift instead — the natural reading of
"round the mantissa" — changes the decoded step at **102 of the 127 non-frozen
rate codes**. Dropping it and truncating changes 3.

`math-ramp.md` §4 `[R-07]`

### Q23 [P] The ramp's overflow and underflow guards snap to the target, not to a rail

```
descending, RI > RC              -> RC = RT   (not 0)
ascending,  ceiling - RC < RI    -> RC = RT   (not the ceiling)
```

Both guards exist to stop the accumulator wrapping, and both do it by
assigning the *target* — exactly as a normal arrival does. The reachable case
is the descending one: from `RC = 0`, a descending command aimed at level 255
puts the accumulator at **maximum** on its first tick, having been told to
descend.

```
before : RC = 0, RT = 66846720, RI = 9, descending
tick 1 : RC = 66846720, countdown armed
```

`math-ramp.md` §5.3 `[R-11]`

### Q24 [P] A new command discards a completion that has not been read

Writing a command clears both the completion countdown and the completion
latch. A control program that writes the next envelope segment before reading
the interrupt loses that interrupt entirely — there is no queue and no sticky
bit that survives.

```
reset ; command (1, 0x7F)
tick 1 : arrival, countdown = 7
tick 3 : countdown = 5
         command (2, 0x7F)   -> countdown = 0, latch = 0
tick 4 : arrival, countdown = 7
tick 11: interrupt            <-- the first completion never appeared
```

`math-ramp.md` §3.3 `[R-06]`

### Q25 [P] A completed ramp that is never rewritten interrupts every eight ticks, forever

Arrival is re-detected on every tick after the countdown expires, because the
accumulator is sitting exactly on the target and the step is non-zero. The
countdown reloads and the cycle repeats:

```
tick A    arrival
tick A+7  interrupt
tick A+8  re-arrival
tick A+15 interrupt
...
```

4000 completion interrupts per second per ramp, with the level held perfectly
still throughout. In normal operation the control processor answers the first
one by writing the next segment (which clears the countdown, Q24), so this is
only reachable when a control program takes a completion and does nothing. The
only way to hold a level without the repetition is to rewrite the command with
`RINC = 0x00`.

`math-ramp.md` §6.1 `[R-13]`

### Q26 [P] The accumulator is frozen while a completion counts down

The countdown branch runs *instead of* the movement branch, not alongside it.
For the seven ticks between arrival and interrupt the accumulator cannot move
even if a step is programmed. A ramp that has arrived does not show this,
because it is already at its target. In Munt's code it is a seven-tick dead
zone in the unit's state machine, and it makes the re-arm period 8 rather than
7 (Q25).

`math-ramp.md` §5, §6 `[R-13]`

### Q27 [P] Only the low three bits of the rate code reach the antilog table

The decode index is `(~(e << 6)) & 511`, which after masking depends solely on
`e[2:0]`. Eight of the table's 512 entries are ever read by the ramp decoder:
indices 511, 447, 383, 319, 255, 191, 127 and 63, giving bases 4096, 4467,
4871, 5312, 5793, 6317, 6889 and 7512. The remaining four bits of the rate
code are a pure shift. There is **no interpolation** in the ramp decode, unlike
every other read of the same table.

`math-ramp.md` §4 `[R-07]`

### Q28 [P] A target on the wrong side of the accumulator completes on the first tick

The direction bit alone selects a branch; the target is never consulted to
pick a direction. So an ascending command with a target *below* the
accumulator sets the level instantly downward, and a descending command with a
target *above* it sets the level instantly upward. Both then interrupt seven
ticks later. This is the mechanism a control program uses to set a level
immediately, and it is also how a mis-signed increment silently produces a
step instead of a ramp.

`math-ramp.md` §5.2 `[R-10]`

---

## 7. Amplitude, cutoff and the output boundary

### Q29 [P] Amplitude ramp value 0 is digital silence, and full scale is unreachable

```
AW = 0x4002000 - RC          the constant is 2^26 + 2^13
```

- At `RC = 0` the amplitude term `AW >> 10` is **65 544**, above the silence
  code before anything else is added: a partial at the bottom of its
  amplitude ramp is digitally silent, not merely quiet, whatever its waveform.
- At `RC = 255 << 18` the term is **264**, never 0. The `2^13` in the constant
  is what puts the floor at 264 instead of 256, and it means the loudest a
  single component can be is `alog12(264) = 7832` out of a representable
  8189 — the part cannot reach its own full scale.

The constant is Munt's (`Partial.cpp` lines 257-266, in `getAmpValue`). Munt's
comment on it begins "SEMI-CONFIRMED: From sample analysis". The comment lists
tests at levels 155 to 255 and says "negative still needs to be explored, as
well as lower levels".

`math-wg.md` §12.1 `[W-24]`

### Q30 [P] The cutoff word is clamped at 240, and playback partials never present one

The composed cutoff `(CBASE << 18) + RC` can reach `510 · 2^18`, more than
twice the ceiling; everything above `240 · 2^18` behaves identically to
`240 · 2^18`. The ceiling value is `[C]`. Munt's comment
(`LA32WaveGenerator.cpp` lines 309-310) says "The 240 cutoffVal limit was
determined via sample analysis" and adds "More research is needed to be sure
that this is correct, however." The clamp itself is `[P]`.

Playback partials present cutoff 0 and no part of the playback datapath reads
it.

`math-wg.md` §12.2 `[W-08] [W-24]`

### Q31 [P] The two synth components are summed in the linear domain, and the sum exceeds 13 bits

The square and the resonance are separate log words precisely because they
cannot be combined logarithmically: `PS = lin(LSQ) + lin(LRE)`, a linear add
of two values each bounded by 8189.

The sum therefore reaches **±16 378** in principle. A run of Munt's code that
swept resonance, cutoff and pitch gave **−15 846 .. +15 981**. Note for the
engine chunk: this exceeds 13 bits of magnitude, which is the precondition for
the distortion the pair stage exhibits.

There is no saturation at this boundary. An implementation that clamps `PS` to
13 bits removes a behaviour the downstream stage depends on.

`math-wg.md` §13 `[W-25]`

### Q32 [P] The playback blend's shift is arithmetic, with floor rounding

```
PS = A + ( ((B - A) · BF) >>> 7 )
```

`(B - A)` is signed and can be negative; the shift is arithmetic and rounds
toward negative infinity, not toward zero and not to nearest. Rounding to
nearest here changes the low bit of a large fraction of playback samples, and
rounding toward zero changes it on every descending slope.

`math-wg.md` §13 `[W-25]`

### Q33 [P] A one-shot partial's final sample is computed and then discarded

Reaching the end of a non-looping stored waveform clears the active flag on
the same tick that produced a sample — and the output contract is gated on
that flag. The tap values for that tick are computed and stay latched, but the
partial presents `PS = 0` and both taps read as silence. Its last *emitted*
sample is the one before it.

Stimulus: `WLEN = 4`, one-shot, interpolated, `PITCH = 0x2000`
(`STEP = 32`, loop span 1024), a constant full-scale stored waveform.
Observable: ticks 1..31 emit real samples, tick 32 clears the active flag and
emits 0 while its own first-tap log magnitude sits latched at 304, and every
tick after that emits 0 with the position frozen.

The distinction matters at the pair stage, which sees the zero and not the
sample.

`math-wg.md` §10.4, §13 `[W-23] [W-25]`

---

---

## 8. Pairing and structure

### Q34 [P] Munt pairs any two slots; the control ROM pairs only neighbours

The control ROM's interrupt path finds a slot's pair partner by toggling
**bit 0 of the slot number** and by no other means. The control ROM analysis
found this at a code site that is byte-identical across both control ROMs of
that generation. Pairs are therefore always `(2k, 2k+1)` — `engine.md` §2.1.

Munt imposes **no such constraint**. Munt's allocator carries the comment
"NOTE: Currently, we don't consider peculiarities of partial allocation when a
timbre involves structures with ring modulation" (`PartialManager.cpp` line
186). A run of Munt's code played a ring-structured timbre polyphonically
across eight parts until releases had shuffled the allocator. It formed **17**
ring pairs. Only **5** were index-adjacent, only **2** had an even lead with
the follow at lead + 1, and **9** had the follow at a *lower* index than the
lead. The pairs in that run include `(4, 7)`, `(13, 2)` and `(29, 7)`.

**Consequence for an implementer.** Take the fixed neighbour pairing. A
Munt-derived implementation that carries an arbitrary pair pointer per slot is
not wrong for any input the control ROM produces, because the host's allocator
never emits a non-neighbour pair. It is more hardware than the part has, and it
silently accepts configurations the window cannot express.

**Consequence for anyone comparing against Munt.** The two models can
place the same pair's contribution at **different positions in the accumulation
order** (`engine.md` §4.3.3), because Munt accumulates at the lead's index and
the lead may be the higher of the two. That is invisible below the
saturation rails and visible at them.

### Q35 [O] Two independent voices sharing one pair: whose pan?

Munt defines, for a non-ring pair with both slots live, a **single**
contribution `⟨x_lead + x_follow⟩₁₆` carrying the **lead's** pan legs. The two
voices would land at one stereo position and go through one saturating add
instead of two.

That path is never taken. In Munt, a non-ring pair's follow slot is always
idle. A run of Munt's code across every scene counted **226** configuration
events, and **0** of them were a follow-position slot in a non-ring class.

The window disagrees with Munt's shape here. It gives **every** slot its
own pan field and its own output-suppress bit (`regport.md` §4.1), which is only
consistent with per-slot mixing. `engine.md` §3.3.1 adopts per-slot mixing.

**Observation that would settle it:** key two unrelated voices onto slots `2k`
and `2k+1`, hard-panned in opposite directions, with neither slot in a ring
class. Per-slot mixing puts one voice in each channel. Munt's shape puts both
at the lead's position.

### Q36 [O] There is no ring-enable bit in the window

`engine.md` needs two pair-scope control bits, `RING` and `LEADMIX`. The window
has neither. What it has is a per-slot `NOOUT` bit meaning "suppress this slot's
own waveform", set on a ring follow slot always and on a ring lead only in the
no-mix class (`regport.md` §4.1.4).

The only reading that the fields found by the control ROM analysis and the
register capture support is
`RING(k) = NOOUT(2k+1)`, `LEADMIX(k) = NOT NOOUT(2k)`. It is correct for every
configuration the host produces and it is what `engine.md` specifies. It is
**not** proven to be the chip's own rule, and it breaks for a configuration the
window can express: an ordinary unpaired voice on an odd slot with `NOOUT` set
reads as a ring follow, so its even neighbour's output would be replaced by a
ring product.

The reading is also **silent about the lead's own bit outside a ring class**.
`LEADMIX` is consulted only inside one, so on an ordinary pair the lead's
suppress bit does nothing at all — a corner this entry's wording does not
cover and **Q37** pins.

Two other readings are consistent with the control ROM analysis and the
register capture and are *not* excluded. One is that the ring path is
unconditional per pair and the product is gated elsewhere. The other is that a
ring-enable bit exists in a field the register capture never moved. `MODE[4]`,
set in 40 of 40 observations, is the only candidate. It is set on plain voices
too, so it is not it.

**Observation that would settle it:** key an ordinary voice onto an odd slot
with `NOOUT` set, with its even neighbour sounding an unrelated note, and listen
for a ring product.

### Q37 [P] In class SUM the lead slot's output-suppress bit is not consulted

Q36's reading gives the lead's suppress bit a meaning — `LEADMIX(k) = NOT
NOOUT(2k)` — and that meaning is read **only inside a ring class**. On a pair
whose follow slot's bit is clear, which is class `SUM`, setting the lead's own
bit changes nothing whatsoever: the lead's waveform is mixed exactly as if the
bit were clear, at the same pan position, with the same accumulator sign.

A directed run of the vector generator keys one ordinary voice onto an
**even** slot with its odd neighbour idle, once with the suppress bit set and
once with it clear. The two runs are **byte-identical**. They have the same
stream digest, the same state digest and the same `(3192, 19168)` at the ninth
sample-tick, and neither is silent. The vector generator implements this rule
from `engine.md` and `regport.md`, so the run shows what this specification
does.

**Trap.** "Suppress this slot's own waveform" invites a gate on `NOOUT` at the
slot, applied whatever the pair is doing. That reading silences every voice
whose bit is set, which is right for a `RING` lead and wrong for every other
slot; it is wrong in the direction that produces silence, so it is easy to
mistake for a dead voice allocator. The bit is a **pair-class input**, not a
per-slot mute: it is read at the pair, in the class the two bits together
select, and nowhere else.

The configuration is expressible from the window and the host never sends it —
a host sets the bit on an even slot only when it has set the odd slot's bit
too, which is the `RING` class where the reading does apply. That makes this a
corner the interface can reach and the control ROM does not, which is why it is
here and not in Q36.

### Q38 [P] A no-mix ring pair goes completely silent when its follow slot dies

In class `RING`, the contribution is the product alone. An idle follow slot
presents zero, so the product is zero and **the pair contributes nothing at
all** — even though the lead slot is still generating a perfectly good waveform
and is still consuming a slot. In class `RINGSUM` the same event leaves the
lead's own sample sounding.

A directed run of Munt's code ran a `RING` pair for 24 ticks with the follow
slot never initialised. The output is exactly `0` on every tick, while the same
configuration in `RINGSUM` reproduces the lead's sample exactly.

**Trap.** An engine that treats "the pair has a live lead" as "the pair sounds"
will hold a loud lead in class `RING` after its follow has ended, and hear
nothing while wondering why. And an engine that instead deactivates the lead
when the follow dies will cut short a `RINGSUM` pair that should keep sounding.
The rule is per class.

### Q39 [P] The PCM follow-slot restriction is enforced twice, and only the second one matters

A ring pair suppresses interpolation on a PCM follow slot (`engine.md` §3.5).
Munt does this in **two** places: it configures that slot's generator
not to interpolate (`LA32WaveGenerator.cpp` line 373), *and* the combiner reads
the slot's first component directly (line 413). Munt's comment on the combiner
read (lines 408-412) begins "SEMI-CONFIRMED from sample analysis".

They are not equivalent, and the first alone is **wrong**. With interpolation
configured off, the generator's second component reads as silence, and the
interpolation arithmetic still runs — producing
`first − (first · weight) >> 7`, a value that decays toward zero across the
wave period instead of holding the first word. Only the combiner's direct read
gives `first`.

In a run of Munt's code on the directed PCM-follow ring case, the interpolated
and un-interpolated readings differ on **47 of 48** ticks, and the pair's
contribution matches the un-interpolated reading on **48 of 48**.

**Trap.** An implementer who reproduces only the generator-side suppression —
the natural reading of "the slave doesn't interpolate" — gets a slowly decaying
follow signal that is wrong on almost every tick.

---

## 9. Pair arithmetic

### Q40 [P] Ring modulation wraps at three separate places and saturates at none

`engine.md` §3.4.2 has three reductions and every one of them is a **wrap**:

1. each operand is reduced to 14 bits by `W14` before the multiply, so a slot
   sample of magnitude 8192 or more folds — a very loud, high-resonance slot
   ring-modulates as though it were a much quieter one of the opposite sign;
2. the shifted product is reduced to 16 bits;
3. the `RINGSUM` mix-in of the lead sample is reduced to 16 bits.

Nothing in the pair combiner clips. The first `SAT16` in the whole datapath is
in the accumulator (Q41).

Reached in a run of Munt's code on **756 of 1824** directed pair ticks, on both
operands and both signs.

**Trap.** Clamping instead of wrapping at any of the three removes an audible
distortion. Munt's comment on the ring product (`LA32WaveGenerator.cpp` lines
415-421) marks the model SEMI-CONFIRMED. It says Munt's authors derived the
model "from sample analysis of specially constructed patches which exploit
distortion".

### Q41 [P] The accumulator saturates asymmetrically, per add, in slot order

Three separate things, each easy to get wrong:

* **per add, not per tick.** `SAT16` is applied to the running accumulator after
  every contribution. A tick whose contributions sum to +40 000 through an
  intermediate of +35 000 is not the same as one that reaches +40 000
  monotonically.
* **asymmetric rails.** `+32767` and `−32768`. A symmetric clamp at `±32767` is
  not bit-exact.
* **order-dependent.** Below the rails the sum is order-independent; at them it
  is not. Ascending slot order is normative.

A program checked this against Munt's code. Over **274 000** sample-ticks the
accumulation is bit-exact against Munt, including ticks with an unclipped
excursion of 35 426. The run holds **12** saturating adds, all on the positive
rail. That material never drove the mixer onto the negative one. A directed
configuration written through the window does, and **Q42** is that entry.

### Q42 [P] The negative accumulator rail is reachable through the window, and the two rails are not mirror images at the pins

Q41 records twelve saturating adds over 274 000 sample-ticks checked against
Munt's code, **all on the positive rail**. The negative rail is not out of
reach: it is reachable from the register interface alone, with no back door and
nothing the interface cannot express.

Sixteen slots in the **subtracting** quarter groups (Q43), each at full
amplitude and panned hard to one channel, drive that channel's accumulator onto
`−32768` and hold it there. The right-channel word, sample-ticks 1…32:

```
  -960, -18208, -32768, -32768, ... -32768, -32698, -32768, -32768, ...
                                       ^ tick 28
```

These words come from a run of the vector generator. The single tick that
reads `−32698` separates a clamp from a constant. The unsaturated sum falls
just short of the rail on that tick, so the rail is a **clamp the sum
reaches**, not a constant the mixer emits.

The mirror stimulus in the **adding** groups holds at `+32766` on generation 1,
and a third configuration puts one rail on each channel at the same time.

**`+32766` is not a typo, and what the rails look like at the pins depends on
the generation.** The accumulator's rails are `+32767` and `−32768` (Q41), on
both generations. Both rails are *out of range* for the output conditioning —
`w[15]` and `w[14]` differ at each of them — so both are **folded** (Q46), and
the two folds are not the same:

| accumulator | generation 1 pin word | generation 2 pin word |
| --- | ---: | ---: |
| `+32767` (positive rail) | `+32766` | `+32767` |
| `−32768` (negative rail) | `−32768` | `−32768` |
| `+16383` (in range, largest) | `+32766` | `+32766` |
| `−16384` (in range, most negative) | `−32768` | `−32767` |

Both generations are in the vectors. In a run of the vector generator, the same
two stimuli with the generation input changed hold at `+32767` / `−32768`
instead of `+32766` / `−32768`.

Three consequences an implementation can get wrong:

* the *positive* rail and the largest in-range positive value present as the
  **same word** on generation 1 and as **different words** on generation 2, so
  a generation-1 run cannot distinguish an accumulator that saturated from one
  that reached `+16383` and stopped — and a generation-2 run can;
* the negative rail presents as `−32768` on both generations while the most
  negative in-range value presents as `−32768` on generation 1 and `−32767` on
  generation 2, which is the same one-count generation difference as Q47 seen
  at the rail;
* a design that clamps symmetrically at `±32767` inside presents the correct
  positive extreme on both generations and a negative one that is one count
  short — visible only through the fold, which is why Q41's "asymmetric rails"
  bullet has to be implemented in the accumulator and cannot be patched at the
  output.

**Trap.** Reading `+32766` off a generation-1 run as "the positive rail" and
clamping the accumulator there fails on the tick after any excursion that would
have reached `+32767`, and fails every generation-2 case outright.

### Q43 [P] The pan legs invert on slot index bit 2, and it is not a bug

Slots `4–7`, `12–15`, `20–23` and `28–31` mix into **both** stereo accumulators
with negated pan legs — they subtract. Slots `0–3`, `8–11`, `16–19`, `24–27`
add.

In a run of Munt's code with 32 simultaneously live slots, every slot with bit
2 set carried the negated leg pair and every slot without it the positive pair,
with no other difference in the configuration.

**Why it matters.** Two voices of the same timbre sounding at nearly the same
frequency cancel or reinforce depending on which quarter-groups the host's
allocator gave them, so the same chord can sound materially different from one
playing to the next. This is not noise to be normalised away. Munt's comment
on the inversion (`Partial.cpp` lines 191-203) begins "SEMI-CONFIRMED: From
sample analysis". It says "It seems that partials are grouped into quarters
and if the partial pairs are allocated in different quarters the subtraction
happens".

**It is not in the window.** Slots in an inverting group send the same pan value
as any other (`regport.md` §4.1.2). The inversion comes from the slot index
alone. A front end that tries to reproduce it by manipulating the pan field is
doing it in the wrong place and will get the sign wrong for ring pairs.

---

## 10. Streams and routing

### Q44 [O] A ring pair whose two slots carry disagreeing reverb-send flags

`engine.md` §5.2.2 routes a ring pair by the **lead** slot's flag and ignores
the follow's. That is what Munt does and it is the only rule consistent
with one contribution per ring pair.

It is never tested, because the host derives both slots' flags from one patch
and they always match. The window carries an independent `NOREV` bit per slot,
so the configuration is expressible.

**Observation that would settle it:** program a ring pair with the lead
unflagged and the follow flagged, and see which stream the product appears in —
or whether it appears in both.

### Q45 [P] The slot-end event is terminal, and one spurious event destroys a live note

The `0x01…0x20` status class is not advisory. The host's handler for it parks
the slot's pitch, forces the loop bit in `CONF`, drives the amplitude phase to
its terminal value and zeroes both ramp ports — **one event, one slot
destroyed** (`regport.md` §6.3.1).

It must be raised **only** when a non-looping PCM slot's address counter passes
the end of its own wave, exactly once, and never for a slot the host itself
parked. A slot going idle because of a host park is not this event.

**Trap.** Deriving the event from "the slot became idle" produces one on every
note-off, and each one silences and unlinks a slot a live note still owns.

---

## 11. Output conditioning

### Q46 [P] The output conditioning folds; it does not clip

On both generations a stream word whose bit 15 and bit 14 differ — magnitude
16384 or more — comes out with its **original sign bit** and a folded magnitude:
`+20000` leaves generation 1 as **+7232**, not as `+32767`.

A program checked this against Munt's code over 80 000 samples per generation
with all four `(bit15, bit14)` combinations present. It counted **993**
out-of-range words, every one folding to `2w ∓ 32768` and every one different
from the saturating result.

**Trap.** Substituting a saturating doubler removes the machine's overload
character entirely. The fold is loud, and material was written that lives on
the edge of it. Munt's comment above the DAC input modes (`Enumerations.h`
lines 70-74) says the connection between the LA32 and the DAC "involves some
hacks in the real devices for doubling the volume". The comment points to the
"Digital overflow" section of the Wikipedia article on the MT-32. Munt's
comments give the generation 1 bit order "according to Wikipedia" (line 93)
and the generation 2 bit order as "personally confirmed on my CM-32L", signed
KG (line 100).

### Q47 [P] Generation 2 adds one LSB to every negative in-range sample

Generation 2 rotates the bit that falls off the top into the vacated LSB. For an
in-range word that bit **is** the sign bit, so:

```
    w >= 0   ->   2w
    w <  0   ->   2w + 1
```

Generation 1, which discards the bit, gives exactly `2w` for both signs.

The asymmetry is one LSB and is inaudible on its own; it is here because it
makes a bit-exact comparison between the two generations fail on roughly half of
all samples, and it is the first thing to check when a generation-2
reproduction is "almost right".

### Q48 [P] Generation 2 puts the fold *inside* the reverb; generation 1 puts it after

The two generations apply the same permutation at different points in the chain
(`engine.md` §6.5):

* **generation 1** — the reverb section receives the **unconditioned**
  reverb-send stream, and the permutation is applied to its output.
* **generation 2** — the reverb section receives the **conditioned** stream, and
  its output is passed through untouched.

So on generation 2 an overloading passage puts the fold into the reverb tail,
and on generation 1 it does not.

A run of Munt's code on identical stimulus with the reverb section live gave
these counts. On generation 1 the return pair is bit-identical to the permuted
un-conditioned return, with **0** mismatches in 40 000 samples. On generation 2
it differs from the same prediction in **17 474 of 27 572** non-silent samples.
Munt's comment (`Synth.cpp` line 2572) reads "In GENERATION2 units, the output
from LA32 goes to the Boss chip already bit-shifted."

**Trap.** Treating the permutation as a purely cosmetic output-stage transform
and applying it in one place for both generations gets the dry path right and
the wet path audibly wrong on one of the two machines.

---

## 12. Host interface

### Q49 [C]/[O] A two-lane register's commit point is not proven

Every high-lane write in the register capture is immediately preceded by the
matching low-lane write, **105 713 of 105 713**, so nothing separates "latch
the low lane, commit on the high lane" from "act on each lane as it arrives"
(`regport.md` §3.3).

Commit-on-high-lane is what `regport.md` specifies, because the alternative
presents a half-updated 16-bit pitch for at least one sample-tick and starts a
ramp toward a stale target.

**Observation that would settle it:** write a ramp increment, let several
sample-ticks pass, then write the target, and listen for movement in the gap.

### Q50 [C] The resonance byte carries the same value twice, and nothing says what happens if they disagree

`CONF[7:5]` and `CONF[4:0]` are two views of one resonance value, pre-split by
the host into the 3-bit decay index and the 5-bit amplitude term
(`regport.md` §4.2.1). The host always sends them consistent:
`CONF = ((res >> 2) << 5) | res`, 18 of 18 exact in the register capture.

An implementation may read either field, or derive the decay index from the
5-bit field and ignore the top three bits, and be bit-exact for every value the
host sends. What the part does with an inconsistent byte is unobserved, and the
two choices differ there.

**Observation that would settle it:** write `CONF = 0x1F` (decay index 0, five-bit
resonance 31) and listen to the resonance decay rate.

### Q51 [P]/[O] One firmware re-keys the slot its own handler just tore down

The generation-2 firmware's slot-end handler parks the pitch pair, forces the
loop bit, zeroes both ramp ports — and then **stores a new high byte over the
same pitch pair**. Under a wide activation rule ("any non-parked pitch
activates") that is an activation of a slot the host believes it has destroyed.

In the register capture of a full 174-second piece, **3 022** activations
open with a pitch of `0xF000` or above, which is **26.9 %** of every
activation on the machine. All come from one instruction. They hold
**15.8 %** of the slot capacity, the longest single hold runs **79.2 s**, and
**23** PCM fetches fall outside the wave's own bounds.
The re-keyed slot is then handed a live amplitude ramp by the host's own
periodic envelope service a few hundred microseconds later, and buzzes.
The generation-1 firmware, same stimulus: **0**, **0 %**, **0**.

`regport.md` §5.7.2 narrows the activation rule to `pitch[15:12] != 0xF`, which
removes it.

**[O] — what is not established.** Whether a **real** instrument of that
generation is silent here. The narrowing is a statement about the activation
gate that is consistent with the control ROM analysis and the register capture.
Nobody tested the gate on physical hardware. If a bench instrument buzzes at
the same timestamps, the narrowing is a fidelity regression and must be
reverted.
**Observation that would settle it:** the same piece on a bench instrument,
listened to at those timestamps.

### Q52 [C] Activation and the ramp registers: unobservable, and it matters anyway

Activation resets a slot's per-tick state. Whether it also clears the ramps'
increment and target **registers** cannot be told from the host, because the
host programs both ramps *before* writing the activating pitch (`regport.md`
§5.7.3).

The two choices are not interchangeable for an implementation:

* if activation clears them, the ramps must be **re-applied** after it, or the
  slot starts frozen and never raises a completion, and its envelope never
  advances past its first phase;
* if activation leaves them alone, re-applying them is harmless.

Re-applying is therefore the safe construction under either answer.

### Q53 [P] Status `0x00` decodes to slot 31, so an empty read is dangerous

The status byte `0x00` and the byte `0x20` decode to the **same** slot index,
31, in the slot-end class (`regport.md` §6.2.2). "Nothing pending" is not
carried by the encoding at all — it is carried by the interrupt line.

The host's handler is entered only on an interrupt, reads the status once, and
then checks whether the decoded slot is free: if slot 31 is free it returns
harmlessly, and if slot 31 is **busy** a `0x00` read tears it down.

**Rule.** The status port must never return `0x00` to a read the host actually
makes: the interrupt line must be asserted only while something is pending, and
must be inactive out of reset. Any rework of the port must preserve that
invariant.

### Q54 [C]/[O] Ordering of simultaneous completions

Two completions **of the same slot** must be delivered in the order raised: the
host keeps a phase counter per slot per class, and a reordered pair steps it
wrongly and audibly. Chronological delivery is the only ordering that cannot do
that, and nothing in the register capture reorders anything.

Ordering **across** slots is unobserved. Any order is consistent with the
register capture.

**Observation that would settle it:** arrange two slots to complete in the same
sample-tick and read the two status bytes.

### Q55 [O] Four identical groups of six registers, written once, meaning unknown

`R[320 + 16g] … R[325 + 16g]`, `g = 0…3`, always `00 00 00 80 FF FF`, written
only at initialisation, on both generations (`regport.md` §7.1).

Four identical groups on a part with 32 slots and a time-multiplexed output path
is consistent with four output sample-and-hold or time-slot groups; nothing else
proposed fits. A device that ignores them is correct for everything either host
firmware does.

**Observation that would settle it:** write a different pattern to one group on
a bench instrument and look for a change in the output timing or level of the
slots that group would serve.

---

## 13. Ramp-port and host-side divergences

### Q56 [P] Which ramp port carries the amplitude depends on the slot's class

The single largest interface trap. `regport.md` §5.2:

| | port 0 (`R[2s]`, `R[2s+1]`) | port 1 (`R[128+2s]`, `R[129+2s]`) |
| --- | --- | --- |
| PCM slot | **amplitude** | dead — written `00`/`00` once |
| generated-wave slot | **cutoff** | **amplitude** |

The control ROM analysis shows that the host selects the port at run time from
bit 7 of its own shadow of the `MODE` byte, at two separate call sites. Its
cutoff machine is hard-wired to port 0 at four sites and never collides,
because that machine is parked for a PCM slot. Munt has no ramp ports. Each
Munt partial owns one amplitude ramp and one cutoff ramp (`Partial.h` lines
73-74).

**Trap.** A front end that assumes "port 0 is always the cutoff ramp" silently
drops every PCM slot's amplitude envelope: PCM notes come out at whatever level
the slot's accumulator happened to hold, with no attack and no release. A front
end that assumes "port 0 is always the amplitude ramp" does the same to every
generated-wave slot's filter envelope.

### Q57 [P] Munt aborts a stolen slot differently from the control ROM

The control ROM analysis and the register capture give the control ROM's
column. Munt's column is `TVA::startAbort` (`TVA.cpp` lines 199-201).
`Partial::startAbort` calls it and starts no other ramp (`Partial.cpp` lines
414-417). The difference affects any comparison between the two:

| | the control ROM | Munt |
| --- | --- | --- |
| abort target | `0x00` | `0x40` |
| abort applies to | **both** ramp ports, unconditionally, port 1 first | the amplitude ramp only |
| increment | `0xFF` — descending, maximum rate | the same |

The register capture holds 36 such writes, which is 18 slot aborts in the
voice-stealing scenario, every one `0xFF`/`0x00` on both ports.

This is a host-side difference, not an interface difference — both arrive as
ordinary ramp writes and a front end just forwards them. It is here because a
level comparison against Munt will show a difference at every steal,
and the cause is not in the engine.

### Q58 [P] Munt's amplitude targets sit a constant offset above the control ROM's

Same stimulus, same three slots. Every amplitude ramp target Munt computes is
**exactly 16 higher** than the target the control ROM writes in the register
capture. The exception is a slot that is the lead of a `RING` (no-mix) pair,
where the two agree exactly.

The offset is the master-volume term. In the register capture the control ROM
takes master volume from a front-panel control parked at mid-scale. Munt's
default is full (`Synth.cpp` line 46, `DEFAULT_MASTER_VOLUME = 100`), and
Munt's master-volume table is in `Tables.cpp` lines 63-68. The exception is
Munt declining to apply the volume block to a no-mix ring pair. The register
capture shows the offset holds under change. A part-volume change moves Munt's
targets and the control ROM's targets by exactly the same −26, and the offset
stays 16 throughout.

A second, independent offset of **+8** separates the two machine generations at
the same control setting, because the generation-2 control store carries its own
master-volume table clamped to a maximum of 8. 16 units is a factor of two, so
the generations differ by 3.01 dB at the same nominal setting. Munt holds a
table of that kind, compiled out (`Tables.cpp` lines 49-62). Munt's comment
says it is "Based on a table found by Mok in the LAPC-I control ROM" and that
it "matches the MT-32 table, but with the values clamped to a maximum of 8".

**Not an interface difference.** It is here so that an implementer who finds
their amplitude targets 16 below Munt's does not go looking for a bug
in the register map. It also gives a free bring-up check. With the interface
right, the control ROM's targets sit exactly 16 below Munt's for an
ordinary slot and equal for a no-mix ring lead.

---

---

## 14. Index

| id | where it lives | tag | one line |
| --- | --- | --- | --- |
| Q01 | `math-wg.md` §2.2 | [P] | the log domain runs the wrong way round, and its maximum is silence |
| Q02 | `math-wg.md` §3.1 | [P] | the antilog table has a phantom entry one below index 0 |
| Q03 | `math-wg.md` §2.4 | [P] | the antilog can never reach full scale |
| Q04 | `math-wg.md` §3.2 | [P] | the log-sine table's first entry is a clamp, and its last eight are zero |
| Q05 | `math-wg.md` §3.2 | [P] | falling quarters complement the index; every read is scaled |
| Q06 | `math-wg.md` §10.1 | [P] | a stored playback sample of 0x0000 or 0x8000 is exactly silent, and the offset is 32787 |
| Q07 | `math-wg.md` §6.3 | [P] | pulse-width codes 0..128 are indistinguishable |
| Q08 | `math-wg.md` §6.4 | [P] | at or below the cutoff midpoint the square wave is a pure sine |
| Q09 | `math-wg.md` §5 | [P] | bit 0 of the synth phase accumulator is dead |
| Q10 | `math-wg.md` §6.5 | [P] | the segment product truncates both operands, and the resonance position is a half-period counter |
| Q11 | `math-wg.md` §8.4 | [P] | the resonance sine notches out at its own peak |
| Q12 | `math-wg.md` §8.2 | [P] | the resonance decays faster on the negative half |
| Q13 | `math-wg.md` §8.3 | [P] | the two resonance windows use different shifts |
| Q14 | `math-wg.md` §8.4 | [P] | below the cutoff midpoint the resonance is killed by a bare constant |
| Q15 | `math-wg.md` §9 | [P] | the sawtooth cosine is taken from the raw phase, added without wrapping, and applied to both components |
| Q16 | `math-wg.md` §4 | [P] | the geometry a tick uses was computed on the previous tick |
| Q17 | `math-wg.md` §10.4 | [P] | the loop wrap subtracts the length exactly once — a short loop played fast runs away |
| Q18 | `math-wg.md` §10.3 | [P] | only the second playback tap is bounds-checked |
| Q19 | `math-wg.md` §10.2 | [P] | the blend factor is seven bits, and disabling interpolation droops instead of holding |
| Q20 | `math-wg.md` §11 | [P] | note start does not clear the output log words |
| Q21 | `math-ramp.md` §3.1 | [P] | increment 0x00 freezes the ramp; increment 0x80 does not |
| Q22 | `math-ramp.md` §4 | [P] | the increment's rounding constant is added after the exponent shift |
| Q23 | `math-ramp.md` §5.3 | [P] | the ramp's overflow and underflow guards snap to the target, not to a rail |
| Q24 | `math-ramp.md` §3.3 | [P] | a new command discards a completion that has not been read |
| Q25 | `math-ramp.md` §6.1 | [P] | a completed ramp that is never rewritten interrupts every eight ticks, forever |
| Q26 | `math-ramp.md` §5 | [P] | the accumulator is frozen while a completion counts down |
| Q27 | `math-ramp.md` §4 | [P] | only the low three bits of the rate code reach the antilog table |
| Q28 | `math-ramp.md` §5.2 | [P] | a target on the wrong side of the accumulator completes on the first tick |
| Q29 | `math-wg.md` §12.1 | [P] | amplitude ramp value 0 is digital silence, and full scale is unreachable |
| Q30 | `math-wg.md` §12.2 | [P] | the cutoff word is clamped at 240, and playback partials never present one |
| Q31 | `math-wg.md` §13 | [P] | the two synth components are summed in the linear domain, and the sum exceeds 13 bits |
| Q32 | `math-wg.md` §13 | [P] | the playback blend's shift is arithmetic, with floor rounding |
| Q33 | `math-wg.md` §10.4 | [P] | a one-shot partial's final sample is computed and then discarded |
| Q34 | `engine.md` §2.1 | [P] | Munt pairs any two slots; the control ROM pairs only neighbours |
| Q35 | `engine.md` §3.3.2 | [O] | two independent voices sharing one pair: own pans or the lead's? |
| Q36 | `regport.md` §4.1.5 | [O] | there is no ring-enable bit in the window |
| Q37 | `regport.md` §4.1.5, `engine.md` §3.3 | [P] | in class SUM the lead slot's output-suppress bit is not consulted |
| Q38 | `engine.md` §3.4.4 | [P] | a no-mix ring pair is silent the moment its follow slot dies |
| Q39 | `engine.md` §3.5.4 | [P] | the PCM follow restriction is enforced twice; only the combiner's read matters |
| Q40 | `engine.md` §3.4.2 | [P] | ring modulation wraps in three places and saturates in none |
| Q41 | `engine.md` §4.3 | [P] | the accumulator saturates asymmetrically, per add, in slot order |
| Q42 | `engine.md` §4.3.4 | [P] | the negative accumulator rail is reachable, and the rails differ at the pins |
| Q43 | `engine.md` §4.2 | [P] | the pan legs invert on slot index bit 2 |
| Q44 | `engine.md` §5.2.3 | [O] | a ring pair with disagreeing reverb-send flags |
| Q45 | `regport.md` §6.3.1 | [P] | the slot-end event is terminal |
| Q46 | `engine.md` §6.3 | [P] | the output conditioning folds; it does not clip |
| Q47 | `engine.md` §6.3 | [P] | generation 2 adds one LSB to every negative in-range sample |
| Q48 | `engine.md` §6.5 | [P] | generation 2 puts the fold inside the reverb; generation 1 after it |
| Q49 | `regport.md` §3.3 | [C]/[O] | a two-lane register's commit point is not proven |
| Q50 | `regport.md` §4.2.1 | [C] | the resonance byte carries the same value twice |
| Q51 | `regport.md` §5.7.2 | [P]/[O] | one firmware re-keys the slot its own handler tore down |
| Q52 | `regport.md` §5.7.3 | [C] | activation and the ramp registers: unobservable, and it matters |
| Q53 | `regport.md` §6.2.3 | [P] | status 0x00 decodes to slot 31 |
| Q54 | `regport.md` §6.4.5 | [C]/[O] | ordering of simultaneous completions |
| Q55 | `regport.md` §7.1 | [O] | four identical global groups, meaning unknown |
| Q56 | `regport.md` §5.2 | [P] | which ramp port carries the amplitude depends on the slot's class |
| Q57 | `regport.md` §5.1.1 | [P] | Munt aborts a stolen slot differently from the control ROM |
| Q58 | — (host-side) | [P] | Munt's amplitude targets sit a constant offset above the control ROM's |

---

## 15. Tally

58 entries: **50 [P]**, 4 [C]-primary, 4 [O]-primary.

| group | entries | [P] | [C] | [O] |
|---|---:|---:|---:|---:|
| §1 – §7, the per-partial datapath | Q01 – Q33 | 33 | 0 | 0 |
| §8 – §13, the engine and the host interface | Q34 – Q58 | 17 | 4 | 4 |
| **total** | | **50** | **4** | **4** |

Three entries carry a **secondary** tag on part of their content, and the
heading shows both: Q49 ([C]/[O]), Q51 ([P]/[O]) and Q54 ([C]/[O]).

Four entries in the first group carry a secondary qualification inside their
text rather than in the heading, and the behaviour each documents is proven as
written: Q10 (the multiplier's operand widths, [C]), Q11 (whether the silicon
wraps or clamps, [O]), Q30 (the exact ceiling value 240, [C]) and Q19 (the
blend factor's seven-bit width, [C]).

Where an entry is [O], the corpus still records **one** behaviour — the one
this specification adopts — and `vectors/README.md` §8 names each case that
does so. An [O] tag says the silicon is unsettled, never that an implementation
is free: implement what the entry tells you and the vectors confirm.
