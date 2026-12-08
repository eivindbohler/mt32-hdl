<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# LA32 digital synthesis chip — behavioural specification

Start here.

**Sources.** This bundle was written from the source code of Munt (`mt32emu`,
commit `4e5cc40c`), from the control ROM analysis and from the register
capture. Nobody checked any statement here against physical hardware. The
section "Sources" below gives the full statement.

## What the chip is

A 32-voice digital synthesis ASIC from the Roland MT-32 family of sound
modules, released from 1987, sitting between a host processor and a pair of
stereo converters. It owns
**32 identical slots**, services every one of them exactly once per
**sample-tick** — one output frame at 32 000 Hz — and does all of its
arithmetic in an **inverted logarithmic domain** where a magnitude of zero is
full scale and 65 535 is silence, so every contribution to a voice makes it
*quieter* and every amplitude is an addition. A slot runs in one of two modes.
In the generated-wave mode it walks a period built from four quarter-sines and
two plateaus whose lengths a **cutoff** word sets, adds a **resonance** sine
whose frequency follows the same cutoff and whose amplitude decays across each
half period, and optionally multiplies the whole thing by a cosine of the raw
phase — a sawtooth. In the playback mode it reads stored waveform words from an
**external wave store** over a fetch port, two taps per sample-tick, and blends
them with a seven-bit weight. Each slot carries **two hardware ramp units** —
64 in all — which the host commands with an increment byte and a target and
which raise a completion interrupt seven sample-ticks after they arrive.
Slots combine in fixed **pairs**, `(2k, 2k+1)`, in one of three structure
classes: the two slots simply summed, or ring-modulated with the product
replacing the pair's output, or ring-modulated with the lead's own waveform
mixed back in. Each contribution is then multiplied by a **three-bit pan
position**'s two legs — negated for slots whose index has bit 2 set, which is
not a defect — and accumulated into two stereo pairs with a **saturating add
applied on every add**, in ascending slot order. Three stereo streams leave the
part: a dry pair, a reverb-send pair, and the reverb section's return, each
passed through an **output conditioning** stage that *folds* rather than clips.
The host reaches all of it through a **512-byte register window** with no key-on
strobe — writing a pitch is what starts a voice — and reads completions one at a
time from a single status byte behind a level interrupt.

Two machine generations exist, and they differ in **exactly one thing**: the
output conditioning and where it sits relative to the reverb section. One input
selects between them.

The goal of this bundle is a **bit-exact** implementation: same register
traffic in, same three stereo pairs out, sample-tick for sample-tick, from
power-on.

## Sources

This bundle was written from three sources: Munt, the control ROM analysis and
the register capture. This project measured no physical hardware. Nobody
checked any statement in this bundle against physical hardware.

Munt is an emulator of the Roland MT-32 family. Its library is `mt32emu`. These
documents use it at commit `4e5cc40cd1f70ff5fc0a37b76adf44cf23362397`. Its
authors are Dean Beeler, Jerome Fisher and Sergey V. Mikayev. "Munt" in these
documents means that code. These documents rest on it:

- `math-wg.md`, `math-ramp.md` and quirks `Q01` to `Q33` were written from
  `LA32WaveGenerator.cpp`, `LA32WaveGenerator.h`, `LA32Ramp.cpp`, `Tables.cpp`
  and the amplitude and cutoff lines of `Partial.cpp`.
- `engine.md` and the engine quirks, `Q34` to about `Q46`, were written from
  the class `LA32IntPartialPair` in `LA32WaveGenerator.cpp` and from
  `Partial.cpp`, `Synth.cpp` and `PartialManager.cpp`.

Where one of these documents cites captures or sample analysis, it repeats a
statement by Munt's authors in a Munt comment.

Munt has no host register interface. `regport.md`, the register half of
`quirks.md` and parts of `port-contract.md` rest on two things made in the
owner's FPGA project:

- The control ROM analysis is a static disassembly of two Roland control ROMs:
  the MT-32 control ROM that Munt's ROM table calls "BlueRidge" and the CM-32L
  control ROM version 1.02.
- The register capture is a log of every write to the LA32 register window.
  The log comes from a logic simulation in which a model of the instrument's
  CPU board executes the control ROM while MIDI data is fed in. No physical
  instrument was involved.

`port-contract.md` also speaks of "the deployment", "field experience" and
"field measurement". Those mean the owner's FPGA integration of this module on
a Xilinx Spartan-7 XC7S50 board. They do not mean a Roland instrument.

A generator program produced the 402 vectors. It calls Munt's `LA32Ramp` and
`LA32IntPartialPair` code for the ramp units, the wave generators and the pair
combiner. It implements the register window, activation, the status port, the
pan multiply, saturation, stream routing and output conditioning from
`regport.md` and `engine.md`. An expected value is therefore the output of
Munt's code combined with a model written from these documents. The generator
program and that model are not part of this repository.

The register writes of the 26 session cases were derived from Munt's control
layer as it played MIDI input. That layer is Munt's `TVA`, `TVF`, `TVP`,
`Partial` and `PartialManager` classes, which reimplement the Roland firmware.
The cases express those writes in `regport.md`'s register numbering. They are
not a log of the Roland control ROM's writes. The session cases run against the
Roland PCM ROM images of the MT-32 and the CM-32L, which the repository does
not contain.

A passing test means an implementation reproduces the recorded values, which
are outputs of Munt's code combined with a model written from these documents.

## Document map

| file | answers |
|---|---|
| `math-wg.md` | What one slot's wave generator does: the log-domain number format and its three constant tables, the phase accumulator, the square-wave geometry and its cutoff-driven segments, the resonance sine, the sawtooth multiply, playback addressing and blending, note start, how amplitude and cutoff enter, and the per-slot output contract — plus §15, the honest statement of what is *not* pinned down. **Read this first.** |
| `math-ramp.md` | The two ramp units every slot carries: the command, the increment decode, the per-sample-tick recurrence, the arrival guards, and the completion protocol. §9 is its uncertainty list. |
| `engine.md` | How 32 slots become three stereo streams: the slot schedule, pairing and the three structure classes, the ring product, the PCM follow-slot restriction, the pan multiply, the accumulators and their saturation, stream routing, and the output conditioning of both machine generations. §8 is what nothing here pins. |
| `regport.md` | The host register interface: the 512-byte window and its banks, the write protocol and its two-lane rule, every per-slot configuration and parameter register, activation, the completion-report protocol, the global registers, and the reset state. |
| `quirks.md` | **58 numbered anomalies** — the places where the part does something other than the obvious thing. Every one is reachable, and the corpus fails if any is missed. §14 is the index, §15 the tally. Read it once before you start and again when a vector fails. |
| `port-contract.md` | The pin-level contract of the module you are asked to produce, `la32_chip`: the 28-port declaration, clocking and reset, the register port, sample-tick pacing, the completion interrupt, the wave-memory fetch discipline, the stream outputs and the reverb interface, the state read-back, the compliance checklist, and the acceptance bar. Normative. |
| `vectors/README.md` | How to read and execute a test vector, what every `expect` field means, what the 2030-byte state image contains, what the corpus does about each open question — and §10, what the corpus does *not* cover. |
| `vectors/*.jsonl` | The corpus itself: 402 generated cases. **Wherever prose and vectors disagree, the vectors are right.** |
| `harness/` | A self-contained Verilator testbench that replays the corpus against your module and reports pass or fail per case, plus two stub designs — one that fetches nothing and one that does. |

Suggested order: `math-wg.md` §1–§3, then `port-contract.md` §1–§7, then
`vectors/README.md` and one vector by hand, then the rest of `math-wg.md` and
`math-ramp.md` with `quirks.md` open alongside, then `engine.md` and
`regport.md`. `harness/README.md` when you have something to run.

**Section labels.** Each document was written as a numbered section of one
specification and its title and cross-references still use the label. They map
as:

| label | file |
|---|---|
| L1 | `math-wg.md`, `math-ramp.md` |
| L2 | `engine.md`, `regport.md` |
| L3 | `port-contract.md`, `vectors/`, `harness/` |
| L4 | `quirks.md`, this page |

A reference of the form `Q42` is a **quirk id**, not a file: it names one
numbered entry in `quirks.md`, and the numbering is one sequence across the
whole part, `Q01 … Q58`. A reference of the form `vectors/README.md` §10 names
a section of the file it precedes; a bare `§10` names a section of the document
you are reading. A `[W-nn]` or `[R-nn]` in `math-wg.md` or `math-ramp.md` is a
**claim tag**, and those documents' closing ledgers are the index of record for
them.

## Notation

Used by every document in this bundle. `math-wg.md` §1 is the statement of
record; this is the summary.

- **Fixed point.** `um.n` / `sm.n`, unsigned / two's-complement signed, `m`
  integer bits and `n` fraction bits. `s16` is a 16-bit two's-complement
  integer, and `⟨x⟩₁₆` means "reinterpret the low 16 bits of `x` as `s16`".
- **Shifts.** `x >> n` on an unsigned quantity is a logical shift; `x >>> n` is
  an **arithmetic** right shift — floor rounding, sign replicated. Every
  truncation is written out; `A · B` is an exact integer product.
- **Complement.** `~x` inside an index expression is the bitwise complement
  **of the field width stated at that point**, never of a machine word:
  `(~f) & 4095` is `4095 − f`.
- **Registers.** `R[r]` is the byte at chip register address `r`, `0 ≤ r ≤ 511`;
  `R[r][b:a]` is a bit field of it. Slot indices are `s = 0 … 31` throughout.
- **Time.** One **sample-tick** is one output frame at the native 32 000 Hz
  rate. Every per-slot quantity advances exactly once per sample-tick and every
  stream pair is presented once. All corpus timing is in sample-ticks. How many
  clock cycles a sample-tick takes is free (`port-contract.md` §5).
- **The log domain.** A **log word** `{M, S}` — magnitude and sign — with
  `M = 0` full scale and `M = SIL = 65535` silence. `math-wg.md` §2.
- **Vectors.** JSONL, one case per line: a machine generation, a wave-store
  image, a schedule of register accesses at sample-tick boundaries, a tick
  count and an `expect` object.

## Confidence tags

Every normative statement carries one, and they mean the same thing in every
document here.

| tag | meaning | what you should do about it |
|---|---|---|
| **[P] proven** | A documented stimulus produces the documented result in the source named for that section. The source is Munt's code for the datapath and the engine. For the register interface it is the control ROM analysis with the register capture. Each number quoted is the output of that source for the stimulus described. Not checked against physical hardware. | Implement it exactly. |
| **[C] corroborated** | Consistent with the same source, but no directed stimulus isolates it. It is usually a role, a name, a width or an operating point that no stimulus reached. Not checked against physical hardware. | Implement it as written; it is the best available reading, and it is where a surprise would live. |
| **[O] open** | Not resolved. The entry states the question and names the observation that would settle it. The vectors hold the one behaviour this specification adopts. Not checked against physical hardware. | Read the entry and do what it says. The corpus still records **one** behaviour for each of these — the one this specification adopts — so an `[O]` never means you are free to choose. |

`quirks.md`'s 58 entries are **50 [P]**, 4 [C]-primary and 4 [O]-primary, with
three carrying two tags. Each of the four behavioural documents closes with its
own claim ledger, which is the index of record for that document's tags.

Two `[O]` entries are worth naming on this page because they are the ones an
implementer is most likely to trip over:

- **The completion delay is seven sample-ticks** (`math-ramp.md` §6.2,
  §9; `vectors/README.md` §10.3). The number is `INTERRUPT_TIME` in Munt's
  `LA32Ramp.cpp`. Munt's comment above that constant says Munt simulates the
  delay in handling the interrupt "by waiting this many samples". The same
  comment marks the value "FIXME: This should vary with the sample rate, but
  doesn't" and "SEMI-CONFIRMED", and says "a good value is hard to pin down".
  It says the value "matches observed behaviour on a few digital captures I
  had handy, and should be double-checked". The vectors were generated with
  that delay, and nothing in the corpus measures or brackets it. Keep it a
  parameter.
- **The structure class is read out of two output-suppress bits** (`Q36`), which
  is the only reading the interface supports and is not proven to be the part's
  own rule. `Q37` pins the corner it leaves open. Implement the reading. The
  vectors were generated with it.

Revision 6. Provenance and attribution stated, no behavioral change.

## The wave store

The part holds no wave storage. Playback slots fetch every stored word over the
`wm_*` port of `port-contract.md` §7, and **what is behind that port is the
integration's, not the module's**.

That has one consequence for running the corpus. 376 of the 402 cases carry
their own synthetic wave-store image inside the case, and need nothing. The
remaining **26 session cases run against the Roland PCM ROM images of the MT-32
and the CM-32L, one per machine generation, and the repository does not contain
those images.**
They are identified by content: `vectors/README.md` §7.2 gives the SHA-256 of
each image and its size, and §7.1 gives the byte-interleaving transform that
turns an image into stored words, so a store obtained any other way can be
checked against the digest before it is trusted.

Supply them to the harness as `WAVE1=` and `WAVE2=`. Without them the 26
session cases are **skipped, not failed**, and the run exits 3 — which is not a
pass.

## Running the harness

The harness is a Verilator testbench. It needs Verilator 5.x and a C++17
compiler and nothing else — the JSON reader and the SHA-256 it uses for the
state, stream and fetch digests are inside `harness/sim_main.cpp`.

```
cd harness
make run VECTORS=../vectors DUT=/path/to/your_chip.sv \
         WAVE1=<generation-1 store> WAVE2=<generation-2 store>
```

Your module must present the port list of `port-contract.md` §1 exactly; it is
instantiated by name. The harness holds reset with the case's machine
generation already applied, builds the case's wave store, serves the
wave-memory port, issues register accesses at sample-tick boundaries, paces the
design one sample-tick at a time, reads the 2030-byte state image back out
through the read-back port and compares every field the case names.

**Run the corpus twice.** Once as above, and once with a nonzero fetch latency:

```
make run VECTORS=../vectors DUT=/path/to/your_chip.sv \
         WAVE1=<...> WAVE2=<...> WM_LATENCY=7
```

The two runs must report the identical line. That is the check that your design
really tolerates a slow wave store — `port-contract.md` §7.2 requires unbounded
*and variable* acknowledge latency — rather than assuming a fixed fetch time. A
design whose results move when the store slows down has a fetch-timing
dependence that nothing else here would catch, and the FPGA integration serves
that port out of external memory where the latency is neither zero nor
constant.

Two stub designs ship, and neither is a partial implementation:

- `make` alone builds against `harness/la32_chip_stub.sv`, which has the right
  ports and no behaviour. It is a quick way to prove your toolchain works
  before you have anything to test, and it fails every real case by
  construction. `make selftest` is the harness's own pass path — three cases a
  conforming design satisfies before it has generated anything — and must exit
  0 even against that stub.
- `make selftest-fetch` builds against `harness/la32_chip_fetch_stub.sv`, which
  *does* fetch, and replays its own two cases at `WM_LATENCY=0` and
  `WM_LATENCY=7`. Both runs must report `TOTAL 2 pass, 0 fail, 0 skip, 0 error`
  and exit 0. That is what demonstrates the fetch handshake and the latency
  mechanism before your design is the thing being blamed for them.

Exit status: `0` everything passed, `1` something failed or could not run,
`2` usage error or no vectors, `3` nothing failed but cases were skipped.
`harness/README.md` documents the rest of the options and how to read a
failure.

## The acceptance bar

**All 402 vectors green, with both wave stores supplied, at two fetch
latencies.**

```
TOTAL 402 pass, 0 fail, 0 skip, 0 error
```

and exit status 0 — then the identical line again from the `WM_LATENCY=7` run.
`port-contract.md` §12 is the statement of record.

Not "close", not "green except the sessions". Every `expect` field of every
case, including `state_sha256`, which covers all 2030 bytes of the
architectural state image, `stream_sha256`, which covers every sample-tick's
eight stream words, and `fetch_sha256`, which covers the whole wave-store
address sequence. None of the three can be satisfied by matching only the
fields a case spells out.

Three consequences worth stating plainly:

- **A skipped case is not a passing case.** Exit status 3 means the 26 session
  cases did not run. Those are the ones that replay register writes derived
  from Munt's control layer for tens of thousands of sample-ticks. They run
  520 000 of the corpus's 531 600 sample-ticks. A green result without them
  means only that the part answers pointed questions correctly.
- **The vectors outrank this prose.** These documents are a description. The
  corpus holds the values the generator produced from Munt's code combined
  with a model written from these documents. Where the two disagree the corpus
  decides and the document has a bug. Implement the vector. `port-contract.md`
  §11, item 12, says the same about the contract.
- **Passing everything does not prove correctness everywhere.** It proves
  correctness everywhere the corpus can see, which is not the same thing, and
  the next section is the list of the difference.

## What this bundle does not pin down

Five sections, and they are part of the contract rather than an apology. Read
them before you decide your implementation is finished.

- **`math-wg.md` §15** — the wave generator's own uncertainty list: whether the
  resonance trim's borrow really wraps in silicon `[O]`, the completion delay
  `[O]`, and six `[C]` items including the segment multiplier's operand
  widths, the cutoff ceiling of 240 and the blend factor's seven-bit width.
- **`math-ramp.md` §9** — `TDONE = 7`, which it calls the single largest open
  question in the document, plus the atomicity of a command and the
  intermediate trajectory at the fastest rate codes.
- **`engine.md` §8** — three mechanisms whose *derivation* is weaker than the
  rest (§8.1), the intra-tick schedule and three other free choices (§8.2), and
  the open items (§8.3). Each open item cross-references the corpus gap that
  states the same thing from the corpus's side.
- **`regport.md`** — thirteen `[O]` markers across the window, of which the ones
  that matter are gathered in `quirks.md` §12: the two-lane commit point
  (`Q49`), the split resonance byte (`Q50`), activation and the ramp registers
  (`Q52`), completion ordering across slots (`Q54`), and the four inert global
  groups (`Q55`).
- **`vectors/README.md` §10** — the corpus's own **eleven** coverage gaps: the
  unreachable runaway loop, the unreachable odd pan coefficients, the
  completion delay taken from Munt's `INTERRUPT_TIME`, the base-cutoff lane a
  playback slot cannot express, the reverb section as an interface rather than
  a behaviour, the inert global registers, decimated sweeps, two session
  scenarios whose stream output differs from Munt's own rendered output, a
  fixed generation input, no register access inside a sample-tick, and no
  evidence about where the output permutation physically lives.

Where two of these describe the same gap they cross-reference each other —
the completion delay, the base-cutoff lane, the odd pan indices and the
permutation's location each appear once from the datapath's side and once from
the corpus's. Neither list is a set of optional items: an `[O]` entry tells you
what to implement, and a coverage gap tells you where a green run is silent.

## Copyright and license

    Copyright (C) 2026 Eivind Bøhler

    Derived from Munt as a specification written from Munt's source code:
        Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
        Copyright (C) 2011-2026 Dean Beeler, Jerome Fisher, Sergey V. Mikayev

The two indented lines are Munt's, copied from
`mt32emu/src/LA32WaveGenerator.cpp` at the commit named under "Sources". Munt's
license is the GNU Lesser General Public License, version 2.1 or later. Its
section 3 permits distribution under the GNU General Public License, version 2
or later. This bundle uses that permission. The notice below is Munt's notice
with the license name altered as section 3 requires. The license text is in
`LICENSE` at the top of the repository.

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
