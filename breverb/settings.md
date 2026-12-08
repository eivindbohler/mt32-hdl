<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# settings.md — BReverb settings tables (B3)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), file `BReverbModel.cpp`. Every table value
below is transcribed from the settings tables in that file. "Munt" below means
that code. §1.3 quotes what Munt's authors say about the origin of the
numbers. Nobody checked any statement here against physical hardware.
`BUNDLE-README.md` gives the full statement.

Normative. This document supplies **every number** the BReverb device uses:
the ring lengths, the filter factors, the entrance output amplitude, the
output tap positions, the feedback-factor tables, the dry-amp and wet-level
tables, the mode-3 tap-position tables and its feedback selector — for **both**
settings sets, all four modes.

It is the third document of the bundle. `math-elements.md` owns the arithmetic
and `topology.md` owns the dataflow; both name the quantities below
symbolically and defer their values here. This document introduces **no new
operation and no new dataflow**. Where it states a relation between numbers
(§10) that relation is a derived observation about the tables, not a rule the
device evaluates at run time.

**Not** covered here: the arithmetic (`math-elements.md`), the tick order and
tap timing (`topology.md`), the anomaly ledger (`quirks.md`), and anything
about the surrounding machine (the port-contract document).

Claim tags are as in the other two documents:

| tag | meaning |
| --- | --- |
| `[R]` | reference-exact. Transcribed from Munt's `BReverbModel.cpp`. Not checked against physical hardware. |
| `[D]` | derived. A proved consequence of one or more `[R]` claims, such as a sum, a bound or an equality between two tabulated numbers. It adds no assumption. Not checked against physical hardware. |
| `[O]` | open. Munt's `BReverbModel.cpp` does not determine it. The text says what an implementation must choose. Not checked against physical hardware. |

Claim ids `[S-nn]` index the ledger in §12, in the same scheme as
`math-elements.md`'s `[E-nn]` and `topology.md`'s `[T-nn]`.

---

## 1. The two settings sets

**1.1 `[R]`** (S-01) The device carries two complete, independent settings
sets, per `math-elements.md` §1.3:

| set | persona | this document's short name |
| --- | --- | --- |
| the older set | MT-32 | **MT-32 set** |
| the newer set | CM-32L / LAPC-I | **CM-32L set** |

The topology, the arithmetic, the tick order, the tap timing and the parameter
application logic are **bit-for-bit identical** between them. Only the numbers
in this document differ. Which set is in force is a persona property fixed
before any audio is processed; it is not a run-time parameter and it never
changes mid-stream.

**1.2 `[R]`** (S-01) The four modes are numbered 0–3 by the `mode` parameter of
`topology.md` §1.2. Their conventional names — mode 0 *room*, mode 1 *hall*,
mode 2 *plate*, mode 3 *tap delay* — are informative labels only; nothing in
this bundle depends on them. Mode 3 is the tap-delay topology of
`topology.md` §2.2; modes 0–2 are the series-parallel topology of §2.1.

**1.3 `[R]`** (S-01) All numbers below are transcribed from Munt's
`BReverbModel.cpp`, the integer, non-precise renderer. Munt's comments state
the origin of the numbers. The comment at the head of the file says "Analysing
of state of reverb RAM address lines gives exact sizes of the buffers of
filters used" (lines 25 to 27). The comment above each of the two settings
sets says "Found by tracing reverb RAM data lines (thanks go to Lord_Nightmare
& balrog)" (lines 57 to 58 and 126 to 127). This project did not repeat that
tracing. The numbers were also compared with an earlier SystemVerilog port of
Munt's `BReverbModel`. That port derives from Munt, so the comparison is not
independent evidence for any number. §9.4 records every discrepancy the
comparison found, each resolved in favour of Munt's code.

**1.4** Every quantity in this document is named by the plain name and the
symbol its table column gives — `N_ap[j]`, `N_ent`, `N_c[i]`, `N_td`, `F_ent`,
`F_c[i]`, `F_td`, `A_ent`, `P_L[k]`, `P_R[k]`, `FB(i, t)`, `TAPL(t)`,
`TAPR(t)`, `TAPFB(sel)`, `DRY(idx)` and `WET(v)` — exactly as `topology.md`
§2.3 introduces them. There is no second naming scheme to reconcile: those
symbols are this bundle's own and all five documents use them identically.

---

## 2. The length-presentation convention — READ THIS FIRST

`topology.md` §3.1.2 and §4.2.1 both flag that some ring lengths carry a unit
delay constant, and both require this document to say which of the two forms it
tabulates. This section is that statement, and it is the single most likely
place for a competent implementer to introduce a one-sample error.

**2.1 `[R]`** (S-02) **This document tabulates the ALLOCATED length `N` — the
constants are ALREADY SUMMED IN.** Every number in a "length" column of §3,
§4 and §6 is the number of `s16` cells the ring holds and the modulus its
index wraps at. It is the number to pass to a memory allocator and the `N` of
`math-elements.md` §3.

> **Do not add `Δ_proc`, `Δ_fb` or `Δ_add` to any length in this document.**
> They are in there already.

**2.2 `[R]`** (S-02) The **nominal** lengths — the lengths before the
constants — appear in this document in exactly two places: the "nominal `D`"
columns of §3.1 and §6.1. Those columns are **informative provenance only**.
They exist so the reader can see where the allocated number came from, and so
the delay-constant budget of `topology.md` §4.2 is auditable. Nothing consumes
them.

**2.3 `[D]`** (S-02) The relations, restated for audit:

```
N_ent  =  D_ent + Δ_proc                    =  D_ent + 1      (modes 0–2)
N_td   =  D_td + Δ_fb + Δ_proc + Δ_add      =  D_td + 3       (mode 3)
N_ap[j] , N_c[i]  are nominal — they carry no constant at all
```

In Munt's code `Δ_proc` is `PROCESS_DELAY`, `Δ_fb` is `MODE_3_FEEDBACK_DELAY`
and `Δ_add` is `MODE_3_ADDITIONAL_DELAY`, each equal to 1 (`BReverbModel.cpp`,
lines 35 to 38). Munt's tables write each sum out, for example
`705 + PROCESS_DELAY` for the CM-32L mode-0 entrance.

**2.4 `[R]`** (S-02) **Tap positions are the opposite convention: they are
NOMINAL and the constants ARE added at the use site.** Every entry of the
`P_L`, `P_R`, `TAPL` and `TAPR` tables is the bare position. `topology.md`
§3.6.1 and §4.2.2 state the offsets actually read, and those add the constants:

```
modes 0–2   oL1 reads offset  P_L[0] − 1     (a timing artefact, NOT a delay
                                              constant — topology.md §3.6.2)
            the other five read P_L[1..2], P_R[0..2]  unmodified
mode 3      feedback reads    T_R + Δ_fb   = T_R + 1
            left output reads T_L + Δ_out  = T_L + 2
            right output reads T_R + Δ_out = T_R + 2
```

So mode 3's constants appear **twice** — once folded into `N_td` in this
document's table, once added to the offsets at the use site — and both
occurrences are real (`topology.md` §4.2.3). The `−1` on `oL1` is **not** a
third constant; it is the pre-step read's offset adjustment and it has no
counterpart in any length.

**2.5 `[D]`** (S-02) A conformance self-check an implementation can run at
build time, from this document's numbers alone:

```
mode 3:   max(TAPR) + Δ_out  ==  N_td − 1        16000 + 2 == 16002
          max(TAPR) + Δ_fb   ==  N_td − 2        16000 + 1 == 16001
```

If either fails, a constant has been added twice or dropped.

---

## 3. Modes 0–2: lengths

Seven rings per mode (`topology.md` §3.1.1): three allpasses, one entrance
delay, three combs. All values are cell counts of `s16` storage.

### 3.1 MT-32 set — lengths

**3.1.1 `[R]`** (S-03)

| mode | `N_ap[0]` | `N_ap[1]` | `N_ap[2]` | `N_ent` (allocated) | *nominal `D_ent`* | `N_c[1]` | `N_c[2]` | `N_c[3]` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 994 | 729 | 78 | **576** | *575* | 2040 | 2752 | 3629 |
| 1 | 1324 | 809 | 176 | **962** | *961* | 2619 | 3545 | 4519 |
| 2 | 969 | 644 | 157 | **117** | *116* | 2259 | 2839 | 3539 |

### 3.2 CM-32L set — lengths

**3.2.1 `[R]`** (S-04)

| mode | `N_ap[0]` | `N_ap[1]` | `N_ap[2]` | `N_ent` (allocated) | *nominal `D_ent`* | `N_c[1]` | `N_c[2]` | `N_c[3]` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 994 | 729 | 78 | **706** | *705* | 2349 | 2839 | 3632 |
| 1 | 1324 | 809 | 176 | **962** | *961* | 2619 | 3545 | 4519 |
| 2 | 969 | 644 | 157 | **117** | *116* | 2259 | 2839 | 3539 |

**3.2.2 `[D]`** (S-04) The allpass lengths are identical between the two sets
in all three modes, and modes 1 and 2 have identical lengths throughout. Mode 0
is the only mode whose lengths differ between the sets, and there all four of
its entrance-and-comb lengths differ.

**3.2.3 `[D]`** (S-04) The shortest ring anywhere in modes 0–2 is mode 2's
entrance at 117 cells; the longest is mode 1's comb 3 at 4519. Mode 2's
entrance ring is short enough that a vector must run at least 234 ticks to lap
it twice (`topology.md` §8 vector 1).

---

## 4. Modes 0–2: filter factors, entrance amp, output taps

All factors are `u8` in units of 1/256, applied by the scaled multiply
(`math-elements.md` §4.1). All tap positions are nominal offsets, per §2.4.

### 4.1 MT-32 set — factors and taps

**4.1.1 `[R]`** (S-05)

| mode | `F_ent` | `F_c[1]` | `F_c[2]` | `F_c[3]` | `A_ent` |
| --- | --- | --- | --- | --- | --- |
| 0 | 0xB0 | 0x60 | 0x60 | 0x60 | 0x80 |
| 1 | 0x90 | 0x60 | 0x60 | 0x60 | 0x80 |
| 2 | **0x00** | 0x60 | 0x60 | 0x60 | 0x80 |

**4.1.2 `[R]`** (S-05)

| mode | `P_L[0]` (comb 1) | `P_L[1]` (comb 2) | `P_L[2]` (comb 3) | `P_R[0]` (comb 1) | `P_R[1]` (comb 2) | `P_R[2]` (comb 3) |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | 2040 | 687 | 1814 | 1019 | 2072 | **1** |
| 1 | 2618 | 1760 | 4518 | 1300 | 3532 | 2274 |
| 2 | 2259 | 718 | 1769 | 1136 | 2128 | **1** |

### 4.2 CM-32L set — factors and taps

**4.2.1 `[R]`** (S-06)

| mode | `F_ent` | `F_c[1]` | `F_c[2]` | `F_c[3]` | `A_ent` |
| --- | --- | --- | --- | --- | --- |
| 0 | 0xA0 | 0x60 | 0x60 | 0x60 | 0x60 |
| 1 | 0x80 | 0x60 | 0x60 | 0x60 | 0x60 |
| 2 | **0x00** | 0x20 | 0x20 | 0x20 | 0x80 |

**4.2.2 `[R]`** (S-06)

| mode | `P_L[0]` (comb 1) | `P_L[1]` (comb 2) | `P_L[2]` (comb 3) | `P_R[0]` (comb 1) | `P_R[1]` (comb 2) | `P_R[2]` (comb 3) |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | 2349 | 141 | 1960 | 1174 | 1570 | 145 |
| 1 | 2618 | 1760 | 4518 | 1300 | 3532 | 2274 |
| 2 | 2259 | 718 | 1769 | 1136 | 2128 | **1** |

### 4.3 Facts about these tables an implementation will want

**4.3.1 `[D]`** (S-07) **The three comb filter factors are equal within every
mode of both sets** (0x60 throughout, except CM-32L mode 2 where all three are
0x20). An implementation may therefore hold one comb filter factor per mode
rather than three. This is a permitted collapse, not a licence to collapse the
*feedback* factors, which genuinely differ per comb (§5.3).

**4.3.2 `[D]`** (S-07) **The entrance filter factor is 0x00 in mode 2 of both
sets.** By `math-elements.md` §4.1.5 the scaled multiply by zero is an exact
kill for every operand including negatives, so in mode 2 the entrance's
one-pole term vanishes entirely and the element degenerates to a pure delay
with an output gain. An implementation that special-cases a zero factor with a
sign-dependent shortcut, or that rounds toward zero, breaks this.

**4.3.3 `[D]`** (S-07) The entrance output amp differs between the sets in
modes 0 and 1 (0x80 versus 0x60) and agrees in mode 2 (0x80). It is never zero,
in any mode of either set. It has no meaning in mode 3 (§6.5).

**4.3.4 `[D]`** (S-07) A tap position of **1** occurs three times: MT-32 modes
0 and 2 on comb 3's right tap, and CM-32L mode 2 on comb 3's right tap. At
offset 1, read after the comb's step with the index at `p'`, the tap addresses
cell `p` — the value that comb stored on the *previous* tick. Comb 3's right
contribution in those three cases is therefore an essentially undelayed copy of
the comb's newest output. This is the smallest offset in the device and it
exercises the wrap arm of the tap-address reduction on a large fraction of
ticks.

**4.3.5 `[D]`** (S-07) Every one of the thirty-six tap offsets actually read in
modes 0–2 lies in `1 .. N − 1` for its own ring, so `math-elements.md` §3.3.3
holds and no post-step tap can collide with the freshly written cell. The
binding check for comb 1's left tap is on the *table value* `P_L[0]`, not on
the offset read; see §10.1.

---

## 5. The comb feedback-factor tables

### 5.1 Indexing rule

**5.1.1 `[R]`** (S-08) In modes 0–2 the feedback factor of comb `i` is

```
G_c[i]  =  FB(i, time)          i = 1, 2, 3 ;  time masked to 3 bits
```

The table is **two-dimensional**: four rows of eight `u8` entries, indexed by
element index then by `time`. Rows 1, 2, 3 belong to combs 1, 2, 3.

**5.1.2 `[R]`** (S-08) **Row 0 is reserved for the entrance element and is
dead.** Munt's tables store the row, because in Munt's code the entrance and
the combs share a construction and the entrance carries a feedback-factor slot
(`math-elements.md` §5.3.4, `topology.md` §2.3.1). Munt's code never writes
that slot and never reads the row. Its eight entries are 0x00 in every mode of both
sets. An implementation should omit the row and the slot entirely.

**5.1.3 `[D]`** (S-08) The dead row is a trap precisely because it is all
zeroes and therefore *plausible*. An implementation that indexes the table by a
comb number starting at 0 rather than 1 gives comb 1 a feedback factor of 0x00
at every `time`, which by `math-elements.md` §4.1.5 is an exact kill: comb 1
stops recirculating and becomes a one-tap lowpassed delay. The device still
produces sound — comb 1's tap still carries the direct signal — so the fault is
audible as a thin, short first comb rather than as silence.

**5.1.4 `[R]`** (S-08) `time` selects **nothing else** in modes 0–2
(`topology.md` §5.2.2). Lengths, filter factors, the entrance output amp and
all six tap positions are fixed by `mode` alone.

### 5.2 MT-32 set — feedback factors

**5.2.1 `[R]`** (S-09) **All three modes share one table.** Modes 0, 1 and 2
have byte-identical feedback tables in this set.

| row | `t=0` | `t=1` | `t=2` | `t=3` | `t=4` | `t=5` | `t=6` | `t=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 — *entrance, DEAD* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* |
| 1 — comb 1 | 0x28 | 0x48 | 0x60 | **0x70** | **0x78** | **0x80** | 0x90 | 0x98 |
| 2 — comb 2 | 0x28 | 0x48 | 0x60 | 0x78 | 0x80 | 0x88 | 0x90 | 0x98 |
| 3 — comb 3 | 0x28 | 0x48 | 0x60 | 0x78 | 0x80 | 0x88 | 0x90 | 0x98 |

**5.2.2 `[D]`** (S-09) Combs 2 and 3 are identical at every `time` in every
mode. Comb 1 differs from them at exactly three `time` values — 3, 4 and 5 —
and agrees at 0, 1, 2, 6 and 7. Those three points are the *only* places in the
MT-32 set where the two-dimensionality of the table is observable.

### 5.3 CM-32L set — feedback factors

**5.3.1 `[R]`** (S-10) **Mode 0** — all three rows identical:

| row | `t=0` | `t=1` | `t=2` | `t=3` | `t=4` | `t=5` | `t=6` | `t=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 — *entrance, DEAD* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* |
| 1 — comb 1 | 0x28 | 0x48 | 0x60 | 0x78 | 0x80 | 0x88 | 0x90 | 0x98 |
| 2 — comb 2 | 0x28 | 0x48 | 0x60 | 0x78 | 0x80 | 0x88 | 0x90 | 0x98 |
| 3 — comb 3 | 0x28 | 0x48 | 0x60 | 0x78 | 0x80 | 0x88 | 0x90 | 0x98 |

**5.3.2 `[R]`** (S-10) **Mode 1** — comb 1 has its own row:

| row | `t=0` | `t=1` | `t=2` | `t=3` | `t=4` | `t=5` | `t=6` | `t=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 — *entrance, DEAD* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* |
| 1 — comb 1 | 0x28 | 0x48 | 0x60 | **0x70** | **0x78** | **0x80** | 0x90 | 0x98 |
| 2 — comb 2 | 0x28 | 0x48 | 0x60 | 0x78 | 0x80 | 0x88 | 0x90 | 0x98 |
| 3 — comb 3 | 0x28 | 0x48 | 0x60 | 0x78 | 0x80 | 0x88 | 0x90 | 0x98 |

**5.3.3 `[R]`** (S-10) **Mode 2** — an entirely different, uniformly larger row
for all three combs:

| row | `t=0` | `t=1` | `t=2` | `t=3` | `t=4` | `t=5` | `t=6` | `t=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 — *entrance, DEAD* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* | *0x00* |
| 1 — comb 1 | 0x30 | 0x58 | 0x78 | 0x88 | 0xA0 | 0xB8 | 0xC0 | 0xD0 |
| 2 — comb 2 | 0x30 | 0x58 | 0x78 | 0x88 | 0xA0 | 0xB8 | 0xC0 | 0xD0 |
| 3 — comb 3 | 0x30 | 0x58 | 0x78 | 0x88 | 0xA0 | 0xB8 | 0xC0 | 0xD0 |

**5.3.4 `[D]`** (S-10) In the CM-32L set the three combs' factors differ from
each other **only in mode 1, at `time` 3, 4 and 5**. In modes 0 and 2 the table
could be collapsed to a single row without changing the device — but it must
not be collapsed in the implementation, because mode 1 of this set and all
three modes of the other set need the distinction (`topology.md` §5.2.1).

**5.3.5 `[D]`** (S-10) The union of the points where per-comb indexing is
observable, across everything: MT-32 modes 0, 1, 2 at `time` ∈ {3, 4, 5}, and
CM-32L mode 1 at `time` ∈ {3, 4, 5}. `topology.md` §8 vector 17 must be placed
at one of those.

---

## 6. Mode 3: the tap-delay tables

### 6.1 Length

**6.1.1 `[R]`** (S-11) **Both sets are identical here.**

| quantity | value | *nominal* |
| --- | --- | --- |
| `N_td` (allocated, per §2.1) | **16003** | *`D_td` = 16000* |

Per §2.3, `16003 = 16000 + Δ_fb + Δ_proc + Δ_add`. Munt's table writes the
length as
`16000 + MODE_3_FEEDBACK_DELAY + PROCESS_DELAY + MODE_3_ADDITIONAL_DELAY`. The
ring is never resized (`topology.md` §4.2.4): 16003 is a constant of the mode,
at every `time`.

**6.1.2 `[R]`** (S-11) Mode 3 has **no allpasses and no entrance element**, so
none of §3, §4.1, §4.2 or §5 applies to it. It holds exactly one ring.

### 6.2 Filter factor

**6.2.1 `[R]`** (S-12) `F_td = 0x68`, in **both** settings sets. There is one
filter factor in mode 3 and this is it.

### 6.3 Tap positions, and the exact left/right relation

**6.3.1 `[R]`** (S-13) `time` selects both tap positions. **Both sets are
identical here.** Values are nominal, per §2.4.

| `time` | `TAPL(t)` = `T_L` | `TAPR(t)` = `T_R` |
| --- | --- | --- |
| 0 | 400 | 800 |
| 1 | 624 | 1248 |
| 2 | 960 | 1920 |
| 3 | 1488 | 2976 |
| 4 | 2256 | 4512 |
| 5 | 3472 | 6944 |
| 6 | 5280 | 10560 |
| 7 | 8000 | 16000 |

**6.3.2 `[D]`** (S-13) **The right tap is exactly twice the left tap, at every
one of the eight `time` values, in both settings sets:**

```
TAPR(t)  =  2 · TAPL(t)          for all t = 0 .. 7
```

**This is an exact identity across the whole table, not a clamp, not an
approximation, and not a relation that saturates at the top entry.** The
largest pair, `(8000, 16000)`, satisfies it like every other pair; 16000 is
`2 × 8000` and is not a ceiling that the doubling ran into. An implementation
is free to store only `TAPL` and double it, or to store both — both are
conformant. What it must **not** do is treat the top entry as special, clamp
`T_R` to any value, or describe the relation as holding "up to" 16000. Any
description that implies a limit is wrong about this table.

**6.3.3 `[D]`** (S-13) Consequently the right channel's echo period is exactly
twice the left's at every `time`, and — because the feedback tap is derived
from `T_R` (§2.4) — the recirculation period tracks the right channel, not the
left. The left echo is an intermediate tap on a loop whose period the right
tap sets.

**6.3.4 `[D]`** (S-13) Offset bounds, from §6.1.1 and §6.3.1, checked at both
extremes:

| | smallest (`t=0`) | largest (`t=7`) | limit |
| --- | --- | --- | --- |
| left output offset `T_L + 2` | 402 | 8002 | ≤ `N_td − 1` = 16002 |
| right output offset `T_R + 2` | 802 | **16002** | = `N_td − 1`, exactly |
| feedback offset `T_R + 1` | 801 | **16001** | = `N_td − 2`, exactly |

The two right-hand extremes are tight: the largest `time` places the right
output tap on the very oldest cell the ring can address without colliding with
the cell just written. This is what `topology.md` §4.2.5 asserts and it is
confirmed here from the numbers. It is also the reason §2.5's build-time check
is worth running: any double-added or dropped constant shows up as an
off-by-one or an out-of-range offset at `time = 7` and nowhere else.

### 6.4 The feedback factor and its selector

**6.4.1 `[R]`** (S-14) Mode 3's feedback table has **two** entries, in both
settings sets:

| `sel` | `TAPFB(sel)` |
| --- | --- |
| 0 | **0x68** |
| 1 | **0x60** |

**6.4.2 `[R]`** (S-14) The selector is the two-way threshold on both parameters
of `topology.md` §5.3.2:

```
sel  =  0     if  level < 3  OR  time < 6
sel  =  1     otherwise, i.e. level ≥ 3 AND time ≥ 6
```

Entry 1 is reached at exactly **10 of the 64** `(time, level)` points:
`time ∈ {6, 7}` crossed with `level ∈ {3, 4, 5, 6, 7}`. The other 54 take
entry 0.

**6.4.3 `[D]`** (S-14) Entry 1 is the **smaller** factor. The long-delay,
high-level corner therefore gets *less* feedback, not more — the selector is a
runaway guard, and an implementation that reads the polarity backwards produces
its worst error precisely where the loop is longest and the level highest.

**6.4.4 `[D]`** (S-14) `TAPFB(0)` and `F_td` are both 0x68. This is a
coincidence of the tables, not a shared constant: the two are separate fields
selecting separate multiplies (the feedback scaling and the one-pole term of
`math-elements.md` §5.4.1). An implementation must not fold them.

**6.4.5 `[D]`** (S-14) The 8-entry-per-`time` shape of the modes-0-to-2
feedback table has **no counterpart** in mode 3: `time` does not index the
feedback factor here at all except through the threshold. Mode 3's feedback
table is two entries, full stop.

### 6.5 The entrance output amp in mode 3

**6.5.1 `[R]`** (S-15) The mode-3 settings row carries an entrance output amp
field with the value **0x00**, in both sets. **It is dead.** Mode 3 has no
entrance element to apply it to, and nothing reads it.

**6.5.2 `[D]`** (S-15) The value is 0x00, so an implementation that shares one
output stage across modes and *wrongly* applies this amp in mode 3 gets exact
silence, not a subtle error — a fault that is easy to find but easy to
introduce, since 0x00 is a plausible-looking table entry rather than an
obvious sentinel. Omit the field in mode 3.

---

## 7. The dry-amp tables

### 7.1 Indexing rule

**7.1.1 `[R]`** (S-16) Outside the kill case, `A_dry = DRY(idx)` where the dry
index is `level`, displaced by 8 only under the mode-3 condition of
`topology.md` §5.6.1:

```
idx  =  level + 8      in mode 3, when  time == 0  OR  (time == 1 AND level == 1)
idx  =  level          in every other case, in every mode
```

Modes 0–2 have an **eight-entry** dry-amp table and never form a displaced
index. Mode 3 has a **sixteen-entry** table: a base half at indices 0–7 and a
quirk half at indices 8–15.

**7.1.2 `[R]`** (S-16) In the kill case — `time == 0` and `level == 0`
together — `A_dry = 0x00` and the table is not consulted at all
(`topology.md` §5.5.1). The displacement condition is not evaluated in that
case even though `time == 0` would otherwise satisfy it.

### 7.2 Modes 0–2 — MT-32 set

**7.2.1 `[R]`** (S-17) **Constant 0x80 at every level, in all three modes.**

| mode | `l=0` | `l=1` | `l=2` | `l=3` | `l=4` | `l=5` | `l=6` | `l=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 |
| 1 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 |
| 2 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 | 0x80 |

**7.2.2 `[D]`** (S-17) In the MT-32 set, `level` reaches the modes-0-to-2 input
gain **only** through the kill case. Outside it, changing `level` in modes 0–2
changes the wet level and nothing else. Munt's comment on the dry amp multiply
says of this asymmetry between the two sets "Looks like dryAmp doesn't change
in MT-32 but it does in CM-32L / LAPC-I" (`BReverbModel.cpp`, line 577).

### 7.3 Modes 0–2 — CM-32L set

**7.3.1 `[R]`** (S-18) **Level-dependent, and a different row per mode.**

| mode | `l=0` | `l=1` | `l=2` | `l=3` | `l=4` | `l=5` | `l=6` | `l=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0xA0 | 0xA0 | 0xA0 | 0xA0 | 0xB0 | 0xB0 | 0xB0 | 0xD0 |
| 1 | 0xA0 | 0xA0 | 0xB0 | 0xB0 | 0xB0 | 0xB0 | 0xB0 | 0xE0 |
| 2 | 0xA0 | 0xA0 | 0xB0 | 0xB0 | 0xB0 | 0xB0 | 0xC0 | 0xE0 |

**7.3.2 `[D]`** (S-18) All three rows are monotonically non-decreasing in
`level`, and every entry exceeds the MT-32 set's constant 0x80. The CM-32L
persona drives its reverb harder at every setting, and progressively harder as
`level` rises — an input-gain change, which by `topology.md` §5.4.3 is inside
every feedback loop and therefore changes the tail's character, not just its
loudness.

### 7.4 Mode 3 — MT-32 set (the quirk is LIVE here)

**7.4.1 `[R]`** (S-19)

| index | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **base half** (`idx = level`) | 0x10 | 0x10 | 0x20 | 0x20 | 0x20 | 0x20 | 0x20 | 0x20 |

| index | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **quirk half** (`idx = level + 8`) | 0x10 | 0x20 | 0x20 | 0x10 | 0x20 | 0x10 | 0x20 | 0x10 |

**7.4.2 `[D]`** (S-19) Where the two halves differ, level by level:

| `level` | base | quirk | differ? |
| --- | --- | --- | --- |
| 0 | 0x10 | 0x10 | no |
| 1 | 0x10 | 0x20 | **yes** |
| 2 | 0x20 | 0x20 | no |
| 3 | 0x20 | 0x10 | **yes** |
| 4 | 0x20 | 0x20 | no |
| 5 | 0x20 | 0x10 | **yes** |
| 6 | 0x20 | 0x20 | no |
| 7 | 0x20 | 0x10 | **yes** |

**The halves differ at exactly the four odd levels 1, 3, 5, 7 and agree at the
four even ones.** That is the whole of the quirk's audibility. It matches
Munt's comment on the displaced index, which says "for odd level values, the
output level changes sometimes depending on the time value which doesn't seem
right" (`BReverbModel.cpp`, lines 535 to 536).

**7.4.3 `[D]`** (S-19) Crossed with the eight reachable displaced points
`{(time 0, level 1..7)} ∪ {(time 1, level 1)}` (`topology.md` §5.6.4), the
quirk is **observable** at exactly five `(time, level)` points in the MT-32
set:

```
(0, 1)   (0, 3)   (0, 5)   (0, 7)   (1, 1)
```

At `(0, 2)`, `(0, 4)` and `(0, 6)` the displacement happens but selects an
equal value, so it is unobservable. At `(0, 0)` the kill pre-empts everything.
At all other 56 points no displacement occurs.

**7.4.4 `[D]`** (S-19) Note the direction: at level 1 the displacement makes the
input *louder* (0x10 → 0x20) while at levels 3, 5 and 7 it makes it *quieter*
(0x20 → 0x10). The quirk is not a uniform trim in either direction. Munt's
comment on it begins "Looks like MT-32 implementation has some minor quirks in
this mode" and names no cause (`BReverbModel.cpp`, line 535).

### 7.5 Mode 3 — CM-32L set (the quirk is a NO-OP here)

**7.5.1 `[R]`** (S-20)

| index | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **base half** | 0x20 | 0x50 | 0x50 | 0x50 | 0x50 | 0x50 | 0x50 | 0x50 |

| index | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **quirk half** | 0x20 | 0x50 | 0x50 | 0x50 | 0x50 | 0x50 | 0x50 | 0x50 |

**7.5.2 `[D]`** (S-20) **The two halves are element-wise equal.** The
displacement therefore selects the same value as the undisplaced index at all
eight reachable points, and the mode-3 dry-amp quirk is **unobservable in the
CM-32L persona**. This is the case `topology.md` §5.6.3 anticipates, and this
section is the statement that document defers here: **the quirk is live in the
MT-32 set and a no-op in the CM-32L set.**

**7.5.3 `[R]`** (S-20) The condition of §7.1.1 is nevertheless evaluated
identically in both sets. The quirk lives in these numbers, not in the control
flow. An implementation must **not** make the displacement conditional on the
persona, must not delete the sixteen-entry shape for the CM-32L set, and must
not "optimise away" the second half — doing so is correct today only by
accident of the table's contents and hides the divergence from the other set.

**7.5.4 `[D]`** (S-20) The CM-32L mode-3 base half is itself nearly flat: 0x20
at level 0 and 0x50 at all seven other levels. Combined with §7.5.2, the only
`level`-dependence of the CM-32L mode-3 input gain is the single step between
level 0 and level 1.

---

## 8. The wet-level tables

**8.1 `[R]`** (S-21) `A_wet = WET(level)` in every mode, at every `time`, with
**no displacement of any kind** (`topology.md` §5.4.2). Outside the kill case
the wet table is consulted with the bare `level`. Modes 0, 1 and 2 share one
row within each set; mode 3 has its own.

**8.2 `[R]`** (S-21) MT-32 set:

| | `l=0` | `l=1` | `l=2` | `l=3` | `l=4` | `l=5` | `l=6` | `l=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| modes 0–2 | 0x10 | 0x20 | 0x30 | 0x40 | 0x50 | 0x70 | 0xA0 | 0xE0 |
| mode 3 | **0x08** | 0x18 | 0x28 | 0x40 | 0x60 | 0x80 | 0xA8 | 0xF8 |

**8.3 `[R]`** (S-22) CM-32L set:

| | `l=0` | `l=1` | `l=2` | `l=3` | `l=4` | `l=5` | `l=6` | `l=7` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| modes 0–2 | 0x10 | 0x30 | 0x50 | 0x70 | 0x90 | 0xC0 | **0xF0** | **0xF0** |
| mode 3 | **0x18** | 0x18 | 0x28 | 0x40 | 0x60 | 0x80 | 0xA8 | 0xF8 |

**8.4 `[D]`** (S-22) The CM-32L modes-0-to-2 row **saturates**: levels 6 and 7
carry the same value, 0xF0. It is the only table in either set with a repeated
top entry, and it means the top two `level` settings are indistinguishable in
CM-32L modes 0–2 as far as the wet path is concerned — they still differ, but
only through the dry amp (§7.3.1: 0xB0 versus 0xD0 in mode 0, 0xB0 versus 0xE0
in modes 1 and 2).

**8.5 `[D]`** (S-22) The two sets' mode-3 wet rows differ **at level 0 only**
(0x08 versus 0x18) and are byte-identical at levels 1–7. This is the smallest
single delta between the two sets.

**8.6 `[D]`** (S-22) No wet-level entry is zero in either set, so a nonzero
`level` always produces some wet output. The only route to an exactly-zero wet
amp is the kill case.

**8.7 `[R]`** (S-22) Both sets' mode-3 rows reach 0xF8 at level 7, higher than
either set's modes-0-to-2 top entry. Combined with mode 3's 6 dB louder input
conditioning (`topology.md` §4.1.1) and its own dry-amp row, mode 3's overall
gain structure is not comparable to the other modes' term by term.

---

## 9. Differences between the two settings sets — the complete list

This is the **exhaustive** delta. Everything not listed here is byte-identical
between the two sets.

### 9.1 The deltas, by mode

**9.1.1 `[R]`** (S-23) **Mode 0** — the most heavily changed mode:

| quantity | MT-32 | CM-32L |
| --- | --- | --- |
| entrance length `N_ent` | 576 | 706 |
| comb lengths `N_c[1..3]` | 2040, 2752, 3629 | 2349, 2839, 3632 |
| left taps `P_L[0..2]` | 2040, 687, 1814 | 2349, 141, 1960 |
| right taps `P_R[0..2]` | 1019, 2072, 1 | 1174, 1570, 145 |
| entrance filter factor `F_ent` | 0xB0 | 0xA0 |
| entrance output amp `A_ent` | 0x80 | 0x60 |
| comb 1 feedback row, `t = 3, 4, 5` | 0x70, 0x78, 0x80 | 0x78, 0x80, 0x88 |
| dry amp row | constant 0x80 | 0xA0 ×4, 0xB0 ×3, 0xD0 |
| wet row | 0x10,0x20,0x30,0x40,0x50,0x70,0xA0,0xE0 | 0x10,0x30,0x50,0x70,0x90,0xC0,0xF0,0xF0 |

Unchanged in mode 0: the three allpass lengths, the three comb filter factors
(0x60), combs 2 and 3's feedback rows, and the dead row.

**9.1.2 `[R]`** (S-23) **Mode 1**:

| quantity | MT-32 | CM-32L |
| --- | --- | --- |
| entrance filter factor `F_ent` | 0x90 | 0x80 |
| entrance output amp `A_ent` | 0x80 | 0x60 |
| dry amp row | constant 0x80 | 0xA0, 0xA0, 0xB0 ×5, 0xE0 |
| wet row | 0x10,0x20,0x30,0x40,0x50,0x70,0xA0,0xE0 | 0x10,0x30,0x50,0x70,0x90,0xC0,0xF0,0xF0 |

Unchanged in mode 1: **all lengths, all six tap positions, all three comb
filter factors, and the entire feedback table** — including comb 1's distinct
row, which is the same 0x70/0x78/0x80 in both sets here.

**9.1.3 `[R]`** (S-23) **Mode 2**:

| quantity | MT-32 | CM-32L |
| --- | --- | --- |
| comb filter factors `F_c[1..3]` | 0x60, 0x60, 0x60 | 0x20, 0x20, 0x20 |
| feedback row 1 (comb 1) | 0x28,0x48,0x60,0x70,0x78,0x80,0x90,0x98 | 0x30,0x58,0x78,0x88,0xA0,0xB8,0xC0,0xD0 |
| feedback rows 2 and 3 (combs 2, 3) | 0x28,0x48,0x60,0x78,0x80,0x88,0x90,0x98 | 0x30,0x58,0x78,0x88,0xA0,0xB8,0xC0,0xD0 |
| dry amp row | constant 0x80 | 0xA0, 0xA0, 0xB0 ×4, 0xC0, 0xE0 |
| wet row | 0x10,0x20,0x30,0x40,0x50,0x70,0xA0,0xE0 | 0x10,0x30,0x50,0x70,0x90,0xC0,0xF0,0xF0 |

Unchanged in mode 2: all lengths, all six tap positions, the entrance filter
factor (0x00 in both), and the entrance output amp (0x80 in both — mode 2 is
the one mode where this amp agrees).

**9.1.4 `[R]`** (S-23) **Mode 3**:

| quantity | MT-32 | CM-32L |
| --- | --- | --- |
| dry amp, base half | 0x10,0x10,0x20,0x20,0x20,0x20,0x20,0x20 | 0x20, 0x50 ×7 |
| dry amp, quirk half | 0x10,0x20,0x20,0x10,0x20,0x10,0x20,0x10 | 0x20, 0x50 ×7 (equal to the base half) |
| wet level at `level = 0` | 0x08 | 0x18 |

Unchanged in mode 3: the ring length (16003), both tap-position tables, the
filter factor (0x68), both feedback entries (0x68 / 0x60), the selector
threshold, and wet levels 1–7. **The mode-3 dry-amp quirk is live in the MT-32
set and a no-op in the CM-32L set** (§7.4, §7.5) — that is a consequence of the
first two rows of this table, not an additional delta.

### 9.2 What is identical everywhere

**9.2.1 `[D]`** (S-24) Across all four modes, the two sets agree on: **every
allpass length**; every mode-1 and mode-2 length; every mode-1 and mode-2 tap
position; the entire mode-3 geometry (length, both tap tables, the exact
left/right doubling); mode 3's filter factor and both feedback entries; the
mode-3 feedback selector's threshold; the dead feedback row; the eight-entry
shape of the modes-0-to-2 dry-amp and wet tables and the sixteen-entry shape of
the mode-3 dry-amp table; and the maximum buffer requirement (§10.3).

### 9.3 Verdict on the earlier port's header claim

**9.3.1 `[D]`** (S-25) The header of the earlier SystemVerilog port of Munt's
`BReverbModel` (§1.3) enumerates the deltas between the two sets. A check of
that list entry by entry against Munt's tables finds that **the list is
substantively correct but NOT complete.** One defect:

> **The mode-0 comb-1 feedback delta is understated.** The header names a
> single changed entry — `time = 3`, 0x78 replacing 0x70. In fact **three**
> entries change: `time = 3` (0x70 → 0x78), `time = 4` (0x78 → 0x80) and
> `time = 5` (0x80 → 0x88). The correct summary is that CM-32L mode 0 gives
> comb 1 the *same* row as combs 2 and 3, whereas the MT-32 set keeps comb 1
> distinct at those three `time` values.

The port's executable table is **correct** on this point — it sets all three
entries — so the defect is confined to its prose header. An implementer working
from that header alone, rather than from its table, would get `time = 4` and
`time = 5` wrong in CM-32L mode 0.

**9.3.2 `[D]`** (S-25) With that one correction applied, the header's delta
list is complete: every other item it names is confirmed here, and nothing this
document found in Munt's tables is missing from it. Specifically
confirmed as present and correct in the header: the mode-0 length and tap
changes; the mode-0 and mode-1 entrance filter factor and entrance output amp
changes; the mode-2 comb filter factor change; the mode-2 whole-table feedback
change; the modes-0-to-2 dry-amp and wet-row changes; and both mode-3 changes
including the no-op status of the quirk.

**9.3.3 `[D]`** (S-25) A second, separate defect in the same header — a
**numeric** one, not a delta omission: it states that CM-32L mode 1 is the
largest of modes 0–2 at 13953 cells "against the MT-32's 13954". Mode 1 is
**identical in both sets** (§9.1.2), and its total is **13954 in both**
(§10.2). The figure 13953 corresponds to nothing in either set. The header's
conclusion — that the pool does not grow, because mode 3's 16003 still
dominates — is nevertheless correct (§10.3).

### 9.4 Discrepancies resolved in favour of Munt's code

**9.4.1 `[D]`** (S-26) Both defects of §9.3 are in the port's **header prose**.
Its tables agree with Munt's tables everywhere this document checked, at every
entry of every table in §3 through §8. The check found no table-level
discrepancy between the port and Munt's code, so no value in this document
needed a resolution in favour of Munt's code. Every number here is a direct
transcription from Munt's tables. The port agrees with every number, but the
port derives from Munt, so its agreement is not independent evidence.

**9.4.2 `[D]`** (S-26) Two places where the port's *structure* differs from
that of Munt's code without differing in result, noted so a future reader does
not mistake either for a delta: the port holds one comb filter factor per mode
rather than three (legitimate, by §4.3.1), and it stores the mode-3 right-tap
table with the top entry supplied separately (an artefact of its table
encoding, not a special case in the relation of §6.3.2). Neither changes any
value.

---

## 10. Derived facts about these tables

### 10.1 Where comb 1's pre-step left tap is load-bearing

**10.1.1 `[D]`** (S-27) `topology.md` §3.6.3 makes the pre-step read of comb
1's left tap equivalent to a post-step read at `P_L[0]` **unless**
`P_L[0] ≡ 0 (mod N_c[1])` — in practice, unless `P_L[0] == N_c[1]`. Evaluated
against §3 and §4:

| set | mode | `P_L[0]` | `N_c[1]` | equal? | pre-step read load-bearing? |
| --- | --- | --- | --- | --- | --- |
| MT-32 | 0 | 2040 | 2040 | **yes** | **YES** |
| MT-32 | 1 | 2618 | 2619 | no (one short) | no |
| MT-32 | 2 | 2259 | 2259 | **yes** | **YES** |
| CM-32L | 0 | 2349 | 2349 | **yes** | **YES** |
| CM-32L | 1 | 2618 | 2619 | no (one short) | no |
| CM-32L | 2 | 2259 | 2259 | **yes** | **YES** |

**10.1.2 `[D]`** (S-27) **Both cases occur, and the split is by mode rather
than by set: modes 0 and 2 are load-bearing in both personas, mode 1 is not, in
either.** This is the concrete form of `topology.md` §3.6.4's claim, and it is
exactly why the pre-step read must be implemented unconditionally. An
implementation that folds the tap into the post-step group is correct in mode 1
of both personas — four of the twelve mode-and-set combinations that use it —
and silently one comb-lap wrong in the other eight.

**10.1.3 `[D]`** (S-27) In the four load-bearing rows the offset actually read
is `P_L[0] − 1 = N_c[1] − 1`, which addresses the cell the comb step is about
to overwrite (`math-elements.md` §3.3.1 with the index at `p`). In the two mode-1
rows the offset read is 2617, an ordinary interior cell.

**10.1.4 `[D]`** (S-27) `P_L[0] ≥ 1` in every mode of both sets — the smallest
is 2040 — so the offset `P_L[0] − 1` is never negative and no implementation
needs to guard it.

### 10.2 Per-mode buffer totals

**10.2.1 `[D]`** (S-28) Cell counts, summed from §3.1, §3.2 and §6.1.1. Modes
0–2 total seven rings; mode 3 totals one.

**MT-32 set:**

| mode | allpasses | entrance | combs 1–3 | **mode total** |
| --- | --- | --- | --- | --- |
| 0 | 1801 | 576 | 8421 | **10798** |
| 1 | 2309 | 962 | 10683 | **13954** |
| 2 | 1770 | 117 | 8637 | **10524** |
| 3 | — | — | 16003 (one ring) | **16003** |

**CM-32L set:**

| mode | allpasses | entrance | combs 1–3 | **mode total** |
| --- | --- | --- | --- | --- |
| 0 | 1801 | 706 | 8820 | **11327** |
| 1 | 2309 | 962 | 10683 | **13954** |
| 2 | 1770 | 117 | 8637 | **10524** |
| 3 | — | — | 16003 (one ring) | **16003** |

**10.2.2 `[D]`** (S-28) Modes 1 and 2 have identical totals in both sets
(13954 and 10524), because their lengths are identical (§9.1.2, §9.1.3). Mode 0
is the only mode whose total differs: 10798 in the MT-32 set, 11327 in the
CM-32L set, a difference of 529 cells.

### 10.3 The pooling fact

**10.3.1 `[D]`** (S-29) **The maximum over all four modes and both settings
sets is 16003 cells**, reached by mode 3 in both sets. At `s16` per cell that
is **32006 bytes** of ring storage.

**10.3.2 `[D]`** (S-29) A single pool of 16003 cells, re-partitioned per mode
with per-ring base offsets, therefore serves **every mode of both personas**
with no reallocation ever. Mode 3 is the binding case by a comfortable margin —
2049 cells clear of the next largest, mode 1's 13954 — so the pool size is
insensitive to everything except mode 3's single length.

**10.3.3 `[D]`** (S-29) The largest **single** ring is mode 3's, at 16003
cells; the largest in modes 0–2 is mode 1's comb 3, at 4519. A ring index must
therefore hold values up to 16002, needing **14 bits unsigned**; a pool address
covering 16003 cells needs the same 14 bits. This settles the `[O]` of
`math-elements.md` §3.1.3: **14 bits is sufficient and 13 is not.**

**10.3.4 `[D]`** (S-29) Pooling is permitted but not required — `topology.md`
§7 leaves storage organisation free. What this section supplies is the bound an
implementation that chooses to pool will need, and the fact that the bound is
the same for both personas, so a dual-persona device needs no persona-dependent
sizing.

### 10.4 Offset-range facts

**10.4.1 `[D]`** (S-30) Across both sets and all modes, the offsets actually
read span **1** (comb 3's right tap, three cases — §4.3.4) to **16002** (mode
3's right output at `time = 7` — §6.3.4). The offset `N` — a full lap, the
other endpoint `math-elements.md` §3.3.2 admits — is **never** read: the one
table value that equals a ring length, `P_L[0]` in the four rows of §10.1.1, is
always used with the `−1` adjustment. `math-elements.md` §7 vector 3 should be
noted as covering offset 1 only; offset `N` is unreachable in this device and
that is a positive finding, not a gap.

**10.4.2 `[D]`** (S-30) The entrance link tap is read at offset `N_ent − 1` in
every mode of both sets, ranging from 116 (mode 2) to 961 (mode 1) in the MT-32
set and 116 to 961 in the CM-32L set, with mode 0 at 575 and 705 respectively.
It is always in range and always addresses the cell about to be overwritten
(`topology.md` §3.3.3).

---

## 11. What the vectors must pin

Table-level checklist, in addition to `math-elements.md` §7 and `topology.md`
§8. Each item names the table entries it exercises and the observable that
distinguishes a correct table from a plausible wrong one.

**Lengths and the presentation convention**

1. **Every length in both sets**, via `topology.md` §8 vector 1's per-mode
   impulse run long enough to lap the longest ring twice. An impulse response
   pins all seven lengths at once through the arrival times of the first
   echoes.
2. **The entrance length's summed constant** — an impulse arriving at the
   allpass chain `N_ent` ticks after input, not `N_ent − 1` or `N_ent + 1`.
   Must be run in all three of modes 0–2 and in both sets, since `N_ent`
   differs across five of the six combinations (117, 576, 706, 962). This is
   the vector that catches a doubly-added or dropped `Δ_proc` (§2.1).
3. **Mode 3's triple-summed length** — the check of §2.5 made observable: at
   `time = 7` the right echo must land at 16002 ticks and the feedback period
   must be 16001. A run at `time = 7` is long but it is the only setting that
   distinguishes the three constants from two of them.
4. **Mode 2's 117-cell entrance** in both sets — the shortest ring in the
   device, which laps every 117 ticks and so exposes a modulus error within a
   few milliseconds.

**Filter factors and the entrance amp**

5. **The zero entrance filter factor in mode 2** of both sets (§4.3.2) — a
   negative-mean input through the entrance, where a truncate-toward-zero
   multiply or a sign-dependent zero shortcut yields a nonzero term. Pairs with
   `math-elements.md` §7 vector 6.
6. **The entrance output amp's two values** — mode 0 or 1 in each set,
   distinguishing 0x80 from 0x60 as a 2.5 dB level difference on the whole wet
   path with the tail's shape unchanged.
7. **CM-32L mode 2's 0x20 comb filter factor against the MT-32's 0x60** — a
   decay-brightness difference in the tail, separable from the feedback-factor
   difference by holding `time` fixed and comparing the two personas at the
   same setting.

**Tap positions and their timing**

8. **Comb 1's pre-step left tap in a load-bearing row** — MT-32 mode 0 or 2, or
   CM-32L mode 0 or 2 (§10.1.1). This is `topology.md` §8 vector 6 and the
   table above names the four rows that satisfy it.
9. **The same tap in a non-load-bearing row** — mode 1, either set (§10.1.1).
   This is `topology.md` §8 vector 7 and mode 1 is the *only* place it can be
   run.
10. **A tap at offset 1** — MT-32 mode 0 or 2, or CM-32L mode 2, comb 3's right
    channel (§4.3.4). The right channel's comb-3 contribution must be the
    previous tick's stored value, not the current one.
11. **The six mode-0 tap positions in each set separately** — the only mode
    whose tap geometry differs between personas, so a vector that passes in one
    set and fails in the other localises the fault to this table.

**Feedback factors**

12. **Per-comb indexing** at `time` ∈ {3, 4, 5} in MT-32 modes 0/1/2 or CM-32L
    mode 1 (§5.3.5) — the only points where the three combs' factors differ.
    `topology.md` §8 vector 17 must be placed at one of them; placed anywhere
    else it passes against a one-dimensional table.
13. **The dead row not applied to a live element** (§5.1.3) — comb 1 must
    recirculate at every `time`, including `time = 0`. An off-by-one row index
    shows as comb 1 having no tail.
14. **CM-32L mode 2's whole-table feedback substitution** — the largest
    feedback delta between the sets, audible as a much longer tail at every
    `time`.

**Mode 3**

15. **The exact right-equals-twice-left relation at all eight `time` values**
    (§6.3.2), especially at `time = 7` where a clamp-style misreading and the
    true doubling coincide numerically but a clamp implementation would have
    reached 16000 from a larger product. A vector sweeping `time` and measuring
    both echo positions pins the whole table.
16. **The feedback selector's corner** — the four points `(5, 3)`, `(6, 2)`,
    `(6, 3)`, `(7, 7)` of `topology.md` §8 vector 15, with the two factors
    0x68 and 0x60 distinguished by decay rate over a few hundred ticks.
17. **The selector's polarity** (§6.4.3) — confirm the decay is *shorter*, not
    longer, inside the ten-point region.

**Dry amps, the quirk, and wet levels**

18. **The mode-3 quirk at its five observable points** in the MT-32 set —
    `(0, 1)`, `(0, 3)`, `(0, 5)`, `(0, 7)` (§7.4.3) — each against its
    undisplaced neighbour at the same `level` and `time = 2`. Include `(1, 1)`
    as the second clause's single point.
19. **The mode-3 quirk's three unobservable displaced points** in the MT-32 set
    — `(0, 2)`, `(0, 4)`, `(0, 6)` — confirming the displacement occurs and
    selects an equal value. A passing result here does not distinguish a
    correct implementation from one that omits the displacement; it is included
    so the corpus documents that, rather than leaving the gap unstated.
20. **The same eight displaced points in the CM-32L set** (§7.5.2), where all
    eight must be unobservable. Per `topology.md` §8 vector 16 this is a
    positive result, not a skipped case.
21. **The MT-32 set's constant modes-0-to-2 dry amp** — sweeping `level` in
    modes 0–2 must change the wet level and *not* the tail's character, which
    it would if the dry amp moved (`topology.md` §5.4.3). The CM-32L set at the
    same sweep must show the opposite.
22. **The CM-32L wet row's repeated top entry** (§8.4) — levels 6 and 7 in
    modes 0–2 must differ only through the dry amp, i.e. in tail character and
    not in wet gain.
23. **The mode-3 wet level-0 delta** (§8.5) — the single-entry difference
    between the sets, at the one point where it exists.
24. **All 64 `(time, level)` points in every mode of both sets**, per
    `topology.md` §8 vector 14, doubled across personas. This subsumes items 12
    and 16–23 and is the highest-value family in the corpus; the items above
    remain listed because they name what a failure at a given point means.

**The kill**

25. **The kill's decay geometry** (see `quirks.md`) — after entering the kill,
    the tail must drain at the `time = 0` feedback factors, not at whatever was
    in force before, and in mode 3 the tail's period must jump to the
    `time = 0` tap positions. `topology.md` §8 vector 18 must be extended to
    check *how* the tail drains, not only that it is inaudible while draining.

---

## 12. Claim ledger

| id | § | claim | class |
| --- | --- | --- | --- |
| S-01 | 1 | two settings sets, identical topology and logic, differing only in the numbers here; mode numbering | [R] |
| S-02 | 2 | the length-presentation convention: allocated lengths tabulated, nominal columns informative, tap positions nominal with constants added at the use site; the build-time self-check | [R], [D] on 2.3, 2.5 |
| S-03 | 3.1 | MT-32 lengths, modes 0–2 | [R] |
| S-04 | 3.2 | CM-32L lengths, modes 0–2; allpasses and modes 1–2 identical across sets | [R], [D] on 3.2.2–3.2.3 |
| S-05 | 4.1 | MT-32 filter factors, entrance output amp, six tap positions | [R] |
| S-06 | 4.2 | CM-32L filter factors, entrance output amp, six tap positions | [R] |
| S-07 | 4.3 | comb filter factors equal within a mode; mode-2 entrance factor is an exact zero; the offset-1 taps; all thirty-six offsets interior | [D] |
| S-08 | 5.1 | feedback indexing by comb and `time`; the dead reserved row and the off-by-one hazard | [R], [D] on 5.1.3 |
| S-09 | 5.2 | MT-32 feedback table, shared by all three modes; comb 1 distinct at `time` 3, 4, 5 | [R], [D] on 5.2.2 |
| S-10 | 5.3 | CM-32L feedback tables, one per mode; where per-comb indexing is observable | [R], [D] on 5.3.4–5.3.5 |
| S-11 | 6.1 | mode-3 allocated length 16003; no allpasses, no entrance | [R] |
| S-12 | 6.2 | mode-3 filter factor 0x68, both sets | [R] |
| S-13 | 6.3 | mode-3 tap tables; the exact right-equals-twice-left identity at all eight points; the offset bounds at both extremes | [R], [D] on 6.3.2–6.3.4 |
| S-14 | 6.4 | mode-3 feedback entries 0x68 / 0x60 and the ten-point selector region; entry 1 is the smaller factor | [R], [D] on 6.4.3–6.4.5 |
| S-15 | 6.5 | the mode-3 entrance output amp field is 0x00 and dead | [R], [D] on 6.5.2 |
| S-16 | 7.1 | dry-amp indexing; the eight- and sixteen-entry shapes; the kill bypasses both | [R] |
| S-17 | 7.2 | MT-32 modes 0–2 dry amp is constant 0x80 | [R], [D] on 7.2.2 |
| S-18 | 7.3 | CM-32L modes 0–2 dry amp, one row per mode, level-dependent | [R], [D] on 7.3.2 |
| S-19 | 7.4 | MT-32 mode-3 dry amp, both halves; the halves differ at the four odd levels; five observable quirk points; the displacement's non-uniform direction | [R], [D] on 7.4.2–7.4.4 |
| S-20 | 7.5 | CM-32L mode-3 dry amp; the halves are equal so the quirk is a no-op in that persona; the control flow is unchanged | [R], [D] on 7.5.2, 7.5.4 |
| S-21 | 8.1–8.2 | wet level never displaced; MT-32 wet rows | [R] |
| S-22 | 8.3–8.7 | CM-32L wet rows; the repeated top entry; the single mode-3 level-0 delta; no zero entries | [R], [D] on 8.4–8.6 |
| S-23 | 9.1 | the complete per-mode delta list between the two sets | [R] |
| S-24 | 9.2 | the exhaustive list of what is identical between the sets | [D] |
| S-25 | 9.3 | verdict on the earlier port's header: substantively correct, one incomplete delta (mode-0 comb-1 feedback, three entries not one) and one wrong total (13953) | [D] |
| S-26 | 9.4 | no table-level discrepancy between the port and Munt's code; two structural differences that are not deltas | [D] |
| S-27 | 10.1 | where comb 1's pre-step left tap is load-bearing: modes 0 and 2 in both sets, never mode 1 | [D] |
| S-28 | 10.2 | per-mode buffer totals for both sets | [D] |
| S-29 | 10.3 | the maximum is 16003 cells across all modes and both sets; one pool serves everything; 14-bit indexes, settling `math-elements.md` §3.1.3 | [D] |
| S-30 | 10.4 | the offsets read span 1 to 16002; offset `N` is never reached | [D] |
