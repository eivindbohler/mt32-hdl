<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Verification harness

**Sources.** This harness compares a design with the vectors in `../vectors/`.
A generator program produced those vectors from Munt's code (`mt32emu`, commit
`4e5cc40c`) combined with a model written from `../regport.md` and
`../engine.md`. A passing run means the design reproduces those values. Nobody
checked any value against physical hardware. `../BUNDLE-README.md` gives the
full statement.

A self-contained Verilator testbench for the module contract in
`../port-contract.md`. It drives every pin, serves the wave-memory fetch port,
issues host register accesses, paces the design one sample-tick at a time,
replays the vector corpus in `../vectors/` and reports pass or fail per case.

Everything it observes comes from the pins and from the state read-back port of
`../port-contract.md` §10. It never reaches inside the design.

| file | role |
|---|---|
| `sim_main.cpp` | the driver: pin protocol, wave-memory server, vector reader, comparator |
| `la32_chip_stub.sv` | placeholder design with the right ports and handshakes, generating nothing and fetching nothing |
| `la32_chip_fetch_stub.sv` | the same, except that it *fetches*: a fixed demand-fetch sequence through `wm_*` on every sample-tick |
| `selftest.jsonl` | three cases a conforming design satisfies before it has generated anything; exercises the harness's own pass path |
| `selftest-fetch.jsonl` | two cases recording what the fetching stub reads; exercises the wave-memory handshake and the `WM_LATENCY` mechanism |
| `Makefile` | build and run |

Nothing outside this directory is needed except Verilator (5.x) and a C++17
compiler. The JSON reader and the SHA-256 used for the state, stream and fetch
digests are part of `sim_main.cpp`; there are no third-party dependencies.

## Build and run

```
make                                          # build against the stub
make run VECTORS=../vectors                   # build + replay the corpus
make run VECTORS=../vectors DUT=../../my_chip.sv \
         WAVE1=<generation-1 store> WAVE2=<generation-2 store>
make run VECTORS=../vectors/pair.jsonl        # a single file
make run VECTORS=../vectors WM_LATENCY=7      # slow the wave memory
make lint DUT=../../my_chip.sv                # syntax-check a design alone
make selftest                                 # the harness's own pass path
make selftest-fetch                           # the fetch handshake's pass path
```

Variables: `DUT`, `VECTORS`, `WAVE1`, `WAVE2`, `WM_LATENCY`, `MAX_TICKS`,
`ARGS`, `OBJDIR`.

Give a second design its own `OBJDIR` — switching `DUT` alone will reuse the
first one's build. `make selftest-fetch` does that for you.

The executable can also be run directly:

```
obj_dir/Vla32_chip <vectors-dir-or-file> [--wave1 <image>] [--wave2 <image>]
                   [--wm-latency n] [--max-ticks n]
                   [--stop-on-fail] [--allow-skip] [-v|-q]
```

Exit status:

| code | meaning |
|---|---|
| 0 | every case ran and passed |
| 1 | at least one case failed or could not be run |
| 2 | usage error, or no vectors found |
| 3 | nothing failed, but cases were skipped for want of a wave store |

Each case gets a **fresh design instance and its own reset**, so one failure
never contaminates the next, and every case really does start from power-up.

`--max-ticks n` skips cases longer than `n` sample-ticks. It is a convenience
for a first bring-up run, not a way to pass: a run that skips anything exits 3.
`--allow-skip` downgrades that to 0 and should be used only when you know why.

## What the driver does per case

1. Build the wave store: from the case's `wavemem` object for a
   `"wave": "synthetic"` case, or from `--wave1` / `--wave2` for one that needs
   the Roland PCM ROM image. Without the right one, the case is skipped. The
   image-to-store transform is `../vectors/README.md` §7.1. It reproduces
   Munt's `Synth.cpp`, lines 656 to 672.
2. Hold `rst_n` low for four cycles with `gen2` already at the case's value,
   release it, and wait for `busy` to fall, bounded at 65536 cycles.
3. Hold `rvout_l` / `rvout_r` at the case's `rvout` pair, or at zero.
4. For `tick = 0 … ticks`: apply that boundary's scheduled reads, then the
   automatic reads if `autoread` is set, then the scheduled writes, then the
   checkpoint; then, unless this is the last boundary, run one sample-tick.
5. A sample-tick is: wait for `busy` low, assert `tick` for one cycle, wait for
   `s_valid` (bounded at 65536 cycles), latch the ten stream outputs in that
   cycle, and fold them into the stream digest.
6. Read the 2030 bytes of `../vectors/README.md` §5.1 out through the state
   read-back port, hash them, and compare every field the case's `expect`
   names.

Throughout, the wave-memory port is served: when `wm_req` is high the driver
presents the addressed word and asserts `wm_ack`, either in the same cycle (the
default) or after `WM_LATENCY` cycles. Every served read is counted and folded
into the fetch digest, in the order it was issued. The interrupt line is
sampled after every sample-tick and after every register access; a rise is only
ever counted at the end of a sample-tick, because nothing else can raise one.

**Running the corpus twice, once with `WM_LATENCY=0` and once with a nonzero
value, is the intended check that a design really tolerates fetch stalls** —
the results must be identical. That is item 8 of the compliance checklist and
half of the acceptance bar.

`make selftest-fetch` is that check's own demonstration, and it does not need a
design. `la32_chip_fetch_stub.sv` issues four demanded words per sample-tick
and waits for every acknowledge, so its recorded address sequence has to be the
same however slow the store is; `make selftest-fetch` replays
`selftest-fetch.jsonl` against it at `WM_LATENCY=0` and again at
`WM_LATENCY=7`, and both runs must report

```
TOTAL 2 pass, 0 fail, 0 skip, 0 error
```

and exit 0. Two things follow, and both are worth having before you connect
anything real: the handshake, the fetch counter and the fetch digest are all
proven to be wired up — the plain stub never asserts `wm_req`, so nothing else
here exercises them — and `WM_LATENCY` is proven to reach the server rather
than being silently ignored. The two stubs each fail the other's selftest file
on the fetch fields, which is what says the comparison is real.

## Vector format

One JSON object per line; blank lines and lines starting with `#` are skipped.
`../vectors/README.md` §3 is the statement of record for the schema and §5 for
the `expect` fields. The harness consumes:

| key | type | meaning |
|---|---|---|
| `gen` | integer | 1 or 2, driven onto `gen2` |
| `ticks` | integer | sample-ticks to run |
| `wave` | string | `"synthetic"` uses the case's own `wavemem`; `"store-g1"` / `"store-g2"` need `--wave1` / `--wave2` and are skipped without them |
| `wavesize` | integer | the synthetic store's size in words |
| `wavemem` | `{"NNNNN": "<hex>"}` | stored words at hexadecimal word addresses |
| `writes` | `[[tick, [[reg, val], ...]], ...]` | register writes |
| `reads` | `[[tick, [reg, ...]], ...]` | register reads |
| `rvout` | `[l, r]` | the reverb-return input, held for the case |
| `autoread` | boolean | service the interrupt line at every boundary, which is the harness's model of the host's interrupt service |
| `checkpoint_at` | `[tick, ...]` | where to sample the state read-back |
| `expect` | object | observables to compare |
| `id`, `family`, `note` | string | labels used in the report |

Unknown **top-level** keys are ignored, so a corpus may carry its own metadata.
An unknown key inside `expect` **fails the case**: a corpus that needs a new
observable needs harness support, and quietly passing would hide that.

Integers may be JSON numbers or `"0x..."` strings; both forms compare equal.

### How the exhaustive maps are compared

`rc0`, `rc1` and `regs` are exhaustive, not samples. Every entry the object
names must match, **and every entry it does not name must read zero**. A design
that leaves a stray byte in a register no case mentions fails even though no
case mentions it.

`regs` is compared against the registers the state read-back exposes: the four
configuration lanes and the pitch pair of every slot, the twenty-four global
group bytes and the four global control bytes. The two ramp banks are
deliberately outside it — a ramp command leaves no byte behind, and its whole
effect is in `rc0` / `rc1` and in the ramp regions of the state image.

## Interpreting failures

* `FAIL` — the design ran the protocol correctly but produced a different
  value. Every mismatching observable is listed, up to twelve, then suppressed.
  Start with the two digests: `stream_sha256` alone means the arithmetic
  diverges somewhere that converges again; `state_sha256` alone means the
  bookkeeping diverges; both mean you want `irq_at` and `fetches` to find the
  tick. If a digest differs and every named field matches, the divergence is in
  a byte no field names — bisect with `checkpoint_at`, or with a shorter case in
  the same family.
* `ERROR` — the case could not be run to completion: malformed JSON, an unknown
  wave tag, or a protocol fault (`busy` never released, `s_valid` not arriving
  within the watchdog, the register port never acknowledging). A protocol fault
  is a contract violation, not a numerical difference, and should be fixed
  first.
* `SKIP` — the case needs a wave store that was not supplied.

The stub design produces `FAIL` for almost every real case and `SKIP` for every
session case without `--wave1` / `--wave2`, by design, so a run against it
exercises those report paths before a real design is connected. Five cases pass
against it, and they are the ones that ask only for the power-up state and
silence. `make selftest` exercises the `PASS` path with three of them and must
exit 0 against any design that gets `../port-contract.md` §2 right.

The fetching stub is **not** a partial implementation and is not a step toward
one: the addresses it reads are a stand-in, it fails every case in
`../vectors/` exactly as the plain stub does, and it exists only so that the
`wm_*` handshake and the two-latency check have a pass path of their own.
