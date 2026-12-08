<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# HANDOFF.md — bundle manifest

**Sources.** This bundle was written from the source code of Munt (`mt32emu`,
commit `4e5cc40c`), from the control ROM analysis and from the register
capture. Nobody checked any statement here against physical hardware.
`BUNDLE-README.md` gives the full statement.

LA32 digital synthesis chip, behavioural specification: four chip-behaviour
documents, a 58-entry anomaly ledger, the module port contract, a 402-case
vector corpus and a self-contained verification harness.
Start at `BUNDLE-README.md`.

Revision 6. Provenance and attribution stated, no behavioral change.

- exported: 2026-12-09 (UTC)
- files: 26 (plus this manifest)
- total size: 7.46 MiB (7826372 bytes), excluding this file

Every file in this bundle, with its SHA-256. If a file is not listed
here it is not part of the bundle; if a digest does not match, the
copy has been altered.

| file | bytes | sha256 |
|---|---:|---|
| `BUNDLE-README.md` | 22734 | `97297d7204b7da831ba33cc4e230ece055eb09564f46d6d6497d15af78cc14f2` |
| `math-wg.md` | 44073 | `829e83e39d54301963ba671338b717b906d1f3b789f1ab625369df13d5aa8ee8` |
| `math-ramp.md` | 19462 | `21cfa1aad0b53d3366cf7b780bfb91561c20380e59b259c8df3ae20dbde2d4c2` |
| `engine.md` | 35048 | `869ca4944d3b255aad7d0a3df775eb3e8b675345bb14930ffaf1342149c09964` |
| `regport.md` | 40110 | `88a9f2fcd00d485b98e617ad85f18019888ba7110ba452933848ea6206770fe4` |
| `quirks.md` | 65514 | `77bf212a3e57c7d2f02b0f41ad8594b6ab95b4af01f727013a2423eb74277856` |
| `port-contract.md` | 39353 | `440c5a001dacf7e7feb011a07b32853bcf42c034549a05675bc224d128a1070d` |
| `vectors/README.md` | 41281 | `231bece73ba681bf86c1c0a5e66a9f9355eefac0c38f4b41c7d016f19565d336` |
| `vectors/gen2.jsonl` | 136413 | `2164d044423cafe30ab4e47fe047f6792b723d23ebb3b1f50f31609350c455c0` |
| `vectors/mix.jsonl` | 108230 | `51b92aaa66b2307762731e1db153c90a75083819d201542c80f443e140c39bc3` |
| `vectors/open.jsonl` | 69883 | `cf5655a841a96a4290592f48df76311b9284fc03ae3812b5ed4c5afd457951dc` |
| `vectors/out.jsonl` | 134998 | `e357fc5c28ed3fa32dcd074c93491ad0a2c0f16ef9ed6beaf0a30591edee7832` |
| `vectors/pair.jsonl` | 340910 | `a9aa337d1989906eb38935e25f1193b8db5a42361ae403aceb61cd009d0d5840` |
| `vectors/pcm.jsonl` | 560371 | `876e029499ad4b205c4495124dbc278246cdae509de1a1c918631a9f78897ef5` |
| `vectors/ramp.jsonl` | 183985 | `b1e606cc59fa2f5adffa4b0f17f03485bbd4674b0218512e1a3ae47daf5b44ab` |
| `vectors/reset.jsonl` | 15938 | `7b94dad9f00f2017fbcfdbe7ba3f0e29c72bdc202eabae644765da1fe55edfef` |
| `vectors/session.jsonl` | 5576086 | `c301a8d1457aa4471560dac94d8ed7a17d50891ca36178ed8200e6b77dd45b85` |
| `vectors/status.jsonl` | 120105 | `38a49f710b7a6b7294d0bbd58d7e3ae6ff66b6a2afe98bd56e30470e4d020563` |
| `vectors/wave.jsonl` | 198098 | `f8b4fc65e4f6dafd5f974e7ee3e0ca637e413eb5116622ef8f0d4be7076d09f6` |
| `harness/README.md` | 10298 | `3ace3f5a835652ef9bc0fd137f3085adfc76cdff660e771765b855cce31c8040` |
| `harness/Makefile` | 4211 | `cf9086e94514bf10d1b46f9aae8d2b096c72962c68fe59f390837fbbe6103599` |
| `harness/sim_main.cpp` | 38751 | `dee0170b4e6e8e9a860c11717c0e2e3e491ec913621c33d861571347b788ef6b` |
| `harness/la32_chip_stub.sv` | 3978 | `1e58317f312f51d9814484e53028c28dde511cd1f21b8736ec0da9138203f0e1` |
| `harness/la32_chip_fetch_stub.sv` | 6707 | `8fc50f8556f85b1ce948cd75029e8008e7f133ba0faeeb2b433bfefe7201147c` |
| `harness/selftest.jsonl` | 5240 | `3dd66c3876ffe3af5fee3a2d49945b7e26778666f1e953fb5deb33be3856e9e5` |
| `harness/selftest-fetch.jsonl` | 4595 | `910a9b212f09f6b302eaf103b876a0d05a4dd6975562c78f907cdde220ee4ecb` |

## Not in this bundle

The repository does **not** contain the two wave-store images the 26
session cases run against. They are the Roland PCM ROM images of the
MT-32 and the CM-32L, one image per machine generation.
`vectors/README.md` §7.2 identifies
each by size and SHA-256 so a copy obtained elsewhere can be checked
before it is trusted, and §7.1 gives the transform from an image to
stored words. Supply them to the harness as `WAVE1=` and `WAVE2=`.
The other 376 cases carry their own synthetic store and need nothing.

## Acceptance

All 402 vectors in `vectors/*.jsonl` green under `harness/` with both
wave-store images supplied:

```
TOTAL 402 pass, 0 fail, 0 skip, 0 error
```

and exit status 0 — then the identical line again from a second run
with `WM_LATENCY=7`, which is what proves the design tolerates a slow
and variable wave store. A run that skips the 26 session cases exits 3
and is not a pass.
See `BUNDLE-README.md` and `port-contract.md` §12.
