<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# mt32-hdl

mt32-hdl is a SystemVerilog implementation of two chips of the Roland MT-32
family of sound modules: the LA32 synthesis chip and the Boss reverb chip. The
repository holds one specification bundle for each chip, the RTL that
implements the bundles, and the tools that test the RTL.

The specifications come from three sources: the source code of Munt, a static
disassembly of two Roland control ROMs, and a log of LA32 register writes from
a logic simulation that ran the control ROM. Munt is an emulator of the Roland
MT-32 family. Its library is `mt32emu`, at https://github.com/munt/munt. Its
authors are Dean Beeler, Jerome Fisher and Sergey V. Mikayev. Its license is
the GNU Lesser General Public License, version 2.1 or later. The specifications
use Munt at commit `4e5cc40cd1f70ff5fc0a37b76adf44cf23362397`. The expected
values in the reverb vectors are outputs of Munt's code. The expected values in
the LA32 vectors are outputs of Munt's code combined with a model written from
the LA32 specification. "Provenance" below says who wrote each part.

This project is not affiliated with Roland Corporation. The repository
contains no ROM images.

## Contents

| Path | Content |
| --- | --- |
| `la32/` | The LA32 bundle, revision 6. Start at `la32/BUNDLE-README.md`. |
| `breverb/` | The reverb bundle, revision 2. Start at `breverb/BUNDLE-README.md`. |
| `rtl/` | `la32_chip.sv` and `breverb_chip.sv`, the two implementations. `la32_body.sv` is the source that `tools/acceptance.sh` assembles `la32_chip.sv` from. |
| `tools/` | The acceptance scripts, extra test benches, the table generator `gen_tables.py` with its output `tables.svh`, and `model.py`, a Python model of the LA32 specification. |
| `KNOWN-ARTIFACTS.md` | The behavior that follows a choice by Munt's authors and not a known property of the chips, the code that follows Munt's code statement by statement, and the changes in Munt after the commit named above. |
| `DECISIONS.md` | The choices the RTL makes where a bundle leaves an item open. |

A bundle holds the specification documents, a port contract, a list of quirks,
test vectors in `vectors/*.jsonl` and a Verilator test bench in `harness/`. Its
`HANDOFF.md` lists the SHA-256 digest of every file in the bundle.

## Target

The target is a Xilinx Spartan-7 XC7S50 at 24.576 MHz. Synthesis happens
outside this repository, and the repository holds no synthesis or timing
report. `DECISIONS.md` quotes one figure from a timing report of the owner's
FPGA integration. That figure is a timing failure, and the entry describes the
rework of the LA32 RTL that followed it.

The repository holds two separate modules, `la32_chip` in `rtl/la32_chip.sv`
and `breverb` in `rtl/breverb_chip.sv`. It has no top-level module that
connects them, no constraint files and no synthesis scripts. It does not build
a working instrument by itself.

`la32_chip` needs a host that writes its register port and a wave memory that
holds the PCM samples. Both are outside the repository. So are the control ROM
and the processor that executes it.

## Where the numbers come from

The values in the documents come from three sources.

1. **Munt.** The wave generators, the ramp units, the pair combiner, the mix
   and the whole reverb specification were written from Munt's source code.
   Where a document cites captures or sample analysis of a Roland instrument,
   it repeats a statement by Munt's authors in a Munt comment.
2. **The control ROM analysis.** This is a static disassembly of two Roland
   control ROMs, the MT-32 control ROM that Munt's ROM table calls "BlueRidge"
   and the CM-32L control ROM version 1.02.
3. **The register capture.** This is a log of every write to the LA32 register
   window. It comes from a logic simulation in which a model of the
   instrument's CPU board executes the control ROM. No physical instrument was
   involved.

Munt has no host register interface. The LA32 register interface in
`la32/regport.md`, the register half of `la32/quirks.md` and parts of
`la32/port-contract.md` therefore rest on the control ROM analysis and the
register capture. The rest of the LA32 bundle and the whole reverb bundle rest
on Munt. The analysis and the capture were made in the owner's FPGA project and
are not in this repository.

The port contracts also state facts about "the deployment". The deployment is
the owner's FPGA integration of these modules on a Xilinx Spartan-7 XC7S50
board. It is not a Roland instrument.

## Provenance

**Specifications.** Claude Code sessions wrote the two bundles, which include
the test benches in `harness/`. The sessions worked from Munt's source code,
from the control ROM analysis and from the register capture. The documents
restate Munt's logic as prose and pseudocode. Some pseudocode blocks transcribe
Munt functions, and `KNOWN-ARTIFACTS.md` section 9 lists them.

**Vectors.** A generator program for each bundle produced the vectors by
running Munt's code in software. Each generator program is a C++ program that
links Munt's library and includes Munt's private headers, and Python scripts
feed it the cases. Claude Code sessions wrote the generator programs too. The
generator programs are not in this repository.

Munt has no host register interface, so the LA32 generator program holds its
own model of the register interface, the mix and the output conditioning,
written from the LA32 specification. That model is not `tools/model.py`. The
register writes of the 26 session cases derive from a run of the whole Munt
instrument with the Roland ROM images.

**Implementation.** Other Claude Code sessions wrote the RTL, the tools in
`tools/` and `DECISIONS.md`. Their commits in the owner's private history carry
dates between 2026-08-28 and 2026-08-30. That history is not in this
repository.

Those sessions received the bundles. They also had access to the two Roland PCM
ROM images, which 26 of the LA32 cases read. `DECISIONS.md` records their runs
of all 402 LA32 cases with none skipped.

Their settings denied web access, and their rules forbade consulting any
emulator. Nobody has audited whether that separation held.

`KNOWN-ARTIFACTS.md` lists the RTL and tool code whose statements follow
Munt's statements one for one. That code follows pseudocode in the
specifications, and the pseudocode transcribes Munt functions.

## What the tests prove

The RTL passes 402 of 402 LA32 cases and 883 of 883 reverb cases in Verilator.
A pass means the RTL reproduces the recorded values. The recorded values are
outputs of Munt's code and of a model written from the LA32 specification. A
pass proves agreement with those outputs. It proves nothing about a Roland
chip.

Nobody checked the specifications, the vectors or the RTL against physical
hardware. `KNOWN-ARTIFACTS.md` lists the behavior that Munt's own comments mark
as unconfirmed, assumed or simulated.

Munt changed after the commit named above. `KNOWN-ARTIFACTS.md` section 10
lists the changes. One of them fixes a compiler-specific order of calls in
Munt's control layer, which the session cases derive from.

## Running the tests

The tests need Verilator 5, a C++17 compiler, `make` and Python 3.
`tools/test.sh` runs both scripts below in parallel and prints a summary line
for each. It reads the ROM images from `ROM_DIR`, as `tools/acceptance.sh`
does.

```sh
tools/test.sh
```

The two scripts also run on their own:

```sh
sh tools/acceptance-breverb.sh
sh tools/acceptance.sh
```

`tools/acceptance-breverb.sh` runs the 883 reverb cases and the test bench's
self-tests. It needs no ROM image.

`tools/acceptance.sh` regenerates the tables, assembles `rtl/la32_chip.sv` and
runs the LA32 cases and the extra test benches. 26 of the 402 LA32 cases, the
session cases, read samples from the Roland PCM ROM images of the MT-32 and the
CM-32L. Without the images the script skips those 26 cases and requires 376
passes. To run all 402, set `ROM_DIR` to a directory that holds `MT32_PCM.ROM`
and `CM32L_PCM.ROM`:

```sh
ROM_DIR=/path/to/roms sh tools/acceptance.sh
```

`ROM_DIR` has no default. `la32/vectors/README.md` section 7.2 gives the
SHA-256 digests of the two images.

The counts below are from Verilator 5.048. The LA32 test bench runs every case
at two wave memory latencies and reports the same counts at both.

| Run | Cases | Pass | Fail | Skip |
| --- | ---: | ---: | ---: | ---: |
| Reverb | 883 | 883 | 0 | 0 |
| LA32 with the ROM images | 402 | 402 | 0 | 0 |
| LA32 without the ROM images | 402 | 376 | 0 | 26 |

`tools/model.py` runs one vector file through the Python model. It reads
`ROM_DIR` and skips the session cases without it. With the ROM images it passes
all 402 cases.

```sh
python3 tools/model.py la32/vectors/wave.jsonl
```

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) describes which tests to run for a change
and what to put in a pull request.

## Copyright and license

GPL-2.0-or-later. See [`LICENSE`](LICENSE).

Copyright (C) 2026 Eivind Bøhler

This repository is derived from Munt. The bundles are specifications written
from Munt's source code, the RTL is an implementation of those specifications,
and some tool code is a translation of Munt functions.

    Copyright (C) 2003, 2004, 2005, 2006, 2008, 2009 Dean Beeler, Jerome Fisher
    Copyright (C) 2011-2026 Dean Beeler, Jerome Fisher, Sergey V. Mikayev

The two indented lines are Munt's, copied from
`mt32emu/src/LA32WaveGenerator.cpp` at the commit named above.

Munt's license is the GNU Lesser General Public License, version 2.1 or later.
Its section 3 permits distribution under the GNU General Public License,
version 2 or later. This repository uses that permission. The notice below is
Munt's notice with the license name altered as section 3 requires.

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
