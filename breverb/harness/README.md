<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# BReverb verification harness

**Sources.** The expected values in the vectors this harness replays are the
recorded output of Munt (`mt32emu`, commit `4e5cc40c`), file
`BReverbModel.cpp`, the integer renderer in the build without the precise mode.
Nobody checked any statement here against physical hardware.
`BUNDLE-README.md` gives the full statement.

A self-contained Verilator testbench that replays the golden-vector corpus in
`../vectors/` against a design under test and reports pass or fail per case.

```
make                                  build against the silence stub
make selftest                         the harness's own PASS path
make selftest-echo                    the stimulus/pacing PASS path
make run VECTORS=../vectors DUT=path/to/breverb.sv
make run VECTORS=../vectors/wrap.jsonl DUT=... ARGS=-v
make lint DUT=path/to/breverb.sv
```

Requirements: Verilator 5.x and a C++17 compiler. Nothing else — the JSON
reader, the SHA-256 and every stimulus generator are in `sim_main.cpp`, all
written for this harness.

---

## 1. The port contract this harness drives

This harness was written before the port contract, and `port-contract.md` §1
**adopts the list below verbatim** and makes it normative — adding what it owns
and this section does not: the clock domain, reset semantics, the deployment's
frame and its 200-clock budget, the resource envelope, the recreation window
and its lazy-clear licence, parameter semantics, and every `[O]` choice
`topology.md` §7 leaves free. What follows is the minimal interface the corpus
needs, kept here so the harness is readable on its own. **Where the contract
document and this section ever disagree, the contract document wins and this
harness is the thing that gets updated.**

```systemverilog
module breverb (
    input  wire                clk,
    input  wire                rst_n,       // active low, asynchronous assert

    input  wire                cm32l,       // settings set: 0 = MT-32, 1 = CM-32L
                                            // sampled as a CONSTANT per case

    input  wire                tick,        // one-cycle strobe, once per frame
    output logic               busy,        // high while a tick is in flight

    input  wire  [1:0]         mode,
    input  wire  [2:0]         time_p,      // "time" is a Verilog keyword
    input  wire  [2:0]         level,
    input  wire                prm_wr,      // one-cycle, only between ticks

    input  wire signed [15:0]  in_l,
    input  wire signed [15:0]  in_r,
    output logic signed [15:0] wet_l,
    output logic signed [15:0] wet_r,
    output logic               wet_valid    // one-cycle strobe, once per frame
);
```

`cm32l` is a persona property, not a run-time parameter (`settings.md` §1.1):
the harness drives it before releasing reset and never changes it within a
case.

---

## 2. The frame

The harness paces the design at **exactly 768 clocks per sample-tick**. One
frame is 768 clocks; `tick` is high for exactly one of them.

```
frame cycle:  0                     208                              767
              |                      |                                |
tick        __/‾\______________________________________________________
in_l/in_r   <-------------- this tick's input pair, held -------------->
prm_wr      _________________________/‾\______________________________     (when the
mode/time_p/level  ______________________<== held from 208 to the next write   NEXT tick
                                                                            has an event)
wet_valid   ______/‾\_________________________________________________     (anywhere in
                  ^ must be <= 200 clocks after the tick                    the frame,
busy        __/‾‾‾‾‾‾\________________________________________________     exactly once)
                     ^ must be low again by cycle 767
```

* `tick` at frame cycle 0. `in_l` / `in_r` carry that tick's input pair and are
  held stable for the whole frame.
* `prm_wr` at frame cycle 208, **in the frame before the tick the event takes
  effect on**. 208 is chosen to sit just past the latency budget, so a
  parameter write never races a `wet_valid`. `mode`, `time_p` and `level` are
  driven from that cycle and held until the next write.
* A **pre-frame** — 768 clocks with no `tick` — carries the tick-0 parameter
  write after reset, and carries each mid-stream event. A design must not
  assert `wet_valid` in a frame with no tick; the harness fails a case that
  does.
* A `"reset": true` event drives `rst_n` low for 8 clocks between frames, then
  runs a pre-frame carrying the re-application.

### 2.1 Why the parameter write lands where it does

`quirks.md` Q21 records that the phase of a parameter write within a tick is
`[O]`, because Munt's `BReverbModel` never observes it. Q21 also records this
bundle's working assumption, which is that **a write takes effect at the next
tick boundary**. This harness
implements exactly that: every write is a whole frame ahead of the tick it
affects, so no vector depends on the choice, and an implementation that latches
`prm_wr` into a holding register and applies it at the next `tick` is
conformant.

It also keeps the corpus out of the indeterminate window of `topology.md`
§5.7.4 / Q22: the tick-0 write is issued before the first tick ever happens, so
no tick is processed with unwritten coefficients.

### 2.2 A recreation has one frame, and that is tight

A `prm_wr` whose `mode` differs from the mode in force is a **recreation**
(`topology.md` §6.1): every ring zeroed, every index zeroed, the inventory
rebuilt, all of it complete before the next tick. The design has from cycle 208
of the pre-frame to cycle 0 of the next frame — **560 clocks** — and mode 3's
ring is 16 003 cells.

That is deliberate, and it is the one place this interface asks something hard.
`topology.md` §6.4 permits a design that cannot zero its storage instantly to
present silence while it does so, but the vectors record what Munt's
`BReverbModel` does, which is instantaneous. So a design that needs several
frames of silence to clear will fail `recreate.*` and the mode-change selftest
cases, and that is a real result, not a harness artefact.

Two ways out that stay conformant: clear lazily behind a per-cell or per-ring
generation tag, so a cell reads as zero until it is first written in the new
mode; or use a memory whose contents can be reset in bulk. If the port-contract
document decides to widen the window instead — for example by making a
recreation a multi-frame, `busy`-gated operation — then it must say so, and the
`recreate.*` family needs a documented deviation. **Do not soften the vectors
to fit an implementation.**

---

## 3. What the harness checks, on every tick

| check | rule |
| --- | --- |
| **one `wet_valid` per tick** | exactly one, in every frame that has a tick — **including** frames in which a recreation mute, a kill or any other internal activity is happening. Zero fails; two fails. |
| **the cycle budget** | `wet_valid` must come **at most 200 clocks** after the tick strobe. The harness measures every tick and reports the worst observed at the end of the run, pass or fail. `--budget N` moves the limit; the default is 200 and moving it is a decision, not a convenience. |
| **`busy` falls** | `busy` must be low at the last clock of the frame — the design is ready for the next tick. |
| **no `wet_valid` without a tick** | a pre-frame must be silent on that strobe. |
| **the stimulus digest** | before any wet sample is compared, the harness compares its own reconstruction of the input stream against the vector's `stim_sha256`. A mismatch is reported as *"STIMULUS reconstruction is wrong, not the design"*. |
| **the wet data** | every verbatim span (`wet_l`/`wet_r`, `head_l`/`head_r`, each `windows` entry) sample by sample, and `wet_sha256` over the whole stream. |

`wet_l` / `wet_r` are sampled on the same clock edge at which `wet_valid` is
high.

There is no requirement on `wet_l` / `wet_r` between strobes, and none on
`busy` other than falling before the next tick.

---

## 4. The two stubs

Neither is a reverb. Both exist so the plumbing can be exercised before an
implementation does.

**`breverb_stub.sv`** — silence. Correct handshakes, four clocks of "work", a
`wet_valid` carrying zero. `make selftest` replays `selftest.jsonl`, which
holds only cases whose wet output is genuinely zero on every tick: silence in
each mode of each set, a kill entered from silence, a chain of mode changes
with no audio in flight, and a reset. The stub satisfies the data compare
*trivially*; what the run exercises is the frame, the one-strobe-per-tick rule,
the latency budget, `busy`, the parameter-write window, recreation and reset.

```
$ make selftest
20 pass, 0 fail, 0 skip, 0 error
worst tick -> wet_valid latency: 4 clocks (budget 200)
```

Point it at the real corpus and it fails everything, which is the other half of
the point:

```
$ ./obj_dir/Vbreverb ../vectors/timing.jsonl --max-ticks 5000 -q
0 pass, 46 fail, 20 skip, 0 error
```

**`breverb_echo_stub.sv`** — a pass-through: the tick's own input pair comes
back as the wet pair. `make selftest-echo` replays `selftest-echo.jsonl` (one
short case per stimulus generator, both settings sets) with `--stim-only`.
Because the observed wet stream **is** the stimulus, a pass proves end to end
that the harness paces one tick per frame, delivers the right pair on the right
tick, captures and digests correctly, and — against each case's recorded
`stim_sha256` — reconstructs every stimulus generator bit-exactly from the
vector's own `stimulus` object. The silence stub cannot show any of that,
because silence is silence whatever you feed it.

```
$ make selftest-echo
20 pass, 0 fail, 0 skip, 0 error
```

---

## 5. Options

| flag | meaning |
| --- | --- |
| `<dir>` or `<file.jsonl>` | vectors to replay; a directory is expanded to its `*.jsonl` in sorted order |
| `--budget N` | tick → `wet_valid` limit in clocks (default 200) |
| `--max-ticks N` | skip cases longer than N sample-ticks (0 = no limit). Useful while bringing a design up: a full corpus run is 8.96 M ticks, i.e. 6.9 G clocks |
| `--stim-only` | check only the stimulus digest; skip the wet comparison |
| `-v` | print a line per passing case, with its worst latency |
| `-q` | suppress per-failure detail |
| `--stop-on-fail` | stop at the first failing case |

Exit status is 0 only if nothing failed and nothing errored.

### 5.1 Reading a failure

```
FAIL timing.mt32.m0.oL1
       window: tick 2036  want (-1204, 806)  got (-1180, 806)
       wet_sha256: want 3f9c... got 8ad1...  (the full wet stream differs
       somewhere outside the verbatim spans)
```

The first line names the case; `../vectors/README.md` §6 maps the case back to
the checklist item and the quirk it pins. The window line gives the first
diverging tick inside a span the corpus placed deliberately — for the case
above, one comb-1 lap after the impulse, which is where reading comb 1's left
tap after its step instead of before it shows up. A digest mismatch with every
span passing means the damage is real but outside the spans; raise
`--max-ticks`, run that one case with `-v`, and dump your own per-tick trace.

A failure whose only line is `stim_sha256:` is not a design bug. Your harness
built the wrong input stream; `../vectors/README.md` §4 is the definition.

---

## 6. Bringing a design up

A workable order, cheapest first, each stage a superset of the last:

1. `make lint DUT=...`
2. `make selftest DUT=...` — the handshake alone.
3. `make run VECTORS=../vectors/impulse.jsonl` — geometry: every length and
   every tap position, in both personas.
4. `make run VECTORS=../vectors/timing.jsonl` — tap read placement, which is
   where the specification's genuinely surprising content lives.
5. `make run VECTORS=../vectors/sweep.jsonl` — all 512 parameter points. Long;
   `--max-ticks 9000` covers modes 0–2 and defers mode 3.
6. `make run VECTORS=../vectors` — everything, including the wrap, kill and
   recreation families.

Expect step 4 to be where the first real bug appears, and step 6's `kill` and
`wrap` families to be where the last one does.
