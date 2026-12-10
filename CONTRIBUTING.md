# Contributing

Bug reports and fixes are welcome. Open an issue first for a change to a
specification or to the test vectors, so we can agree on it before you write
the code.

The RTL in this repository runs in the MT-32 and CM-32L personas of
[Rollin' Llama](https://github.com/eivindbohler/rollin-llama). That repository
holds the card-level tests, which run the original firmware against this RTL.

## Setup

The tests need Verilator 5, a C++17 compiler, `make`, Python 3 and a POSIX
shell. The recorded counts come from Verilator 5.048.

## Running the tests

```sh
tools/test.sh
```

The script runs `tools/acceptance-breverb.sh` and `tools/acceptance.sh` in
parallel, and prints a line for each with its time and its case counts. It
exits with status 1 if either fails. The reverb run takes about 3.5 minutes
and the LA32 run about 45 seconds. `tools/test.sh la32` or
`tools/test.sh breverb` runs one of them.

Without the Roland PCM ROM images, the LA32 run skips the 26 session cases.
To run all 402 cases, give the images in one of two ways:

```sh
ROM_DIR=/path/to/roms tools/test.sh
MT32_PCM=/path/to/MT32_PCM.ROM CM32L_PCM=/path/to/CM32L_PCM.ROM tools/test.sh
```

`ROM_DIR` holds `MT32_PCM.ROM` and `CM32L_PCM.ROM`. The script checks both
against the SHA-256 in `la32/vectors/README.md` section 7.2 and stops when one
differs, because the session cases hold only for those dumps. Never commit a
ROM image.

## Changing the LA32 RTL

Edit `rtl/la32_body.sv`, not `rtl/la32_chip.sv`. `tools/acceptance.sh`
assembles `la32_chip.sv` from `la32_body.sv` and `tools/tables.svh`, and
prints a note when the file changed. Commit `la32_chip.sv` with the change,
because the sims and the Vivado builds of Rollin' Llama read it.

## Changing a specification or the vectors

The vectors are the reference. A change to the RTL that needs a change to a
vector is a change to the specification. For such a change:

- Change the specification document and the vectors in the same commit.
- Update the SHA-256 digests in the bundle's `HANDOFF.md`.
- Update the counts in the README if the number of cases changes.
- Say in the pull request where the new values come from, such as Munt's code
  at a named commit, or a measurement of a chip.

## Testing in Rollin' Llama

A change to the RTL also needs the card-level tests. In a Rollin' Llama
checkout, point `MT32_RTL` at the `rtl/` directory of your mt32-hdl checkout:

```sh
MT32_RTL=/path/to/mt32-hdl/rtl tools/test.sh quick roms
```

The `roms` tier needs the MT-32 and CM-32L ROMs.
Rollin' Llama's CONTRIBUTING.md describes the tests and the fpga build, which
checks timing.

## Pull requests

- Paste the output of `tools/test.sh` into the pull request, and say whether
  you ran it with the ROM images.
- Say which Rollin' Llama tests you ran.
- Write commit messages in the imperative mood, with a short first line.
- New files carry the SPDX line `GPL-2.0-or-later` and a copyright line. By
  contributing, you license your change under GPL-2.0-or-later.
