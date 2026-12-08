<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# BReverb — reverb device behavioural specification

Start here.

## What the device is

This bundle specifies the Boss reverb chip of the Roland MT-32 family of sound
modules, released from 1987, as the Munt emulator models it. "Sources" below
names the model. The specified device is a **stereo-in, stereo-out reverb
block**, a small fixed-point integer datapath over ring buffers. It
consumes one input pair and produces one wet pair per **sample-tick** — one
frame at 32 kHz — and it has exactly three parameters: a two-bit **mode**, a
three-bit **time** and a three-bit **level**.

In modes 0, 1 and 2 it is a classic series-parallel reverb: the two inputs are
quartered and summed to one mono signal, scaled by a dry amp, delayed through
an **entrance** element that carries a one-pole lowpass, passed through **three
series allpasses**, and fanned out to **three parallel feedback combs**. Six
taps — three per channel, one per comb — are combined by a three-way mix that
weights its first two arguments by 3/2, clipped once, and scaled by a wet
level. In mode 3 it is something else entirely: a **single 16 003-cell
tap-delay ring** with a movable feedback tap, one output tap per channel, no
allpasses, no entrance element, no mix and **no saturation anywhere**.

Everything is `s16` and everything **wraps**. There is exactly one saturating
operation in the whole device — the modes-0-to-2 output mix — and mode 3 does
not reach it. The only multiply is by an unsigned 8-bit factor in units of
1/256, with an arithmetic shift that rounds toward negative infinity. That
floor adds a DC term to the output of Munt's integer renderer, and this
specification keeps it.

The device holds **two complete settings sets** — one for the MT-32 persona,
one for the CM-32L / LAPC-I persona. The topology, the arithmetic, the tick
order, the tap timing and the parameter logic are **bit-for-bit identical**
between them; only the numbers differ. One input selects between them.

The goal of this bundle is a **bit-exact** implementation: same input pairs and
same parameter traffic in, same wet pairs out, sample-tick for sample-tick,
from power-up.

## Sources

This specification was written from the source code of Munt, the MT-32
emulator, library `mt32emu`, at commit
`4e5cc40cd1f70ff5fc0a37b76adf44cf23362397`. Munt's authors are Dean Beeler,
Jerome Fisher and Sergey V. Mikayev. "Munt" in this bundle means that code.

The behavioural documents were written from the file `BReverbModel.cpp` and
from the reverb calls in `Synth.cpp`. They specify one renderer in that file.
It is the integer renderer `BReverbModelImpl<IntSample>` in the build without
`MT32EMU_BOSS_REVERB_PRECISE_MODE`, which is Munt's default (`internals.h`).
"The device" in this bundle means that renderer. `port-contract.md` adds facts
about the deployment and marks each one `[D: deployment]`. "The deployment" is
the FPGA integration this module drops into. It is not a Roland instrument.

A generator program produced the vectors. It ran Munt's
`BReverbModelImpl<IntSample>` and recorded its output. It drove the model
class directly. A second model, written from the bundle documents, ran in step
with it. The generator program, the second model and the 29 deliberately wrong
variants of `vectors/README.md` §7 are not part of this repository.

Nobody checked any statement in this bundle against physical hardware. A
passing test means an implementation reproduces the recorded output of Munt's
code.

Munt's authors state their own sources in comments in `BReverbModel.cpp`:

- Lines 25 to 27: "Analysing of state of reverb RAM address lines gives exact
  sizes of the buffers of filters used. This also indicates that the reverb
  model implemented in the real devices consists of three series allpass
  filters preceded by a non-feedback comb (or a delay with a LPF) and followed
  by three parallel comb filters".
- Lines 57 to 58 and 126 to 127, above the two settings sets: "Found by
  tracing reverb RAM data lines (thanks go to Lord_Nightmare & balrog)."
- Lines 333 to 334, above the allpass: "This model corresponds to the allpass
  filter implementation of the real CM-32L device found from sample analysis".
- Lines 259 to 263, above the output mix: "Thanks to Mok for discovering, the
  adder in BOSS reverb chip is found to perform addition with saturation to
  avoid integer overflow." The same comment says Munt checks for overflow at
  the output mix only, "for performance reasons", "despite this isn't actually
  accurate".

Munt's comments describe the precise mode as closer to the chip. Line 197
says the precise mode's bit-serial multiply "tries to emulate exactly Boss
multiplication operation (at least this is what we see on reverb RAM data
lines)". Line 248 says of the precise mode's allpass term: "This introduces
reverb noise which actually makes output from the real Boss chip
nondeterministic". This bundle specifies the build without the precise mode,
so it has neither.

## Document map

| file | answers |
|---|---|
| `math-elements.md` | The arithmetic: the integer types and the global 16-bit wrap rule, the single saturation point, the ring and its advance-and-read primitive, tap addressing, the scaled multiply and the two fixed shifts, the output mix and its clip, and the four element kinds — allpass, comb, entrance delay, mode-3 tap delay — each in closed form. §6 is the complete wrap-point inventory. **Read this first.** |
| `topology.md` | The dataflow: how the elements are wired, the exact tick order in both topologies, **where each output tap is read relative to its own element's update**, the mode-3 delay-constant budget, parameter application including the kill and the mode-3 dry-amp displacement, and mode change and reset. §7 is what it deliberately leaves free. The read order is the order of Munt's code. Munt's comments at `BReverbModel.cpp` lines 591 and 601 explain the two early reads as a ring-buffer detail: "If the output position is equal to the comb size, get it now in order not to loose it". |
| `settings.md` | **Every number**, for both personas and all four modes: ring lengths, filter factors, the entrance amp, all tap positions, the feedback tables, the dry-amp and wet-level tables, the mode-3 tap tables and its feedback selector. §2 is the length-presentation convention and is the single most likely place to introduce a one-sample error — read it before any table. §9 is the exhaustive delta between the two personas. |
| `quirks.md` | **27 numbered anomalies** (one — Q3 — retired in place by the 2026-08-30 errata, its number kept and not reused) — every place the device does something a careful engineer would plausibly write differently. Several are things whose only defect is that they look like transcription errors, and those are the important ones, because the natural reaction to a transcription error is to fix it. §28 is the index. Read it once before you start and again when a vector fails. |
| `port-contract.md` | The pin-level contract of the module you are asked to produce, `breverb`: the 14-port declaration, the timing discipline, clocking and reset, the deployment's frame and its 200-clock latency budget, the resource envelope, the recreation window and the lazy-clear licence, parameter semantics, what the module does not contain, the compliance checklist and the acceptance bar. **Normative.** |
| `vectors/README.md` | How to read and execute a case, what every `expect` field means, the exact definition of every stimulus generator, what the corpus deliberately does *not* contain and why — §6 the coverage map, §7 the mutation matrix, and §8 the negative space: four things a vector provably cannot show. |
| `vectors/*.jsonl` | The corpus itself: **883 recorded cases**. **Wherever prose and vectors disagree, the vectors are right.** |
| `harness/` | A self-contained Verilator testbench that replays the corpus against your module and reports pass or fail per case, plus two stub designs — one silent, one a pass-through. |

**Suggested order.** `math-elements.md` §1–§4, then `port-contract.md` §1–§7,
then `vectors/README.md` §1–§5 and one case by hand. Then the rest of
`math-elements.md` and all of `topology.md` with `quirks.md` open alongside.
`settings.md` when you start filling in tables — but read its §2 first,
whenever that is. `harness/README.md` when you have something to run.

**Document labels.** Each document was written as a numbered part of one
specification and its title still carries the label: B1 `math-elements.md`,
B2 `topology.md`, B3 `settings.md`, B4 `quirks.md`, B5 `port-contract.md`.
A reference of the form `Q13` is a **quirk id**, not a file. A `[E-nn]`,
`[T-nn]`, `[S-nn]` or `[P-nn]` is a **claim id**, and each document's closing
ledger is the index of record for its own.

## What is normative

**All five documents are normative, and so is the corpus.** Nothing in this
bundle is a suggestion. Specifically:

- `math-elements.md`, `topology.md` and `settings.md` specify the device.
  Together they are a complete description: an implementation written from
  those three alone, with no other input, reproduces the corpus. The check
  behind this claim is the second model that `vectors/README.md` §10
  describes. That program is not part of this repository.
- `quirks.md` is *informative by intent and normative by content* — every entry
  restates something the other documents already specify. It adds salience, not
  behaviour. Nothing there overrides them.
- `port-contract.md` is normative at the pins, and it is where every question
  the behavioural documents leave open is **closed**. Its `[O]` entries state
  which way the choice went; none of them means you may choose.
- `vectors/` outranks all of it. Where prose and a recorded case disagree, the
  case is right and the prose has a bug.

**Claim tags.** Every numbered claim in the behavioural documents carries one:

| tag | meaning | what to do about it |
|---|---|---|
| **[R] reference-exact** | Transcribed from Munt's `BReverbModel.cpp`. Not checked against physical hardware. | Implement it exactly. |
| **[D] derived** | A proved consequence of one or more `[R]` claims, such as a bound, an equivalence or a reachability argument. It adds no assumption. Not checked against physical hardware. | Rely on it; it is where the permitted optimisations are stated. |
| **[O] open** | Munt's `BReverbModel.cpp` does not determine it. The text says what an implementation must choose. Not checked against physical hardware. | Read the entry and do what it says. `port-contract.md` closes every one that reaches the pins, and the corpus was recorded against those closures. |

`port-contract.md` uses the same three, with `[D: deployment]` marking a fact
whose ground is the FPGA integration this module drops into, not Munt's code.
Those are as binding as any other.

Revision 2. Provenance and attribution stated, no behavioral change.

**Errata.** Four claims were revised on **2026-08-30** after the corpus was
run against 29 deliberately-wrong implementations and two of them turned out to
be uncatchable. The 29 implementations are variants of the second model that
"Sources" describes, and they are not part of this repository.
Each revision is marked in place, at the clause it changes, and
`vectors/README.md` §8 is the finding that prompted it. One quirk — **Q3** —
was retired; its number is kept, unreused, carrying the retraction. If you are
reading a clause marked *errata 2026-08-30*, the marked text is the current
one.

## Running the harness

Verilator 5.x and a C++17 compiler, and nothing else — the JSON reader, the
SHA-256 and every stimulus generator are inside `harness/sim_main.cpp`.

```
cd harness
make run VECTORS=../vectors DUT=/path/to/your_breverb.sv
```

Your module must present the port list of `port-contract.md` §1 exactly; it is
instantiated by name. The harness paces the design at **768 clocks per
sample-tick**, drives the settings-set input before releasing reset, issues
every parameter write a whole frame ahead of the tick it affects, checks one
`wet_valid` per tick within the **200-clock budget**, and compares every
verbatim span and the full-stream digest.

Before comparing any wet sample it compares its own reconstruction of the input
stream against the case's `stim_sha256`, and reports a mismatch differently —
*"STIMULUS reconstruction is wrong, not the design"*. A failure whose only line
is `stim_sha256:` is not a bug in your module.

Two stubs ship, and neither is a partial implementation:

- `make selftest` runs 20 cases whose wet output is genuinely zero on every
  tick against the silence stub. It exercises the frame, the strobe rule, the
  latency budget, `busy`, the parameter-write window, recreation and reset —
  everything except the audio. It must exit 0.
- `make selftest-echo` runs 20 cases, one per stimulus generator, against a
  pass-through stub with `--stim-only`. Because the observed wet stream *is*
  the stimulus, a pass proves the pacing, the per-tick input delivery and the
  harness's own stimulus reconstruction, which silence cannot show.

Bring a design up cheapest-first: selftest, `impulse.jsonl` (geometry),
`timing.jsonl` (tap read placement — expect the first real bug here),
`sweep.jsonl` (all 512 parameter points), then everything. `harness/README.md`
§6 is the order and §5.1 is how to read a failure.

## The acceptance bar

**All 883 vectors green, at the default 200-clock budget.**

```
883 pass, 0 fail, 0 skip, 0 error
```

and exit status 0, plus `20 pass, 0 fail, 0 skip, 0 error` from each of
`make selftest` and `make selftest-echo` against your design.
`port-contract.md` §10 is the statement of record.

Not "close", not "green with `--max-ticks`". Three consequences worth stating
plainly:

- **A skipped case is not a passing case.** `--max-ticks` is a bring-up
  convenience; the cases it skips first are the mode-3 ones, which are the only
  cases that pin the 16 003-cell geometry and the triple-summed delay
  constants.
- **A widened budget is not a pass either.** `--budget` above 200 takes the
  implementation outside the deployment `port-contract.md` §4 describes.
- **Passing everything does not prove correctness everywhere.** It proves
  correctness everywhere the corpus can see. `vectors/README.md` §8 is the
  list of the difference, and it is short and specific.

## What is not in this bundle

**No generator, no build system beyond the harness's own Makefile, and no
software model of the device.** You have received the five documents, the
corpus and the harness, and that is deliberately the whole of it: the corpus is
*data*, every case is self-describing, and `vectors/README.md` §4 defines every
stimulus stream exactly enough to rebuild it bit-for-bit from the case line
alone. Nothing you need is elsewhere, and there is no program here to read
instead of the specification. The pseudocode blocks in the documents
transcribe functions of Munt's `BReverbModel.cpp`.

Two consequences. First, the documents have to agree with Munt's code. The
generator program checked that. It ran a second model, written from the
documents and nothing else, in step with Munt's `BReverbModelImpl<IntSample>`
and confirmed that the two agree on every tick of all 8 959 753.
`vectors/README.md` §10 records the check. The generator program and the
second model are not part of this repository.
Second, when a vector fails, the only things to compare are your design and the
prose, which is why `vectors/README.md` §6 maps every case back to the
checklist item and the quirk it pins.

## What this bundle does not pin down

Short, and part of the contract rather than an apology.

- **`quirks.md` Q21.** The phase of a parameter write within a tick is open.
  Munt's `BReverbModel` never observes it. `port-contract.md` §4.4.3 closes it
  at the next tick boundary. The deployment places every write a whole frame
  ahead, so no vector depends on the choice.
- **`quirks.md` Q22** — the coefficients between a recreation and the first
  parameter application, including mode 3's tap positions. Indeterminate; the
  corpus **never enters the window** and neither should your device.
- **`vectors/README.md` §8** — the four things no vector can show: a tap at
  offset `N` (unreachable), the entrance's `w` wrap (unreachable in-device),
  mode 3's saturation-freedom in the MT-32 persona (unobservable there), and a
  recreation's index reset (implied by the cell zeroing). Each is a positive
  finding with a proof, not a gap.
- **`topology.md` §7.** Munt's `BReverbModel` leaves these free: the
  intra-tick schedule, storage organisation, intermediate arithmetic widths,
  and how a recreation's zeroing is sequenced.
  `port-contract.md` constrains the last of
  those only at the pins, and §6.3 there is an explicit licence rather than a
  restriction.

## Copyright and license

    Copyright (C) 2026 Eivind Bøhler

    Derived from Munt as a specification written from Munt's source code:
        Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
        Copyright (C) 2011-2022 Dean Beeler, Jerome Fisher, Sergey V. Mikayev

The two indented lines are Munt's, copied from `mt32emu/src/BReverbModel.cpp`
at the commit named under "Sources". Munt's license is the GNU Lesser General
Public License, version 2.1 or later. Its section 3 permits distribution under
the GNU General Public License, version 2 or later. This bundle uses that
permission. The notice below is Munt's notice with the license name altered as
section 3 requires. The license text is in `LICENSE` at the top of the
repository.

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 2 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.
