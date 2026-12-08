<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# port-contract.md — module port contract (L3)

**Sources.** This document is the project's contract for the module
`la32_chip`. The behaviour it cites comes from the companion documents.
`math-wg.md`, `math-ramp.md` and `engine.md` were written from the source code
of Munt (`mt32emu`, commit `4e5cc40c`). `regport.md` rests on the control ROM
analysis and the register capture. "The deployment", "field experience" and
"field measurement" below mean the owner's FPGA integration of this module on
a Xilinx Spartan-7 XC7S50 board. They do not mean a Roland instrument. Nobody
checked any statement here against physical hardware. `BUNDLE-README.md` gives
the full statement.

This document is the **pin-level contract** of the LA32 synthesis chip as a
synthesisable module, `la32_chip`. It is normative — not a sketch, not a
recommendation, and not one of several readings: every statement below is a
requirement on a conforming implementation, and every choice it makes on a
question the behavioural documents leave free is made here and made once. It
governs any implementation that must drop into the integration described here:
a host processor on one side, a wave store on the other, a level interrupt back
to the host, and three stereo sample streams out.

Where a decision was open, this document now states which way it went and why —
notably the fetch discipline (§7.3), the presentation latency (§5.1), the
cross-slot completion order (§6.1) and the behaviour of an idle slot's ramps
(§6.3). Each of those says, in place, what it pins and what the behavioural
documents leave free, so that an implementer can tell a requirement from a
consequence.

Everything below is a statement about **what must happen at the pins**. It says
nothing about how the inside is built: the intra-tick schedule, the pipeline
depth, the storage organisation and the cycles-per-sample-tick are all free.

Companion documents: `math-wg.md` and `math-ramp.md` (what one slot does),
`engine.md` (how slots combine into streams), `regport.md` (what the register
interface means), `quirks.md` and `quirks.md` (where the part departs
from the obvious reading), and `vectors/` — **the authority wherever this prose
could be read two ways**.

---

## 1. Module declaration

```systemverilog
module la32_chip (
    // ---- clock and reset -------------------------------------------------
    input  wire         clk,
    input  wire         rst_n,

    // ---- machine generation ----------------------------------------------
    input  wire         gen2,

    // ---- host register port ------------------------------------------------
    input  wire         r_req,
    input  wire         r_we,
    input  wire  [8:0]  r_addr,
    input  wire  [7:0]  r_wdata,
    output logic [7:0]  r_rdata,
    output logic        r_ack,

    // ---- completion interrupt ------------------------------------------------
    output logic        irq,

    // ---- sample-tick pacing ----------------------------------------------------
    input  wire         tick,
    output logic        busy,

    // ---- wave-memory fetch ------------------------------------------------------
    output logic        wm_req,
    output logic [18:0] wm_addr,
    input  wire  [15:0] wm_data,
    input  wire         wm_ack,

    // ---- stream outputs -------------------------------------------------------
    output logic               s_valid,
    output logic signed [15:0] dry_l,
    output logic signed [15:0] dry_r,
    output logic signed [15:0] send_l,
    output logic signed [15:0] send_r,
    output logic signed [15:0] rvin_l,
    output logic signed [15:0] rvin_r,
    input  wire  signed [15:0] rvout_l,
    input  wire  signed [15:0] rvout_r,
    output logic signed [15:0] ret_l,
    output logic signed [15:0] ret_r,

    // ---- state read-back (verification only) ------------------------------------
    input  wire  [3:0]  dbg_sel,
    input  wire  [7:0]  dbg_idx,
    output logic [7:0]  dbg_rdata,

    // ---- deployment liveness (rev 2026-08-29b, §10.3) ----------------------------
    output logic [31:0] live_o
);
```

**29 ports, no parameters** (rev 2026-08-29b added `live_o`, §10.3). The port
list, names, widths and directions above are normative: the module is
instantiated by name-based connection against exactly this list.

### 1.1 What is inside the module and what is not

Inside: the 512-byte register file and its write protocol; all 32 slots with
their wave generators and their 64 ramp units; the 16 pair combiners; the pan
multiply, the two stereo accumulators and their saturation; the completion
flags, the delivery order and the status port; and the output conditioning of
both machine generations.

Outside: **the wave store** — fetched over `wm_*`, so the stored waveforms are
a property of the integration rather than of the module; and **the reverb
section** — driven from `rvin_*` and read back on `rvout_*`, because
`engine.md` §7.4 specifies it only as an interface.

Also outside: the host-address mapping. `regport.md` §1.2 records that the two
machine generations wire the chip's nine address lines to the host bus
differently. That is a property of the board, not of this module: `r_addr`
carries the register number `r` of `regport.md` §1.1.2 on both generations,
and `gen2` does not change it.

---

## 2. Clocking and reset

**One clock domain.** Every input is sampled on the rising edge of `clk` and
every output changes only in response to a rising edge of `clk`. There are no
other clocks, no clock enables, no gated clocks, no asynchronous paths and no
latches in any interface path. The wave-memory server lives in the same domain.

`rst_n` is **active low and synchronous**: it is sampled at the rising edge and
must be held low across at least one rising edge. The harness holds it low for
four.

**Power-up.** Before the first `rst_n` release, and with no other stimulus,
`regport.md` §8.3 is the state the module must present:

| state | value |
| --- | --- |
| every slot | idle |
| every pitch register | `0xFFFF` |
| every ramp accumulator, target and increment | 0 |
| every ramp completion countdown and latch | 0 |
| every completion flag | clear |
| `irq` | low |
| every configuration register | 0 |
| every global register | 0 |
| all four accumulators and all three stream pairs | 0 |
| `wm_req` | low |

That state is the 2030-byte image of `vectors/README.md` §5.1, and
`vectors/reset.jsonl` records its digest. Note that the pitch registers are
the **only** non-zero bytes in it.

**Reset.** A pulse on `rst_n` returns the module to exactly that state. There
is nothing a reset preserves: unlike the host processor, this part has no
memory the host expects to survive one.

After `rst_n` rises, `busy` must fall within **65536** `clk` cycles.

---

## 3. The machine generation

`gen2` selects which of the two machine generations the module behaves as:
`0` = generation 1, `1` = generation 2. It reaches exactly one thing — the
output conditioning and its placement relative to the reverb section
(`engine.md` §6). It changes nothing about the register interface, the slot
datapath, the pair combiner, the pan multiply or the accumulators.

`gen2` is sampled combinationally: an implementation may treat it as a build
constant or as a live input, and the corpus never changes it inside a case.

---

## 4. The host register port

The 512-byte window of `regport.md` §1.1, as a request/acknowledge port.

* The host asserts `r_req` with `r_we`, `r_addr` and, for a write, `r_wdata`,
  and holds them stable until it sees `r_ack`.
* `r_ack` is asserted for **exactly one cycle**. For a read, `r_rdata` is valid
  in that same cycle.
* Every side effect of the access is applied **once**, on the acknowledging
  cycle.
* `r_ack` may be asserted combinationally in the same cycle as `r_req` — a
  zero-latency port is legal and is what the harness expects by default — or
  after any number of cycles. `regport.md` §1.1.1 states that the part has no
  wait state at all.
* A **write** arrives **between sample-ticks**, never inside one. The module
  is entitled to assume that, and the harness never issues one mid-tick.
  (rev 2026-08-30: this clause originally covered every access; reads are
  now governed by §4.3.)

### 4.1 Writes

`regport.md` §3 is the write protocol and it is normative here:

* banks 0, 2, 3 and 4 are two-lane registers: the low lane is **latched** and
  the composite commits on the **high lane's** write (§3.3, quirk **Q49**);
* bank 1's two lanes are **independent** registers and commit individually;
* banks 5 and 7 are logged and have no effect (§7.1, §7.2);
* bank 6 is not decoded;
* repeated identical writes are accepted and are not treated as a new event,
  except that a ramp command always clears that ramp's completion state
  (`math-ramp.md` §3.3) — which is what makes two identical ramp commands
  distinguishable from one.

A write **wins over the module's own per-tick update of the same slot** when
the two coincide, with the one exception of `regport.md` §6.6. Because a write
only ever arrives between sample-ticks at this port, an implementation gets
that for free.

### 4.2 Reads

`r_addr = 0` on a read is the **completion-status port** of `regport.md` §6:
it returns one pending event and retires it. Its write side is a different
register entirely (slot 0's ramp-port-0 increment lane); direction alone
separates the two.

Every other address returns `0x00` on a read. `regport.md` §1.3.2 records that
nothing observes what a real part returns there, and the corpus fixes `0x00` so
that the state a case leaves behind is unambiguous.

**A read of `r_addr = 0` with nothing pending returns `0x00`,** which decodes
to the same slot index as a real event (quirk **Q53**). That is safe only
because `irq` is never asserted with nothing pending (§6), so a host never
makes that read.

### 4.3 Mid-tick status reads (rev 2026-08-30, normative)

**A read of `r_addr = 0` may arrive at any time — inside a sample-tick
included.** Only writes carry the between-ticks guarantee of §4.

Why this is sound where a mid-tick write is not: the §4 write rule exists
because a write must win over the module's own per-tick state update of the
same slot (§4.1), and confining writes to the gaps grants that for free. A
status read touches no slot state the tick writes — its whole effect is the
retire of the delivered event — and the module already carries the machinery
that makes it exact at any instant: the acknowledge is withheld until the
delivery choice is settled, so the byte returned is the true current head
however the read lands relative to a raise, a retire, or a cancellation.
The §12 delivery benches exercise precisely these timings.

Why the deployment needs it: the completion loop's end-to-end latency —
raise, delivery to the host, service, and the follow-up write — is a system
property the host firmware's own timing depends on (`math-ramp.md`'s
completion-delay model; the deployment's sustain service locks only when the
loop closes within eight sample-ticks). On the original's synchronous bus the
delivery leg was instantaneous; a deployment that quantizes STATUS READS to
inter-tick gaps adds up to a full tick to the leg and pushes the loop past
its lock. Reads therefore must not be gap-quantized. Writes remain so — the
write leg's gap delay is bounded by the §5.2 budget's 160-clock access room
and does not break the lock on its own.

Reads of every other address remain trivially safe mid-tick (they return
`0x00` and touch nothing); the between-ticks discipline is a WRITE rule.

---

## 5. Sample-tick pacing

The surrounding system advances the module one **sample-tick** at a time. One
sample-tick is one output frame; the native frame rate is 32 000 Hz
(`engine.md` §1.1).

* `busy` is the module's only backpressure. It is a level, valid every cycle,
  reflects registered state, and **must not depend combinationally on `tick`**.
* A sample-tick is started by asserting `tick` for exactly one cycle at a
  rising edge where `busy` is low. `tick` held across two accepting edges is
  two sample-ticks.
* `s_valid` is asserted for **exactly one cycle** at the end of a sample-tick,
  and the ten stream outputs are valid in that cycle. It never asserts for
  anything other than a started tick and never twice for one tick.
* A sample-tick may take any number of `clk` cycles — long enough to serve up
  to 64 wave-memory reads at whatever latency the store imposes. The harness's
  watchdog is 65536.

### 5.2 Tick service budget (rev 2026-08-29, normative)

The deployment grants the module a **fixed frame of 768 `clk` cycles per
sample-tick**, of which 160 are reserved as the host's register-access room.
Field measurement on the FPGA integration (full-length runs, service time vs
store latency) showed the
module's tick service time crossing that frame on a **cliff**: at a uniform
per-word store latency of 10 cycles the frame is never missed; at 16 it is
missed ~75 times per song; at 20, ~1,700 times; at 30, ~31,000. The deployed
store operates at the knee of that cliff, so the FPGA integration's output
quality is not robust to workload variation. This clause moves the operating
point off the cliff:

* **Service model.** The wave-memory server answers each request within
  `L_h = 4` cycles, except that up to `M = 8` requests per sample-tick may
  take up to `L_m = 32` cycles. (This is the behaviour of a real store behind
  a caching server: hits are fast, misses are bounded in number by locality.)
* **Budget.** Under that service model, the module completes any sample-tick —
  `tick` acceptance to `s_valid` — within **608 cycles**, for the worst-case
  workload (32 live slots, half in playback mode with both taps, the §6
  completion machinery active).
* The §5 freedom ("any number of cycles") remains for stores outside the
  service model: correctness never depends on the budget, only the
  deployment's audio continuity does.

The budget is achievable within §7.3's sequence rules because of §7.3.3's
issue-timing freedom: fetch latency is overlapped with other slots'
processing rather than serialized against it.

### 5.1 What the contract pins that `engine.md` leaves free

`engine.md` §8.2 leaves the presentation latency free: whether the streams a
tick produces are handed downstream in that tick or a fixed number of ticks
later is unobserved. **This port pins it to zero**: the values presented in a
tick's `s_valid` cycle are that tick's own. An integration that wants a
pipelined presentation adds the delay outside the module, where it is a
property of the board and not of the part.

Everything else `engine.md` §8.2 frees stays free: the intra-tick schedule, the
pipeline depth, where the §6 permutation is implemented, and how the pair
combiner's multiplier is shared.

---

## 6. The completion interrupt

`irq` is a **level** output. It is asserted while any completion event is
pending and low when none is (`regport.md` §6.4.1). It is low out of reset.

* It must **never** be asserted with nothing pending. Quirk **Q53** is why: the
  status byte `0x00` decodes to slot 31 in the terminal slot-end class, so a
  read the host makes with nothing pending destroys a live note.
* Each read of `r_addr = 0` retires exactly one event. The line drops when the
  last one is retired, in the same cycle the read is acknowledged, so an
  edge-triggered host input re-fires for the next event.
* The pending state is **one bit per slot per class** — 96 bits. It is not a
  queue: a second completion of the same class on the same slot, raised before
  the first is retired, is indistinguishable from one, and does **not** re-date
  it for the delivery order of §6.1.

### 6.1 Delivery order

Two completions **of the same slot** are delivered in the order they were
raised (`regport.md` §6.4.5). Ordering **across** slots is unobserved and
`engine.md` leaves it free; **this port pins it**, because the corpus has to
record something: when several events were raised in the same sample-tick, they
are delivered in **ascending slot index**, and within one slot in the class
order amplitude, cutoff, slot-end. `vectors/status.jsonl` is the statement of
record. Quirk **Q54** is the standing of the underlying question.

### 6.2 Cancellation

* Programming a ramp cancels that ramp's pending completion, on the colliding
  edge too (`regport.md` §6.4.3, §6.6).
* Activating or parking a slot cancels **all three** of that slot's pending
  events (`regport.md` §6.4.4).
* A completion raise colliding with an acknowledgement on the same edge: the
  **raise** wins (`regport.md` §6.6).

### 6.3 An idle slot raises nothing

An idle slot is serviced and contributes nothing (`engine.md` §1.2, §4.5.1).
This port additionally pins that **its two ramp units do not advance**: the
accumulator of an idle slot holds, no arrival is detected, and no completion is
raised. Nothing in the behavioural documents observes the difference — a slot's
accumulators are cleared on activation either way — but the state read-back
does, so the corpus has to fix it.

A **playback** slot never raises a cutoff-class completion, whatever is written
to the ramp port that carries the cutoff for a generated-wave slot
(`regport.md` §6.3). That port's command is accepted, its accumulator runs, and
its arrival is silent.

---

## 7. Wave-memory fetch

The module holds no wave storage. Every stored word a playback slot needs is
fetched over this port.

### 7.1 Addressing

`wm_addr` is a **19-bit word address** into the wave store: the store is
addressed in 16-bit words, not bytes, and the widest store either machine
generation carries is 524 288 words. The address a slot presents is

```
    wm_addr = (AUX[s] << 11) + index
```

with `AUX[s]` the slot's start page (`regport.md` §5.4) and `index` the wave
word `math-wg.md` §10.3 selects. The first tap is **not bounds-checked** and
the sum is not masked, so an address may leave the slot's own wave; the store
must answer anything in range and may answer zero above it.

### 7.2 Handshake

```
    module:  wm_req ────┐                    ┌────
                        └────────────────────┘
             wm_addr        ══<  stable address  >══
    server:  wm_ack ────────────────┐   ┌────
                                    └───┘  (may be the very first cycle)
             wm_data          ══════< word >══
```

* The module asserts `wm_req` and drives `wm_addr` in the same cycle.
  `wm_addr` is **stable for the whole duration of the request**.
* The server returns the word by asserting `wm_ack` with `wm_data` valid **in
  the same cycle**. The module samples `wm_data` at the rising edge where
  `wm_ack` is high.
* `wm_ack` may be asserted combinationally in the same cycle as `wm_req`, or
  after any number of cycles. **The module must tolerate unbounded acknowledge
  latency**, holding the request and stalling the sample-tick for as long as
  the server takes.
* The latency is not required to be **constant**, and an implementation may not
  assume it is. It may differ between two requests of the same sample-tick, and
  it may differ between two sample-ticks that ask for the same address. The
  FPGA integration serves this port out of external memory behind a clock
  crossing and an arbiter, where the latency is a distribution and not a
  number; a design that pipelines on an assumed fixed latency is not compliant
  even if it happens to pass at one setting.
* The server must not assert `wm_ack` while `wm_req` is low. The module ignores
  it if it does.
* One `wm_ack` retires exactly one word. There is no burst mode and no
  pipelining: at most one request is outstanding.
* `wm_req` and `wm_addr` **must not depend combinationally on `wm_ack` or
  `wm_data`** — they are functions of registered state only. A zero-latency
  server drives `wm_ack` combinationally from `wm_req`, so any such dependency
  closes a combinational loop.

### 7.3 The fetch discipline: demand fetch, and it is normative

**The module fetches on demand.** Every request it issues is for a word the
sample-tick then in progress consumes. It issues no request for a word a
later tick will need, it issues no request for a word it will discard, and it
issues no request for a word it already holds. (rev 2026-08-29: the original
clause also required issuing each request *at the point in the tick where the
word is consumed* and stalling there; that timing requirement is relaxed by
§7.3.3 — the request **set and order** stay exactly as below.)

`engine.md` §7.3 states the fetch count as a resource fact, and the integration
depends on it: worst case 64 reads per sample-tick, 2.048 M reads/s at the
native rate. This port fixes the whole **sequence**, and the corpus records it
in `fetches`, `fetch_head` and `fetch_sha256`:

* a live playback slot reads **the first tap, then the second** — two words —
  unless the second tap is out of the wave's bounds on a **non-looping** slot,
  in which case the second is not read at all and the second component reads as
  silence (`math-wg.md` §10.3);
* a playback slot in the **follow position of a ring pair** does not
  interpolate, so it reads **one** word (`engine.md` §3.5, quirk **Q39**);
* a generated-wave slot and an idle slot read nothing;
* slots are served in **ascending slot index** within a sample-tick.

**No prefetching, no caching and no re-fetching inside the module**: an
implementation that reads a word it already holds, or that reads next tick's
word this tick, produces a different address sequence and fails every case that
records one.

#### 7.3.1 Why demand, and what it costs

The alternative — the module presenting *next* tick's addresses while consuming
this tick's words out of a buffer — is a real design and it is what a store
behind a slow external memory naturally wants. It is rejected **at this port**,
and for one reason: a tick-ahead address is an address for a tick that has not
happened yet, so whether it is the right address depends on writes the host has
not made and on state the coming tick will change. A slot the host parks at the
next boundary, a one-shot that ends on this tick, a pair that leaves the ring
class — each makes the speculated address wrong in a way that is harmless to
the audio and fatal to a recorded sequence. Under a tick-ahead contract
`fetch_sha256` would either have to be dropped or become a statement about the
host's write schedule rather than about the part, and the only observable that
catches an implementation reading the *wrong wave word for a right-looking
reason* would be gone with it.

Demand fetch makes the address sequence a pure function of the state each tick
starts from. That is what a vector can record, and it is why item 9 of §11 is
checkable at all.

The cost is that the module must **stall**, and §5's sample-tick has no
duration limit precisely so that it can: a tick may take as long as 64 serial
round trips to the store.

#### 7.3.2 What the server may do — prefetch belongs here

Everything the module gives up, the server keeps. Behind `wm_*` an integration
is free, and this contract deliberately admits both kinds:

* it **may prefetch** — speculate ahead of the requests it has been given,
  including across sample-ticks, on any policy it likes;
* it **may cache** — answer from a buffer it filled earlier, and never touch
  the underlying memory at all;
* it **may reorder, batch, burst or pipeline** its own accesses to whatever
  holds the store, and may serve one request while fetching for another;
* it **may take a different number of cycles for every request** (§7.2).

The three obligations are the whole of what it owes:

1. it answers each request with the word at **the address presented with that
   request**, whatever it did to obtain it;
2. it never asserts `wm_ack` while `wm_req` is low;
3. it answers eventually.

A compliant module therefore works unchanged behind a demand-fetch store, a
prefetching store, or a store that is one clock of block RAM — the difference
between them is latency and nothing else, which is exactly what running the
corpus at two latencies checks (§12).

**Where the boundary sits is the integration's decision, not the module's.** An
integration whose memory cannot answer a serial request stream fast enough puts
a prefetcher on the far side of `wm_*` and lets it run ahead; the module's
address sequence stays the one the corpus recorded, and the buffering ends up
where the integration wanted it in the first place.

#### 7.3.3 Issue-timing freedom within the tick (rev 2026-08-29)

Field experience with the FPGA integration showed §7.3.2's server-side
prefetch is necessary but not
sufficient: however good the server, the residual slow answers land inside the
module's per-slot processing and serialize against it, because the original
§7.3 required each request to be issued at its consuming step. That
serialization is what §5.2's budget cannot survive — and relaxing it costs
the recorded sequence **nothing**:

§7.3.1's own argument establishes that every address a sample-tick consumes is
a **pure function of the state the tick starts from** — and §4 guarantees no
host access lands inside a tick — so the complete request list of a tick, in
its §7.3 order, is derivable at tick acceptance. Therefore:

* the module **may issue any of the current tick's requests at any time after
  tick acceptance**, ahead of the step that consumes the word, overlapping
  fetch latency with other slots' processing;
* the request **set and order are unchanged** — the same words, ascending
  slot, first tap then second, with the §7.3 skip rules — so `fetches`,
  `fetch_head` and `fetch_sha256` verify exactly as before;
* the one-outstanding `wm_*` handshake of §7.2 is unchanged;
* speculation **across** sample-ticks remains forbidden for §7.3.1's reasons.

An implementation that keeps the original issue-at-consumption timing remains
compliant with everything except §5.2's budget under the stated service model.

---

## 8. Stream outputs and the reverb interface

Ten of the module's outputs and two of its inputs are the stereo sample path.
All are `s16` and all are valid in the `s_valid` cycle.

| signal | direction | meaning |
| --- | --- | --- |
| `dry_l` / `dry_r` | out | the DRY pair, conditioned per `engine.md` §6.5 |
| `send_l` / `send_r` | out | the SEND pair, conditioned per §6.5 |
| `rvin_l` / `rvin_r` | out | what the reverb section is to consume this tick |
| `rvout_l` / `rvout_r` | in | what the reverb section produced this tick |
| `ret_l` / `ret_r` | out | the RETURN pair, conditioned per §6.5 |

With `A0` and `A1` the two accumulator pairs after the last contribution of the
tick, and `G(·)` the conditioning `gen2` selects:

```
    dry   = G(A0)
    send  = G(A1)

    generation 1:   rvin = A1        ret = G1(rvout)
    generation 2:   rvin = G2(A1)    ret =    rvout
```

That table is `engine.md` §6.5 made structural, and it is the whole of what the
generation input reaches. Quirk **Q48** is why it matters: on generation 2 the
reverb section hears the folded signal and the fold goes into the tail; on
generation 1 it hears the clean signal and the fold is applied afterwards.

`rvout_*` is sampled in the same cycle the tick's streams are formed. An
integration whose reverb section has latency presents a delayed value there;
that is the integration's business and the module does not care.

An integration that stubs the reverb section to `rvout = (0, 0)` is bit-exact
on the DRY and SEND pairs and silent on the RETURN pair.

---

## 9. What the module does not have

* **No master volume, output attenuator or global gain** (`engine.md` §4.4).
  All level scaling is applied by the host inside the amplitude ramp target.
* **No key-on strobe, enable mask or per-slot run bit** (`regport.md` §5.7.1).
  The pitch register is the activation control.
* **No pair-select register.** Pair `k` is slots `2k` and `2k+1`, fixed
  (`engine.md` §2.1, quirk **Q34**).
* **No ring-enable bit.** The structure class of a pair is read out of the two
  slots' output-suppress bits (`regport.md` §4.1.5, quirk **Q36**).
* **No queue behind the status port** (`regport.md` §6.4.2).

---

## 10. State read-back

`dbg_sel` and `dbg_idx` select one byte of the module's state; `dbg_rdata`
returns it **combinationally**, with no latency and **no side effect
whatsoever**. Reading through this port must be indistinguishable from not
reading: it must not retire a completion, advance a ramp or move a position.

| `dbg_sel` | bytes | contents, `s = dbg_idx` divided by the stride |
| --- | --- | --- |
| `0` | 256 | per slot, stride 8: `MODE`, `CONF`, `SHAPE`, `AUX`, pitch low, pitch high, bank-0 low-lane latch, bank-2 low-lane latch |
| `1` | 128 | per slot, stride 4: bank-3 low-lane latch, bank-4 low-lane latch, status byte (§10.1), square-wave segment index |
| `2` | 256 | per slot, stride 8: wave position `PHA` (u32 LE), square-segment position `SEGP` (u32 LE) |
| `3` | 256 | per slot, stride 8: resonance position `RESP` (u32 LE), resonance quadrant `RQ`, blend factor `BF`, output-sign byte (§10.1), zero |
| `4` | 192 | per slot, stride 6: first output log magnitude (u16 LE), second output log magnitude (u16 LE), slot sample `PS` (s16 LE) |
| `5` | 128 | per slot, stride 4: resonance amplitude offset `RAO` (u16 LE), resonance decay slope `RDS`, zero |
| `6` | 256 | per slot, stride 8: ramp port 0 accumulator `RC` (u32 LE), target `RT` (u32 LE) |
| `7` | 128 | per slot, stride 4: ramp port 0 step `RI` (u24 LE), ramp flag byte (§10.1) |
| `8` | 256 | ramp port 1, as `dbg_sel = 6` |
| `9` | 128 | ramp port 1, as `dbg_sel = 7` |
| `10` | 46 | the 24 global-group bytes at `R[320+16g+i]`, then `R[448]`…`R[451]`, then `irq`, then the byte the next status read would return, then `dry_l`, `dry_r`, `send_l`, `send_r`, `rvin_l`, `rvin_r`, `ret_l`, `ret_r` as s16 LE |

Any other selector, and any index at or past a region's length, returns `0x00`.

### 10.1 The three packed bytes

```
    status byte      bit 0  the slot is live
                     bit 1  the wave generator is active
                     bit 2  the slot is in playback mode
                     bit 3  the second playback tap is enabled
                     bit 4  the sawtooth multiply is enabled
                     bit 5  an amplitude completion is pending
                     bit 6  a cutoff completion is pending
                     bit 7  a slot-end event is pending

    output-sign byte bit 0  the first output log word is negative
                     bit 1  the second output log word is negative

    ramp flag byte   bit 0    the direction latch RDN
                     bit 3:1  the completion countdown RCD
                     bit 7    the completion latch RIF
```

Bits 1 and 0 of the status byte differ exactly once: on the sample-tick a
non-looping playback slot runs off the end of its wave, the generator
deactivates itself and the slot stops being live in the same tick
(`math-wg.md` §10.4).

The byte at `dbg_sel = 10`, index 25 is a **peek**, not a read: it is the value
`r_addr = 0` would return, and looking at it must not retire anything.

### 10.2 The canonical image

The 2030 bytes this port yields, read region by region in ascending
`dbg_sel` and ascending `dbg_idx`, are exactly the image
`vectors/README.md` §5.1 hashes. An implementation may drive `dbg_rdata` to
zero when compiled with the `SYNTHESIS` macro defined; it must produce the real
bytes in simulation.

### 10.3 Deployment liveness output (rev 2026-08-29b, normative)

`live_o[s]` mirrors slot `s`'s liveness — the same bit the §10.1 status byte's
bit 1 reports and the §6.3 idle-slot rule gates on: set at activation, cleared
by a park and by a playback slot running off its unlooped end. It is
**observability, not behavior**: nothing inside the module may depend on it,
and it must remain live in synthesis (it is NOT covered by §10.2's zeroing
licence — it exists precisely for the deployment).

Why it is part of the contract: on the original instrument the host shares a
synchronous bus with the part, so the host-side machinery that must track slot
liveness (event retraction on re-key, voice supervision) sees it directly. A
deployment with the host behind an asynchronous boundary can only *infer*
liveness from window traffic, and field experience (2026-08-29) showed that
inference desynchronizes under event-delivery latency, with audible
consequences. This pin restores what the original bus provided for free.

Timing: `live_o` reflects registered state, valid every cycle; a change
becomes visible no later than the acknowledge of the access (or the `s_valid`
of the tick) that caused it. The harness checks it against the corpus's
status-byte bit-1 stream wherever one is recorded; no new vector format is
required.

---

## 11. Compliance checklist

A candidate implementation is contract-compliant when all of the following hold
at its pins:

1. Single `clk` domain; synchronous active-low `rst_n`; the power-up state of
   §2; `busy` low within 65536 cycles of reset release; a reset returns the
   module to that state and preserves nothing.
2. `gen2` reaches the output conditioning and its placement, and nothing else.
3. Register port: one-cycle `r_ack`; side effects applied once; the two-lane
   commit rule of §4.1; bank 1's lanes independent; `r_addr = 0` on a read is
   the status port and every other read returns `0x00`.
4. `tick` accepted exactly at edges where `busy` is low; one sample-tick per
   asserted cycle; no queueing; `busy` not combinationally dependent on `tick`.
5. `s_valid` one cycle per sample-tick, with that tick's own stream values in
   it.
6. `irq` a level, low out of reset, never asserted with nothing pending; one
   event retired per status read; the pending state 96 bits and not a queue;
   the delivery order of §6.1; the cancellation rules of §6.2.
7. An idle slot's ramp units do not advance, and a playback slot raises no
   cutoff-class completion.
8. Wave fetch: 19-bit word address, stable for the whole request, one
   outstanding request, unbounded **and variable** acknowledge latency
   tolerated, no combinational path from `wm_ack`/`wm_data` to
   `wm_req`/`wm_addr`.
9. The demand-fetch discipline of §7.3 exactly: the right count, the right
   addresses, in ascending slot order, every request for a word the tick in
   progress consumes, with no prefetch, no cache and no re-fetch **inside the
   module** — and no assumption about what the server does on the other side
   of the port, which §7.3.2 leaves free.
10. The stream table of §8, including the generation-dependent placement of the
    conditioning relative to `rvin_*` and `rvout_*`.
11. State read-back per §10, combinational and side-effect free.
12. Every vector in `vectors/` reproduced exactly by the harness in `harness/`.

**Item 12 is the one that decides it.** Where this prose and the vectors
disagree, the vectors win, and the disagreement is a defect in this document.

---

## 12. The acceptance bar

An implementation is accepted when, on a machine with nothing but Verilator 5.x
and a C++17 compiler:

```
make -C harness run VECTORS=../vectors DUT=<your_chip.sv> \
     WAVE1=<generation-1 wave store> WAVE2=<generation-2 wave store>
```

reports `TOTAL 402 pass, 0 fail, 0 skip, 0 error` and exits 0; **and** the same
command with `WM_LATENCY=7` reports the identical line.

The second run is what proves §7.2's "unbounded acknowledge latency tolerated".
An implementation whose results move when the wave store is slower has a
fetch-timing dependence that nothing else here would catch. The FPGA
integration serves this port out of external memory behind a clock crossing and
an arbiter, where the latency is neither zero nor constant.

`WM_LATENCY` is not a knob to leave at its default. Run both. The harness's own
`make selftest-fetch` (§13) demonstrates the mechanism against a stub that
fetches, so a difference between your two runs is a statement about your
design.

A run that skips the 26 session cases exits 3 rather than 0. That is not a
pass. The sessions are the part of the corpus that replays register writes
derived from Munt's control layer over whole passages. A green result without
them means only that the part answers pointed questions correctly.

---

## 13. Verification harness

`harness/` contains a self-contained Verilator testbench that drives the port
list above, serves the wave-memory port, issues register accesses, paces the
design one sample-tick at a time, replays the corpus and reports pass or fail
per case. `harness/README.md` documents the fields it consumes and the command
line.

(rev 2026-08-30) §4.3 adds a **mid-tick read gate**: the harness must issue
status reads at adversarial offsets inside running sample-ticks — including
cycles adjacent to a raise, a retire-provoked resweep, and a cancellation —
and verify the delivered byte equals the settled head an idle-time read
would have returned. The existing delivery benches already exercise the
mechanism; this makes mid-tick arrival an explicit corpus-level property.

(rev 2026-08-29) The §5.2 budget adds a **timing gate** the implementer's
harness must grow: a wave-memory server implementing §5.2's two-class model
(`L_h = 4`, up to `M = 8` answers at `L_m = 32` per tick, the slow answers
placed adversarially — first requests, last requests, and interleaved), a
cycle counter from `tick` acceptance to `s_valid`, and a failure on any tick
exceeding 608 cycles under the §5.2 worst-case workload. The existing
`fetch_sha256` checks run unchanged and are the §7.3.3 sequence proof.

It ships with **two** stub designs, both of which compile against this port
list, honour every handshake, come out of reset in the state §2 specifies, and
produce silence. They exist so the harness plumbing can be validated before any
real implementation exists; replace either with the implementation under test
via `make DUT=<file.sv> OBJDIR=<dir>`.

* `harness/la32_chip_stub.sv` — never asserts `wm_req`. `make selftest` runs
  the three cases a conforming design satisfies before it has generated
  anything, and must exit 0 against it.
* `harness/la32_chip_fetch_stub.sv` — issues a fixed demand-fetch sequence of
  four words per sample-tick and waits for every acknowledge, in the shape
  §7.3 requires. `make selftest-fetch` replays `harness/selftest-fetch.jsonl`
  against it at `WM_LATENCY=0` and again at `WM_LATENCY=7`; both runs must
  report `TOTAL 2 pass, 0 fail, 0 skip, 0 error` and exit 0.

The second stub is why §12's two-latency requirement is a check and not a hope:
without a design that actually fetches, the `wm_*` handshake, the fetch digest
and `WM_LATENCY` itself would all first be exercised by whoever connects a real
implementation, and a fault in any of them would look like a fault in that
implementation. Neither stub is a partial design: both fail every case in
`vectors/`.
