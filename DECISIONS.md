<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# DECISIONS.md — implementer's ledger

Free choices made where a bundle is silent (`[O]` items), open questions,
and working notes. One ledger for the whole repository, sectioned per
bundle. Nothing here overrides a bundle; where a later bundle revision
settles a recorded choice, the entry is updated to say so, keeping the
original reasoning as the audit record.

Claude Code sessions wrote the RTL and this ledger. "I" in an entry is such a
session. A "field report" is a report from the owner's FPGA integration of
this RTL on a Xilinx Spartan-7 XC7S50 board. "The corpus" is the set of test
vectors in a bundle's `vectors/` directory. `la32/BUNDLE-README.md` and
`breverb/BUNDLE-README.md` name the source of the vectors.

This repository holds revision 6 of the LA32 bundle in `la32/` and revision 2
of the reverb bundle in `breverb/`. Revisions 1 to 5 of the LA32 bundle and
revision 1 of the reverb bundle are not in this repository. Revision 6 of the
LA32 bundle has the vectors, the test bench and the behavior of revision 5.
Revision 2 of the reverb bundle has the vectors, the test bench and the
behavior of revision 1. Commit hashes such as `8270ed8` name commits in a
private history that is not in this repository.

# la32 — decisions and open-item choices

All entries below record either an [O]-item implementation choice the bundle
directs, or a free choice the bundle leaves open, or a corpus-derived reading
where prose was silent. The vectors confirmed every one.

- **TDONE = 7** (`math-ramp.md` §6.2, [O]): implemented as `localparam`-free
  constant 7 in the RCD reload; kept greppable as the literal `3'd7` at the
  two arrival sites and documented here as Munt's `INTERRUPT_TIME`, the value
  the corpus was generated with.
- **Resonance trim wraps** (`math-wg.md` §8.4, [O]): the `- 4096` is a plain
  32-bit modular subtract, no clamp — silence at the resonance peak (Q11).
- **Q36/Q37 structure-class reading**: `RING(k) = NOOUT(2k+1)`,
  `LEADMIX(k) = !NOOUT(2k)`, both read live from the committed MODE bytes;
  the lead's bit is consulted only inside a ring class.
- **Q49 two-lane commit**: banks 0/2/3/4 latch the low lane in a holding byte
  and commit on the high-lane write; holding bytes retain their value after
  commit (pinned by reset.init's state digest).
- **Q50 split resonance byte**: RES = CONF[4:0]; the decay index is derived
  as RES>>2, CONF[7:5] is ignored (the corpus's open.e13 cases pin this).
- **Q52 activation vs ramp registers**: activation clears the accumulators,
  countdowns and pending flags but leaves RI/RT/RDN latched — the host
  programs ramps before the activating pitch and they must survive it.
- **Q54 delivery order**: pending events carry a raise-tick stamp; delivery is
  argmin over (stamp, slot, class amp<cut<end) as `port-contract.md` §6.1 pins.
- **Activation gate**: committed pitch 0xFFFF parks (and cancels all three
  pending classes); a parked slot activates only on value[15:12] != 0xF; any
  other write just updates the register (regport.md §5.7.2).
- **The unit completion latch (RIF) is never visibly set** — corpus-derived.
  When a countdown expires the event is handed to the per-slot pending logic
  (or discarded for a playback slot's port 1) and the flag byte's bit 7 stays
  0. wave.pw.000 and status.pcm_no_cutoff_class pin this: the expected flag
  bytes read RCD/RDN only. The pending bits (status-byte bits 5..7) are the
  real 96-bit latch, per port-contract.md §6.
- **The state image's PS field is gated by the live flag** (readout gate):
  a parked slot's stored sample reads 0 while its two log magnitudes stay
  latched (open.activation.ffff_live vs Q33/Q20). The internal latch keeps
  the last computed sample.
- **Interpolation is not host-controllable**: CONF[3:0] on a playback slot is
  behaviourally inert (pcm.conf_low.* record identical streams for 0x0/0x8/0xF);
  the second tap is enabled for every playback slot except one in the follow
  position of a ring pair (Q39), which also fetches one word instead of two.
- **MODE/CONF/AUX/SHAPE/pitch are read live each tick**; only the PCM/synth
  mode bit and the two resonance constants RAO/RDS latch at activation
  (pcm.loop.flip pins the live LOOP read; wave.live.* pin PW/SAW).
- **Ring-pair accumulation position**: the single ring contribution enters the
  accumulators at the lead's slot position (ascending order otherwise).
- **Playback position width**: PHA truncates to u27 on advance; unreachable
  via the window (the corpus's runaway-loop gap), recorded as a free choice.
- **Idle slots are fully frozen**: ramps (port-contract §6.3), wave state,
  outputs — nothing advances (status.cancel_park pins RCD frozen mid-count).
## la32 — timing-closure rework (Spartan-7 XC7S50 -1, 24.576 MHz / 40.69 ns)

A field report from the FPGA integration measured WNS −305.4 ns with ~2500
failing endpoints, every one of the 40 worst paths in a single cone: the
pending-event raise stamps, through 560+ logic levels, into the pending flags
and the status-read data path. That is a physical-design fact the corpus cannot
express — the corpus pins *which* event a read delivers, never how many cycles
were spent choosing it — so the fix is structural and the acceptance bar is
unchanged. The rework holds every register-to-register path to roughly two wide
carry operations, and re-ran green at both latencies.

- **The delivery choice is no longer combinational.** The argmin over all 96
  pending events' `(raise-stamp, slot, class)` keys used to be one flattened
  `always_comb` chain of 96 32-bit compares. It is now a **serial sweep**: one
  slot per cycle, picking the best of that slot's three classes and folding it
  into a running best, committing a registered head after 33 cycles. The widest
  structure left is two 32-bit compares. The tie-breaking is unchanged and
  exactly reproduces the old expression (`<=` within a slot gives class order
  amplitude < cutoff < slot-end; `<` across slots keeps the lower index), which
  is what keeps `vectors/status.jsonl` and the sessions' `status_reads` green.
- **The sweep is never observed mid-flight.** The sample-tick runs the sweep
  after its last pair and before `s_valid`, and the register port runs it after
  an access's effect and before its acknowledge — so a status read, the `irq`
  line and the state read-back's peek byte always see a settled head. This is a
  free choice the contract permits, not a corpus-visible one.
- **`irq` stays exact and combinational**, but the pending bits are now packed
  into three 32-bit vectors so it is a balanced OR-reduce (~7 levels) rather
  than a 96-deep chain. It never lags the pending set, which is what quirk Q53
  requires.
- **`r_ack` is now registered and one cycle**, asserted after the effect is
  applied and the sweep has settled (port-contract.md §4 allows any acknowledge
  latency; §4's "applied once, on the acknowledging cycle" is preserved at the
  pins — the effect is applied once, a few cycles earlier, and nothing observes
  the module in between because the host holds the request until it sees the
  acknowledge). RP_ACK spends one turnaround cycle with the acknowledged
  request still on the pins before the port looks at `r_req` again.
- **The per-slot datapath is staged.** What was one combinational block per slot
  (log-sine reads, a 24×9 decay multiply, six chained 32-bit adds, two antilog
  conversions with barrel shifts, a 12×16 product and a five-deep
  subtract-and-compare ladder) is now six bounded steps, each running one square
  step and one geometry step in parallel — they are independent given the state
  the tick started from, which is exactly what `math-wg.md` §4's "the geometry a
  tick uses was computed at the end of the previous tick" already guarantees.
  Playback is four steps plus its two fetches, and the pair combiner is three
  (combine, then one saturating accumulate per contribution, which keeps the
  ascending-slot per-add saturation of `engine.md` §4.3.3 by construction).
- **The segment ladder became parallel boundary compares.** `math-wg.md` §6.5's
  five chained 28-bit subtract-and-compare stages are now five parallel compares
  against precomputed boundaries `QL, QL+HPL, 2QL+HPL, 3QL+HPL, TOT−QL` with one
  subtract for `SEGP` and one for `RESP`. Algebraically identical, and it drops
  the low plateau `LPL` as an explicit term entirely (the only place it was used
  was the seg-4/5 boundary, which equals `TOT − QL`).
- **Cost, and what the integration should know.** A sample-tick is now bounded
  by about `32×9 + 48 + 33 + 2 = 371` clocks plus two fetch round trips per live
  playback slot. At 24.576 MHz the 32 kHz frame budget is 768 clocks, so an
  all-generated-wave tick and an all-playback tick against a store answering in
  ≤6 clocks both fit; 32 interpolating playback slots against a 7-clock store
  needs ~819 and would not. That is the demand-fetch cost `port-contract.md`
  §7.3.1 accepts, and §7.3.2 names the remedy — a prefetching or caching server
  on the far side of `wm_*`, which the module tolerates unchanged. Nothing here
  is corpus-visible: §5 leaves the cycles-per-sample-tick free.
- **Not changed:** the fetch discipline. `wm_req` is asserted only in a state
  that samples `wm_ack` on the very next edge, because the server counts a
  served read on every cycle `wm_req && wm_ack` — issuing the request earlier to
  hide latency would double-count addresses and break `fetch_sha256`. The two
  identical latency runs are the check that this still holds.

## la32 — delivery-protocol fix (second field report)

The integration measured, at the pins, that the invariant the timing rework
claimed did **not** hold. `irq` asserted combinationally the instant an event
raised, but the R[0] delivery head only settled when the sweep finished, so a
read landing inside that window was acknowledged from a stale head — 15 of 27
deliveries in one rendered piece, 106 occurrences in a live session. The
observable flavour was `0x00` under a high `irq`, but the dangerous flavour is a
stale head that still *looks* valid: the host services the wrong completion,
tears down the wrong voice and never tears down the right one, which is the
stray-and-stuck-note fault they were chasing. The corpus cannot see any of this
— its harness only ever reads between sample-ticks, long after the head has
settled — so 402/402 was never evidence either way.

**The property now guaranteed at the pins:** whenever `irq` is high, an R[0]
read — however it is timed relative to any raise, retire or cancellation, and
including mid-tick — is acknowledged with a correct, current event byte and
retires exactly that event.

Three changes make it hold by construction.

- **A raise no longer needs a sweep at all.** A raise can only become the argmin
  when nothing was pending: its stamp is the current tick, and raises within a
  tick happen in ascending slot order, so anything already pending is at least
  as old. The raise sites therefore maintain the head *incrementally* — if the
  head is empty the raised event simply becomes it, taking amplitude before
  cutoff when a slot raises both in one cycle, which is the same tie-break the
  sweep applies. The head is now exact on the very edge that `irq` rises, so the
  two can never disagree. (If a sweep happens to be in flight, the raise instead
  marks the head dirty, because that sweep may already have passed the slot.)
- **The sweep runs only for removals** — a retire or a cancellation, both of
  which occur only inside a register access. `hd_ok = !dirty && !sw_busy` is the
  settled predicate, and it can only be false while such a sweep is in flight.
  The end-of-tick settling pass is gone (it existed to cover raises), which also
  removes the engine/port contention over the sweep: it now has exactly one
  driver, and a tick is ~33 clocks shorter (about 338 worst case, not 371).
- **The access is gated on `hd_ok` at both ends.** It applies nothing until the
  head is settled, so the byte it captures is the true current head; then it
  holds the acknowledge until the head has settled again, so the next access and
  any state read-back of the peek byte start from a correct head. The byte is
  captured on the same edge as the retire, which is what makes "the byte names
  exactly the event that was retired" true rather than approximately true.

Note on the report's suggestion that the byte must reflect the head *as of the
acknowledge*: it is captured at the settled, effect-applying edge and the
acknowledge follows. That is equivalent here and is the correct reading — after
the retire, "the head" is the *next* event, so re-sampling at the acknowledge
would return an event the module never retired. What matters is that the byte,
the retire and the settled head all refer to one event, and they do. Between
that edge and the acknowledge only raises can occur, and a raise can never
displace an older event, so the delivered event stays the right one.

**The directed check** is `tools/tb_irqrace.cpp`, a standalone Verilator bench
(it needs no wave images and no corpus):

```
cd tools && verilator -cc --exe --build -j 0 --top-module la32_chip \
    -Mdir obj_dir-race -o tb_irqrace -Wno-fatal -Wno-DECLFILENAME \
    -CFLAGS "-O2 -std=c++17" ../rtl/la32_chip.sv tb_irqrace.cpp \
  && ./obj_dir-race/tb_irqrace
```

It issues the R[0] read on the exact cycle `irq` rises and on each of the 40
following cycles — spanning the whole sweep length and beyond — in four
scenarios: amplitude and cutoff raised together on one slot, the same with a
cancelling ramp write landing immediately before the read, a playback slot-end
raised alongside a generated-wave slot, and a slot-end isolated by freezing the
playback slot's amplitude ramp. Every read lands **mid-tick**, while the engine
is servicing slots and raising further events, which the shipped harness never
does. After each timed read it keeps reading back-to-back and checks every
delivery, so cutoff and slot-end are checked too and not just the amplitude
event that outranks them.

The oracle is independent of the module's internals: it watches the pending bits
through the side-effect-free state read-back every cycle, timestamps each 0→1
transition with the sample-tick index, and computes the argmin over
`(stamp, slot, class)` itself. For every acknowledged read it asserts that the
byte is non-zero when `irq` was high, equals the oracle's argmin taken from the
state immediately before the module cleared a pending bit, names exactly the
event that cleared, and that exactly one bit cleared — and that a read with
`irq` low returns `0x00` and retires nothing.

```
irq-race directed check: 328 timed reads at offsets 0..40, 328 assertions, 0 failures
  delivered: 164 amplitude, 123 cutoff, 41 slot-end; 164 of them with another event still pending (tie-break exercised)
```

The check is validated against the defect rather than only against the fix: the
same bench run on the previous commit's RTL reports **123 failures**, all of the
form "irq high but byte 0x00 (stale/empty head)" — the exact fault the
integration measured. A future bundle revision is expected to add an
adversarial-timing vector family; this bench is what holds the property until
then, and it should be re-run whenever the delivery path is touched.

## la32 — §4.3 mid-tick status reads (bundle rev 2026-08-30): verified, zero RTL

Revision 5 of the LA32 bundle verifies 26 of 26 and differs from revision 4 in
`port-contract.md`
and its manifest only — no corpus case changed. §4 now scopes its
between-ticks arrival guarantee to **writes**, and the new §4.3 makes a status
read legal at any instant, mid-tick included.

**The design already satisfied it, and no RTL changed.** That is the expected
outcome rather than a lucky one: the delivery-race round built exactly the
machinery §4.3's soundness argument names — the acknowledge is withheld until
the delivery choice is settled — and its bench already issued every read
mid-tick. What this round adds is the property as an explicit, permanent gate.

**The gate** is `tools/tb_midtick.cpp`, now part of `tools/acceptance.sh`. It
sweeps read offsets 1..360 — a whole tick's length — across four scenario
shapes (plain, with a playback slot raising slot-end, immediately after a
cancelling write, and back-to-back reads), and checks each delivery two ways:

- **against an oracle** that watches the pending bits through the
  side-effect-free read-back, timestamps every raise with its tick index, and
  computes the argmin over `(stamp, slot, class)` itself;
- **against the design itself**, model-free: the same deterministic scenario run
  twice, once with the read at the mid-tick offset and once with that read
  deferred to the following inter-tick gap, asserting the two bytes agree. That
  is literally what §4.3 asserts, and it shares no machinery with the oracle.

```
mid-tick read gate (port-contract §4.3/§13): 838 assertions, 0 failures
  556 reads issued inside a running tick (556 under a raised irq), offsets 1..360; 282 differential pairs mid-tick vs idle-time
  worst mid-tick read acknowledge latency: 36 clocks (limit 120)
```

**Two things the first draft of the gate got wrong**, both worth recording
because they are the difference between a gate and a formality:

- It checked only the delivered *byte*. §4.3's deployment rationale is
  **latency** — a gap-quantized read adds up to a whole tick to the completion
  loop and pushes it past the eight-sample-tick lock — and a byte-only check
  cannot see that. The gate now measures the `r_req`-to-`r_ack` latency of every
  mid-tick read and bounds it at 120 clocks, far below a tick's ~340 and far
  above the machinery's own ~36.
- Its "read inside a retire-provoked resweep" case was not doing that. The
  register port serialises — it does not accept a request until the previous
  access is acknowledged, and that acknowledge already waits for the settled
  head — so the tracked read always landed *after* the resweep. Fixed by making
  the tracked read the second of a back-to-back pair.

**Validated in both directions**, since a gate that finds nothing proves
nothing. Two mutants that violate §4.3 in the two ways it cares about:

| mutant | result |
| --- | --- |
| the acknowledge held until the tick ends (gap-quantized) | **62 failures**, worst latency 146 clocks against the 120 limit |
| the delivered head a snapshot refreshed only between ticks | **100 failures**, `byte 0x.. but nothing retired` and differential mismatches |

A third mutant is worth recording as a **negative** result: removing the
`hd_ok` guard from `RP_APPLY` changes nothing the gate can see, and that is
correct rather than a gap. Because removals happen only inside a register
access, and the port will not take a new request until the previous
acknowledge — which already waits for the settled head — a request can never
arrive while `hd_ok` is false. The `RP_APPLY` guard is therefore **redundant
given the `RP_SWEEP` one**. It is kept: it costs nothing, it states the intent
at the point the byte is captured, and it stops the property depending on the
serialisation argument holding forever.

## la32 — Q59: F-family pitch values are terminal (bundle rev 2026-08-29c)

Revision 4 of the LA32 bundle verifies 26 of 26 and differs from revision 3 in
`regport.md`, its
manifest, and exactly two corpus cases — `open.activation.f800_live` and
`status.end_terminal`. The other 400 are byte-identical, so the acceptance run
now replays the vectors of revision 4 (its harness is byte-identical to the
harness of revision 1).

§5.7.2's revised table has four lines, and the change is **two** behaviours, not
one. The headline is that an F-family value on a live slot now parks it. The
second is visible only in `status.end_terminal`, and it is the one that would
have been easy to miss by implementing the headline alone:

```
  value[15:12] == 0xF, slot live    -> the slot goes idle
  value[15:12] == 0xF, slot parked  -> the register is updated, slot stays parked
  parked and != 0xF                 -> the slot sounds
  live   and != 0xF                 -> an ordinary pitch update
```

An F-family write to an **already-parked** slot is now inert beyond the
register — it no longer cancels that slot's pending events. That is a change for
plain `0xFFFF` too, which previously took the park branch unconditionally.
`status.end_terminal` is what pins it: a one-shot playback slot runs off its own
end (raising a slot-end and clearing its own liveness), the host reads the
amplitude completion, and only then issues its disposal write — under revision 3
that write swallowed the slot-end, and revision 4 records `pending_end = 0x00000001` and
`irq = 1` instead. So the §6.4.4 cancellation now attaches to the live→idle
*transition*, not to the act of writing a parking value.

Implementation is a four-line change at the pitch commit: test
`r_wdata[7:4] == 4'hF` rather than the whole word against `0xFFFF`, cancel only
when `live[wslot]` was set, and let the non-F branch activate a parked slot as
before. `live_o` follows for free, since it mirrors the same register.

**Verification.** Full acceptance passes — 402/402 at both latencies including
both revised cases, the live_o bound checker and pin bench, and the §13 timing
gate unchanged at 548/608.

Two checks had to be taught the new rule, and both were then validated in *both*
directions against the pre-Q59 RTL, which is the only way to know the update was
a correction and not an accommodation:

- **`tools/tb_irqrace.cpp`'s cancel-of-head scenarios** previously asserted that
  a park always removes the victim's pending event. Under Q59 that holds only
  when the slot was live at the moment of the write, so the bench now samples
  liveness through `live_o` first and asserts the rule both ways: a cancel on a
  live slot *must* remove the event, and an F-write to a parked slot *must not*.
  Ramp-port commits still cancel unconditionally (§6.4.3) and a re-key still
  cancels through its activation, so only the bare park is liveness-dependent.
  428 assertions, 0 failures. Run against the pre-Q59 RTL it reports exactly the
  three failures the change predicts, all "an F-write to a PARKED slot removed a
  pending event".
- **`tools/tb_liveo.cpp` gained a park-equivalence check**, because "terminal"
  is only meaningful if an F-family park is a park in every respect. It records
  a cycle-by-cycle trace of every output pin — `live_o`, `irq`, `busy`,
  `s_valid`, `r_ack`, `r_rdata`, `wm_req`, `wm_addr` and all eight stream words —
  for a scenario parked with `0xFFFF`, and compares it against the same scenario
  parked with `0xF800`, `0xF000`, `0xF001`, `0xFFFE` and `0xF123`. All five
  traces are byte-identical to the `0xFFFF` reference. Against the pre-Q59 RTL
  all five diverge immediately (the traces are not even the same length, since
  the slot kept sounding). 247 assertions, 0 failures, in both the simulation
  and the SYNTHESIS build.

Q59's own standing is worth recording: whether the real part parks on an
F-family write to a live slot is **unobserved**. The bundle adopts "terminal" as
the reading consistent with every use either host firmware makes of F-family
values, and the corpus now records it. This is an `[O]`-style choice the bundle
has made and pinned, not a measurement — if a bench instrument ever says
otherwise, this is the entry to revisit.

## la32 — the live_o deployment liveness pin (bundle rev 2026-08-29b)

Revision 3 of the LA32 bundle verifies 26 of 26 against its own `HANDOFF.md`
and diffs byte-identical to revision 2 of the LA32 bundle in every file except `port-contract.md`
(and its manifest), so the vectors, the harness and the behavioural documents
carry over untouched.

The change is one output port and nothing else. `live_o[s]` is a packed mirror
of the per-slot liveness register the module already keeps — the same bit the
§10.1 status byte reports in bit 1 and the §6.3 idle-slot rule gates on, set at
activation, cleared by a park and by a playback slot running off its unlooped
end. Nothing in the module reads it back, so it cannot influence behaviour.

The one thing that needed care: **it sits outside the `ifndef SYNTHESIS` that
zeroes the §10 read-back.** §10.2's licence covers that read-back and
explicitly not this pin, which exists for the deployment's implemented design.
Putting it in the wrong place would be invisible in simulation and would delete
the pin in synthesis — the exact failure the clause is written to prevent.

**Verification.** `tools/acceptance.sh` runs the whole bar; the corpus, both
delivery benches and the timing gate are bit-identical to the previous head, as
a pure observability addition must be. Two checks are new:

- **A checker bound into the DUT** (`tools/la32_liveo_bind.sv`) compares
  `live_o` against the same per-slot liveness the status byte reports, every
  cycle, and `$fatal`s on any disagreement. It is added to the Verilator command
  line for a second corpus pass, so it runs over all 402 cases at both
  latencies — no bundle file is touched, and §10.3's "check it against the
  corpus's status-byte bit-1 stream" is then transitive: `state_sha256` pins the
  status byte, and this pins `live_o` to it.

  ```
  WM_LATENCY=0  TOTAL 402 pass, 0 fail, 0 skip, 0 error  |  cases reaching a live slot: 345, mismatches: 0
  WM_LATENCY=7  TOTAL 402 pass, 0 fail, 0 skip, 0 error  |  cases reaching a live slot: 345, mismatches: 0
  ```

  345 of the 402 cases actually reach a live slot, so the clean result is
  positive evidence rather than a checker that was never exercised. It is also
  validated against the defect it targets: mutating the packing to
  `live_o[s] = live[31-s]` makes it fire on the first activation
  (`live_o=80000000 status-bit1=00000001`) and abort the run — which is the
  realistic failure mode for a packed mirror of an unpacked array.

- **A pin-level bench** (`tools/tb_liveo.cpp`) drives the §10.3 transitions for
  every slot index — activation, park, all 32 live at once, cumulative park, and
  a one-shot playback slot clearing its own liveness — checking `live_o` at the
  pins with the stimulus as its oracle, using no read-back at all. It is built
  twice, and it carries a build-mode probe (a pitch byte reads `0xFF` through
  the read-back in simulation and `0x00` under SYNTHESIS) so that a passing
  SYNTHESIS run is evidence about the real implemented design rather than about
  an inactive macro.

  ```
  live_o pin check (simulation build): 241 assertions, 0 failures
  live_o pin check (SYNTHESIS defined): 241 assertions, 0 failures
  ```

## la32 — fetch/processing overlap for the §5.2 tick budget (bundle rev 2026-08-29)

Revision 2 of the LA32 bundle verifies clean against its own `HANDOFF.md`
(26 of 26), and diffs byte-identical to revision 1 of the LA32 bundle in every
file except `port-contract.md` — the
vectors, the harness and all four behavioural documents are unchanged, so the
acceptance runs carry over unaltered.

The field measurement is a fetch-serialization cliff: the old design issued each
request at the step that consumed it and stalled there, so a tick cost roughly
`Σ(latency + 1)` over its 32 requests *plus* all of its processing, and the
deployed store sits at the knee. §7.3.3 relaxes only the issue *timing* — the
request set and order are still §7.3's — which is what makes an overlap legal.

**What changed structurally.**

- **A fetch issue engine, decoupled from processing.** It walks the slots in
  ascending order from tick acceptance and issues each playback slot's words
  ahead of the step that consumes them, into a 16-word buffer the processing
  pipeline pops from. The request set and order are untouched: same words,
  ascending slot, first tap then second, the same skip rules, one outstanding
  request. §7.3.3's licence rests on the addresses being a pure function of
  tick-start state, and the engine reads exactly that — the pipeline cannot pass
  a playback slot's pop states until the engine has pushed that slot's words, so
  `issue(s)` always precedes the `PC4` that advances `pha[s]`. Every
  `fetch_sha256`, `fetches` and `fetch_head` in the corpus is bit-identical.
- **Generation split from accumulation, in three passes.** Pass 0 generates every
  live generated-wave slot, pass 1 every live playback slot, pass 2 runs the 16
  pair/mix stages. A slot's generation depends only on that slot's tick-start
  state, so the order between passes is free; the ascending-slot per-add
  saturation of `engine.md` §4.3.3 lives entirely in pass 2 and is untouched.
  This is what lets the generated-wave slots' processing overlap the playback
  slots' fetch latency instead of queueing behind it. `fol_first` became a
  per-slot array, since the pair stage now runs after all generation.
- **The delivery head now compares instead of assuming slot order.** The
  incremental raise rule previously relied on raises arriving in ascending slot
  order, which the pass schedule breaks. It now installs a raise when it is
  genuinely smaller in `(stamp, slot, class)` than the current head — one
  comparison, and correct for *any* raise order, so the property no longer
  depends on the schedule. The head carries its stamp for that comparison.

**Verification.** `tools/acceptance.sh` is the whole bar in one command: the
corpus at both latencies, the two adversarial delivery benches, and the timing
gate. Behavioural equivalence is exactly as before the rework —
`TOTAL 402 pass, 0 fail, 0 skip, 0 error` at `WM_LATENCY=0` and `=7`, identical
lines, and the irq-race and cancel-of-head benches unchanged at 0 failures.

**The §13 timing gate** is `tools/tb_timing.cpp`: the §5.2 two-class server
(`L_h = 4`, up to `M = 8` at `L_m = 32` per tick), the slow answers placed
adversarially (first requests, last, interleaved, clustered mid-tick), a counter
from `tick` acceptance to `s_valid`, and a failure over 608 cycles. The workload
is §5.2's worst case — 32 live slots, 16 in playback with both taps, so 32
requests per tick, with the completion machinery raising throughout — over three
fixed slot arrangements plus 24 deterministic pseudo-random 16-of-32 placements,
since the contract does not pin which slots are which and the run-ahead depends
on where they sit.

```
timing gate (port-contract §5.2/§13): 25920 ticks measured, worst 548 of 608 cycles, 0 over budget
  server: L_h=4, up to M=8 at L_m=32 per tick, adversarially placed; 839680 requests served, 207360 slow
```

The binding case is `slow-last`: the final requests' latency lands in the tail
with nothing left to overlap it. Before the rework the same gate measured 578;
the pass split bought the rest.

**What the gate does not cover, stated plainly.** The gate is defined on §5.2's
two-class store. Against a *uniform*-latency store — the field report's own
measurement, and a store with no cache hits at all, which is outside the §5.2
model — the rework moves every point but does not remove the ceiling:

| uniform latency | before | after | |
|---:|---:|---:|---|
| 4 | 426 | 370 | within the 608 budget |
| 10 | 546 | 439 | within the 608 budget |
| 16 | 738 | 631 | over budget, inside the 768 frame |
| 20 | 866 | 759 | over budget, inside the 768 frame |
| 30 | 1186 | 1079 | exceeds the frame |

At the deployed knee (15–16) service drops from 738 to 631 cycles and the frame
is no longer at risk until uniform latency ~20, where it used to break at ~16.
The residual is arithmetic rather than structural: §7.2 still permits **one
outstanding request**, so a tick's fetch time cannot fall below
`Σ(latency + 1)` — 544 cycles at uniform 16 — and the 48-cycle pair phase and
the last slot's tail cannot overlap it. Closing that gap needs either the
server-side caching §5.2 already assumes (which is what makes the two-class
model the right target) or a relaxation of the one-outstanding rule, which this
revision does not grant.

## la32 — cancel-of-head: verified present, not reproduced as a defect

A third field report identified the cancellation sites — the two ramp-port
commits, the pitch-lane park, and the re-key activation — as removing events
from the pending set *without* invalidating or re-deriving the delivery head,
so that a later read could deliver a cancelled completion. **I could not
reproduce that defect, and the mechanism that prevents it is already in the
committed RTL.** The evidence, since a "cannot reproduce" is only worth
anything with a check behind it:

- `RP_APPLY` sets `dirty <= 1'b1` **unconditionally, for every access**, read or
  write, and that assignment textually precedes every pending-bit clear in the
  block — the retire, both ramp-port commits, the park and the re-key. It is not
  a retire-only path. `RP_SWEEP` then holds the acknowledge until
  `hd_ok = !dirty && !sw_busy` is true again, so the head is re-derived across a
  cancellation exactly as it is across a retire. Marking dirty for every access
  rather than only for accesses that actually clear something is the "simpler
  and safe" shape the report recommends: the sweep is cheap and runs only
  inside an access.
- The stale-head-blocks-raises consequence the report derives from the defect
  cannot occur either: while such a sweep is in flight the raise sites take the
  `if (sw_busy) dirty <= 1'b1;` branch, which forces another pass rather than
  dropping the raise, and the access cannot acknowledge until that settles.

**The cancel-of-head property, now stated alongside the settled-head one:**
whenever `irq` is high, a read delivers a correct and *current* event; an event
removed by any cancellation is never delivered, and when a cancellation empties
the pending set `irq` falls and a read returns `0x00`.

`tools/tb_irqrace.cpp` was extended to lock it, exactly as the report asks. For
each class it raises an event, confirms through the module's own peek byte that
the event has become the head, cancels it through each cancelling write in turn
— port-0 commit, port-1 commit, park, re-key — and reads. Each scenario runs
twice: once with a *rival* event pending on another slot, where the delivered
byte must be the rival and never the cancelled event; and once where the cancel
empties the set, where `irq` must fall and the read must return `0x00`. Ten
scenarios cover amplitude, cutoff and slot-end against every applicable cancel,
on both generated-wave and playback slots.

```
irq-race directed check: 328 timed reads at offsets 0..40, 408 assertions, 0 failures
  delivered: 173 amplitude, 123 cutoff, 42 slot-end; 165 of them with another event still pending (tie-break exercised)
  cancel-of-head: 20 reads after a cancellation (port-0 commit, port-1 commit, park, re-key; all three classes)
```

The extension is validated against the defect it is meant to catch, not only
against the passing design. Reverting just the one line — moving `dirty` out of
`RP_APPLY` and into the retire branch, which is precisely the omission the
report describes — makes the same bench report **40 failures**, every cancel
kind and every class, of the two forms `delivered the CANCELLED event 0x..` and
`irq low but byte 0x..`. So the check bites on that defect, and the committed
RTL does not have it. Re-running the bench on the previous commit (`8270ed8`,
before the delivery-race fix) gives 123 failures, all in the irq-race portion
and **none** in the cancel-of-head portion — the cancellation path has been
covered in both committed revisions; what `8270ed8` lacked was the raise-window
guarantee, which is what the second report correctly caught.

If the integration is still seeing stray and stuck notes, the cause is
elsewhere, and the two most useful things to send are the register-write
transcript around a failure and the byte the host actually read, so the
delivered event can be checked against the pending set at that moment.

## la32 — decisions (continued)

- **Status byte bits 1..4** (corrected after the poly/steal sessions): bit1
  mirrors the live flag; bit2 is the playback-mode bit latched at activation
  (persists over park). Bits 3 and 4 are the wave generator's own sticky
  mode latches, each written only while the slot runs a tick in the relevant
  mode and therefore FROZEN across a mode-change re-key:
  - bit4 (sawtooth enabled) := MODE[6] on every generated-wave tick; a
    playback note leaves it holding the previous synth note's value.
  - bit3 (second tap enabled) := !ring-follow on every playback tick; AND a
    generated-wave tick on an odd slot with NOOUT set (a synth ring follow)
    also CLEARS it — the ring-follow interpolation suppression acts on the
    slot's tap latch in both modes. An ordinary synth tick leaves it alone,
    so a synth note keyed over a parked mid-wave playback note reads bit3=1.
  Pinned two bytes at a time by session.steal.* (keep across re-key) and
  session.poly.* (synth-ring-follow clear); invisible to every directed case
  because those never re-key a used slot with the other mode.

## la32 — slot state in LUT-RAM (area)

A contribution from an integration of this RTL into z486MEGA65 (a 486 PC core for
the MEGA65, Artix-7 XC7A200T), where the LA32 sat beside a CPU core at 66 MHz and the
chip's area decided whether the whole design still met timing. Written in a Claude
Code session, like the rest of this ledger.

**What took the area.** Every per-slot array was a 32-entry flip-flop array: about
14.5K bits of committed registers, holding bytes, phases, segment geometry, ramp
current/target/increment, raise stamps, samples, rao/rds and fol_first. Each is
written by the tick at [cur], by the register port at [wslot] and by the reset at all
32 slots in one clock, so synthesis could only build flip-flops with a write-select
LUT per bit and 32-way read multiplexers (2,008 F7 muxes).

**The change.** Each of those arrays is a 32-entry RAM with one write port and
asynchronous reads, which maps to distributed RAM:

- a write `A[i] <= v` is registered as the write in flight (`A_pw`, `A_pa`, `A_pd`)
  and lands in the RAM on the next edge; every read is the RAM merged with that
  write in flight (a one-entry bypass), so each read returns exactly what the
  flip-flop array held, in the same cycle. Nothing else in the module changed: the
  states, the cycle counts and the fetch order are the same.
- the tick and the register port share the write port. §4 keeps host writes between
  ticks; a mid-tick status read (§4.3) writes only the packed pending bits and the
  rif flags, which stay in flip-flops. So the two never write one array in the same
  clock. Simulation checks it per array (an `$error` if the tick and the register
  port wrote one array in one clock); tb_irqrace's mid-tick ramp writes touch arrays
  the tick only reads and never trip it.
- the reset's all-slot clear became a 32-clock sweep that starts with the reset
  (and at power-up). `busy` is high and the register port waits until it ends; a
  reset of 32 clocks or more leaves no difference at all, a shorter one delays the
  first acknowledge and tick by the rest of the sweep (§4 and §5 allow both).
- unchanged: the narrow state (live, pcm, seg, rq, rdn/rcd/rif), `live` (live_o
  reads all of it), and m1/m2/sg1/sg2/bf (only the state read-back reads them, and
  synthesis already removes them). The read-back reads a combinational view of each
  RAM (`A__sh`), simulation only.
- each RAM keeps its array's name, so hierarchical references from outside still
  compile (Rollin' Llama's cm32ltop debug print reads `rc0`/`rt0`/`ri0`, funcsim reads
  `resp`/`segp`); they read the RAM, without the write in flight.

**Measured** (Vivado 2022.2, out of context, la32_chip alone, XC7A50T -2, the
Artix-7 with the XC7S50's 32,600 LUTs; Spartan-7 device files were not installed,
the CLB is the same): 14,551 -> 7,244 LUTs (750 of them LUT-RAM), 13,815 -> 2,372
flip-flops, 2,008 -> 547 F7 muxes, 1 RAMB18 and 8 DSPs both; setup slack at 24.576
MHz +27.0 -> +26.9 ns. In z486MEGA65 the whole design went from failing (main_clk
-2.17 ns in routing, 98.2 % of the slices) to closing at 66 MHz (+0.30 ns, 95.5 %),
and the MT-32 runs Roland's v1.07 firmware on it on the board.

**Verified** (Verilator 5.052). `tools/test.sh` with the MT-32 and CM-32L PCM ROM
images: breverb 883/883, la32 402/402 (the 26 session cases included), with the
live_o bound checker, the mid-tick read gate, tb_irqrace and the timing gate (worst
548 of 608 cycles, as before). Rollin' Llama at 8ee9737, `tools/test.sh quick roms`
with `MT32_RTL` set to this tree: 20 passed, 10 skipped (no arm-none-eabi-gcc or
node, no SC-55 ROMs); mt32top and cm32ltop render piece 4 with Roland's v1.07 and
v1.02 firmware to their recorded hashes (ffbb3e2582bec65d, 62d8ac007a8562a3) and
pass the live MIDI gate. Not run: the fpga tier.

# breverb — decisions and open-item choices

The bundle (revision 1 of the reverb bundle, 23 of 23 digests verified)
front-loads what
the LA32's rounds arrived at piecemeal: the frame, the 200-clock budget, the
resource envelope, the parameter cadence and the recreation licence are all
normative from day one. There were consequently no `[O]` items left for me to
settle — `port-contract.md` closes every one — so this section records the
implementation choices the contract leaves free, and the two places where the
design needed thought rather than transcription.

## The recreation: lazy clearing with the tag derived, not stored

`port-contract.md` §6 is the one place the interface asks something hard: a
recreation must be observably instantaneous, mode 3's ring is 16 003 cells, and
the window is 560 clocks. §6.3 licenses generation-tagged lazy clearing or
bulk-resettable memory. I used lazy clearing with the **generation tag computed
from the ring geometry instead of stored beside the data**:

Every ring advances exactly one cell per tick and writes exactly that cell
(`math-elements.md` §3.2.3), and after a recreation every index is 0. So after
`age` ticks the cells written in this generation are exactly
`{1 .. min(age, N−1)}`, plus `{0}` once `age` reaches `N`. A read outside that
set returns zero. That is precisely §6.3.1's semantics — "a read whose tag does
not match the current generation returns zero" — with the tag arrived at by a
comparison rather than held in memory. One 15-bit `age` register serves every
ring, since the tick count since recreation is common to all of them and only
the saturation threshold `N` differs.

Three properties worth stating, because they are why I preferred it to a stored
tag:

- **It cannot alias.** §6.3.2's hazard is a generation counter wrapping onto a
  value some cell still carries, which is why the contract asks for a widened
  tag or a background scrub. A derived tag has no counter to wrap: `age` is
  monotone within a generation and is reset by the recreation itself.
- **It costs no storage and no scrub.** The pool is never physically cleared,
  there is no per-cell tag memory, and no background writes compete for the
  port.
- **It is exact, not conservative.** The set of cells it reports as live is
  exactly the set that has been written since the recreation, so it is
  bit-equivalent to a full clear at every read, which is what `recreate.*` (40
  cases) and the mode-change selftest cases check.

The ring indexes are zeroed on recreation as well. `topology.md` §6.6's errata
records that this is unobservable — the `recreate_keepidx` mutant is caught by
0 of 923 cases — but it is free and it makes the state canonical.

## Storage and schedule

One 16 384 × 16 single-port memory, per `port-contract.md` §5.1.1, with the
seven modes-0-to-2 rings (or mode 3's single ring) at per-mode base offsets
computed as running sums of the lengths. The largest partition is mode 1 at
13 954 cells and mode 3 at 16 003; nothing is ever reallocated.

The address, write-enable and write data are driven **combinationally** from
the current state, so the memory is the ordinary synchronous-read shape: an
address presented in cycle *k*, its data registered and usable in *k+1*. My
first attempt registered the address as well, which quietly made every read
two cycles late and produced an all-zero output — the first bug, and the one
worth recording, because it looked like a datapath fault and was a memory
interface fault.

A tick costs 43 clocks in modes 0–2 (24 memory accesses plus the arithmetic
states) and 14 in mode 3, against the 200-clock budget the harness gates on
every tick. That is close to §5.3.1's ~50-clock production figure, and it is
reached with one memory access and at most two chained wide carry operations
per cycle, per the timing discipline. The three-way mix is split across three
cycles for that reason: `a + (a>>1)` pairs, then the third term and the single
clip, then the wet multiply — the clip and the multiply do not share a cycle.

## Transcription points that were checked rather than assumed

The bundle is emphatic that several of its numbers look like errors, so each of
these was implemented from the clause and then confirmed by the family that
pins it:

- **`oL1` is read before comb 1's step, unconditionally** (Q1). Both the
  `P_L[0] == N_c[1]` case and the one-short case occur across the personas, so
  folding it into the post-step group is right for some modes and wrong for
  others. `timing.jsonl` (66 cases) is where this would have failed.
- **The comb stores inverted** (Q2) and **reads two distinct cells** — `B[p]`
  before its advance for the one-sample lowpass, `B[p']` after it for the
  N-sample feedback (Q4).
- **The allpass re-reads its own freshly stored cell after reduction** (Q5):
  `y = v + halve(⟨u − halve(v)⟩₁₆)`, with the store held in a 16-bit register
  so the wide value is genuinely unavailable. This is the one site where
  `math-elements.md` §2.2.2 has observable content.
- **The dead entrance feedback row is not provided at all** (Q7/Q8), so the
  off-by-one that would hand comb 1 a feedback factor of 0x00 cannot be written.
- **Mode 3's delay constants are counted twice on purpose** (Q15): already
  summed into `N_td = 16003` by `settings.md` §2.1, and added again at the tap
  offsets. `settings.md` §2.5's build-time identity — `16000 + 2 == 16003 − 1`
  and `16000 + 1 == 16003 − 2` — was checked before the tables were written.
- **The mode-3 dry-amp displacement is evaluated identically in both personas**
  (Q13): the sixteen-entry shape and the condition are unconditional, and the
  CM-32L halves are equal so the quirk is a no-op there by its numbers rather
  than by control flow.
- **The kill derives every coefficient first and zeroes the two amplitudes
  last** (Q12), so a tail in flight drains at the `time = 0` decay.
- **Mode 3 has no clip anywhere** (Q6) and halves its inputs where the other
  modes quarter them (Q14).

## Verification

`tools/acceptance-breverb.sh` is the whole bar in one command.

```
   883-case corpus  883 pass, 0 fail, 0 skip, 0 error
       worst tick -> wet_valid latency: 43 clocks (budget 200)
   selftest         20 pass, 0 fail, 0 skip, 0 error
   selftest-echo    20 pass, 0 fail, 0 skip, 0 error
```

Both selftests are run against the design as well as against the stubs, per
`port-contract.md` §10.2. `make selftest-echo` as a Makefile target is
hard-wired to the echo stub, so the design's run of `selftest-echo.jsonl` is
invoked directly with `--stim-only`; that option skips every wet comparison and
checks the stimulus digest and the plumbing, which is meaningful against any
conformant design and not only against a pass-through.

Verilator's structural lint is clean of latches, combinational loops and
multi-driven signals; one benign unused-parameter note remains.

**What a green run does not prove** is `vectors/README.md` §8's four negative
results, and I implemented each per the clause rather than to the test: a tap
at offset `N` (unreachable — the single modular reduction handles it), the
entrance's `w` wrap (unreachable in-device, but the intermediate is a 16-bit
register and wraps), mode 3's saturation-freedom in the MT-32 persona
(unobservable there — there is no clip in the mode-3 path at all), and a
recreation's index reset (implied by the cell zeroing — done anyway).

