<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Vector corpus — the authority (chunk L3)

**Sources.** A generator program produced every vector in this directory. It
calls Munt's `LA32Ramp` and `LA32IntPartialPair` code (`mt32emu`, commit
`4e5cc40c`) for the ramp units, the wave generators and the pair combiner. It
implements the register window, activation, the status port, the pan multiply,
saturation, stream routing and output conditioning from `../regport.md` and
`../engine.md`. An expected value is therefore the output of Munt's code
combined with a model written from these documents. Nobody checked any value
here against physical hardware. `../BUNDLE-README.md` gives the full statement.

This directory holds the test-vector corpus for the LA32 synthesis
chip. **Wherever the prose of any other document is ambiguous, incomplete or
wrong, these files decide.** An implementation is correct when it reproduces
every recorded `expect` object exactly, byte for byte.

No value in a vector comes from physical hardware. Each case is a schedule of
register accesses, a wave-store image, a machine generation and a number of
sample-ticks to run. The recorded values are what the generator computed in
response to exactly that stimulus, starting from power-up.

| file | family | cases | gen 1 | gen 2 | needs a wave store |
|---|---|---:|---:|---:|---:|
| `reset.jsonl`   | the power-up state and the host initialisation | 7 | 6 | 1 | 0 |
| `wave.jsonl`    | the generated-wave datapath, through the window | 76 | 76 | 0 | 0 |
| `ramp.jsonl`    | the two hardware ramp units, through the window | 68 | 68 | 0 | 0 |
| `pcm.jsonl`     | playback mode: addressing, blending, loop and one-shot edges | 31 | 31 | 0 | 0 |
| `pair.jsonl`    | the three structure classes and the pair combiner | 25 | 25 | 0 | 0 |
| `mix.jsonl`     | pan, the leg inversion, both saturation rails, stream routing | 35 | 35 | 0 | 0 |
| `out.jsonl`     | both generations' output conditioning and where it sits | 58 | 29 | 29 | 0 |
| `status.jsonl`  | the completion-report protocol | 26 | 26 | 0 | 0 |
| `open.jsonl`    | decisive cases against the questions the specification leaves open | 25 | 24 | 1 | 0 |
| `gen2.jsonl`    | representative stimuli re-run on the second generation | 25 | 0 | 25 | 0 |
| `session.jsonl` | whole sessions of register writes derived from Munt's control layer | 26 | 13 | 13 | 26 |
| **total** | | **402** | **332** | **70** | **26** |

Between them the cases run **531 600 sample-ticks**, issue **573 500 register
writes** and **127 636 status reads**, and take **2 378 484 wave-store reads**.

The harness in `../harness/` replays these files against a design under test
and reports pass or fail per case; see `../harness/README.md`.

---

## 1. The part as the corpus sees it

Only these things are touched, and they are all pins (`../port-contract.md`):

* **The register port** — 512 byte-wide registers, written and read. *The read
  direction has a side effect*: a read of register 0 retires a completion
  event, and the corpus depends on that. A read is as much stimulus as a write.
* **The sample-tick pacing** — the corpus advances the part one output frame at
  a time (§2).
* **The wave store** — the corpus supplies the contents (§3, §7); the part
  supplies the addresses, and the address sequence is itself an observable.
* **The interrupt line** — one level, driven by the part.
* **The stream outputs** — three stereo pairs plus what the part hands the
  reverb section, per sample-tick.
* **The reverb return** — two `s16` inputs the corpus drives.
* **The machine generation** — one input, fixed for the whole case.
* **A state read-back port** — a side-effect-free view of the part's whole
  architectural state, so a case can be checked at a granularity finer than the
  handful of bytes a host happens to read (§5).

Register numbers and field meanings live in `../regport.md`. This file
documents only what is needed to *execute* a vector.

## 2. Sample-ticks and time

* **sample-tick** — one output frame. Every per-slot quantity advances exactly
  once per sample-tick, and every stream pair is presented once. All corpus
  timing is in these units, and every case's `ticks` field counts them.
* Stimulus lands **strictly between sample-ticks**. An entry keyed to tick *n*
  is applied after exactly *n* sample-ticks have run and before tick *n*+1
  begins, so a write stamped *n* is **in force for sample-tick *n***.
* Within one boundary the order is fixed:

  1. the scheduled **reads**, in the order listed;
  2. the **automatic reads**, if the case asks for them (§3.1);
  3. the scheduled **writes**, in the order listed;
  4. the **checkpoint**, if the case asks for one.

  Reads before writes is what a host does: it is entered on an interrupt, reads
  the status byte, and only then writes the next envelope segment. Putting the
  writes first would retract the very completion the read is there to collect
  (`../regport.md` §6.4.3).

**Power-up state.** Every case begins from power-up: every slot idle, every
pitch register `0xFFFF`, every other register zero, no event pending, the
interrupt line low, both accumulators zero (`../port-contract.md` §2). The wave
store is the only thing that is not zero.

## 3. Case schema

One JSON object per line. Blank lines and lines beginning with `#` are skipped.
`id`, `family`, `note`, `gen`, `wave`, `ticks` and `expect` are always present;
the rest appear only when a case needs them.

```json
{"id":"pair.ring.ss","family":"pair","note":"...","gen":1,
 "wave":"synthetic","wavesize":8192,"wavemem":{"00000":"0000 30fb ..."},
 "ticks":48,
 "writes":[[0,[[256,147],[257,254]]],[24,[[128,255],[129,0]]]],
 "reads":[[8,[0]]],
 "rvout":[1234,-5678],
 "autoread":true,
 "checkpoint_at":[2000,4000],
 "expect":{ ... }}
```

| key | meaning |
|---|---|
| `id` | unique, stable. The leading dot-separated components name the sweep. |
| `family` | one of `reset`, `wave`, `ramp`, `pcm`, `pair`, `mix`, `out`, `status`, `open`, `gen2`, `session`. |
| `note` | human-readable one-liner. Not normative. |
| `gen` | 1 or 2 — the machine generation input, fixed for the case. |
| `wave` | `synthetic` = the case carries its own wave-store image in `wavemem`. `store-g1` / `store-g2` = the case needs the Roland PCM ROM image for that generation (§7), and is skipped without it. |
| `wavesize` | the wave store's size in 16-bit words. Present only when `wave` is `synthetic`; everything the image does not name is `0x0000`. |
| `wavemem` | the wave-store image, as `{"NNNNN": "<hex words>"}`. The key is a **hexadecimal word address**, the value a string of 4-hex-digit big-endian-written 16-bit words laid down from that address. Present only when `wave` is `synthetic`. |
| `ticks` | number of sample-ticks to run. |
| `writes` | `[[tick, [[reg, value], ...]], ...]` in ascending tick order: register writes applied at that boundary, in the order listed. |
| `reads` | `[[tick, [reg, ...]], ...]`: register reads issued at that boundary. Reads have side effects and are part of the stimulus; the byte each returns is recorded in `expect.status_reads`. |
| `rvout` | `[left, right]`, two `s16` values the reverb-return input is held at for the whole case. Absent means `[0, 0]`. |
| `autoread` | when true, register 0 is read repeatedly at every boundary for as long as the interrupt line is asserted, up to 96 reads per boundary. This is the generator's and the harness's model of the host's interrupt service, and the bytes it collects go into `expect.status_reads` in order. |
| `checkpoint_at` | ticks at which the state read-back is sampled into `expect.checkpoints`. |
| `expect` | observables to compare, §5. |

Register numbers and values are decimal in the file; `id` and `note` quote them
in hex. An unknown **top-level** key is ignored, so a later corpus may carry its
own metadata. An unknown key inside `expect` is **not** ignored — see §5.

### 3.1 Why the reads are where they are

A directed case schedules its reads explicitly, at a boundary chosen so that
the case pins one thing: that a completion is delivered at tick *A*+7 and not
*A*+6, that a second read of the same boundary returns the *other* pending
event, that a read with nothing pending returns `0x00`.

A session case cannot do that, because it has thousands of completions. It sets
`autoread` instead. The automatic read loop is the generator's and the
harness's model of the host's interrupt service. It services every completion
the moment the interrupt line goes up, and never reads otherwise.
Across the whole corpus, **no automatic read ever returns `0x00`** — which is
the invariant quirk **Q53** demands and the reason the interrupt line must never
be asserted with nothing pending.

### 3.2 Why a case is a register schedule

The corpus sets up chip state by **writing registers**, never by a back door.
A case that needs a slot sounding writes the note-start burst the host writes;
a case that needs an accumulator at a level writes the ramp command that puts
it there; a case that needs a slot silent writes the parked pitch.

That is a deliberate constraint and it costs almost nothing, because the states
it can reach are exactly the states the interface can express. Two consequences
are worth naming because they are **coverage gaps, not oversights**, and §9
lists them: the shortest wave the length field can express is 2048 stored
words, and the pan field is three bits wide.

## 4. Worked example

`status.end.31` keys a **non-looping** playback slot onto slot 31, lets its
position run off the end of its wave, and reads the status port twice.

Its recorded `status_reads` is `[191, 32]`. Read that carefully. `191` is
`0xBF` — an amplitude-ramp completion (`0xA0 | 31`) which the slot's own
envelope raised first. `32` is `0x20`, and `0x20` is the **slot-end** event for
slot 31: the encoding is the slot index plus one, modulo 32, so slot 31 reports
`0x20` and slot 0 reports `0x01` (`status.end.00` records `[160, 1]`). There is
no special case and no ill-defined value in the range.

The same case's `live` is `0x00000000` and `pending_end` is `0x00000000`: the
event was raised, delivered and retired, and the slot is gone. That single case
is the whole statement of `../regport.md` §6.2.2, and no prose is needed to
make it precise.

## 5. Every `expect` field

Provenance: **B** = a pin (the register port, the interrupt line, the stream
outputs, the wave-memory port); **S** = the state read-back port, which is
side-effect free and exists for verification.

| field | src | meaning |
|---|---|---|
| `state_sha256` | S | SHA-256 over the canonical state image of §5.1. **This is the strong check**: it covers every byte of the part's state, not just the ones spelled out below. |
| `stream_sha256` | B | SHA-256 over every sample-tick's eight stream words — `dry_l`, `dry_r`, `send_l`, `send_r`, `rvin_l`, `rvin_r`, `ret_l`, `ret_r` — each as two little-endian bytes, sixteen bytes per tick, concatenated in tick order. **The second strong check**: it covers the whole output history, not the last tick. |
| `ticks_run` | B | number of sample-ticks that completed. Equals `ticks`. |
| `streams` | B | `[[dry_l, dry_r, send_l, send_r], ...]`, one entry per sample-tick. Present when `ticks` ≤ 48. |
| `aux_streams` | B | `[[rvin_l, rvin_r, ret_l, ret_r], ...]`, same rule. |
| `live` | S | 32-bit hex mask of the slots that are live. |
| `pending_amp`, `pending_cut`, `pending_end` | S | 32-bit hex masks of the pending completion flags, one bit per slot per class. |
| `rc0`, `rc1` | S | `{"<slot>": accumulator}` for ramp port 0 and ramp port 1. **A slot the map does not name must read 0** — the map is exhaustive, not a sample. |
| `regs` | S | `{"0xNNN": "0xVV"}` for every non-zero **committed** register in banks 1, 3, 4, 5 and 7. Exhaustive: a register the map does not name must read `0x00`. Banks 0 and 2 are absent because a ramp command leaves no byte behind — its whole effect is the ramp unit's state, which `rc0`/`rc1` and the state image carry. |
| `irq` | B | level of the interrupt line after the last boundary, 0 or 1. |
| `irq_rises` | B | number of sample-ticks at whose end the interrupt line went from low to high. A read or a write can lower the line but never raise it, so this counts every event the part announced. |
| `irq_at` | B | the tick numbers of those rises, in order. Present when there are at most 64. |
| `status_reads_zero` | B | how many of those reads returned `0x00`. It is `0` in every case where a read was made under the interrupt line, which is the invariant quirk **Q53** demands. |
| `status_reads` | B | the bytes the reads returned, scheduled and automatic together, in the order issued. Present when there are at most 64. |
| `status_reads_n`, `status_reads_sha256` | B | replace `status_reads` when there are more than 64. The digest is over the bytes concatenated in order. |
| `fetches` | B | number of wave-store reads the part made. |
| `fetch_sha256` | B | SHA-256 over the wave-store address sequence, each address as three little-endian bytes, in the order the reads were issued. |
| `fetch_head` | B | the first 32 addresses, so a fetch mismatch is legible rather than a digest. |
| `checkpoints` | S+B | present exactly when `checkpoint_at` is, §5.3. |

An implementation must match **all** present fields. An `expect` key a reader
does not recognise **fails the case** rather than being silently skipped: a
corpus that needs a new observable needs harness support, and quietly passing
would hide that.

### 5.1 The canonical state image

`state_sha256` is SHA-256 over **2030 bytes**, read out of the state read-back
port region by region in ascending selector and ascending index, concatenated
with no padding and no separators. `../port-contract.md` §10 is the table of
record; in summary:

| bytes | contents |
|---:|---|
| 0…255 | per slot, 8 bytes: the four configuration lanes, the committed pitch, and two low-lane holding bytes |
| 256…383 | per slot, 4 bytes: two more low-lane holding bytes, the status byte, the wave segment index |
| 384…639 | per slot, 8 bytes: the wave position and the square-segment position |
| 640…895 | per slot, 8 bytes: the resonance position, quadrant, blend factor and output signs |
| 896…1087 | per slot, 6 bytes: the two output log magnitudes and the slot sample |
| 1088…1215 | per slot, 4 bytes: the two note-start resonance constants |
| 1216…1471 | per slot, 8 bytes: ramp port 0's accumulator and target |
| 1472…1599 | per slot, 4 bytes: ramp port 0's step and flag byte |
| 1600…1855 | ramp port 1's accumulator and target |
| 1856…1983 | ramp port 1's step and flag byte |
| 1984…2029 | the global registers, the interrupt level, the next status byte, and the eight stream words |

Three things about that image are worth stating plainly.

* **It contains the low-lane holding bytes.** A two-lane register commits on
  the high lane's write (`../regport.md` §3.3), so the low lane sits in a
  holding byte until then. Nothing audible depends on it, and it is in the
  image anyway, because an implementation that does not have one has not
  implemented the commit rule. Quirk **Q49** is the standing of the rule
  itself.
* **It contains the two output log magnitudes of every slot**, including a slot
  that is idle. A note start does not clear them (`../math-wg.md` §11), so what
  a previous note left there is observable until the first sample-tick of the
  next one overwrites it, and `reset.config_without_pitch` records that.
* **It does not contain the elapsed tick count.** That is `ticks_run`, recorded
  separately, so a state mismatch and a timing mismatch are two different
  failures.

### 5.2 Two digests, and what each one catches

`state_sha256` is the part's state at the end of the run. `stream_sha256` is
everything it emitted along the way. They fail differently, and the difference
is diagnostic:

* streams differ, state matches → the arithmetic is wrong somewhere that
  converges: a pan coefficient, a saturation rail, a conditioning transform;
* state differs, streams match → the *bookkeeping* is wrong: a position that
  advanced differently, a flag that did not clear, a holding byte;
* both differ → start with `irq_at` and `fetches`, which localise the tick.

The sparse maps (`live`, `rc0`, `regs`, …) are redundant with `state_sha256` and
exist so that a failure is legible. If the digest differs and every named field
matches, the divergence is in a byte no field names — bisect with
`checkpoint_at` instead, or with a shorter case in the same family.

### 5.3 Checkpoints

A checkpoint is a long run's replayable milestone. Each entry is an object with
exactly these keys:

```json
{"tick":2000,"reads":37,"fetches":8192,"state_sha256":"..."}
```

`tick` is the boundary the checkpoint was taken at and matches `checkpoint_at`
entry for entry; `reads` is how many status reads had been issued by then and
`fetches` how many wave words had been read. A run that diverges at tick 5300
fails at the first checkpoint past it rather than only at the end, which is the
difference between a bisectable failure and a shrug.

## 6. What each family covers

**`reset.jsonl`.** The power-up state with no stimulus at all, and again after
eight idle sample-ticks. The host initialisation of `../regport.md` §8.1 — all
64 pitch bytes parked, the four global control registers, the four global
groups of six — on both machine generations. A read of the status port with
nothing pending. A ramp command written to an **idle** slot, which moves
nothing and raises nothing. A complete note-start burst with the activating
pitch withheld, which leaves the slot silent and shows what a burst does *not*
do on its own.

**`wave.jsonl`.** Thirteen pulse widths from 0 to 255, including the four codes
either side of the 128 boundary where the asymmetry begins, all at a pitch
short enough that eighty sample-ticks sweep several whole wave periods — at a
note-range pitch one wave period is about 1400 sample-ticks and a short case
never leaves the first quarter-sine, so a plateau length changes nothing. Eighteen resonance
values covering every decay-slope bucket. Fourteen base cutoffs, placed at and
either side of the midpoint, the resonance-decay threshold and the ceiling, plus
the two values that bracket the clamp. The sawtooth multiply on and off at two
cutoffs. Eleven pitch words spanning the whole 16-bit range the activation gate
admits. Eight amplitude levels including 0, 1, 254 and 255. The resonance notch
at maximum resonance and full amplitude, where the resonance path wraps to
silence at its own peak. Three mid-note rewrites that separate the fields read
live from the field latched at note start. A cutoff ramp sweeping the whole wave
geometry, the clamp reached from above, and the very first sample-tick after
activation, which uses the reset geometry whatever cutoff is presented.

**`ramp.jsonl`.** Twenty-four rate codes in both directions — 48 cases —
spanning every exponent and all eight mantissa steps. The freeze code and the
slowest descending code, which differ in one bit and share a rate code. Targets
on the wrong side of the accumulator in both directions. Overshoot in both
directions. The completion at *A*+7 and the re-arm every eight sample-ticks
after it. A command that cancels a pending completion, and the same sequence
with the completion read first. The port swap: a generated-wave slot's cutoff on
port 0 and amplitude on port 1, a playback slot's amplitude on port 0. A live
ramp command on a playback slot's unused port. The increment lane written eight
sample-ticks before the target lane. The abort command the host uses when it
steals a slot. The same command written twice back to back. And the ramp ports
written before, and after, the activating pitch.

**`pcm.jsonl`.** Looped and one-shot playback, the one-shot's terminal event and
the frozen position after it. Four length exponents and four start pages. A wave
of nothing but the two silent stored codes, and a wave of nothing but the
loudest of both signs. Two pitches low enough to show the blend staircase, and
the coarser staircase an octave below that. Seven playback pitches and four
amplitude levels. The two spare bits of the configuration lane written three
ways. The loop flag cleared mid-note. And the wave-store read count for one
playback slot and for two.

**`pair.jsonl`.** All three structure classes. Class SUM with the lead alone,
the follow alone, and both — the case that decides how two independent voices
on one pair are mixed. Both ring classes with generated-wave slots, with a
playback follow, with a playback lead, and with playback in both positions. The
same playback configuration in the follow position of a ring pair and of a SUM
pair, which is what isolates the interpolation restriction. The wave-store read
count for both, which is the same restriction seen at the fetch port. A ring
pair with a dead follow, with a dead lead, and with a follow parked while the
lead sounds on — in both ring classes, because the answer differs. Two
short-period, maximum-resonance slots that drive both operands of the ring
product past the fourteen-bit reduction, on both signs. A ring pair whose follow
carries a different pan position, which is never consulted. Two ring pairs
sounding together. And a pair leaving the ring class mid-note.

**`mix.jsonl`.** All eight pan positions on an additive slot and on a
subtractive one. The same configuration on one slot of each of the eight
quarter groups. All thirty-two slots live at once. Sixteen loud slots in the
additive groups panned hard, which holds the accumulator at `+32767`; the same
in the subtractive groups, which holds it at `-32768`; and both at once, one
rail per channel. **Those three are the whole evidence that the negative rail is
reachable at all** — quirk **Q42**, which also explains why the two rails do not
look symmetric at the pins. A case whose partial sum passes a rail on the way,
which is what makes the accumulation order observable. Routing to each stream, both
streams at once, a flag toggled mid-note, and a ring pair routed by its lead.

**`out.jsonl`.** Twenty-three stream words per generation driven onto the reverb
return, spanning zero, ±1, the in-range boundary at ±16384, values that fold,
and both rails. Two loud slots hard panned into the send stream so the
unconditioned word sweeps continuously across the folding boundary — 16 of 48
sample-ticks out of range, and the two generations differ on 18 of them. The
send accumulator held at each rail. A quiet in-range signal, where the two
generations differ by one count on every negative word. And the placement case:
what the reverb section is handed, and what comes back out of it, on both
generations.

**`status.jsonl`.** Amplitude completions on six slots and cutoff completions on
four, spanning slot 0 and slot 31. Slot-end events on four slots, including the
two that pin the modulo-32 encoding at both ends. Two events pending and read
one at a time. Two completions of the same class on the same slot before either
is read. A ramp command, a park and an activation each cancelling what was
pending. The interrupt line tracking the pending set. Two completions of one
slot, and two slots completing in the same sample-tick. A 400-tick run with
eight slots and sixteen ramps under automatic service, 487 reads and not one of
them `0x00`. A slot-end acted on the way a host acts on it. A playback slot the
host parks, which raises no slot-end event. And a playback slot's unused ramp
port completing, which raises nothing at all.

**`open.jsonl`.** Described in §8.

**`gen2.jsonl`.** Twenty-five representative stimuli from the other families,
re-run with the generation input changed. The second generation differs from
the first in exactly one thing — the output conditioning and where it sits — so
a design that gates anything else on that input fails here and nowhere else.

**`session.jsonl`.** Thirteen whole sessions of register writes derived from
Munt's control layer, on each generation, described in §7.

## 7. The wave store, and the session cases

The 26 `session.jsonl` cases carry no `wavemem`. They run against the Roland
PCM ROM images of the MT-32 and the CM-32L, which the repository does **not**
contain.
Supply them to the harness as a flat file per generation (`--wave1`, `--wave2`).

### 7.1 Building the store from a wave image

A wave image is twice as long as the store it holds: the two 8-bit halves of
every stored word are **interleaved byte by byte**, and the sixteen bits of a
stored word are assembled from them in a fixed order. The bit order table and
the unpacking loop below reproduce Munt's `Synth.cpp`, lines 656 to 672. With
`s` the first byte of
a pair and `c` the second, the stored word `w` at that address is

```
    order = [0, 9, 1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 13, 14, 15, 8]

    for u = 0 .. 15:
        o      = order[u]
        bit    = (o < 8) ? ((s >> (7 - o)) & 1) : ((c >> (7 - (o - 8))) & 1)
        w[15-u] = bit
```

The result is the sign-and-log word `../math-wg.md` §10.1 specifies: bit 15 is
the sign and bits 14…0 a log magnitude. The harness does this; it is written
out here so a store built any other way can be checked.

### 7.2 Identifying a store by content

| tag | store words | image bytes | SHA-256 of the image |
|---|---:|---:|---|
| `store-g1` | 262 144 | 524 288 | `d9164063f293410cf33f2f64cdcea6893b44723fe41938e07ec9aef58b406238` |
| `store-g2` | 524 288 | 1 048 576 | `0dc50190bb7ea3fb212c970346b771a511772b528801e7eda6d27efda8c40698` |

`store-g1` is the Roland PCM ROM image of the MT-32 and `store-g2` is the
Roland PCM ROM image of the CM-32L. The two image sizes equal the sizes of the
full MT-32 and CM-32L PCM ROM entries in Munt's ROM table (`ROMInfo.cpp`).

If your files hash to those digests, the session cases are runnable and their
recorded values apply to you unchanged. If they do not, you have different
images, and only the 376 `"wave": "synthetic"` cases are meaningful — run those
and skip the rest.

### 7.3 The sessions

A session case is an ordinary case in every respect: a machine generation, a
literal schedule of register writes at literal sample-tick numbers, automatic
status service, a tick count and an `expect`. There is no host model to
implement and no policy to guess. The register writes were derived from Munt's
control layer as it played MIDI input. That layer is Munt's `TVA`, `TVF`,
`TVP`, `Partial` and `PartialManager` classes, which reimplement the Roland
firmware. The file carries those writes in the register numbering of
`../regport.md`. They are not a log of the Roland control ROM's writes.

The session writes follow Munt and not the control ROM in two respects. The
first is the abort form of quirk **Q57**. A session aborts a slot with a single
write of increment `0xFF` with target `0x40` to the amplitude ramp, where the
control ROM writes `0xFF` and `0x00` to both ramp ports. The second is the
amplitude targets of quirk **Q58**.

| scenario | ticks | writes (gen 1 / gen 2) | what it drives |
|---|---:|---|---|
| `boot` | 6 000 | 96 / 92 | power-up and the host initialisation, no note traffic at all |
| `note_pcm` | 24 000 | 4 388 / 4 384 | one note of a timbre whose partials include playback slots |
| `note_synth` | 24 000 | 476 / 472 | one note of a generated-wave timbre, attack through release |
| `note_hybrid` | 20 000 | 35 822 / 35 818 | two parts, generated-wave and playback slots together |
| `ring_nomix` | 24 000 | 500 / 496 | a ring-modulated timbre in the no-mix class |
| `ring_mix` | 24 000 | 500 / 496 | the same timbre with the lead slot mixed in |
| `chord` | 22 000 | 18 648 / 18 644 | a four-note chord across two parts |
| `poly` | 20 000 | 56 875 / 57 779 | a ring timbre played polyphonically, twice |
| `bend` | 22 000 | 16 908 / 16 904 | one note under a continuous pitch bend |
| `loud` | 14 000 | 65 518 / 65 514 | every part at maximum level and hard pan: the rails |
| `revsplit` | 22 000 | 14 082 / 14 078 | a flagged and an unflagged part sounding together |
| `rhythm` | 24 000 | 532 / 528 | a rhythm-part passage on the percussion channel |
| `steal` | 14 000 | 74 486 / 61 500 | more notes than the machine has slots: aborts and re-keys |

Together they run **520 000 sample-ticks**, issue **565 536 register writes**
and **127 091 status reads**, and take **2 374 884 wave-store reads**. Each
carries between 2 and 11 checkpoints, 234 in all.

These 26 are the corpus's long-run check. The directed families show that an
implementation does the documented thing when asked a pointed question. The
sessions show that it reproduces the generator's output over whole passages of
register writes derived from Munt's control layer.

## 8. The open questions, and what the corpus does about them

Five questions the specification leaves open are reachable by a case, in the
sense that the interface can express the configuration and the part will answer.
For each of them the corpus **records the answer this specification adopts**,
and says so here rather than pretending the question is closed. Nothing about
the real silicon is settled by any of them.

### 8.1 `Q35` — two independent voices sharing one pair

`open.e02.pans.g1` keys two unrelated voices onto slots 0 and 1, hard panned in
opposite directions and in neither ring class. `open.e02.pans.lead_only` and
`open.e02.pans.follow_only` are the same two voices one at a time.

Recorded, at the ninth sample-tick: lead alone `(0, 22362)`, follow alone
`(4310, 0)`, both together `(4310, 22362)`. **Each voice appears at its own
stereo position, and the two contributions accumulate separately.** That is the
per-slot mixing of `engine.md` §3.3.1, and it is what the register interface's
per-slot pan field and per-slot output-suppress bit are only consistent with.

`open.e02.rails` is the same reading where it is not merely a stereo
difference: two loud voices panned the same way take **two** saturating adds
where a single summed contribution would take one, so the two readings differ
in value and not just in placement once a rail is reached.

### 8.2 `Q44` — a ring pair whose two slots disagree about the reverb send

`open.e07.lead_flagged` puts the lead in the send stream and the follow in the
dry one; `open.e07.follow_flagged` is the reverse; `open.e07.both_flagged` is
the configuration a host actually produces.

Recorded, at the ninth sample-tick: lead flagged → `dry (0,0)`,
`send (-2160,-1620)`; follow flagged → `dry (-2160,-1620)`, `send (0,0)`; both
flagged → `send (-2160,-1620)`. **The lead's flag alone decides, the follow's
is dead, and the product appears in exactly one stream.** That is the rule
`engine.md` §5.2.2 states, and these three cases are the only place it is
exercised.

### 8.3 `Q36` — the structure class is read out of the output-suppress bits

`open.e12.odd_noout` keys an ordinary, unpaired voice onto an **odd** slot with
its output-suppress bit set, with its even neighbour sounding an unrelated note.
`open.e12.odd_plain` is the same two voices with the bit clear.

Recorded, at the ninth sample-tick: with the bit clear `(6886, 19782)`, with it
set `(2802, 16820)`. **They differ, and they differ because the pair has become
a ring pair**: the even neighbour's own waveform is replaced by a ring product
of the two. That is exactly the failure `../regport.md` §4.1.5 warns about, made
concrete. It is not evidence that the part does this; it is evidence that
*this specification* does, and that a host which sets that bit on an ordinary
odd slot would hear it.

`open.e12.even_noout` and `open.e12.even_plain` are the other half of the same
reading: an ordinary voice on an **even** slot with the suppress bit set, and
the same voice with it clear. They are **identical**, because the class is read
out of the *follow* slot's bit and the lead's is consulted only inside a ring
class. Quirk **Q37** is that corner: the reading of Q36 gives the lead's bit a
meaning without saying it is read only inside a ring class, and these two cases
are what pin it.

### 8.4 The odd pan coefficients

`open.pan.field` sweeps the whole pan field on eight slots at once. The field is
three bits wide, so the eight positions it can express reach exactly the eight
even entries of the coefficient table. **No case reaches an odd entry, because
no register in the window can ask for one.** Whether the coefficient table is
really fifteen entries or eight is not settled by anything here; it is settled,
for an implementation, by the fact that nothing can address the other seven.

### 8.5 `Q49` — where a two-lane register commits

`open.e11.commit_gap` writes a ramp increment lane, waits sixteen sample-ticks,
and then writes the target lane. `open.e11.commit_together` writes the two back
to back at the later boundary.

**The two are identical**, tick for tick, because this specification latches the
low lane and commits on the high one. A design that acted on the increment lane
as it arrived would start moving sixteen sample-ticks earlier and fail the first
case while passing the second. That is the whole content of quirk **Q49**, and
the corpus pins the choice rather than the question.

### 8.6 Two more the corpus records without deciding

`open.e13.split_1f` and `open.e13.split_ff` write a configuration byte whose two
views of the resonance value **disagree** — a byte no host sends. The corpus
records what this specification's decoding does with it (it reads the five-bit
field and derives the decay index from it, so the two cases are identical); an
implementation that reads the three-bit field instead is bit-exact for every
consistent byte and differs on these two. Quirk **Q50**.

`open.tdone` records the completion delay through the port: an instant ramp on
one slot, with the interrupt line sampled every sample-tick. The recorded
`irq_at` is `[8]` for an arrival on tick 1 — seven sample-ticks later. That
number is `INTERRUPT_TIME` in Munt's `LA32Ramp.cpp`, which Munt's comment marks
"SEMI-CONFIRMED" (`../math-ramp.md` §6.2). This case is the whole
of what the corpus can say about it: change it and every case in the corpus
changes with it.

## 9. Reproducibility

**Determinism.** Every case is a closed experiment. It begins at power-up, lays
down a literal wave-store image, applies a literal list of accesses at literal
sample-tick numbers, runs a literal number of ticks, and reads back. There is no
seed, no wall-clock time, no randomness and no hidden input: the only thing
outside the file itself is the wave store of §7, and 376 of the 402 cases do not
need even that. Running the same case twice therefore has to produce the same
`expect` object, in the generator and in any correct implementation.

**Self-checking fields.** `state_sha256` and `stream_sha256` between them cover
every byte of state and every sample the part emitted, so a case cannot be
passed by matching only the fields spelled out in the sparse maps.
`fetch_sha256` covers the whole wave-store address sequence, which no other
field reaches. `irq_rises` and `status_reads` fix *when* the part announced
things, catching an implementation that gets the right answer at the wrong time.

**Ordering is part of the stimulus.** Reads have side effects (§1), and so does
writing a register at one boundary rather than another. A run that reorders or
elides them is running a different experiment.

**How to verify a case by hand.** Take a `"wave": "synthetic"` case. Build a
`wavesize`-word store, zeroed, and lay its `wavemem` chunks into it. Reset the
part. For `tick = 0 … ticks`: apply that boundary's reads, then its automatic
reads if `autoread` is set, then its writes, then its checkpoint; then, unless
this is the last boundary, run one sample-tick and record the eight stream
words. Read back the 2030 bytes of §5.1, hash them, and compare. Nothing else
is required, and nothing in the case depends on anything not written down in it.

## 10. Known coverage gaps

Stated plainly, because an implementer will otherwise assume the corpus is
tighter than it is.

1. **The runaway loop is unreachable.** `../math-wg.md` §10.4 describes a
   looped playback slot whose step exceeds its whole loop length, so the single
   subtraction is not enough and the position grows without bound. The shortest
   wave the length field can express is **2048 stored words** and the largest
   step any pitch word produces is **1023.5 words per sample-tick**, so the
   condition cannot be reached through this interface at all. No case tries.
   Implement the single subtraction as specified; nothing here can tell you
   whether the part would really run away.

2. **The odd pan coefficients are unreachable**, §8.4. `../engine.md` §4.1.4
   carries the same gap from the datapath's side: the coefficient table may
   really be fifteen entries or eight, and no register in the window can ask
   for one of the seven odd ones. `open.pan.field` sweeps everything that can
   be asked for.

3. **The completion delay is one number taken from Munt.** Every case in the corpus was
   recorded against a delay of seven sample-ticks. The number is
   `INTERRUPT_TIME` in Munt's `LA32Ramp.cpp`. Nothing here measures it,
   nothing here brackets it, and `../math-ramp.md` §6.2 is honest that a real
   asynchronous handshake would probably not be a constant — it is the single
   `[O]` that `../math-ramp.md` §9 names first, and `../math-wg.md` §15 repeats
   it. Keep it a parameter. `open.tdone` (§8.6) is the whole of what the corpus
   says about it, and it says the number this corpus was recorded at, not the
   number the part uses. Change it and every case changes with it.

4. **Nothing writes a non-zero base cutoff to a playback slot and listens.**
   `../regport.md` §5.6 says the cutoff word is forced to zero for such a slot
   and stays `[C]` for exactly this reason: a slot's base-cutoff lane and its
   wave start page are the same byte, so the configuration cannot be written at
   all. `ramp.pcm.port1_live` runs a live ramp on the port that would carry the
   cutoff for a generated-wave slot and records that nothing moves, which is
   the nearest the interface can get. The claim stays corroborated rather than
   proven.

5. **The reverb section is an interface, not a behaviour.** `rvout` is a
   constant the case drives; nothing here models a reverb. What the corpus pins
   is the *placement* of the output conditioning relative to that interface, on
   both generations, which is the part of `engine.md` §6.5 that is the chip's.

6. **The global registers are logged and inert.** `reset.init` writes all
   twenty-eight of them and records them in `regs`; no case gives any of them a
   value other than the one both host firmwares write, and nothing observes an
   effect. A design that ignores them entirely passes every case. Quirk **Q55**.

7. **Sweeps are decimated, not exhaustive.** Thirteen pulse widths of 256,
   eighteen resonance values of 31, fourteen base cutoffs of 256, twenty-four
   rate codes of 128. There are no cross-products beyond the ones §6 spells out.

8. **Two session scenarios do not replay Munt's own rendered output sample for
   sample.** The comparison is between a case's stream output and the stream
   output of Munt itself. 22 of the 26 session cases replay Munt's stream
   output sample for sample. `poly` and `steal`, on both generations, do not.
   They are the two scenarios that fill the machine, and they are the two
   where the slot allocation of Munt's partial allocator and the fixed
   neighbour pairing of `engine.md` §2.1 cannot both be satisfied. Quirk
   **Q34** is why. The generator moved such a pair to neighbouring slots to
   satisfy `engine.md` §2.1. The move took a ring pair or an unpaired partial
   out of its group of four slots, which flips the pan sign of quirk **Q43**.
   The values in the four cases are what the generator computed for the
   register schedule the file carries. That schedule is the only thing an
   implementation is being asked to reproduce, and the four cases are as
   self-checking as any other.

9. **Nothing drives the generation input mid-case.** It is fixed for the whole
   of every case, and an implementation may treat it as a build constant.

10. **The corpus never issues a register access inside a sample-tick.**
    `../port-contract.md` §4 lets an implementation assume that, and nothing
    here tests what happens if the assumption is broken.

11. **Nothing here says where the output permutation lives.** The corpus
    observes the three stereo pairs at the module's pins, so it records the
    conditioning of `../engine.md` §6 as being *inside* the part, and
    `out.place.g1` / `out.place.g2` pin its placement relative to the reverb
    interface on both generations. Whether the real permutation is on the die
    or in the board wiring around it is `../engine.md` §6.7's open item and
    nothing in these files can distinguish the two. Put it wherever you like as
    long as §6.5's table holds at the pins.
