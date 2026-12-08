<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# port-contract.md — module port contract (B5)

**Sources.** This document was written from the source code of Munt
(`mt32emu`, commit `4e5cc40c`), file `BReverbModel.cpp`, the integer renderer
in the build without the precise mode. "The device" below means that renderer.
Clauses tagged `[D: deployment]` rest on the FPGA integration this module drops
into, not on Munt. Nobody checked any statement here against physical hardware.
`BUNDLE-README.md` gives the full statement.

This document is the **pin-level contract** of the BReverb device as a
synthesisable module, `breverb`. It is normative — not a sketch, not a
recommendation, and not one of several readings: every statement below is a
requirement on a conforming implementation, and every question the behavioural
documents leave free is answered here, once, in place.

Companion documents: `math-elements.md` (what the arithmetic is), `topology.md`
(how the elements are wired and in what order they run), `settings.md` (every
number), `quirks.md` (where the device does something other than the obvious
thing), and `vectors/` — **the authority wherever this prose could be read two
ways**.

Everything below is a statement about **what must happen at the pins**. It says
nothing about how the inside is built: the intra-tick schedule, the pipeline
depth, the storage organisation and the cycles-per-sample-tick are free,
subject only to the budget of §4 and the discipline stated immediately below.

This bundle front-loads what the previous one learned in rounds. The
deployment's frame, its latency budget, its resource envelope and its
recreation window are **normative from day one** rather than added as revisions
after the first implementation met the fleet — see §4, §5 and §6. An
implementer who honours them will not be asked for a second pass.

### Claim tags

Same scheme as the rest of the bundle. Claim ids `[P-nn]` index the ledger in
§12.

| tag | meaning in this document |
| --- | --- |
| `[R]` | reference-exact. Transcribed from Munt's `BReverbModel.cpp` and restated here from a behavioural document, which owns it. This document adds emphasis, not content. Not checked against physical hardware. |
| `[D]` | derived. A proved consequence of one or more `[R]` claims, such as a bound, an equivalence or a reachability argument. It adds no assumption. Where the ground is **the deployment** rather than Munt's `BReverbModel`, the clause says so and is written `[D: deployment]`. Such a clause is a fact about the FPGA integration this module drops into, and it is as binding as any other. Not checked against physical hardware. |
| `[O]` | open. Munt's `BReverbModel.cpp` does not determine it. **Every one is closed here.** The clause states which way it went and records that the vectors were generated with that choice. An `[O]` never means an implementation may choose. Not checked against physical hardware. |

---

## TIMING DISCIPLINE — read before §1

**This module is a 16-bit integer datapath running at 24.576 MHz with 768
clocks per sample-tick and roughly two dozen memory accesses to make in that
time (§4, §5). Nothing about it is timing-hard, and nothing about it may be
made timing-hard.** Three rules, normative, applying to every part of the
implementation:

1. **No whole-array combinational scans.** No combinational path may traverse a
   ring, a set of cells, a table of settings indexed by anything but a small
   field, or any structure whose size grows with a buffer length. In particular
   a recreation must not be expressed as a combinational clear of the pool
   (§6), a tap read must not be a combinational search, and nothing anywhere
   may look at more than one cell of the delay store per port per cycle.
2. **No more than about two wide carry operations chained in one cycle.** A
   "wide carry operation" is a 16-bit-or-larger add, subtract, compare or
   magnitude select; a scaled multiply (`math-elements.md` §4.1) counts as one
   on top of its multiplier. The three-way output mix of §4.3 — five terms
   summed and then clipped — is **four** such operations plus the clip and must
   be split across at least two cycles. So must a comb step's
   `⟨smul(l, F) − ⟨u + smul(v, G)⟩₁₆⟩₁₆` if the multiply is in the same cycle.
   Shifts by a constant, bit selects, and the tap-address reduction
   (one subtract plus one conditional add, `math-elements.md` §3.3.2) are cheap
   and do not count against the two.
3. **Every register-to-register path is bounded and known.** No path may depend
   on a settings value, a mode, a `time`, a ring length or a tap position for
   its depth. The datapath is the same shape in every mode of both personas;
   only the addresses and the constants differ.

The budget of §4 carries **4× headroom over a production implementation of
this device** (§5.3). It exists so that these three rules can be honoured
without thought, not so that a clever design can spend it. An implementation
that needs to violate any of them to meet the budget has taken a wrong turn
several steps earlier.

---

## 1. Module declaration

```systemverilog
module breverb (
    // ---- clock and reset ---------------------------------------------------
    input  wire                clk,
    input  wire                rst_n,       // active low, asynchronous assert

    // ---- settings-set select -----------------------------------------------
    input  wire                cm32l,       // 0 = MT-32 set, 1 = CM-32L set
                                            // constant for a whole case

    // ---- sample-tick pacing --------------------------------------------------
    input  wire                tick,        // one-cycle strobe, once per frame
    output logic               busy,        // high while a tick is in flight

    // ---- parameter port --------------------------------------------------------
    input  wire  [1:0]         mode,
    input  wire  [2:0]         time_p,      // "time" is a Verilog keyword
    input  wire  [2:0]         level,
    input  wire                prm_wr,      // one-cycle, only between ticks

    // ---- audio ------------------------------------------------------------------
    input  wire signed [15:0]  in_l,
    input  wire signed [15:0]  in_r,
    output logic signed [15:0] wet_l,
    output logic signed [15:0] wet_r,
    output logic               wet_valid    // one-cycle strobe, once per frame
);
```

**14 ports, no parameters.** The port list, names, widths and directions above
are normative: the module is instantiated by name-based connection against
exactly this list. It is the list `harness/README.md` §1 drives, adopted here
verbatim; where that section and this one ever disagree, **this document wins
and the harness is the thing that gets updated**.

### 1.1 What is inside the module and what is not

**1.1.1 `[R]`** (P-01) Inside: both settings sets in full (`settings.md` §3–§8)
and the selection between them; all seven ring elements of the modes-0-to-2
topology and the single ring of mode 3, with their storage; every element step
and every scalar primitive of `math-elements.md`; the tick order and the
before/after tap timing of `topology.md` §3 and §4; parameter application
including the kill, the mode-3 dry-amp displacement and the mode-3 feedback
selector; the per-`level` wet amp of `topology.md` §3.7.1; and recreation on a
mode change and on reset.

**1.1.2 `[R]`** (P-01) Outside, and named in §8: the dry path, the surrounding
machine's own gain on the returned wet pair, and every stream transform on
either side of this module.

---

## 2. Clocking and reset

### 2.1 One clock domain

**2.1.1 `[D: deployment]`** (P-02) **Every input is sampled on the rising edge
of `clk` and every output changes only in response to a rising edge of `clk`.**
There are no other clocks, no clock enables on the interface, no gated clocks
and no latches in any interface path.

**2.1.2 `[D: deployment]`** (P-02) **There is no clock-domain crossing anywhere
in this device, and an implementation must not introduce one.** The whole
module — the parameter port, the audio port, the pacing strobes and the delay
store — is one synchronous island. The deployment's own crossings, into the
sample source on one side and the resampler on the other, are outside these
pins. A design that puts its delay memory in a second domain, or that
synchronises `prm_wr` across one, has built something this contract does not
describe and the vectors will not exercise its failure modes.

### 2.2 Reset

**2.2.1 `[D: deployment]`** (P-03) `rst_n` is **active low**. Its assertion may
be asynchronous; its release must be synchronised inside the module, so that
the first `clk` edge after release is already a clean one. The harness holds it
low for **8 clocks** between frames, which is the minimum an implementation may
require; a design that treats it as fully synchronous is conformant.

**2.2.2 `[R]`** (P-03) **Reset is a recreation** (`topology.md` §6.3): every
cell of every ring is zero, the element inventory is the one the mode in force
selects, and the coefficients are indeterminate until the next parameter
application. It differs from a mode change only in that the inventory does not
change. Munt's `BReverbModel` has no reset function, so the reset rule is this
specification's choice.

**2.2.3 `[R]`** (P-03) **The observable requirement is that every cell reads as
zero before the first tick's reads** — not that any particular storage has been
written. `topology.md` §6.6 is why the distinction matters: a uniformly-zero
ring behaves identically whatever its index is, so what a reset owes is the
*content*. §6.3 of this document is the licence that follows from it.

**2.2.4 `[R]`** (P-04) **A tick must never be processed between a reset and the
first parameter application.** The coefficients — and in mode 3 the tap
positions — are indeterminate there (`topology.md` §5.7.4, `quirks.md` Q22).
The deployment guarantees the write comes first (§4.4) and the corpus never
enters the window; an implementation should treat a `tick` arriving with no
parameter application since reset as a **defect to assert on**, not a case to
define.

**2.2.5 `[O]`→`[D]`** (P-04) Munt's `BReverbModel` leaves the pre-application
coefficient values open. **This contract closes it as follows: they are
unobservable, and an implementation may power up with any values it likes,
including zero.** What it may not do is rely on them or produce audio from
them.

---

## 3. The settings set

**3.1 `[R]`** (P-05) `cm32l` selects which of the two settings sets of
`settings.md` §1.1 is in force: `0` = the MT-32 set, `1` = the CM-32L set. It
reaches **only** the numbers. The topology, the arithmetic, the tick order, the
tap timing and the parameter-application logic are bit-for-bit identical
between the two, and no clause of this contract is conditional on it.

**3.2 `[D: deployment]`** (P-05) `cm32l` is a **persona property, not a
run-time parameter**. It is sampled combinationally: an implementation may
treat it as a build constant or as a live input, whichever suits its
integration, and **the corpus never changes it inside a case** — the harness
drives it before releasing reset and holds it for the whole case.

**3.3 `[D]`** (P-05) An implementation that treats it as a live input owes
nothing extra: because it never changes mid-case, no vector exercises a change,
and this contract defines no behaviour for one. If the deployment ever needs to
switch personas at run time it does so by asserting `rst_n`, which is a
recreation and clears the tail — which is also the only musically defensible
thing to do, since the two personas' mode 0 differ in every ring length
(`quirks.md` Q27).

---

## 4. Deployment context and budget

This section is the machine the module is dropped into. That machine is the
FPGA integration, not a Roland instrument. Every clause of this section is
`[D: deployment]`. None is derived from Munt's `BReverbModel`, and other
numbers would satisfy Munt's `BReverbModel`. These are **the** numbers.

### 4.1 The frame

**4.1.1 `[D: deployment]`** (P-06) The FPGA integration runs this module at
**24.576 MHz** and paces it at **exactly 768 clocks per sample-tick**, giving
the device's native **32 kHz** sample rate: `24 576 000 / 768 = 32 000`
exactly. One frame is 768 clocks.

**4.1.2 `[D: deployment]`** (P-06) `tick` is a **one-cycle strobe** at frame
cycle 0. `in_l` and `in_r` carry that tick's input pair and are held stable for
the whole frame. `tick` is never asserted twice in a frame and never while a
previous tick is unfinished.

**4.1.3 `[D: deployment]`** (P-06) A **pre-frame** — 768 clocks with no `tick`
— carries the parameter write that precedes the first tick, and carries each
mid-stream parameter event. A design **must not** assert `wet_valid` in a frame
with no tick.

### 4.2 The latency budget

**4.2.1 `[D: deployment]`** (P-07) **The wet pair for tick N must be presented
within 200 clocks of that tick's strobe.** `wet_valid` is asserted for exactly
one cycle within that window and `wet_l` / `wet_r` are valid on the same clock
edge. There is no requirement on `wet_l` / `wet_r` between strobes.

**4.2.2 `[D: deployment]`** (P-07) **The harness gates this on every tick of
every vector**, not on a sampled subset, and reports the worst observed latency
at the end of every run, pass or fail. `--budget N` moves the limit; moving it
is a decision to be recorded, not a convenience.

**4.2.3 `[D: deployment]`** (P-07) 200 clocks of a 768-clock frame leaves the
rest of the frame free, and the deployment uses it: the parameter write of §4.4
lands at cycle 208, immediately past the budget, so that **a parameter write
can never race a `wet_valid`**. A design that overruns the budget therefore
does not merely arrive late — it arrives in a frame region the deployment has
allocated to something else.

### 4.3 `wet_valid` is unconditional

**4.3.1 `[D: deployment]`** (P-08) **`wet_valid` asserts exactly once for every
tick, on every tick, including ticks on which a recreation, a mute, a kill or
any other internal activity is in progress.** Zero strobes in a tick's frame is
a failure; two is a failure. This is normative and it is not negotiable at the
pins: **the downstream resampler locks to this cadence**, and a missing strobe
is not a dropped sample but a lost lock — audible far beyond the tick that
caused it.

**4.3.2 `[R]`** (P-08) The device has no notion of a tick that produces nothing
(`topology.md` §1.1), so this costs an implementation nothing it was not
already required to do. During a recreation the correct wet pair is the one the
freshly-zeroed device produces, which is silence — presented on time, not
withheld.

**4.3.3 `[D]`** (P-08) `busy` is **not** a licence to skip a strobe. See §7.5.

### 4.4 The parameter write window

**4.4.1 `[D: deployment]`** (P-09) **`prm_wr` arrives only between sample-ticks
— never inside one.** The deployment guarantees it: the write is issued at
frame cycle 208, in the frame *before* the tick it takes effect on, and `mode`,
`time_p` and `level` are driven from that cycle and held until the next write.

**4.4.2 `[D: deployment]`** (P-09) **The module is entitled to assume it.** An
implementation need not tolerate, detect or define a `prm_wr` that lands
mid-tick, and this contract defines no behaviour for one. This is the previous
bundle's §4 lesson adopted at the front: a port whose write phase is guaranteed
by the deployment is a port whose implementation does not need an arbiter.

**4.4.3 `[O]`→`[D]`** (P-09) `topology.md` §5.7.2 and `quirks.md` Q21 leave the
phase of a parameter write within a tick open. **This contract closes it: a
write takes effect at the next tick boundary** — the tick after the strobe, and
every tick after that, see the new coefficients. Because the deployment already
places every write a whole frame ahead, no vector depends on the choice, and an
implementation that latches `prm_wr` into a holding register and applies it at
the next `tick` is conformant. So is one that applies it immediately on
`prm_wr`, since no tick intervenes.

---

## 5. Resource envelope

Informative, and stated explicitly because an implementer who does not know the
envelope will either overshoot it or contort the design to undershoot it.
Nothing in this section is a compliance requirement.

### 5.1 The delay store

**5.1.1 `[D]`** (P-10) **The whole delay state fits one 16K × 16 single-port
memory.** The maximum over all four modes and both settings sets is **16 003
cells** of `s16`, reached by mode 3 in both sets — 32 006 bytes
(`settings.md` §10.3.1). One pool of 16 384 words, re-partitioned per mode with
per-ring base offsets, therefore serves every mode of both personas with 381
words to spare and no reallocation ever (`settings.md` §10.3.2). A ring index
and a pool address both need **14 bits** (`settings.md` §10.3.3).

**5.1.2 `[D]`** (P-10) A **single** port is sufficient, and the budget of §4.2
is sized for one. Counting the accesses a modes-0-to-2 tick makes:

| element | accesses |
| --- | --- |
| entrance | read `B[p]`, read `B[p']`, write `B[p']` — 3 (the topology's entrance-link tap is the same cell as the discarded advance-read and may be fused with it, `topology.md` §3.3.5) |
| three allpasses | read `B[p']`, write `B[p']` — 2 each, 6 (the return's re-read of the stored cell is of a value the step just computed and needs no access) |
| three combs | read `B[p]`, read `B[p']`, write `B[p']` — 3 each, 9 |
| six output taps | 1 read each, 6 |
| **total** | **24** |

Mode 3 makes **5**: the outgoing cell, the feedback tap, the store, and two
output taps. Twenty-four serialised accesses against a 200-clock budget is
eight clocks per access, which is why §5.3's production figure is what it is.

**5.1.3 `[D]`** (P-10) Storage organisation is otherwise free
(`topology.md` §7): separate memories per ring, one shared pool, or anything
else, provided each ring behaves as `math-elements.md` §3 specifies and the
per-mode inventory is honoured on recreation. §6 is the one place where the
choice has a consequence this contract cares about.

### 5.2 Logic

**5.2.1 `[D: deployment]`** (P-11) The deployment's envelope for this module is
**that one memory pool plus roughly 2 000 LUTs and 16 multipliers**. It is
sized generously on purpose. This module shares one FPGA with the rest of the
FPGA integration, and the envelope is what was reserved for it, not what it is
expected to consume.

### 5.3 What a production implementation of this device actually costs

**5.3.1 `[D: deployment]`** (P-12) For calibration, the figures from a working
implementation of exactly this contract, in the deployment:

| | budget / envelope | production implementation |
| --- | --- | --- |
| clocks per tick, `tick` to `wet_valid` | 200 | **~50** |
| LUTs | ~2 000 | **760** |
| multipliers | 16 | **11** |

**5.3.2 `[D]`** (P-12) **The 200-clock budget therefore carries deliberate 4×
headroom, and it needs no heroics to meet.** An implementer should read the
figures the way they are meant: one scaled multiply at a time, one memory
access at a time, a plainly-scheduled state machine, and the budget is met with
room to spare. Nothing in this device rewards pipelining it hard, and the
timing discipline above forbids the shapes that would.

---

## 6. The recreation window

### 6.1 The window, and why it is tight

**6.1.1 `[D: deployment]`** (P-13) A `prm_wr` whose `mode` differs from the
mode in force is a **recreation** (`topology.md` §6.1): every ring zeroed, the
inventory rebuilt, all of it complete before the next tick. In this deployment
that gives the design **560 clocks** — from cycle 208 of the pre-frame to cycle
0 of the next frame — and mode 3's ring is **16 003 cells**.

**6.1.2 `[D]`** (P-13) **A full-pool clear cannot fit the window, physically.**
16 003 cells through one 16-bit port is 16 003 write cycles at best, which is
28× the window and 21× a whole frame. No scheduling recovers it and no wider
port the envelope of §5 admits recovers it either.

### 6.2 The vectors are the law

**6.2.1 `[R]`** (P-13) **Recreation is observably instantaneous at the pins.**
The corpus records what Munt's `BReverbModel` does, which is a device fully
rebuilt before the next tick's first read, and `harness/README.md` §2.2 is the
statement of that position. A design that needs several frames of silence to
clear **fails `recreate.*` and the mode-change selftest cases, and that is a
real result, not a harness artefact**.

**6.2.2 `[D: deployment]`** (P-13) **Do not soften the vectors to fit an
implementation.** Not by widening the window, not by making a recreation a
multi-frame `busy`-gated operation, not by admitting a documented deviation for
the `recreate.*` family. The window is the deployment's, the vectors are the
device's, and the two are compatible — §6.3 is how.

### 6.3 The licence: clear lazily, or clear in bulk

**6.3.1 `[R]`** (P-14) `topology.md` §6.6 establishes that a recreation's
observable content is the **cell contents**, not the indexes and not any
particular storage having been written. This contract therefore **explicitly
licenses** either of the following, and an implementation choosing one is
conformant without qualification:

* **Generation-tagged lazy clearing.** Each cell (or each ring, or each pool
  partition) carries a generation tag alongside its data. A recreation
  increments the generation, which is a single register write and fits the
  window trivially. A read whose tag does not match the current generation
  **returns zero**; a write stamps the current generation. The cell is
  physically cleared when it is first written in the new mode, which — because
  every ring's index advances once per tick and every element writes exactly
  one cell per tick (`math-elements.md` §3.2.3) — happens before that cell can
  ever be read as anything else.
* **A bulk-resettable memory.** Any storage whose contents can be forced to
  zero in bounded time — a memory with a reset input, a tag-per-word structure,
  a design that flips between two banks — provided the zeroing is complete, in
  the observable sense of 6.3.1, before the next tick's first read.

**6.3.2 `[D]`** (P-14) **The lazy-clear tag must not alias.** A one-bit
generation is sufficient **only** if the design guarantees every cell is
written or scrubbed before the generation returns to a previous value;
otherwise widen the tag, or scrub in the background during ticks (there are
more than 700 idle clocks per frame, §4.2, and the pool is 16 384 words — a
single background write per frame clears the pool in half a second, and eight
per frame in under 70 ms). A stale cell that reads as live is a tail from a
mode two changes ago, which is exactly the fault `recreate_keepbuf` names and
which 16 vectors catch.

**6.3.3 `[D]`** (P-14) With either mechanism a recreation costs no strobe:
§4.3's `wet_valid` obligation holds through the window, and the value it
carries is silence because every cell reads as zero.

---

## 7. Parameter semantics

**7.1 `[R]`** (P-15) **`prm_wr` latches `mode`, `time_p` and `level`
together**, as one event. There is no separate write per field and no partial
application: the three are sampled on the strobe and applied as a unit at the
next tick boundary (§4.4.3). `time_p` and `level` are masked to their low three
bits (`topology.md` §5.1.1); `mode` is two bits and all four values are legal.

**7.2 `[R]`** (P-15) **A write whose `mode` differs from the mode in force is a
recreation** (§6, `topology.md` §6.1, `quirks.md` Q20), and the parameters in
that same write are applied to the rebuilt device. A write whose `mode` is
unchanged is **never** a recreation, however far `time_p` and `level` move
(`topology.md` §6.5): coefficients change, the tail survives, no cell is
written and no index is disturbed.

**7.3 `[D]`** (P-15) Because a mode is only ever *changed* by a write that
carries it, "mode change to the same mode" is not expressible at this port and
the corpus says so (`vectors/README.md` §3, item 3). The path to "the same mode
rebuilt from nothing" is `rst_n`.

### 7.4 `time` and `level`, and the kill

**7.4.1 `[R]`** (P-16) A `time_p` or `level` change applies exactly as
`topology.md` §5 specifies, per mode: in modes 0–2 `time` selects the three
combs' feedback factors from the two-dimensional table and nothing else; in
mode 3 it selects both tap positions and participates in the feedback
selector; `level` selects the wet amp in every mode, the dry amp everywhere it
is level-dependent, and — in mode 3 only — the feedback selector and the
dry-amp displacement.

**7.4.2 `[R]`** (P-16) **The kill is a parameter application, not a mute.**
When `time_p == 0` and `level == 0` together, both amplitudes are zero and
neither table is consulted (`topology.md` §5.5.1) — **and the device keeps
running**: every element still takes its step, on a dry signal of exactly zero,
every tick. The buffers keep draining. An implementation that gates the tick,
mutes the rings, latches the last output or skips a `wet_valid` during the kill
is wrong on all four counts.

**7.4.3 `[R]`** (P-16) **The kill re-aims the drain, and the order is
normative.** The rest of parameter application runs **first** — the feedback
factors, and in mode 3 the tap positions, are updated to their `time = 0`
values — and only then are the two amplitudes zeroed
(`quirks.md` Q12). So a tail already in flight drains at the `time = 0` decay,
and in mode 3 at the `time = 0` echo period, not at whatever was in force
before. An implementation that zeroes the amplitudes by short-circuiting the
application passes a corpus that only checks for silence and fails this one:
`kill_keepfb` is caught by 16 vectors.

The kill of 7.4.2 and 7.4.3 is what Munt's `BReverbModelImpl::setParameters`
does when a caller passes time 0 and level 0. Munt as a whole never makes that
call. `Synth::refreshSystemReverbParameters` (`Synth.cpp`, lines 2003 to 2006)
stops calling the model in that case. Its comment reads: "Setting both time and
level to 0 effectively disables wet reverb output on real devices." When the
parameters leave (0, 0), the same function opens or mutes the model, and that
zeroes every ring cell. The vectors drive the model class directly, so they
hold the draining tail. `quirks.md` Q12 gives the full account.

**7.4.4 `[D]`** (P-16) Nothing about the kill is special at the pins. It is
`(0, 0)` arriving through §7.1 like any other pair, and leaving through §4.3
like any other tick.

### 7.5 `busy`

**7.5.1 `[D: deployment]`** (P-17) `busy` is a **level** output reflecting
registered state, valid every cycle. It **must not depend combinationally on
`tick`**.

**7.5.2 `[D: deployment]`** (P-17) `busy` **may** be asserted while the module
is doing internal work — a tick in flight, a lazy-clear scrub, a generation
roll, any bookkeeping the implementation chooses. It **must** be low at the
last clock of every frame, so that the design is demonstrably ready for the
next tick.

**7.5.3 `[D: deployment]`** (P-17) **`busy` does not gate `wet_valid`, and it
does not gate anything else at these pins.** It is observability, not
backpressure: the deployment does not look at it to decide when to issue a
tick, because the frame already decides that. A design that expects the
surrounding machine to wait on `busy` has misread this port. §4.3's obligation
holds whatever `busy` is doing.

---

## 8. What the module does not contain

**8.1 `[R]`** (P-18) **No dry path.** This module consumes the stereo input
pair and produces the **wet** pair, and nothing else. The dry signal the
listener hears is the surrounding machine's: it holds the input, mixes the
returned wet pair against it, and owns the balance. The `A_dry` of
`topology.md` §3.2.2 is *not* that dry path — it is the device's own input
scaling, inside every feedback loop, and it **is** inside this module.

**8.2 `[R]`** (P-18) **No output gain on the returned wet pair.** The per-
`level` wet amp of `topology.md` §3.7.1 is inside this module and is applied
after the clip. Any further scaling belongs to the surrounding machine, for
example a reverb-return level, a master volume or a mix balance. The
surrounding machine can change that scaling without disturbing a tail.

**8.3 `[R]`** (P-18) **No stream transforms.** No sample-rate conversion, no
resampling, no dither, no DC blocking, no filtering of any kind on either side
of the device. The module runs at 32 kHz because the deployment paces it there
(§4.1); converting to and from whatever rate the rest of the machine uses is
the machine's business.

**8.4 `[R]`** (P-18) **No activity query and no noise gate.** The device has no
threshold anywhere (`quirks.md` Q26). If a deployment wants to know whether the
reverb is still sounding, it may compute that outside; what it must not do is
use such a test to gate the tick, which would violate §7.4.2 and change what
reappears when a kill lifts. This module offers no such port.

**8.5 `[R]`** (P-18) **No persona switching mid-stream, no per-channel state,
no cross-feed, and no second datapath.** The device is monophonic internally
and its whole stereo image is six tap offsets (`topology.md` §1.3). An
implementation that duplicates the datapath per channel is wasting exactly half
of it.

---

## 9. Compliance checklist

A candidate implementation is contract-compliant when all of the following hold
at its pins:

1. The port list of §1 exactly — 14 ports, no parameters, name-based
   connection.
2. One clock domain, no CDC (§2.1); `rst_n` active low with synchronised
   release, 8 clocks sufficient (§2.2.1).
3. Reset is a recreation: every cell reads as zero before the first tick's
   reads (§2.2.2, §2.2.3), and no tick is processed before the first parameter
   application (§2.2.4).
4. `cm32l` reaches the settings numbers and nothing else, and is constant for a
   case (§3).
5. One `wet_valid` per tick, **every** tick, within **200 clocks** of the tick
   strobe, with `wet_l` / `wet_r` valid in that cycle; no `wet_valid` in a
   frame with no tick (§4.2, §4.3).
6. `busy` a level, not combinationally dependent on `tick`, low at the last
   clock of every frame, and gating nothing (§7.5).
7. `prm_wr` latches all three fields as one event, taking effect at the next
   tick boundary; the module may assume the write never lands mid-tick (§4.4,
   §7.1).
8. A `mode` change is a recreation; an unchanged `mode` never is (§7.2).
9. The kill applies the full parameter derivation **before** zeroing the two
   amplitudes, and never gates the tick (§7.4.2, §7.4.3).
10. A recreation is complete, in the observable sense of §6.3.1, before the
    next tick's first read — by whatever mechanism, with no softening of the
    `recreate.*` family (§6).
11. The timing discipline: no whole-array combinational scans, no more than
    about two chained wide carry operations, no data-dependent path depth.
12. Every vector in `vectors/` reproduced exactly by the harness in `harness/`,
    with the budget gate on.

**Item 12 is the one that decides it.** Where this prose and the vectors
disagree, the vectors win and the disagreement is a defect in this document.

---

## 10. The acceptance bar

An implementation is accepted when, on a machine with nothing but Verilator 5.x
and a C++17 compiler:

```
make -C harness run VECTORS=../vectors DUT=<your_breverb.sv>
```

reports

```
883 pass, 0 fail, 0 skip, 0 error
```

and exits 0, with the latency budget at its default of **200** clocks — the
harness reports the worst observed tick-to-`wet_valid` latency on every run and
fails any tick over the limit, so a green line is a statement about the timing
as well as the data.

**10.1** The corpus is **883 cases over 8 950 665 sample-ticks**, in nine
files: `impulse` 40, `step` 46, `noise` 32, `sweep` 512, `timing` 66, `wrap`
19, `param` 96, `kill` 32, `recreate` 40, split 444 / 439 between the MT-32 and
CM-32L sets.

**10.2** Two further files live with the harness and pin its plumbing rather
than the device: `harness/selftest.jsonl` (20 cases) and
`harness/selftest-echo.jsonl` (20 cases). `make selftest` and
`make selftest-echo` must both report `20 pass, 0 fail, 0 skip, 0 error` and
exit 0 against your design as well as against the stubs. Counting those, the
full obligation is **923 cases over 8 959 753 sample-ticks**.

**10.3 A skipped case is not a passing case.** `--max-ticks` is a bring-up
convenience and a run that uses it is not an acceptance run: the longest cases
are `sweep.*.m3.*` and `timing.*.m3.echo.t7`, which are the ones that pin mode
3's 16 003-cell geometry and its triple-summed delay constants. Nothing else in
the corpus covers them.

**10.4 Nor is a widened budget.** `--budget N` above 200 is a documented
deviation from §4.2 and takes the implementation outside the deployment this
contract describes.

---

## 11. Verification harness

`harness/` contains a self-contained Verilator testbench that drives the port
list of §1, paces the design at 768 clocks per sample-tick, issues parameter
writes in the pre-frame window of §4.4, replays the corpus and reports pass or
fail per case with the worst latency observed. It needs Verilator 5.x and a
C++17 compiler and nothing else — the JSON reader, the SHA-256 and every
stimulus generator are inside it. `harness/README.md` documents the frame, the
per-tick checks, the options and how to read a failure.

It ships with **two** stub designs. Neither is a partial implementation and
both fail every real case by construction; they exist so the plumbing can be
validated before an implementation does.

* `harness/breverb_stub.sv` — correct handshakes, four clocks of "work", a
  `wet_valid` carrying silence. `make selftest` replays the 20 cases whose wet
  output is genuinely zero on every tick, so the data compare is satisfied
  trivially and what the run exercises is the frame, the one-strobe-per-tick
  rule, the latency budget, `busy`, the parameter-write window, recreation and
  reset. It must exit 0 against the stub.
* `harness/breverb_echo_stub.sv` — a pass-through: the tick's own input pair
  comes back as the wet pair. `make selftest-echo` replays 20 cases, one per
  stimulus generator, with `--stim-only`. Because the observed wet stream *is*
  the stimulus, a pass proves end to end that the harness paces one tick per
  frame, delivers the right pair on the right tick, captures and digests
  correctly, and reconstructs every stimulus generator bit-exactly. The silence
  stub cannot show any of that.

Bring a design up in the order `harness/README.md` §6 gives — selftest, then
`impulse`, then `timing`, then `sweep`, then everything. Expect `timing` to be
where the first real bug appears and the `kill` and `wrap` families to be where
the last one does.

---

## 12. Claim ledger

| id | § | claim | class |
| --- | --- | --- | --- |
| P-01 | 1 | the 14-port list, adopted verbatim from the harness and made normative here; what is inside the module and what is not | [R] |
| P-02 | 2.1 | one clock domain; no clock-domain crossing exists in this device and none may be introduced | [D: deployment] |
| P-03 | 2.2 | `rst_n` active low, asynchronous assert, synchronised release, 8 clocks; reset is a recreation whose observable content is that every cell reads as zero | [D: deployment] on the pin, [R] on the semantics |
| P-04 | 2.2.4 | no tick between a reset and the first parameter application; the pre-application coefficients are unobservable and free | [R], [O]→[D] |
| P-05 | 3 | `cm32l` selects the settings numbers only; a persona property, constant per case, build constant or live input | [R], [D: deployment] |
| P-06 | 4.1 | 24.576 MHz, 768 clocks per sample-tick, 32 kHz; `tick` a one-cycle strobe; the pre-frame | [D: deployment] |
| P-07 | 4.2 | the wet pair within 200 clocks of the tick; gated on every tick of every vector | [D: deployment] |
| P-08 | 4.3 | one `wet_valid` per tick on **every** tick, recreation and kill included; the downstream resampler locks to the cadence | [D: deployment], [R] on the device having no silent tick |
| P-09 | 4.4 | `prm_wr` only between ticks, and the module may assume it; a write takes effect at the next tick boundary | [D: deployment], [O]→[D] on the phase |
| P-10 | 5.1 | the delay state fits one 16K × 16 single-port memory; 16 003 cells maximum; 24 accesses per modes-0-to-2 tick | [D] |
| P-11 | 5.2 | the deployment's envelope: the pool plus ~2 000 LUTs and 16 multipliers | [D: deployment] |
| P-12 | 5.3 | a production implementation costs ~50 clocks, 760 LUTs, 11 multipliers; the budget carries 4× headroom | [D: deployment] |
| P-13 | 6.1–6.2 | the 560-clock recreation window; a full-pool clear cannot fit it; recreation is observably instantaneous and the vectors must not be softened | [D: deployment], [R] on the vectors' standing |
| P-14 | 6.3 | explicit licence for generation-tagged lazy clearing or bulk-resettable memory; the tag must not alias | [R] on the licence's ground, [D] on the mechanisms |
| P-15 | 7.1–7.3 | `prm_wr` latches all three fields as one event; a `mode` change is a recreation and an unchanged `mode` never is | [R] |
| P-16 | 7.4 | `time`/`level` application per mode; the kill zeroes both amplitudes **after** the rest of application has run, and never stops the device | [R] |
| P-17 | 7.5 | `busy` is a level, may assert during internal clearing, must fall by the frame's last clock, and gates nothing | [D: deployment] |
| P-18 | 8 | no dry path, no return gain, no stream transforms, no activity query, no per-channel state | [R] |
