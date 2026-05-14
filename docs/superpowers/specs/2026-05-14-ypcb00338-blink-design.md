# YPCB-00338 blink — design spec

**Date:** 2026-05-14
**Target:** Inspur YPCB-00338-1P1 PCIe accelerator card, Xilinx **xc7k480t-ffg1156-2**
**Host:** macOS 26.2, arm64 (Apple Silicon)
**Constraints:** fully open-source toolchain; no Docker

## Goal

Produce a working bitstream that drives the three on-card LEDs in a walking
pattern from the 50 MHz onboard clock. Verify end-to-end from RTL through
openFPGALoader JTAG programming on macOS arm64.

## Toolchain

| Stage       | Tool                                      | Provided by         |
| ----------- | ----------------------------------------- | ------------------- |
| Synthesis   | `yosys` (synth_xilinx -arch xc7)          | openXC7 Nix flake   |
| Place & route | `nextpnr-xilinx`                        | openXC7 Nix flake   |
| Bitstream   | `fasm2frames` + `xc7frames2bit` (prjxray) | openXC7 Nix flake   |
| Chipdb      | `bbaexport.py` + `bbasm` (one-time gen)   | openXC7 Nix flake   |
| Programming | `openFPGALoader --cable xilinx_pc`        | openXC7 Nix flake   |

Nix is a package manager, not a container — it builds isolated, reproducible
dev shells natively on arm64 darwin. The openXC7 flake explicitly lists
`aarch64-darwin` in `supportedSystems` and exports all the env vars the
build pipeline needs (`NEXTPNR_XILINX_DIR`, `PRJXRAY_DB_DIR`, `PYPY3`).

## Hardware facts (from references)

| Resource    | Pin   | IO standard | Notes                                    |
| ----------- | ----- | ----------- | ---------------------------------------- |
| 50 MHz clk  | AA28  | LVCMOS18    | Single-ended oscillator on the card      |
| Reset_n     | R28   | LVCMOS18    | Not wired in v1 (no button, undefined source) |
| LED red     | P30   | LVCMOS18    | `user_led[0]` in LiteX                   |
| LED green   | M30   | LVCMOS18    | `user_led[1]` in LiteX                   |
| LED yellow  | N30   | LVCMOS18    | `user_led[2]` in LiteX                   |

Sources agreed: litex-hub/litex-boards@6d58ae6 and
TiferKing/ypcb_00338_1p1_hack/constraints/ypcb003381p1.xdc. Both list
exactly 3 user-controllable LEDs.

## Architecture

```
host (Mac arm64)                                                    card
                                                              .------------.
flake.nix --> nix develop --> Makefile pipeline --> blink.bit | xc7k480t   |
                                |                             |  3 LEDs    |
                                v                             | 50 MHz osc |
                                openFPGALoader -- JTAG ---->  |  JTAG hdr  |
                                  (xilinx_pc)                 '------------'
                                                                 ^   ^
                                                            12 V |   |
                                                          (PCIe riser +
                                                           ATX supply)
```

Build pipeline (`make`):

```
rtl/blink.v ──yosys──> blink.json ──nextpnr-xilinx──> blink.fasm
                            ^                           │
constraints/blink.xdc ──────┘                           v
                                              fasm2frames + xc7frames2bit
                                                            │
                                                            v
                                                        blink.bit
                                                            │
                                                  openFPGALoader (JTAG)
```

## RTL

`rtl/blink.v` — 26-bit counter clocked at 50 MHz. Top 3 bits drive the
LEDs directly: `assign led = counter[25:23]`. led[0] ≈ 3 Hz, led[1] ≈ 1.5
Hz, led[2] ≈ 0.75 Hz.

No reset, no PLL, no IOBUF inference, no parameterization — minimal viable
circuit. Power-on initial value `26'd0` is enough.

## XDC

Three blocks: clock (with `create_clock -period 20.000`), and three LEDs.
All LVCMOS18 (matches the bank voltage; FF1156 banks here are 1.8 V).

## Project layout

```
inspur-adventures/
├── flake.nix
├── Makefile
├── README.md
├── .gitignore
├── rtl/
│   └── blink.v
├── constraints/
│   └── blink.xdc
├── docs/superpowers/specs/
│   └── 2026-05-14-ypcb00338-blink-design.md   (this file)
└── build/                                      (gitignored)
```

## Verification plan

1. **Syntax check (this session):** run user's existing `yosys` from
   oss-cad-suite to confirm `rtl/blink.v` parses.
2. **Nix install + flake fetch (Felipe runs):** one-time install of Nix,
   then `nix develop`.
3. **Synthesis dry run (Felipe runs, in nix shell):** `make build/blink.json`
   should succeed without the chipdb. Confirms yosys + RTL are sane.
4. **End-to-end build (Felipe runs):** `make` produces `build/blink.bit`.
   First run includes chipdb gen (~5-15 min).
5. **JTAG detect (after cable + power are connected):** `make detect` shows
   the xc7k480t IDCODE (`0x03731093`).
6. **Program + observe (after #5):** `make program` and visually confirm
   walking pattern on the 3 LEDs.

## Open risks

1. **JTAG cable identification.** Xilinx PC USB II clones split between
   `--cable xilinx_pc` and `--cable xilinx_dlc9` depending on the USB
   descriptor. We'll know which after first plug; both flags exist in
   openFPGALoader.
2. **LED polarity.** Neither reference says whether LVCMOS18 LEDs are
   active-high or active-low on this board. Active-high is the default
   assumption. Fix is one character (`~`) in RTL if inverted.
3. **JTAG header pinout.** The card has a JTAG header somewhere — exact
   physical position isn't in the LiteX file. Felipe needs to identify
   it visually before plugging in. TiferKing's `documents/` folder likely
   has a board photo.
4. **PCIe slot 12 V availability.** Riser must pass 12 V from the ATX
   supply through the slot. Card may also have an aux power connector
   that needs the ATX's PCIe 6-pin — to verify on first inspection.
5. **Chipdb size for xc7k480t.** Largest Kintex-7 part by a wide margin;
   `bbaexport.py` + `bbasm` may use several GB of RAM during generation.
   pypy3 (in the Nix shell) speeds this up substantially vs CPython.

## Out of scope (v1)

- DDR3 controller, PCIe, GTX transceivers (LiteX has all the constraints
  but we don't need them to blink).
- SPI/BPI flash programming (we load to SRAM — volatile, fine for bring-up).
- Boundary-scan / IDCODE-only sanity tests (skipped; `openFPGALoader
  --detect` covers this).

## Next steps after this spec

Per Felipe's "just do it" directive, skipping the writing-plans handoff
and going straight to implementation: scaffold all project files, sanity
check the Verilog with existing yosys, then hand Felipe the exact Nix
install command. He drives the rest of bring-up when his JTAG cable
arrives.
