<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# HANDOFF.md — bundle manifest

**Sources.** The documents in this bundle were written from the source
code of Munt (`mt32emu`, commit `4e5cc40c`), file `BReverbModel.cpp`,
the integer renderer in the build without the precise mode. The vectors
hold the recorded output of that renderer. Nobody checked any statement
here against physical hardware. `BUNDLE-README.md` gives the full
statement.

BReverb reverb device, behavioural specification: three chip-behaviour
documents, a 27-entry anomaly ledger, the module port contract, an
883-case vector corpus and a self-contained verification harness.
Start at `BUNDLE-README.md`.

Revision 2. Provenance and attribution stated, no behavioral change.

- exported: 2026-12-08 (UTC)
- files: 23 (plus this manifest)
- total size: 1018.3 KiB (1042692 bytes), excluding this file

Every file in this bundle, with its SHA-256. If a file is not listed
here it is not part of the bundle; if a digest does not match, the
copy has been altered.

| file | bytes | sha256 |
|---|---:|---|
| `BUNDLE-README.md` | 18403 | `695959b0b906a7ad23a520e54014c4efbb7bb2ae775d2d197f2ca897c1f018ab` |
| `math-elements.md` | 35861 | `6bf9d3888f0d17312afcbc3b478fa585bd3d1c9446554c62a0b013a2e77530b0` |
| `topology.md` | 46005 | `10fb650345e3c71db5610228225c2301cbf71e707ce7f501edef0f8f193f8f6d` |
| `settings.md` | 52604 | `6a06cbaa7066a5730a617d2b7d27563707e6c937abb972b04f0256b4e2b7cb7f` |
| `quirks.md` | 49531 | `1b9ce01d1a298a9965d28aa562a07f00bca5ab00247f882d52e94ce2f4252902` |
| `port-contract.md` | 37901 | `4b12db72864e3b1d3c3d6eb433815fc6b727ad55947b0becda5668bb1990c27c` |
| `vectors/README.md` | 38663 | `e31e0f8308a09d5c5648b10129562d78c41ad3111a6915473ddca72ade9c1a24` |
| `vectors/impulse.jsonl` | 28267 | `abbf21bd6ba7b861f6fb225cf98b8591aacc20cc6b621312a5b04f8c38a53183` |
| `vectors/kill.jsonl` | 35050 | `64053dd7a333552c53a314406db0d6440a7617531ea9fa07251a57b057a9dbfd` |
| `vectors/noise.jsonl` | 28453 | `e2f031d7e1fe74bf85b453e94d1ce5c1371d23865fe60f9f08a32dc81608cc7a` |
| `vectors/param.jsonl` | 97914 | `ae0cf050d88b9f7945df3a6ac7aeb529e8b6889897c4d25259a0f66fbb495d32` |
| `vectors/recreate.jsonl` | 44834 | `bb17b7c1e35e1b5afb6fb5f6d7c80f7db3ecf25a16e8c0d3da363cc96592d669` |
| `vectors/step.jsonl` | 39098 | `4f9f2315fcefbaecba46260f1846ac854964a64576fd267898f171de402b767b` |
| `vectors/sweep.jsonl` | 321893 | `35e8836838f9fe2c05c1aea76d6030d177dd1c950799e9f3d26fc409cd240137` |
| `vectors/timing.jsonl` | 47796 | `6699438d5e20c7e675442592cc888dc587726672c690a45b3fa977cc4d135c39` |
| `vectors/wrap.jsonl` | 36462 | `049e18b0d99a5c445270d9732326e416a120ab85225aba79f5a513181fae2dc6` |
| `harness/README.md` | 12353 | `05357ab7313a3f75cae3310db64c2e8d7e6aeffcaf64baff8971524dbb63d95b` |
| `harness/Makefile` | 3699 | `5cc49f5f1cb2fdd74d92348954144ee40b56b6b865a7c56d352b72c1bf68e010` |
| `harness/sim_main.cpp` | 27916 | `db471d89306ae3e3dfa8938cc2bf77036f9fa171d140a20c7e6199fe4035c213` |
| `harness/breverb_stub.sv` | 3177 | `0d42aa07aa7c57dee92c9345a0c1660f9d81661bbce3514bf8afd9cb201a4242` |
| `harness/breverb_echo_stub.sv` | 2148 | `b406325f1aa878619b0d0a36d148a73f0d72a835e89a9d644347b241efcdea33` |
| `harness/selftest.jsonl` | 14116 | `81196591f832699a7afa751636a0d38550736c4eb9bbbbf28b691169efc73e2d` |
| `harness/selftest-echo.jsonl` | 20548 | `9a653cffbcf720920509f93141850eedaeb8b6d423cdaf5f773ed7a85ab195e9` |

## Not in this bundle

Nothing you need. The corpus is data: every case line carries its own
settings set, tick count, event schedule and stimulus description, and
`vectors/README.md` §4 defines every stimulus generator exactly enough
to rebuild the input stream bit-for-bit — which `stim_sha256` then
checks before any wet sample is compared. There is no generator, no
build system beyond `harness/Makefile`, and no software model of the
device anywhere in here, by design. The pseudocode blocks in the
documents transcribe functions of Munt's `BReverbModel.cpp`.

## Acceptance

All 883 vectors in `vectors/*.jsonl` green under `harness/`, at the
default 200-clock latency budget:

```
883 pass, 0 fail, 0 skip, 0 error
```

and exit status 0 — plus `20 pass, 0 fail, 0 skip, 0 error` from each
of `make selftest` and `make selftest-echo` against the same design.
A run that skips cases (`--max-ticks`) or widens the budget
(`--budget`) is not a pass.
See `BUNDLE-README.md` and `port-contract.md` §10.
