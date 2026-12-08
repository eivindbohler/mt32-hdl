<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# L1 — The per-partial hardware ramp units (LA32)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), files `LA32Ramp.cpp` and `Tables.cpp`. "Munt"
below means that code. Where the text cites captures or sample analysis, it
repeats a statement by Munt's authors in a Munt comment. Nobody checked any
statement here against physical hardware. `BUNDLE-README.md` gives the full
statement.

Normative. Every equation below is bit-exact. A program compared each
equation with the output of Munt's code, over **all 256 increment codes in
both directions** and the full set of arrival, overshoot, freeze and re-arm
cases. Claim tags
`[R-nn]` name the check that covers each statement; §10 is the ledger.
Confidence tags `[P]` / `[C]` / `[O]` carry their bundle meanings.

This is the contract a control program actually drives. It is the only part of
a partial that moves on its own: everything else in `math-wg.md` is a pure
function of the values presented to it each sample-tick.

---

## 1. What a ramp unit is

Every partial owns **two** independent ramp units:

| unit | drives | consumed by |
|---|---|---|
| amplitude ramp | the partial's loudness | `math-wg.md` §12.1 |
| cutoff-modifier ramp | the partial's filter cutoff | `math-wg.md` §12.2 |

A ramp unit is a linear interpolator with a completion interrupt. The control
processor writes a **target** and an **increment**; the unit walks its
internal accumulator toward the target at the rate the increment encodes,
snaps exactly onto the target when it arrives, and raises an interrupt a fixed
number of sample-ticks later. The control processor's interrupt handler then
writes the next segment. That handshake is how an entire amplitude or filter
envelope is played out with the control processor touching the chip only once
per segment.

The two units are identical. Nothing distinguishes them except what consumes
their output; a cutoff ramp on a playback-mode partial is simply never read.

---

## 2. Register contract

A ramp unit is programmed by one **command**: an ordered pair of bytes.

```
RTGT   u8    target level, 0..255
RINC   u8    RINC[7]   = direction: 0 = ascending, 1 = descending
             RINC[6:0] = rate code, 0..127
```

Writing the pair is a single atomic event from the datapath's point of view —
"start a ramp". It is the only write a control program makes to a ramp unit.
There is no separate go bit, no enable, and no way to write the accumulator
directly. `[R-01] [C]`

The **starting point of a ramp is wherever the accumulator already is.** In
normal use that is the target of the previous command, but nothing enforces
it: a command issued mid-flight simply redirects from the current position.
`[R-01] [P]`

Internal state, per unit:

| name | width | reset value | meaning |
|---|---|---|---|
| `RC` | u26 | 0 | the accumulator; `0 .. 255·2^18 = 66 846 720` |
| `RT` | u26 | 0 | the latched target, `RTGT << 18` |
| `RI` | u19 | 0 | the decoded step per sample-tick, `0 .. 480 769` |
| `RDN` | 1 | 0 | direction latch |
| `RCD` | u3 | 0 | completion countdown |
| `RIF` | 1 | 0 | completion-interrupt latch |

`RC` is the unit's only output. It is an 8.18 fixed-point level: the top eight
bits are the level the control processor programmed, the bottom eighteen are
the sub-level interpolation. `[R-02] [P]`

---

## 3. What a command does

```
on write of (RTGT, RINC):
    if RINC == 0:
        RI = 0
    else:
        e  = RINC AND 0x7F
        RI = ( ( ( 8191 - ALOG[ (~(e << 6)) & 511 ] ) << (e >> 3) ) + 64 ) >> 9

    RDN = RINC[7]
    if RDN:  RI = RI + 1

    RT  = RTGT << 18
    RCD = 0
    RIF = 0
```

`ALOG` is the antilog table of `math-wg.md` §3.1 — **the same physical table
the wave generator reads.** `[R-03] [P]`

Four things in that sequence are load-bearing.

### 3.1 The zero test is on the whole byte, the decode on seven bits

`RINC == 0` tests all eight bits. The decode then uses only the low seven.
So code `0x00` freezes the unit, while code `0x80` — the same rate code with
the direction bit set — is a perfectly ordinary, very slow *descending* ramp.
They are not the same command and must not be folded together.
`[R-04] [P]` (`quirks.md` Q21)

### 3.2 The descending bias is unconditional

The `+1` is applied whenever the direction bit is set, including when the rate
code is zero. So `RI(descending, e) = RI(ascending, e) + 1` for every `e`, and
a descending ramp is always very slightly faster than the ascending ramp with
the same rate code. Munt's authors derived this from sample analysis. Their
comment on the increment in `LA32Ramp.cpp` (`startRamp`) reads "CONFIRMED:
From sample analysis, descending increments are slightly faster".
`[R-05] [P]`

Because the ascending decode of `e = 0` is 8 and the freeze is a separate
case, the slowest ramp the unit can actually run is the descending
`RINC = 0x80`, at 9 units per sample-tick. `[R-05] [P]`

### 3.3 The command clears a pending completion

`RCD = 0` and `RIF = 0` are part of the write. A completion that was counting
down, or one that has already latched and not yet been read, is **discarded**.
A control program that writes a new segment before reading the interrupt loses
the interrupt entirely. `[R-06] [P]` (`quirks.md` Q24)

### 3.4 `RC` is not touched

No part of a command modifies the accumulator. `[R-01] [P]`

---

## 4. The increment decode in detail

The decode is a **floating-point unpack with a three-bit mantissa and no
interpolation**:

```
e = RINC[6:0]
mantissa m = e[2:0]          exponent x = e[6:3]
index      = (~(e << 6)) & 511  =  511 - (m << 6)
base       = 8191 - ALOG[index]
RI         = ( (base << x) + 64 ) >> 9      ( +1 if descending )
```

Only the **low three bits** of the rate code reach the table, so the decode
touches exactly eight of the 512 antilog entries:

| `m` | index | `base` |
|---|---|---|
| 0 | 511 | 4096 |
| 1 | 447 | 4467 |
| 2 | 383 | 4871 |
| 3 | 319 | 5312 |
| 4 | 255 | 5793 |
| 5 | 191 | 6317 |
| 6 | 127 | 6889 |
| 7 | 63 | 7512 |

`[R-07] [P]`

The result approximates `2^((e + 24)/8) + 0.125`. The `+ 64` before the
`>> 9` is a **round-to-nearest at the ninth bit**, and it is applied *after*
the exponent shift, not before — so at large exponents it is a fraction of an
LSB and at `e < 8` it dominates. Applying it *before* the shift instead
changes the step at **102 of the 127 non-frozen rate codes**; dropping it and
truncating changes 3. `[R-07] [P]`
(`quirks.md` Q22)

`RI` is exactly monotonic non-decreasing in `e`, and its full range is
0 (frozen) or 8 .. 480 768 ascending, 9 .. 480 769 descending. Nineteen bits
are needed and sufficient. `[R-07] [P]`

### 4.1 Rate table

Full traverse = the time to walk the accumulator across its whole
`0 .. 66 846 720` range at 32 000 sample-ticks per second.

| `e` | `RI` asc | `RI` desc | full traverse (ticks) | (seconds) |
|---|---|---|---|---|
| 0 | 0 (frozen) | 9 | — / 7 427 414 | — / 232.1 |
| 1 | 8 | 9 | 8 355 840 | 261.1 |
| 2 | 9 | 10 | 7 427 414 | 232.1 |
| 8 | 16 | 17 | 4 177 920 | 130.6 |
| 16 | 32 | 33 | 2 088 960 | 65.3 |
| 24 | 64 | 65 | 1 044 480 | 32.6 |
| 32 | 128 | 129 | 522 240 | 16.3 |
| 40 | 256 | 257 | 261 120 | 8.16 |
| 48 | 512 | 513 | 130 560 | 4.08 |
| 56 | 1 024 | 1 025 | 65 280 | 2.04 |
| 64 | 2 048 | 2 049 | 32 640 | 1.02 |
| 72 | 4 096 | 4 097 | 16 320 | 0.510 |
| 80 | 8 192 | 8 193 | 8 160 | 0.255 |
| 88 | 16 384 | 16 385 | 4 080 | 0.128 |
| 96 | 32 768 | 32 769 | 2 040 | 0.0638 |
| 104 | 65 536 | 65 537 | 1 020 | 0.0319 |
| 112 | 131 072 | 131 073 | 510 | 0.0159 |
| 120 | 262 144 | 262 145 | 255 | 0.00797 |
| 127 | 480 768 | 480 769 | 139 | 0.00434 |

Every eighth rate code is an exact power of two, and the seven codes between
them are the seven mantissa steps. `[R-07] [P]`

---

## 5. The per-sample-tick recurrence

Evaluated once per sample-tick per unit, before the wave generator consumes
`RC`.

```
if RCD > 0:
    RCD = RCD - 1
    if RCD == 0:  RIF = 1
    -- and NOTHING else: RC does not move on a countdown tick

else if RI != 0:
    if RDN:                                        -- descending
        if RI > RC:
            RC = RT ;  RCD = 7                     -- (a) underflow guard
        else:
            RC = RC - RI
            if RC <= RT:  RC = RT ;  RCD = 7       -- (b) arrival
    else:                                          -- ascending
        if (66846720 - RC) < RI:
            RC = RT ;  RCD = 7                     -- (c) overflow guard
        else:
            RC = RC + RI
            if RC >= RT:  RC = RT ;  RCD = 7       -- (d) arrival

-- RC is presented to the wave generator here
```

`[R-08] [P]`

`66 846 720` is `255 << 18`, the accumulator ceiling. Note that it is *not*
2^26 − 1: the accumulator's usable range stops at the top programmable level.

### 5.1 Every exit snaps to the target

All four branches that finish a ramp assign `RC = RT`. There is no case in
which the accumulator stops one step short, overshoots and stays overshot, or
saturates at the ceiling. **The accumulator's value is exactly `RTGT << 18`
from the arrival tick onward.** `[R-09] [P]`

### 5.2 Wrong-side targets complete on the first tick

The direction bit is not a hint, it is the only thing that chooses a branch;
the target is not consulted to pick a direction. So a command whose target is
on the wrong side of the accumulator completes on its very first tick:

- ascending with `RT <= RC`: branch (d) fires immediately — `RC` jumps
  **down** to the target;
- descending with `RT >= RC`: branch (b) fires immediately — `RC` jumps
  **up** to the target.

This is the intended way to set a level instantly: pick either direction, aim
at the target, and take the interrupt seven ticks later. `[R-10] [P]`

### 5.3 The guards snap to the target, not to the rail

Branches (a) and (c) exist to stop the accumulator wrapping. They do **not**
clamp at 0 or at the ceiling — they assign the target, exactly as an arrival
does. The reachable consequence is branch (a): a descending ramp whose
accumulator is smaller than one step lands on the target even when the target
is far *above* it. From `RC = 0`, the command `(RTGT = 255, RINC = 0x80)`
puts the accumulator at maximum on the next tick. `[R-11] [P]`
(`quirks.md` Q23)

### 5.4 A frozen unit is completely inert

With `RI = 0` — that is, `RINC = 0x00` — the accumulator never moves, no
arrival is ever detected, and no interrupt is ever raised, whatever the
target. A frozen unit holds its accumulator indefinitely and the target byte
is dead. This is how a control program parks a partial at a level.
`[R-12] [P]`

---

## 6. Completion, and the interrupt protocol

```
TDONE = 7 sample-ticks
```

On the tick a ramp arrives, `RCD` is loaded with `TDONE`. The following seven
ticks each decrement it; on the seventh, `RIF` latches.

- The interrupt is therefore observable on tick **A + 7**, where A is the
  arrival tick. `[R-13] [P]`
- **During the countdown the accumulator is frozen** — the countdown branch
  returns before the movement logic. This is invisible while the ramp is at
  its target, and it is the reason §5's countdown branch is written first.
  `[R-13] [P]`
- `RIF` is a **latch cleared by reading it**. Reading returns the latched
  value and clears it in the same access. `[R-14] [P]`

### 6.1 A completed ramp re-arms forever

Nothing disarms the unit on arrival. Once the countdown has expired, the very
next tick takes the movement branch again, immediately re-detects arrival
(the accumulator is sitting exactly on the target and the step is non-zero),
and reloads the countdown. So:

```
tick A       arrival, RCD = 7
tick A+7     RIF = 1
tick A+8     re-arrival, RCD = 7
tick A+15    RIF = 1
...
```

**A completed ramp that is never rewritten raises a completion interrupt every
8 sample-ticks, forever** — 4000 interrupts per second per ramp. The
accumulator stays pinned to the target the whole time, so the *audible* result
is a held level; the visible result is a repeating interrupt.
`[R-13] [P]` (`quirks.md` Q25)

In normal operation this never manifests, because the control processor
answers the first interrupt by writing the next segment, which clears the
countdown (§3.3). It manifests the moment a control program takes an interrupt
and decides to do nothing.

The only way to stop the repetition without moving the level is to rewrite the
command with `RINC = 0x00`, which freezes the unit at wherever the accumulator
is (§5.4).

### 6.2 What the delay is, and is not

`TDONE = 7` is the constant `INTERRUPT_TIME` in Munt's `LA32Ramp.cpp`. It is
Munt's simulation of the control processor's latency in handling the
completion interrupt. Munt's comment above the constant reads:

> We simulate the delay in handling "target was reached" interrupts by waiting
> this many samples before setting interruptRaised.
> FIXME: This should vary with the sample rate, but doesn't.
> SEMI-CONFIRMED: Since this involves asynchronous activity between the LA32
> and the 8095, a good value is hard to pin down.
> This one matches observed behaviour on a few digital captures I had handy,
> and should be double-checked. We may also need a more sophisticated delay
> scheme eventually.

In particular:

- The delay is a fixed number of sample-ticks in Munt's code. The comment
  says it "should vary with the sample rate, but doesn't".
- The comment says the delay "involves asynchronous activity between the LA32
  and the 8095", so the delay in hardware may not be a constant.
- The comment places the delay in the handling of the interrupt, not in the
  ramp unit. The class notes at the top of `LA32Ramp.cpp` say "Once the ramp
  target value has been hit, the LA-32 raises an interrupt."

`[O]`. Implement 7, and keep it a parameter. The vectors were generated with
7, so changing it changes the vectors. `[R-13]`

---

## 7. Reset state

A reset — as distinct from a command — puts a unit in

```
RC = 0 ,  RT = 0 ,  RI = 0 ,  RDN = 0 ,  RCD = 0 ,  RIF = 0
```

which is a frozen unit sitting at level 0. For the amplitude ramp that is
**digital silence** and not merely a low level: an amplitude accumulator of 0
composes to an amplitude word whose log term alone exceeds the silence code
(`math-wg.md` §12.1). For the cutoff ramp it is the base cutoff with no
modifier. `[R-02] [P]`

A partial is reset before every note start, so every note begins with both
accumulators at zero and both units frozen. The control processor's first act
on a new note is therefore always a command; there is no "resume".
`[R-02] [C]`

---

## 8. Worked micro-vectors

### 8.1 Immediate set, then the repeating completion

`reset`, then command `(RTGT = 1, RINC = 0x7F)` — ascending at the maximum
rate to level 1.

```
 tick |     RC     RCD  RIF(read)
    1 |  262144     7      0        arrival on the first tick (one step overshoots)
    2 |  262144     6      0
  ... |
    7 |  262144     1      0
    8 |  262144     0      1        <-- interrupt, A+7
    9 |  262144     7      0        <-- re-armed
   16 |  262144     0      1
   24 |  262144     0      1        ... every 8 ticks thereafter
```

`[R-08] [R-13] [P]`

### 8.2 The wrong-side descending command

`reset` (so `RC = 0`), then command `(RTGT = 255, RINC = 0x80)` — the slowest
descending ramp, aimed at maximum.

```
before | RC =        0   RT = 66846720   RI = 9   RDN = 1
tick 1 | RC = 66846720                            RCD = 7
```

One step is larger than the accumulator, so the underflow guard fires and the
accumulator lands on the target — at the top of its range, having been
commanded to descend. `[R-11] [P]`

### 8.3 Freeze versus slow descent

```
command (255, 0x00) from RC = 0 :   RC = 0, 0, 0, ...        frozen forever
command (255, 0x80) from RC = 0 :   RC = 66846720 on tick 1  (§8.2)
```

The two commands differ in one bit and share a rate code. `[R-04] [P]`

### 8.4 A cancelled completion

```
reset ; command (1, 0x7F)
tick 1 : arrival,  RCD = 7
tick 2 : RCD = 6
tick 3 : RCD = 5
command (2, 0x7F)            -->  RCD = 0, RIF = 0, RT = 524288
tick 4 : arrival,  RCD = 7
tick 11: RIF = 1
```

The first completion is never seen. `[R-06] [P]`

---

## 9. What is not settled

**[O] `TDONE = 7`** — §6.2. The single largest open question in this document.
The value is Munt's `INTERRUPT_TIME`, which Munt's comment marks FIXME and
SEMI-CONFIRMED.

**[C] The atomicity of a command (§2).** The datapath sees a target and an
increment arrive together. Whether the two bytes are separately addressable
and which one commits the pair is host-interface territory and belongs to the
engine chunk; nothing in this document depends on the answer.

**[C] Accumulator values *during* a ramp (§5).** Munt's comment on the
increment decode in `LA32Ramp.cpp` (`startRamp`) reads "CONFIRMED: From sample
analysis, this appears to be very accurate." The class notes at the top of the
same file list two things under "We haven't fully explored". The first is
"Values when ramping between levels (though this is probably correct)". The
second is "Transition timing (may not be 100% accurate, especially for very
fast ramps)". The intermediate
trajectory at the very fastest rate codes — where a whole traverse takes 139
sample-ticks — is corroborated rather than isolated: at those rates only a
handful of intermediate values exist and each is visible for one tick.

**[C] The `+1` descending bias (§3.2).** Munt's comment in `LA32Ramp.cpp`
(`startRamp`) reads "CONFIRMED: From sample analysis, descending increments
are slightly faster". The comment gives no size for the difference and names
no mechanism. Munt's code adds one to the decoded step.

**Not covered here:** how a command reaches the unit over the host bus, how
the interrupt reaches the control processor, and how completion interrupts
from 64 ramp units are aggregated or prioritised. All of that is the engine
chunk's subject. This document specifies one unit's behaviour given that a
command arrived and that someone reads the latch.

---

## 10. Claim ledger

| tag | claim | confidence |
|---|---|---|
| R-01 | command semantics: target + increment, accumulator untouched, ramps start from wherever the accumulator is | [P]; [C] on the write being one atomic event |
| R-02 | internal state inventory, widths, and reset values | [P]; [C] on reset preceding every note |
| R-03 | the increment decode shares the wave generator's antilog table | [P] |
| R-04 | `RINC = 0x00` freezes; `RINC = 0x80` is a slow descent | [P] |
| R-05 | the descending `+1` bias, applied for every rate code | [P] |
| R-06 | a command clears a pending or latched completion | [P] |
| R-07 | the full decode: 3-bit mantissa, 4-bit exponent, eight table entries, `+64` rounding after the shift, monotonicity, 19-bit range — all 256 codes | [P] |
| R-08 | the per-tick recurrence, all four branches | [P] |
| R-09 | every completion path snaps exactly onto `RTGT << 18` | [P] |
| R-10 | wrong-side targets complete on the first tick, in either direction | [P] |
| R-11 | the underflow / overflow guards snap to the target, not to a rail | [P] |
| R-12 | a frozen unit never moves and never interrupts | [P] |
| R-13 | completion at A+7, accumulator frozen during the countdown, re-arm every 8 ticks | [P] on the mechanism; [O] on the value 7 |
| R-14 | the completion latch is cleared by reading it | [P] |
