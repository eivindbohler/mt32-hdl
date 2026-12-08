<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Known artifacts

This file lists the places where the specifications, the vectors or the code
follow a choice by Munt's authors and not a known property of the Roland chips.
It also lists the code that follows Munt's code statement by statement.

"Munt" is the library `mt32emu` of https://github.com/munt/munt at commit
`4e5cc40cd1f70ff5fc0a37b76adf44cf23362397`. Every Munt file name below is under
`mt32emu/src/`, and every Munt line number is a line of that commit. Quoted text
is a comment by Munt's authors, copied from the file named beside it.

Nobody checked any item in this file against physical hardware.

## Summary

- Section 1 lists 23 LA32 behaviors that the specification adopts and that
  Munt's comments mark as semi-confirmed, assumed, simulated or open.
- Section 2 covers the completion delay of 7 sample-ticks. It is Munt's
  constant `INTERRUPT_TIME`, and Munt's comment asks for a double check.
- Section 3 covers three one-sample constants that Munt adds to the reverb
  delay lengths as a modelling shortcut.
- Section 4 covers the reverb build. The specification follows Munt's default
  build, which wraps where Munt's comment says the Boss chip saturates.
- Section 5 lists three places where Munt's control layer and the Roland
  control ROM write different values to the LA32.
- Section 6 covers the 26 session cases. Their register writes come from Munt's
  control layer, four of them match neither Munt nor the control ROM, and
  Munt's output for a session depends on the compiler and the C library.
- Section 7 lists four specified behaviors that have no counterpart in Munt.
- Section 8 lists four numbers in the documents that differ from Munt's code.
- Section 9 lists the RTL and tool code that follows Munt statement by
  statement.
- Section 10 covers the 30 commits Munt gained after the reference commit. One
  fixes a compiler-specific order of calls. Another changes the antilog table
  on builds that did not use `exp2f`.

## 1. LA32 behavior that Munt's comments mark as unconfirmed

Each row is a behavior the LA32 specification adopts as Munt's code computes
it. Munt's comment marks the behavior as semi-confirmed, assumed, simulated or
open.

| Munt location | Munt's comment | Where the specification follows it |
| --- | --- | --- |
| `LA32Ramp.cpp` line 33 | "Our handling of the "target" and "increment" values is based on sample analysis and a little guesswork." | `la32/math-ramp.md` §3 to §5 |
| `LA32Ramp.cpp` line 38 | "If "increment" is 0, no change to "current" is made and no interrupt is raised. [SEMI-CONFIRMED by sample analysis]". Line 116 of the same file marks the same behavior "CONFIRMED from sample analysis". | `la32/math-ramp.md` §3.1 and §5.4, quirk Q21 |
| `LA32Ramp.cpp` lines 46 to 48 | "We haven't fully explored: Values when ramping between levels (though this is probably correct). Transition timing (may not be 100% accurate, especially for very fast ramps)." | `la32/math-ramp.md` §5 and §9 |
| `LA32Ramp.cpp` lines 58 to 59 | "SEMI-CONFIRMED from sample analysis." The comment stands above `TARGET_SHIFTS = 18`. | `la32/math-ramp.md` §2 and §3, the 18-bit position of the target |
| `LA32Ramp.cpp` lines 62 to 70 | The `INTERRUPT_TIME` comment. Section 2 quotes it. | `la32/math-ramp.md` §6, quirks Q24 to Q28 |
| `LA32WaveGenerator.cpp` line 100 | "Assuming 12-bit multiplication used here" | `la32/math-wg.md` §6.5, quirk Q10 |
| `LA32WaveGenerator.cpp` line 183 | "Unsure about resonanceSinePosition here. It's possible that dedicated counter & decrement are used. Although, cutoff is finely ramped, so maybe not." | `la32/math-wg.md` §8.2, quirk Q10 |
| `LA32WaveGenerator.cpp` line 196 | "For the cutoff values below the cutoff middle point, it seems the amp of the resonance wave is exponentially decayed" | `la32/math-wg.md` §8.4, quirk Q14 |
| `LA32WaveGenerator.cpp` line 204 | "After all the amp decrements are added, it should be safe now to adjust the amp of the resonance wave to what we see on captures" | `la32/math-wg.md` §8.4, quirk Q11. The specification lets the subtraction wrap, as Munt's unsigned arithmetic does, and tags the wrap `[O]`. |
| `LA32WaveGenerator.cpp` lines 230 to 232 | "This should emulate the ladder we see in the PCM captures for pitches 01, 02, 07, etc. The most probable cause is the factor in the interpolation formula is one bit less accurate than the sample position counter" | `la32/math-wg.md` §10.2, quirk Q19 |
| `LA32WaveGenerator.cpp` lines 254 to 255 | "Seeing the actual lengths of the PCM wave for pitches 00..12, the pcmPosition counter can be assumed to have 8-bit fractions" | `la32/math-wg.md` §10.4 |
| `LA32WaveGenerator.cpp` lines 309 to 310 | "The 240 cutoffVal limit was determined via sample analysis (internal Munt capture IDs: glop3, glop4). More research is needed to be sure that this is correct, however." | `la32/math-wg.md` §12.2, quirk Q30 |
| `LA32WaveGenerator.cpp` lines 408 to 412 | "SEMI-CONFIRMED from sample analysis: We observe that for partial structures with ring modulation the interpolation is not applied to the slave PCM partial. It's assumed that the multiplication circuitry intended to perform the interpolation on the slave PCM partial is borrowed by the ring modulation circuit (or the LA32 chip has a similar lack of resources assigned to each partial pair)." | `la32/engine.md` §3.5, quirk Q39 |
| `LA32WaveGenerator.cpp` lines 415 to 421 | "SEMI-CONFIRMED: Ring modulation model derived from sample analysis of specially constructed patches which exploit distortion." The comment continues "It looks like an integer overflow happens in this case" and "it is reasonable to assume the ring modulation is performed also in the linear space by sample multiplication." | `la32/engine.md` §3.4, quirk Q40 |
| `LA32WaveGenerator.h` lines 31 to 36 | "It's assumed that only low-bit multiplications occur in a few places which are unavoidable". The comment lists the exponent table interpolation, the resonance decay and the PCM interpolation. | `la32/math-wg.md` §2.4, §8.2 and §10.3 |
| `LA32WaveGenerator.h` line 251 | "Although, LA32 applies panning itself, we assume it is applied in the mixer, not within a pair" | `la32/engine.md` §4, where the pan multiply follows the pair combiner |
| `Tables.cpp` lines 76 to 79 | "To improve the precision of computations, the lower bits are supposed to be used for interpolation as the LA32 chip also contains another 512-row table with inverted differences between the main table values." | `la32/math-wg.md` §2.4 and §3. The specification follows Munt's code, which takes the difference of two neighbouring entries of one table. |
| `Partial.cpp` lines 39 to 41 | "We assume the pan is applied using the same 13-bit multiplier circuit that is also used for ring modulation because of the observed sample overflow, so the panSetting values are likely mapped in a similar way via a LUT. FIXME: Sample analysis suggests that the use of panSetting is linear, but there are some quirks that still need to be resolved." | `la32/engine.md` §4.1 and §8.1 |
| `Partial.cpp` lines 191 to 203 | "SEMI-CONFIRMED: From sample analysis: Found that timbres with 3 or 4 partials (i.e. one using two partial pairs) are mixed in two different ways." The comment continues "It seems that partials are grouped into quarters and if the partial pairs are allocated in different quarters the subtraction happens." | `la32/engine.md` §4.2, quirk Q43 |
| `Partial.cpp` lines 257 to 266 | "SEMI-CONFIRMED: From sample analysis". The comment describes two tests and ends "Also still partially unconfirmed is the behaviour when ramping between levels, as well as the timing. TODO: The tests above were performed using the float model, to be refined". It stands above the constant 67117056. | `la32/math-wg.md` §12.1, quirk Q29 |
| `Partial.cpp` lines 357 to 362 | "FIXME: LA32 may produce distorted sound in case if the absolute value of maximal amplitude of the input exceeds 8191 when the panning value is non-zero." The comment ends "Though, it is unknown whether this overflow is exploited somewhere." | `la32/engine.md` §4.3.1. The specification follows Munt's code, which computes the pan product without that distortion. |
| `Enumerations.h` lines 93 to 95 | "Re-orders the LA32 output bits as in early generation MT-32s (according to Wikipedia)." | `la32/engine.md` §6.4, quirk Q46 |
| `PartialManager.cpp` line 186 | "NOTE: Currently, we don't consider peculiarities of partial allocation when a timbre involves structures with ring modulation." | Section 5 |

## 2. The seven-tick completion delay

A ramp unit that reaches its target raises its completion seven sample-ticks
later. The specification calls the number `TDONE`. It is the constant
`INTERRUPT_TIME = 7` in Munt's `LA32Ramp.cpp`. Munt's comment at lines 62 to 70
reads:

> We simulate the delay in handling "target was reached" interrupts by waiting
> this many samples before setting interruptRaised.
> FIXME: This should vary with the sample rate, but doesn't.
> SEMI-CONFIRMED: Since this involves asynchronous activity between the LA32
> and the 8095, a good value is hard to pin down.
> This one matches observed behaviour on a few digital captures I had handy,
> and should be double-checked. We may also need a more sophisticated delay
> scheme eventually.

The comment places the delay in the control processor's handling of the
interrupt. The specification and the RTL place it inside the chip as the
per-ramp countdown `RCD`. Every one of the 402 LA32 vectors was generated with
the value 7.

The documents disagree about the standing of this number.
`la32/math-ramp.md` §6.2 tags it `[O]`. Quirks Q24 to Q28 in `la32/quirks.md`
describe consequences of the countdown and carry the tag `[P]`.
`la32/regport.md` §6.5 gives a median of 3.0 sample-ticks for the round trip in
the register capture, which is a different figure from 7.

## 3. Reverb delays that Munt adds as a modelling shortcut

Munt adds three one-sample constants to the reverb delay lengths
(`BReverbModel.cpp` lines 31 to 38). The comment above `PROCESS_DELAY` reads:

> Because LA-32 chip makes it's output available to process by the Boss chip
> with a significant delay, the Boss chip puts to the buffer the LA32 dry
> output when it is ready and performs processing of the _previously_ latched
> data. Of course, the right way would be to use a dedicated variable for
> this, but our reverb model is way higher level, so we can simply increase
> the input buffer size.

`MODE_3_ADDITIONAL_DELAY = 1` and `MODE_3_FEEDBACK_DELAY = 1` carry no comment.
Munt gives no reason for them.

The specification takes the lengths with the constants included:

- The entrance ring of modes 0 to 2 is one cell longer than the delay Munt's
  tables name. In mode 0 it is 706 cells for 705 in the CM-32L set and 576
  cells for 575 in the MT-32 set (`breverb/settings.md` §2.3 and the tables
  that follow it).
- The mode 3 ring is 16003 cells for a delay of 16000, which is
  `16000 + MODE_3_FEEDBACK_DELAY + PROCESS_DELAY + MODE_3_ADDITIONAL_DELAY`
  (`BReverbModel.cpp` lines 107 and 176, `breverb/settings.md` §6.1,
  `breverb/topology.md` §4.2, quirk Q15 of `breverb/quirks.md`).

## 4. Other reverb choices that come from Munt or from this project

- **The specified renderer is Munt's default build.** `internals.h` lines 84
  to 85 describe the two builds: "0: Maximum speed at the cost of a bit lower
  emulation accuracy. 1: Maximum achievable emulation accuracy." The
  specification follows build 0.
- **Wrap in place of saturation.** Munt's comment at `BReverbModel.cpp` lines
  259 to 263 reads "Thanks to Mok for discovering, the adder in BOSS reverb
  chip is found to perform addition with saturation to avoid integer overflow.
  Analysing of the algorithm suggests that the overflow is most probable when
  the combs output is added below. So, despite this isn't actually accurate,
  we only add the check here for performance reasons." The specification wraps
  at every adder except the output mix, as build 0 does
  (`breverb/math-elements.md` §2.2 and §2.3).
- **The multiply.** Build 0 computes `(sample * factor) >> 8`. Munt's comment
  at line 197 says of the other build's bit-serial multiply that it "tries to
  emulate exactly Boss multiplication operation (at least this is what we see
  on reverb RAM data lines)". The specification uses the build 0 multiply
  (`breverb/math-elements.md` §4.1).
- **No allpass noise.** Munt's comment at line 248 reads "This introduces
  reverb noise which actually makes output from the real Boss chip
  nondeterministic". Build 0 leaves the term out, and so does the
  specification (`breverb/math-elements.md` §4.4).
- **The kill case.** `breverb/topology.md` §5.5 specifies what
  `BReverbModel::setParameters` does when time and level are both 0. The
  vectors drive the model class directly. Munt's `Synth.cpp` never reaches
  that state in the model, because lines 2003 to 2006 set the model pointer to
  `NULL` with the comment "Setting both time and level to 0 effectively
  disables wet reverb output on real devices. Take a shortcut in this case to
  reduce CPU load."
- **Recreation on a mode change.** `breverb/topology.md` §6.1 follows
  `Synth.cpp`, whose comment at lines 1919 to 1923 reads "FIXME: We haven't
  properly confirmed any of this behaviour. In particular, we tend to reset
  things such as reverb even if the write contained the same parameters as
  were already set, which may be wrong. On the other hand, the real thing could
  be resetting things even when they aren't touched by the write at all."
- **The reset rule.** The reset behavior in `breverb/topology.md` §6 is this
  specification's choice. Munt has no reset input.

## 5. Host-side differences between Munt and the control ROM

These three quirks of `la32/quirks.md` record places where Munt's control layer
and the Roland control ROM write different things to the LA32. The control
ROM's side comes from the control ROM analysis and the register capture, which
`la32/BUNDLE-README.md` describes.

- **Q34, pairing.** The control ROM analysis finds that the control ROM pairs
  slot `2k` with slot `2k+1` only. Munt's allocator pairs any two partials
  (`PartialManager.cpp` lines 43 to 47, 93 to 98 and 350 to 354, and the note
  at line 186). The specification and the RTL take the neighbour pairing.
- **Q57, the abort of a stolen slot.** The control ROM writes increment `0xFF`
  with target `0x00` to both ramp ports. Munt writes increment `0xFF` with
  target `0x40` to the amplitude ramp only (`TVA.cpp` lines 199 to 201,
  `Partial.cpp` lines 414 to 417). The directed case `ramp.abort` uses the
  control ROM's form. The session cases use Munt's form: 8 aborts in
  `session.poly.g1`, 7 in `session.poly.g2`, 8 in `session.loud.g1`, 8 in
  `session.loud.g2`, 11 in `session.steal.g1` and 12 in `session.steal.g2`.
  The corpus therefore holds both forms.
- **Q58, amplitude targets.** Munt's amplitude targets are 16 above the
  control ROM's targets in the register capture, except on the lead of a
  no-mix ring pair. Munt's default master volume is 100 (`Synth.cpp` line 46)
  and its master volume table is at `Tables.cpp` lines 63 to 68. The session
  cases carry Munt's targets.

## 6. The session cases

The 26 session cases in `la32/vectors/session.jsonl` are register schedules
derived from Munt's control layer as it played MIDI input. That layer is
Munt's `TVA`, `TVF`, `TVP`, `Partial` and `PartialManager` classes. The cases
are not a log of the Roland control ROM's writes.

22 of the 26 cases replay the stream output of Munt itself sample for sample.
The `poly` and `steal` cases do not. Munt's allocator formed ring pairs that
the neighbour pairing of Q34 cannot express, and the generator program moved
those pairs to neighbouring slots. The move changes the pan sign of quirk Q43
for the moved partials. A comparison of each case's stream output with Munt's
own output gave these counts of differing samples:

| case | differing samples |
| --- | ---: |
| `session.poly.g1` | 13,085 |
| `session.poly.g2` | 13,085 |
| `session.steal.g1` | 12,043 |
| `session.steal.g2` | 444 |

The expected values in these four cases are therefore the output of the
generator program for a schedule that neither Munt nor the control ROM
produces.

### What Munt's output for a session depends on

Two parts of Munt's control layer make its output for one MIDI input depend on
the build.

- **The order of three calls.** `Partial.cpp` lines 340 and 342 pass
  `getAmpValue()`, `tvp->nextPitch()` and `getCutoffValue()` as arguments of
  one call. C++ leaves the order of the three to the compiler, and each has
  side effects. `tvp->nextPitch()` can reach `TVA::recalcSustain` through
  `TVP.cpp` line 224, and `recalcSustain` starts an amplitude ramp at
  `TVA.cpp` line 254. The order therefore decides whether `getAmpValue()`
  steps the amplitude ramp before or after that start. Section 10 quotes the
  Munt commit that fixes the order.
- **The pitch timer.** `TVP.cpp` line 330 sets the period of Munt's pitch
  timer to `NOMINAL_PROCESS_TIMER_PERIOD_SAMPLES + (rand() & 3)`. Munt's
  comment above the line reads "This roughly emulates pitch deviations
  observed on real units when playing a single partial that uses TVP/LFO."
  No file under `mt32emu/src/` calls `srand`, so the sequence is the one the
  C library gives for its default seed.

No file in this repository records the compiler or the C library that built
the generator program. The count of 22 matching cases comes from that one
build. Nobody measured whether another build of Munt gives the same stream for
the same MIDI input.

The vector files are not affected. A session case carries a literal schedule
of register writes, and its expected values are the generator program's output
for that schedule.

## 7. Specified behavior with no counterpart in Munt

- **The register interface.** Munt has no host register window.
  `la32/regport.md` and the host half of `la32/quirks.md` rest on the control
  ROM analysis and the register capture. The vectors for it are outputs of the
  generator program's own model of that interface.
- **Parameter changes during a note.** `la32/math-wg.md` specifies what a
  change of pulse width or sawtooth selection does while a partial sounds.
  Munt sets both once at note start.
- **The cutoff ramp of a PCM partial.** Munt does not step the cutoff ramp of
  a PCM partial (`Partial.cpp` lines 275 to 278 return 0 before
  `cutoffModifierRamp.nextValue()`). `tools/model.py` lines 285 to 286 and
  `rtl/la32_chip.sv` lines 1062 to 1063 step both ramp units of every live
  slot.
- **A lead slot whose follow slot has died.** In class `RING`, quirk Q38 keeps
  the lead slot live after its follow slot dies. The lead still occupies its
  slot and the pair contributes zero. Munt's `Partial` class deactivates the
  lead when `mixType == 2` (`Partial.cpp` lines 343 to 349). The output is
  zero in both. The slot occupancy differs.

## 8. Numbers in the documents that differ from Munt

A comparison of the documents with Munt's code at the commit above found these
differences. The documents are unchanged on these points.

- Quirk Q02 lists the antilog values 8189, 8188, 8186, 8185, 8183, 8182, 8180,
  8179. Munt's `interpolateExp` gives 8189, 8188, 8187, 8186, 8184, 8183, 8182,
  8181.
- `la32/math-ramp.md` §9 gives 139 sample-ticks for a full traverse at rate
  code 127. Munt's code takes 140.
- `la32/math-wg.md` calls the antilog table 13-bit and describes a 13-bit by
  3-bit multiply. Munt's comments call the table 12-bit (`Tables.cpp` line 76)
  and the interpolation delta 4-bit (`LA32WaveGenerator.h` line 32).
- Entry 395 of the antilog table is 3399 in `tools/tables.svh`. Munt's
  expression at `Tables.cpp` line 81 calls `EXP2F`, which has two forms in
  `mmath.h`. The `exp2f` form gives 3399 and the `exp(FLOAT_LN_2 * x)` form
  gives 3398. Section 10 gives the details.

## 9. Code that follows Munt statement by statement

The specifications give pseudocode that transcribes Munt functions. The RTL
and the Python tools implement that pseudocode, so their statements follow
Munt's statements. Line numbers in this repository are lines of the commit
that added this file. `tools/acceptance.sh` generates `rtl/la32_chip.sv`, and
the line numbers for that file are lines of the generated file.

### LA32

| Munt | This repository |
| --- | --- |
| `LA32WaveGenerator.cpp` lines 41 to 61, `interpolateExp`, `unlog` and `addLogSamples` | `la32/math-wg.md` §2.3 and §2.4. `rtl/la32_chip.sv` lines 276 to 292, `falog12` and `flin`. `tools/model.py` lines 56 to 66, `alog12` and `lin`. |
| `LA32WaveGenerator.cpp` lines 99 to 129, `computePositions` | `la32/math-wg.md` §6.5. `tools/model.py` lines 369 to 395. `rtl/la32_chip.sv` lines 719 to 734 compute the same segment with parallel compares, so that block does not follow Munt's statements one for one. |
| `LA32WaveGenerator.cpp` lines 144 to 265, the square, resonance, sawtooth and PCM generators | `la32/math-wg.md` §7 to §10. `tools/model.py` lines 316 to 441, `synth_tick` and `pcm_tick`. `rtl/la32_chip.sv` lines 694 to 713 and 1121 to 1290. |
| `LA32WaveGenerator.cpp` lines 385 to 395 and 404 to 424, the pair combiner | `la32/engine.md` §3. `tools/model.py` lines 443 to 470, `pair`. `rtl/la32_chip.sv` lines 736 to 751 and 1295 to 1309. |
| `LA32Ramp.cpp` lines 86 to 107, `startRamp` | `la32/math-ramp.md` §3 and §4. `rtl/la32_chip.sv` lines 309 to 319, `fri`, and lines 886 to 890. |
| `LA32Ramp.cpp` lines 110 to 143, `nextValue` | `la32/math-ramp.md` §5. `rtl/la32_chip.sv` lines 586 to 629. `tools/model.py` lines 124 to 145, `Ramp.step`. |
| `Tables.cpp` lines 80 to 93, the table formulas | `la32/math-wg.md` §3. `tools/gen_tables.py` lines 38 to 45. `tools/model.py` lines 41 to 43. `tools/tables.svh` holds the values. |
| `Synth.cpp` lines 656 to 672, the PCM ROM bit order | `la32/vectors/README.md` §7.1. `la32/harness/sim_main.cpp` lines 486 to 513, `WORD_BIT_ORDER` and `load_wave_rom`. `loadrom` in `tools/model.py`. |

`rtl/la32_chip.sv` is `rtl/la32_body.sv` with `tools/tables.svh` inserted. A
line of `rtl/la32_chip.sv` after the tables is the line of `rtl/la32_body.sv`
numbered 139 lower.

### Reverb

| Munt | This repository |
| --- | --- |
| `BReverbModel.cpp` line 209, the build 0 multiply | `breverb/math-elements.md` §4.1. `smul` in `rtl/breverb_chip.sv`. |
| `BReverbModel.cpp` lines 268 and 295 to 300, the output mix and the ring | `breverb/math-elements.md` §3 and §4.3. |
| `BReverbModel.cpp` lines 335 to 343, the allpass | `breverb/math-elements.md` §5.1. `rtl/breverb_chip.sv` lines 511 to 520. |
| `BReverbModel.cpp` lines 356 to 369, the comb and its output tap | `breverb/math-elements.md` §5.2. `rtl/breverb_chip.sv` lines 542 and 688. |
| `BReverbModel.cpp` lines 385 to 397 and 408 to 421, the entrance and the tap-delay comb | `breverb/math-elements.md` §5.3 and §5.4. |
| `BReverbModel.cpp` lines 525, 534 to 539 and 568 to 620, parameter application and the per-sample process | `breverb/topology.md` §3.8, §4.6 and §5. |
| `BReverbModel.cpp` lines 57 to 190, the two settings sets | `breverb/settings.md`, every table. The comparison made for this file checked 538 table values against Munt's and found no difference. |

The reverb RTL is a multi-cycle design with one memory access per clock. Its
datapath statements follow the pseudocode one operation at a time, and its
control, storage and recreation logic have no counterpart in Munt.

## 10. Changes in Munt after the reference commit

The default branch of the Munt repository was at commit
`f5b968c4faf180c7e687346a4e0ad426eee5f2af`, dated 2026-11-14, when this file
was written. That commit is 30 commits after the reference commit. The
specifications, the vectors and the RTL were not changed to follow any of
them.

Of the Munt files this document cites, these are identical at the two
commits: `BReverbModel.cpp`, `LA32Ramp.cpp`, `Tables.cpp`, `TVA.cpp`,
`TVP.cpp`, `PartialManager.cpp`, `Synth.cpp`, `Enumerations.h` and
`internals.h`. These differ: `Partial.cpp`, `LA32WaveGenerator.cpp`,
`LA32WaveGenerator.h` and `mmath.h`.

### 10.1 The order of three calls in `Partial::generateNextSample`

Commit `825abb776a1aa3d1c5713417d4234f3abfeffb84`, dated 2026-10-10, has this
message:

> mt32emu: Fixed a long-standing problem in `Partial::generateNextSample`
>
> The arguments passed to the related `LA32PartialPair` method were
> evaluated in a compiler-specific order, yet all those have side effects.
> Before commit d43c3e25509148df416b592fd2bd2912f69c258b, the order was
> explicit. Unfortunately, that change made the audio output no longer bit-
> identical to the previous implementation when using the most popular
> compilers (e.g. GCC, MSVC), since those evaluate arguments right-to-left.
> There should be no audible difference, but it's surely preferable to keep
> the order explicit, which is especially helpful in debugging.

The commit stores the three values in the order amplitude, pitch, cutoff
before the call. Commit `d43c3e25` is an ancestor of the reference commit, so
the reference commit has the compiler-specific order. Section 6 states what
that means for the session cases.

### 10.2 Single-precision math and `exp2f`

Three commits change `mmath.h`.

- `f5916a7ab72d7d1e2afbeec90624037500e5cc0e`, dated 2026-10-10, "Fixed
  unintended calls to double-precision math functions".
- `07ca358dfa787a1b61a1d76884c32dc59f4099c4`, dated 2026-10-10, "Also made
  `fmod` calls single-precision".
- `c1b93f373d918e186349faf4d8778c431bd41c3d`, dated 2026-11-07, "Made use of
  C99 `exp2f` in `mmath.h` where available".

At the reference commit, `EXP2F` calls `exp2f(x)` when `__APPLE__` is defined
and `exp(FLOAT_LN_2 * x)` otherwise. The third commit selects `exp2f` wherever
the math library provides it, and adds the comment "This is an inaccurate
approximation." to the other form. Its message reads:

> We used to use this function on Apple devices only claiming that it's
> faster. As a matter of fact, the speed is less important here: it may or
> may not be faster in other implementations, but it is always more accurate.
> So now, we want to use it whenever it is provided by the math library.
> Indeed, the synth output is no longer bit-identical after that, but it's
> changed towards the improved computation accuracy.

A recomputation for this file ran Munt's table expressions on macOS, built
with Apple clang 21.0.0. It gave these results:

- The antilog table of `Tables.cpp` line 81 differs between the two forms of
  `EXP2F` at entry 395 only. The `exp2f` form gives 3399. The
  `exp(FLOAT_LN_2 * x)` form gives 3398 with the `float` and with the `double`
  overload of `exp`.
- `tools/tables.svh` holds the values of the `exp2f` form at all 512 entries.
- The log-sine table of `Tables.cpp` line 86 has the same 511 computed values
  with `float` and with `double` calls to `sin` and `log`. `tools/tables.svh`
  holds those values.
- The control-layer tables at `Tables.cpp` lines 46 and 67 have the same
  values with the `float` and the `double` overload of `log`.

A build of the reference commit without `__APPLE__` therefore has an antilog
table that differs from `tools/tables.svh` by 1 at entry 395. A build of
commit `c1b93f37` or later with `exp2f` has the table of `tools/tables.svh`,
if its `exp2f` returns what Apple's returns for these 512 arguments.

### 10.3 Refactors of `Partial` and the wave generator

Four commits restructure `Partial.cpp` and `LA32WaveGenerator.cpp`: `6c8415f6`
and `e367afc0`, dated 2026-10-17, and `aa10febb` and `e0c1abf4`, dated
2026-10-18. Commit `e367afc0` moves the 240 cutoff clamp of section 1 from the
wave generators to `Partial::getCutoffValue()`. Commit `e0c1abf4` moves
computations that depend on amplitude, pitch and cutoff out of the per-sample
function. Their messages describe deduplication and optimisation. Nobody
compared Munt's output before and after these four commits for this file.

The Munt line numbers in this file for `Partial.cpp`, `LA32WaveGenerator.cpp`
and `LA32WaveGenerator.h` are lines of the reference commit and do not hold at
commit `f5b968c4`.

The other 22 commits change the float wave generator, the MIDI stream parser,
the tests, the continuous integration files, the version numbers and the
applications. Three of them are merge commits.
