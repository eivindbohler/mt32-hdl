<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# regport.md — host register interface (L2)

**Sources.** Munt has no host register interface. This document rests on the
control ROM analysis, which is a static disassembly of the MT-32 and CM-32L
control ROMs, and on the register capture, which is a log of every write to the
LA32 register window taken from a simulation of the instrument's CPU board
executing the control ROM. "Munt" below means the source code of the Munt
emulator (`mt32emu`, commit `4e5cc40c`). Nobody checked any statement here
against physical hardware. `BUNDLE-README.md` gives the full statement.

Normative register and interface contract for the LA32 synthesis chip's
host-facing port: the address window, the per-slot parameter registers, the
activation protocol, the write protocol, the completion-report protocol, the
global registers, and the reset state of the whole interface.

The statements here describe the device as the control ROM drives it. Their
source is the control ROM analysis with the register capture. Confidence tags:

- **`[P]` proven.** A documented stimulus produces the documented result in the
  source named for that section. The source is Munt's code for the datapath and
  the engine. For the register interface it is the control ROM analysis with
  the register capture. Each number quoted is the output of that source for the
  stimulus described. Not checked against physical hardware.
- **`[C]` corroborated.** Consistent with the same source, but no directed
  stimulus isolates it. It is usually a role, a name, a width or an operating
  point that no stimulus reached. Not checked against physical hardware.
- **`[O]` open.** Not resolved. The entry states the question and names the
  observation that would settle it. The vectors hold the one behaviour this
  specification adopts. Not checked against physical hardware.

Two documents carry the semantics behind the addressing given here: the **ramp
document** owns what a ramp's increment and target *do* once written, and the
**wave-generator document** owns what the shape, pitch and PCM words *mean* to
the generator. This document owns where they live, how they are written, and
what the host can read back. `engine.md` owns the mixing and output side.

Notation: `R[r]` is the byte at chip register address `r`, `0 ≤ r ≤ 511`;
`R[r][b:a]` is a bit field of it. Slot indices are `s = 0 … 31` throughout, as
in `engine.md` §1.

---

## 1. Bus interface

### 1.1 The register file

**1.1.1 `[P]`** (WIN-1) The device presents **512 byte-wide registers**,
`R[0] … R[511]`, behind a 9-bit register address. All accesses are 8 bits wide.
There is no wait state, no busy handshake and no burst mode: every write is
accepted in its cycle and every read returns data in its cycle.

**1.1.2 `[P]`** (WIN-1) The address decodes as three fields:

```
    bank = r[8:6]        0 … 7
    slot = r[5:1]        0 … 31
    lane = r[0]          0 = low lane, 1 = high lane
```

Each of banks 0–4 is therefore a **32-entry × 2-lane** per-slot array; banks 5
and 7 hold global state and bank 6 is untouched.

### 1.2 Where the window sits — the two machine variants

**1.2.1 `[P]`** (WIN-2) The chip's nine address lines are wired to the host bus
differently on the two machine generations, and nothing else about the
interface changes:

| variant | host address of `R[r]` | window occupied |
| --- | --- | --- |
| **generation 1** | `0x0C00 + 2r` — even host addresses only | `0x0C00 … 0x0FFE` |
| **generation 2** | `0x0C00 + r` — consecutive host bytes | `0x0C00 … 0x0DFF` |

On generation 1 the host CPU's external bus is 16 bits wide and the chip sits on
the low byte lane, so the host's A1–A9 drive the chip's A0–A8 and a host word
store touches **one** register. On generation 2 the host's A0 is a real address
line, so a host word store into the window is two byte beats and touches
registers `r` and `r+1`, in that order.

**1.2.2 `[P]`** (WIN-2) The `bank / slot / lane` decomposition of **1.1.2** is
the machine-independent one and is identical on both variants; only the
host-address step differs. Confirmed on generation 2 by three independent
register groups landing at the addresses **1.2.1** predicts: the 64-byte
initialisation of the pitch bank, the four global groups of §7.1, and the global
control registers of §7.2.

**1.2.3** Because §3's write protocol commits a two-lane register on the **high
lane's** write, a generation-1 single-word store and a generation-2 two-beat
store are indistinguishable to the device. No variant-specific write ordering is
needed.

### 1.3 Reads

**1.3.1 `[P]`** (WIN-3) **`R[0]` is the only register the host ever reads**, and
on read it is not a parameter register at all: it is the completion-status port
of §6. Its **write** side is `RP0I[0]`, slot 0's ramp-port-0 increment (§5.1).
Direction alone separates the two functions.

**1.3.2 `[O]`** What every other register returns on read is **not known**.
Neither control ROM reads one. An implementation is free to return the written
value, and nothing in the register capture or the vectors can tell the
difference.
**Observation that would settle it:** read back each parameter register after a
known write on a bench instrument.

---

## 2. Bank map

**2.1 `[P]`** (WIN-1) The complete map. "written" is what the control ROM does
in the register capture. §5 gives the field layouts.

| bank | `r` | per slot | role | written | tag |
| --- | --- | --- | --- | --- | --- |
| 0 | 0 – 63 | `RP0I[s] = R[2s]`, `RP0T[s] = R[2s+1]` | **ramp port 0** — increment, target | every ramp event | `[P]` |
| 1 | 64 – 127 | `SHAPE[s] = R[64+2s]`, `AUX[s] = R[65+2s]` | wave-shape lane and a dual-purpose lane | once per note start | `[P]` |
| 2 | 128 – 191 | `RP1I[s] = R[128+2s]`, `RP1T[s] = R[129+2s]` | **ramp port 1** — increment, target | every ramp event on a synth slot | `[P]` |
| 3 | 192 – 255 | `PITL[s] = R[192+2s]`, `PITH[s] = R[193+2s]` | **pitch**, 16-bit little-endian | continuously, §5.5 | `[P]` |
| 4 | 256 – 319 | `MODE[s] = R[256+2s]`, `CONF[s] = R[257+2s]` | slot configuration | once per note start | `[P]` |
| 5 | 320 – 383 | — | four global groups of six, at `320 + 16g`, `g = 0…3` | initialisation only | `[O]` role |
| 6 | 384 – 447 | — | never written, never read | — | `[O]` |
| 7 | 448 – 511 | — | global control, `R[448] … R[451]` | initialisation only | `[C]` role |

**2.2 `[P]`** (WIN-1) Nothing outside `R[0] … R[451]` is ever touched, and
within that range only the registers named above.

**2.3** Two host-visible ports that are **not** part of this interface sit
elsewhere in the host's address space on both generations: a two-register
reverb-parameter port and a display-adjacent latch. They belong to other parts
and are out of scope here; §7.3 records only that this device does not decode
them.

---

## 3. Write protocol

**3.1 `[P]`** (PROT-1) Every register is a plain byte write. Repeated identical
writes are idempotent: the host's own interrupt path writes the `MODE`/`CONF`
pair **twice in immediate succession**, deliberately, and the device must not
treat the second write as a new event.

**3.2 `[P]`** (PROT-1) Two-lane registers are always written **low lane first,
high lane second, back to back**. In the full register capture,
**105 713 of 105 713** high-lane writes in banks 0, 2, 3 and 4 are immediately
preceded by the matching low-lane write to the same (bank, slot). The only
high-lane writes without a fresh low-lane partner are in bank 1, whose two lanes
are independent registers (§5.4).

**3.3 `[C]`/`[O]`** The register capture cannot show whether the device
**latches** the low lane and commits the composite on the high-lane write, or
acts on each lane independently. The host never writes a high lane without a
fresh low lane. Two facts nevertheless make commit-on-high-lane the right choice:

* the pitch pair is a **16-bit value** spread across two lanes (§5.5), so acting
  on the low lane alone would present a half-updated pitch for at least one
  sample-tick;
* a ramp acted on at its increment write would start toward the *previous*
  target.

An implementation that latches the low lane and commits on the high lane agrees
with every write in the register capture and is what this spec specifies.
Quirk **Q49**.
**Observation that would settle it:** write a ramp increment, wait several
sample-ticks, then write the target, and listen for movement in the gap.

**3.4 `[P]`** (PROT-1) Bank 1's two lanes are **independent registers** and are
written independently: a PCM slot receives only the high lane (§5.4), never the
low one. No latching applies to bank 1.

**3.5 `[P]`** (PROT-1) Write rate is not a constraint. Inside a note-start burst
the host writes about one register every 30 µs and a burst spans about 1.25 ms;
the device accepts writes at the full bus rate.

**3.6 `[P]`** (PROT-2) A parameter write **wins over the engine's own per-tick
update of the same slot** when the two coincide. The engine advances the slot's
state for the tick and then applies the write, never the reverse: every
per-tick right-hand side is computed from the slot's pre-write state, so
applying the update on top of a write would resurrect the previous note's wave
position and envelope. The single exception is a completion flag, §6.6.

---

## 4. Slot configuration registers

### 4.1 `MODE[s]` — `R[256 + 2s]`, write

The slot's class and routing. One byte, no reset default (§8).

```
    bit 7   PCM      1 = this slot plays a PCM wave, 0 = a generated wave
    bit 6   SAW      with PCM = 0: 0 = square / pulse, 1 = sawtooth
    bit 5   NOOUT    1 = this slot's own waveform is NOT summed into the mixer
    bit 4   ---      reserved; 1 in every observation                    [O]
    bit 3   NOREV    1 = do NOT route this slot into the reverb-send stream
    bit 2:0 PAN      pan position, 0 … 7
```

**4.1.1 `[P]`** (CFG-1) `PCM` and `SAW`. Eight distinct byte values occur in the
register capture across eleven stimulus scenarios and 40 samples, and every one
decodes by the map above. The combination `{PCM, SAW} = {0, 1}`… `{1, 1}` all
occur; `{1, 0}` — PCM clear with the PCM bit's partner set — was never observed
`[O]`.

**4.1.2 `[P]`** (CFG-1) `PAN` selects `engine.md` §4.1's pan index as
`i = 2 · PAN`, giving the eight even indices and no others. Isolated by a
stimulus that varies only the host's pan control: three settings, three
partials each, 9 of 9 predicted bytes exact. The sign inversion of `engine.md`
§4.2 is **not** in this field — slots in an inverting quarter-group send the
same `PAN` value as any other — so the interface carries the pan position and
the engine applies the inversion from the slot index alone.

**4.1.3 `[P]`** (CFG-1) `NOREV` is **inverted** relative to the routing flag of
`engine.md` §5.2: `rev_s = NOT NOREV`. Isolated by a stimulus that toggles only
the host's reverb switch with everything else held: 7 of 7, single bit.

**4.1.4 `[P]`** (CFG-1) `NOOUT` is *not* "this slot is the follow slot". It is
literally "suppress this slot's own waveform from the mixer", which is true of a
ring-class follow slot always and of a ring-class **lead** slot only when the
class is `RING` rather than `RINGSUM`:

| `engine.md` structure class | lead `NOOUT` | follow `NOOUT` |
| --- | :---: | :---: |
| `SUM` (single slot) | 0 | – |
| `RINGSUM` | 0 | 1 |
| `RING` | 1 | 1 |

Isolated by a stimulus that selects the two ring structures with identical slot
data otherwise. A decoder that reads `NOOUT` as "is the follow slot" mispairs a
`RING` lead into the preceding slot.

**4.1.5 `[O]`** **There is no dedicated ring-enable bit in the window.** The
table in **4.1.4** is complete and consistent, but it determines `RING` only
indirectly: the workable reading is *pair `k` is in a ring class iff the follow
slot `2k+1` has `NOOUT` set*, with `LEADMIX = NOT NOOUT(2k)`. That reading is
correct for every configuration the host produces, and it is the only one that
the fields found by the control ROM analysis support. It is **not** proven to
be the chip's own rule, and it fails for a configuration the interface can
express: an ordinary voice on an odd slot with `NOOUT` set would be read as a
ring follow. Quirk **Q36**.
**Observation that would settle it:** key an ordinary, unpaired voice onto an
odd slot with `NOOUT` set and its even neighbour sounding, and listen for a ring
product.

**4.1.6 `[O]`** Bit 4 is set in **40 of 40** samples from the register capture
and never cleared. It
is therefore not a key-on strobe (never cleared), not part of `PAN` (which is
three bits), and not separable at all. Log it; drive it to 1.

### 4.2 `CONF[s]` — `R[257 + 2s]`, write

One byte with two layouts, selected by `MODE[s][7]`.

**4.2.1 `[P]`** (CFG-2) **Generated-wave slot** — the resonance value, sent
**pre-split** into the two forms the generator needs:

```
    CONF = ((res >> 2) << 5) | res              res = 1 … 31

    CONF[4:0]  = res            the 5-bit resonance
    CONF[7:5]  = res[4:2]       the 3-bit decay-rate index
```

18 of 18 exact across five distinct resonance values covering every decay-index
bucket that appears. The two fields are redundant by construction; the device is
free to use either, and an implementation that derives the decay index from
`CONF[4:0]` instead of reading `CONF[7:5]` is bit-exact for every value the
host sends. Quirk **Q50** records what happens if they disagree.

**4.2.2 `[P]`** (CFG-2) **PCM slot** — the wave's length and loop attributes:

```
    CONF[7]    LOOP      1 = the wave loops, 0 = one-shot
    CONF[6:4]  LENEXP    length = 0x800 << LENEXP, in wave words
    CONF[3:0]  ---       0x8 in every observation                       [O]
```

16 of 16 exact. `CONF[3:0]` is `[O]`. The host unconditionally sets `0x8`, and
the two PCM waves the register capture reaches both carry `0x0` in the low
nibble of the source table byte, so nothing separates the bit from the constant.
The split between `LOOP` and `LENEXP` is `[C]`. The register capture reaches
only (4096 words, one-shot) and (2048 words, looped), which confounds the two
fields.
**Observation that would settle it:** a timbre selecting a long looped PCM wave
separates them in one run.

### 4.3 The `PCM` bit selects the meaning of three other registers

**4.3 `[P]`** (CFG-3) `MODE[s][7]` is the interface's master mode switch. It
re-purposes `AUX[s]` (§5.4), re-purposes `CONF[s]` (§4.2), decides whether
`SHAPE[s]` is written at all (§5.4), and **swaps which ramp port carries which
envelope** (§5.3). It is always written first in a note-start burst, before any
register whose meaning it selects.

---

## 5. Per-slot parameter registers

### 5.1 The two ramp ports

**5.1 `[P]`** (RAMP-1) Ports 0 and 1 have identical shape:

| register | field | meaning |
| --- | --- | --- |
| `RP0I[s]` / `RP1I[s]` | `[7]` | 1 = descending |
| | `[6:0]` | rate magnitude |
| `RP0T[s]` / `RP1T[s]` | `[7:0]` | target level |

What a given `(increment, target)` pair *does* — the rate law, the descending
bias, the freeze at increment 0, the completion delay — is the **ramp
document's**. This document states only the addressing, the write protocol
(§3.2) and the reporting (§6).

**5.1.1 `[P]`** (RAMP-1) The target of an **amplitude** ramp is a level, not an
attenuation: `0x00` is silence and `0xFF` is full level. Note-off ramps to
`0x00`; the abort the host uses when stealing a slot writes increment `0xFF`
(descending, maximum rate) and target `0x00` to **both** ports unconditionally.

### 5.2 What the two ports carry

**5.2 `[P]`** (RAMP-2) **The port assignment depends on the slot's class, and
this is the interface's one structural surprise.**

| | port 0 — `R[2s]`, `R[2s+1]` | port 1 — `R[128+2s]`, `R[129+2s]` |
| --- | --- | --- |
| **PCM slot** (`MODE[s][7] = 1`) | **amplitude** | unused — written `00`/`00` once at note start, never serviced |
| **generated-wave slot** | **cutoff** | **amplitude** |

Two independent proofs. The first is the control ROM analysis. The host's
amplitude writer selects the bank at run time from its own shadow of the `MODE`
byte, testing exactly bit 7, at two separate call sites. The host's cutoff
writer is hard-wired to port 0 at four call sites and never collides, because
the cutoff machine is parked for a PCM slot and never runs. The second is the
register capture, where the *values* agree. Every generated-wave slot's cutoff
ramp matches port 0 exactly, increment and target, in 17 of 18 correlated notes
(the 18th is an allocator-alignment artefact of the correlation method,
hand-checked and also exact).

**5.2.1 `[C]`** Forwarding a PCM slot's port-1 writes to the cutoff path instead
of dropping them is harmless: they are always `00`/`00`, and the cutoff word is
inert for a PCM slot anyway (**5.6**).

### 5.3 `SHAPE[s]` — `R[64 + 2s]`, write

**5.3 `[P]`** (CFG-4) Pulse width, `0 … 255`, for a generated-wave slot. Meaning
is the wave-generator document's. 18 of 18 exact. **Never written for a PCM
slot** — the host computes a value for those too and correctly declines to send
it.

### 5.4 `AUX[s]` — `R[65 + 2s]`, write

**5.4 `[P]`** (CFG-4) One register, two meanings, selected by `MODE[s][7]`. The
host has two distinct writers for it.

| `MODE[s][7]` | content |
| --- | --- |
| 0 | **base cutoff**, `0 … 255` — the static term the cutoff ramp adds to |
| 1 | **PCM wave start page**: the wave's start address in 2 KiB units, so `address = AUX << 11` wave words |

17 of 18 exact for the cutoff reading (same alignment artefact, hand-checked),
16 of 16 for the page reading.

**5.4.1 `[C]`** With `LENEXP` from `CONF[s]` and the page from `AUX[s]`, a PCM
slot's full wave descriptor is
`start = AUX << 11`, `length = 0x800 << LENEXP`, `loop = CONF[7]`. Both halves
must be present before the descriptor is usable; the host's order is
`MODE`, `CONF`, then `AUX`, so the descriptor completes on the `AUX` write.

### 5.5 `PITL[s]` / `PITH[s]` — `R[192 + 2s]`, `R[193 + 2s]`, write

**5.5.1 `[P]`** (PITCH-1) A **16-bit little-endian** value: `PITL` is the low
byte, `PITH` the high byte, committed on the `PITH` write per §3.2. Its scale is
4096 units per octave; the exact frequency law is the wave-generator document's.

**5.5.2 `[P]`** (PITCH-1) `0xFFFF` is not a pitch. It is the **parked** value
and it is the slot's deactivation control — see §5.7.

**5.5.3 `[P]`** (PITCH-1) The pitch register is the **only** per-slot register
the host rewrites continuously while a note sounds: it is refreshed about every
0.9 ms per live slot, because the device has no pitch envelope, no vibrato
generator and no portamento — every pitch movement is computed by the host and
written as a new absolute value. Nothing in the device requires or bounds that
cadence; a slot holds its last written pitch indefinitely.

### 5.6 The cutoff word for a PCM slot

**5.6 `[C]`** The cutoff path is inert for a PCM slot: the generator receives a
cutoff word of zero regardless of `AUX[s]` and regardless of port 0's ramp,
which for a PCM slot carries the amplitude instead (§5.2). The ground is
structural. Munt's code forces the word to zero on the slot's class
(`Partial.cpp` lines 274 to 277), and the host never runs a cutoff ramp on such
a slot. No stimulus that writes a non-zero cutoff to a PCM slot isolates it.

**This claim cannot be raised to `[P]` through this window, and that is why it
stays `[C]`.** A slot's base-cutoff lane and its wave start page are the same
byte, `AUX[s]` (§5.4): setting a non-zero base cutoff on a PCM slot means
moving its wave somewhere else, so the configuration the paragraph above
describes is not expressible at all. The nearest reachable stimulus is a live
ramp on the port that would carry the cutoff for a generated-wave slot, which
`vectors/README.md` §10.4 records as moving nothing.
**Observation that would settle it:** present a non-zero cutoff word to a
playback slot's generator at the *part's* internal boundary — not through this
interface, which cannot ask for it — and listen for a timbral change.

### 5.7 Activation — there is no key-on strobe

**5.7.1 `[P]`** (ACT-1) **The pitch register is the activation control.** The
window contains no strobe, no enable mask and no per-slot run bit.

```
    a completed pitch write of 0xFFFF                       -> the slot goes idle
    a completed pitch write of a plausible note value       -> the slot sounds
    on an idle slot (§5.7.2)
```

Four independent kinds of evidence, from the control ROM analysis and the
register capture:

* **Initialisation parks everything.** Both of the host's initialisation
  routines write `0xFF` to all 64 bytes of the pitch bank and touch no other
  per-slot register. If anything else activated a slot, initialisation would
  leave 32 slots running.
* **Release parks.** The host's release routine writes `0xFF`/`0xFF` to the
  pitch pair as its *first* action, before unlinking anything, and all three
  arms of its completion handler do the same.
* **Every note-start burst ends on the pitch pair.** 26 of 26 bursts across
  every scenario end at a pitch high lane. A burst *starts* by parking the
  target slot, then writes `MODE`, the wave parameters and both ramps, and only
  then a real pitch.
* **Voice stealing shows the whole cycle.** An aborted slot is re-parked by a
  distinct code path when its abort ramp finishes; only then is the slot
  reconfigured and given a new pitch.

The register capture falsifies three rejected candidates. "The amplitude-ramp
write activates" fails because the amplitude ramp is written about 250 µs
*before* the pitch in every burst, and note-off writes an amplitude ramp to an
already-sounding slot. "A configuration write activates" fails because `MODE`
is written first, before the ramps. "`MODE[4]` is a key-on bit" fails because
the bit is set in 40 of 40 samples from the register capture and never cleared.

**5.7.2 `[P]`/`[O]`** **The activating value must be a plausible note.** The
rule of **5.7.1** as first stated is too wide, and one of the two host
firmwares walks into the gap: its PCM-one-shot-end handler parks the pitch,
forces the loop bit, zeroes both ramp ports, and then stores a **new high byte
of `0xFF`** back over the same pitch pair. Read as an activation, that is a
re-key of a slot the host believes it has torn down. Counted in the register
capture over a full 174-second piece: **3 022 activations opened by a pitch ≥
`0xF000`, 26.9 % of every activation on the machine**, all from one
instruction, holding **15.8 %** of the slot capacity, with **23** PCM fetches
outside the wave's own bounds.
The same figures on the other firmware are **0**.

The rule is therefore narrowed — and revised 2026-08-29c (quirk **Q59**) to
make every F-family value terminal:

```
    value[15:12] == 0xF, slot live             -> the slot goes idle
                                                  (0xFFFF is the common case)
    value[15:12] == 0xF, slot parked           -> the pitch register is updated
                                                  and the slot stays parked
    parked and value[15:12] != 0xF             -> the slot sounds
    live   and value[15:12] != 0xF             -> the pitch register is updated
                                                  (an ordinary pitch update)
```

> **Q59 — why F-on-live now parks (rev 2026-08-29c).** The first revision of
> this table left an F-family write to a LIVE slot as a plain pitch update.
> That was an extrapolation, and the first revision flagged it as unverified.
> Experience with the FPGA integration of these modules settled its cost. The
> host's F-family stores are disposal writes. This section's own data from
> the register capture shows 3,022 per piece and never a note, and §5.5.1's
> corpus of real pitches spans 0x4155 to 0xCBD9. On the original's
> synchronous bus they essentially never land on a still-live slot. In the
> FPGA integration the host sits behind an asynchronous event boundary, where
> the disposal-vs-death race is real. A "kept-sounding" slot at an F-family
> pitch runs at a phase step past Nyquist that aliases into the audible
> band. The FPGA integration showed this as a leaked live-silent voice
> (32+ s, slot pinned by telemetry) and as rare wrong-pitch held notes.
> Whether the real part parks there remains unobserved; "terminal" is the
> reading consistent with every use the two hosts make of F-family values,
> and it is now normative. The parked-slot line is unchanged from the first
> revision. The register capture proves that case with 5.7.2's 3,022 stores.

`0xF000` is 2^15 Hz at the scale of **5.5.1** — past the Nyquist frequency of
the native rate, and not a note by construction. The parked state deliberately
survives a rejected write, so the next real pitch activates the slot exactly as
before.

> **`[O]` — what this narrowing does and does not establish.** That the host
> firmware makes that store, that a wide rule reads it as an activation, and
> that the resulting held slot is then handed a live amplitude ramp by the
> host's own periodic service, are all `[P]`, traced instruction by
> instruction. Whether a **real instrument** is silent there is **not**
> established. Two things would have to be true and neither is measured: that
> the device's activation gate really is narrower than "any non-parked pitch",
> and that a one-shot PCM slot whose loop bit is set *after* its address counter
> has passed the wave's end behaves as this spec's engine does. The honest
> statement is that the firmware race is real and that this narrowing removes a
> reaction to it. Quirk **Q51**.
> **Observation that would settle it:** the same piece on a bench instrument of
> that generation, listened to at the timestamps the artefact occupies.

**5.7.3 `[C]`** Activation resets the slot's per-tick state — wave position,
ramp accumulators, completion flags. Whether it also resets the ramps'
increment and target registers is **not observable from the host**, because the
host always programs the ramps *before* the activating pitch: an implementation
that clears them must re-latch them, and one that leaves them alone must not.
Quirk **Q52** states the consequence for both choices.

---

## 6. The completion-report protocol

### 6.1 The status port

**6.1 `[P]`** (STAT-1) `R[0]`, **on read**, returns one **completion event** and
retires it. It is the only register the host reads, and it reads it exactly once
per interrupt.

### 6.2 Event encoding

**6.2.1 `[P]`** (STAT-1) Three event classes share one byte:

| value | class | slot |
| --- | --- | --- |
| `0xA0 \| s` | **amplitude-ramp completion** for slot `s` | `value & 0x1F` |
| `0x80 \| s` | **cutoff-ramp completion** for slot `s` | `value & 0x1F` |
| `0x01 … 0x20` | **slot-end** — the slot's PCM wave has run past its end | `((value & 0x1F) − 1) mod 32` |
| `0x00` | no event pending | — |

Bit 7 separates the ramp classes from the slot-end class; within the ramp
classes bit 5 selects amplitude from cutoff.

**6.2.2 `[P]`** (STAT-1) The slot-end index really is a **modulo-32
decrement**, and value `0x20` really does mean slot 31. The host performs the
subtraction on the byte index it has already scaled by four, so it wraps:
`0x20 << 2 = 0x80`, `& 0x7C = 0x00`, `− 4 = 0xFC`, `& 0x7C = 0x7C` = slot 31.
There is no special case and no ill-defined value in the range.

**6.2.3 `[P]`** (STAT-1) **`0x00` decodes to the same index as `0x20`.** The
host's "nothing pending" reading is not carried by the encoding — it is carried
by the interrupt line. The host's handler is entered only on an interrupt, and
its first act after reading is a free-slot check that returns harmlessly if slot
31 happens to be free — but tears slot 31 down if it is busy. **The status port
must therefore never return `0x00` to a read the host actually makes.** §6.4 is
what makes that hold. Quirk **Q53**.

### 6.3 Event sources

**6.3 `[P]`** (STAT-2) The three classes come from three sources:

| class | raised by |
| --- | --- |
| amplitude-ramp completion | the slot's amplitude ramp reaching its target — whichever port §5.2 puts it on |
| cutoff-ramp completion | the slot's cutoff ramp reaching its target; generated-wave slots only |
| slot-end | a **non-looping** PCM slot's address counter passing the end of its wave |

The ramp completion itself, and its delay after the target is reached, are the
ramp document's.

**6.3.1 `[P]`** (STAT-2) The slot-end class is **terminal**: it is the host's
signal to destroy the slot, and the host acts on it by parking the pitch,
forcing the loop bit in `CONF`, driving the amplitude phase to its end and
zeroing both ramp ports. One event means one slot destroyed. It must be raised
**exactly once per genuine wave-end and never speculatively**; a spurious one
silences and unlinks a slot a live note still owns.

**6.3.2 `[P]`** (STAT-2) A slot going idle because the **host** parked it is not
a slot-end event. Only the wave running off its own end is.

### 6.4 Delivery

**6.4.1 `[P]`** (STAT-3) The device raises a level interrupt while any event is
pending and drops it when none is. Each read of `R[0]` retires exactly one
event; the interrupt is dropped for long enough after each read that the host's
edge-triggered input re-fires for the next event.

**6.4.2 `[P]`** (STAT-3) The pending state is **one bit per slot per class** — 96
bits. It is not a value queue: two completions of the same class on the same
slot before the host services either are **indistinguishable** from one. In the
register capture, over a full 174-second piece and **36 830** completions, that
coalescing occurred **0** times, as did delivery of an event whose ramp the
host had already reprogrammed.

**6.4.3 `[P]`** (STAT-4) **Programming a ramp cancels that ramp's pending
completion.** This is the ramp unit's own semantics — writing a ramp destroys
the ramp that raised the flag — and it must hold all the way to the port: an
event already detected but not yet delivered must be retracted, not delivered
late.

**6.4.4 `[P]`** (STAT-4) **Activating or parking a slot cancels all three of
that slot's pending events.** Without this, an aborted slot's two completions
survive the ~1.4 ms until the slot is re-keyed for a *new* note and then step
the new note's envelope phase twice for completions it never earned; the new
note lands in a phase whose ramp snaps in one sample and the attack the host
programmed is discarded 0.13 ms after being written. Counted on an isolated
30-note passage, with Munt's output as the comparison: **7 of 30 attacks
stepped 8 to 20× Munt's**, one-sample steps of 375 to 897 against a local RMS
of 294 to 733, and **19 of 233** completions crossed a re-key of their own
slot. With the cancellation the counts are **0** and the attack ratios return
to Munt's.

**6.4.5 `[C]`/`[O]`** **Ordering when several events are pending.** Two
completions **of the same slot** must be delivered in the order they were
raised: the host keeps a phase counter per slot per class, and a reordered pair
steps it wrongly, which is observable. Chronological delivery is the only
ordering that cannot do that, and the register capture reorders nothing.
Ordering **across slots** does not show in the register capture, and any order
is consistent with it. Quirk **Q54**.
**Observation that would settle it:** arrange two slots to complete in the same
sample-tick and read the two status bytes.

**6.4.6 `[C]`** A completion for a slot the host has already released is
**harmless**: all three of the host's service arms load the slot's own liveness
shadow first and return if it is free.

### 6.5 Latency

**6.5 `[C]`** The round trip from a ramp reaching its target to the host writing
the follow-up ramp is a system property, not a device one. Munt models the
device's share as a fixed count of samples, `INTERRUPT_TIME`, between reaching
the target and raising the completion (`LA32Ramp.cpp` lines 62 to 70). Munt's
comment marks that count "SEMI-CONFIRMED" and says "a good value is hard to pin
down". The ramp document owns the number. One full-length run gave
p50 = 3.0 sample-ticks and p90 = 3.5 end to end.

### 6.6 The one write-side collision that is not last-writer-wins

**6.6 `[P]`** (PROT-2) §3.6's rule — the parameter write wins — has one
exception, because a completion flag is *set* by the engine and *cleared* by the
write side rather than overwritten:

* a **ramp write** colliding with a completion raise on the same edge: **the
  clear wins**. That is §6.4.3 at the flag layer, and it must hold on the
  colliding edge too.
* a **completion acknowledgement** colliding with a raise on the same edge:
  **the raise wins**. At a raise edge the flag was necessarily clear, so the
  raise is a completion the host has not seen, while the acknowledgement is
  retiring one it already holds. Acknowledge-wins would drop the new completion
  permanently and hang that slot's envelope.

---

## 7. Global registers

### 7.1 The four groups — `R[320 + 16g] … R[325 + 16g]`, `g = 0 … 3`

**7.1 `[O]`** Four identical groups of six registers on a 16-register stride,
written **only during initialisation**, always with the same six values:

```
    00  00  00  80  FF  FF
```

The control ROM analysis does not show their role. Four identical groups, on a
device with 32 slots and a time-multiplexed output path, is consistent with
four output sample-and-hold or time-slot groups, and nothing else has been
proposed that fits. Log the writes; a device that ignores them is correct for
everything either host firmware does. Quirk **Q55**.
**Observation that would settle it:** write a different pattern to one group on
a bench instrument and look for a change in the output timing or level of the
slots that group would serve.

### 7.2 Global control — `R[448] … R[451]`, write

**7.2.1 `[C]`** Four registers, written at both initialisation sites, before the
§7.1 groups:

| register | generation 1 | generation 2 |
| --- | --- | --- |
| `R[448]` | `0x00` | `0x00` |
| `R[449]` | `0xC1` during boot, `0xC0` in run mode | `0xC0` always |
| `R[450]` | `0x00` | `0x00` |
| `R[451]` | `0x00` | `0x00` |

**7.2.2 `[C]`** `R[449][0]` is the only bit that ever differs, and on generation
1 it differs exactly between the boot-time and the run-time initialisation. A
global run/hold or interrupt-enable is the plausible reading, and treating
`R[449][0] = 1` as "still initialising, hold every slot idle" is safe.

**7.2.3 `[P]`** On generation 2 the bit is **never set**. `R[449]` takes the
value `0xC0` at both initialisation sites, and it takes no other value in a
12 M-cycle boot or in any scenario of the register capture. Log-and-drop is
complete and correct on that variant.

### 7.3 What this device does not decode

**7.3 `[P]`** The reverb section's parameter port and the display-adjacent latch
live outside this device's window on both generations. The reverb port's field
packing differs between the two generations by one bit position, which is a
property of that port and not of this interface.

---

## 8. Reset state

**8.1 `[O]`** **The device's own power-up register state is not known.** The
control ROM analysis and the register capture show that both host firmwares, on
both generations, perform a full initialisation before doing anything else, and
that the initialisation consists of exactly three things:

1. `0xFF` written to **all 64 bytes of bank 3** — every slot parked (§5.7.1);
2. `R[448] … R[451]` written (§7.2);
3. the four groups of §7.1 written.

**No per-slot register outside bank 3 is initialised.** A slot's configuration,
shape, and both ramp ports are whatever they were until a note-start burst
writes them.

**8.2 `[C]`** The host's behaviour is only consistent with a device that does
**not** guarantee its slots are idle at power-up: if it did, parking all 32
pitches would be redundant, and it is performed unconditionally at both
initialisation sites on both machines.

**8.3** An implementation should therefore come out of reset with:

| state | value | why |
| --- | --- | --- |
| every slot idle | parked | matches what the host's initialisation establishes |
| every pitch register | `0xFFFF` | the same |
| every ramp accumulator, increment and target | 0 | a frozen ramp raises no completion |
| every pending completion flag | clear | so the first read cannot return a stale event |
| the interrupt line | inactive | §6.2.3 — a spurious read of `0x00` is dangerous |
| every configuration register | 0 | unobservable; 0 is inert for every field |

**8.4 `[P]`** The interrupt line must be inactive out of reset and must never be
asserted with nothing pending, for the reason in **6.2.3**.

---

## 9. Variant summary

Everything in §1–§8 is a statement about the **device**, and the device is the
same on both machine generations. Exactly three things around it differ:

| # | § | generation 1 | generation 2 |
| --- | --- | --- | --- |
| V1 | 1.2 | `R[r]` at host `0x0C00 + 2r`, even addresses | `R[r]` at host `0x0C00 + r`, consecutive |
| V2 | 7.2 | `R[449]` = `0xC1` at boot, `0xC0` in run | `R[449]` = `0xC0` always |
| V3 | — (§7.3) | the out-of-scope reverb port packs its fields one bit up | one bit down |

A fourth difference is not in this document at all but lands on any comparison
between the two machines: the output conditioning of `engine.md` §6.

---

## 10. Claim ledger

| id | claim | method |
| --- | --- | --- |
| WIN-1 | §1.1, §2.1, §2.2 geometry and bank map | the control ROM analysis and the register capture, agreeing on every shared claim |
| WIN-2 | §1.2 the two host mappings | three independent register groups located on the second variant |
| WIN-3 | §1.3.1 the read port | the whole register capture: exactly one read address |
| PROT-1 | §3.1–§3.5 write protocol | 105 713 lane-pair writes in the register capture; the deliberate double write |
| PROT-2 | §3.6, §6.6 write-vs-engine collision | directed collision suite over every register class and every engine phase, 113 cases / 653 checks |
| CFG-1 | §4.1 the `MODE` byte | 40 samples, 8 distinct values; three single-variable stimuli isolating `PAN`, `NOREV` and `NOOUT` |
| CFG-2 | §4.2 the `CONF` byte | 18 of 18 (generated) and 16 of 16 (PCM) predicted bytes exact |
| CFG-3 | §4.3 mode switch reach | write-order census of every note-start burst |
| CFG-4 | §5.3, §5.4 shape and dual lane | 18 of 18 and 17 of 18 + 16 of 16 exact |
| RAMP-1 | §5.1 ramp register shape | every ramp event in the register capture |
| RAMP-2 | §5.2 the port swap | the host's own bank-selection arithmetic, at six call sites, plus 17 of 18 value agreements |
| PITCH-1 | §5.5 pitch register | 16 of 16 exact across three timbres, both slot classes and a transposition |
| ACT-1 | §5.7 activation | four independent evidence kinds; three rejected candidates; the narrowing counted over a 174 s piece in the register capture |
| STAT-1 | §6.1, §6.2 port and encoding | the host's own decode arithmetic, read in the control ROM analysis from two control ROMs that are byte-identical over the whole decode |
| STAT-2 | §6.3 event sources | the host's three service arms, from the control ROM analysis |
| STAT-3 | §6.4.1, §6.4.2 delivery and coalescing | a status-port tap in the register capture over a 174 s piece, 36 830 completions |
| STAT-4 | §6.4.3, §6.4.4 cancellation | a 30-note passage with and without the rule; attack-step and crossing counts, compared with Munt's output |

**Where these claims come from.** `WIN-*`, `PROT-*`, `CFG-*`, `RAMP-*`,
`PITCH-*`, `ACT-*` and `STAT-*` rest on the control ROM analysis and the
register capture, not on Munt. Munt has no register interface at all. The
checking program labels every assertion with its source and prints the two
totals separately. Read that split before treating a `[P]` here as the same
kind of `[P]` as one in `engine.md`.
