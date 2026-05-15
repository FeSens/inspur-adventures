# inspur-adventures / blink

Open-source bitstream flow for the Inspur **YPCB-00338-1P1** PCIe accelerator
card (Xilinx Kintex-7 **xc7k480t-ffg1156-2**), targeting macOS arm64 with
zero Docker.

## Tools

All non-trivial tools come from the openXC7 Nix flake. No system installs.

| Stage      | Tool             | Source              |
| ---------- | ---------------- | ------------------- |
| Synthesis  | yosys            | `nix develop` shell |
| Place&Route| nextpnr-xilinx   | `nix develop` shell |
| Bitstream  | fasm2frames + xc7frames2bit (prjxray) | `nix develop` shell |
| JTAG       | openFPGALoader   | `nix develop` shell |

## One-time host setup

### 1. Install Nix

The [Determinate Systems installer](https://determinate.systems/posts/determinate-nix-installer)
is the cleanest macOS option (arm64 supported, uninstall is one command).
Run **interactively** (it needs sudo and a TTY):

```sh
curl -fsSL https://install.determinate.systems/nix | sh -s -- install
```

Restart your shell, then verify:

```sh
nix --version          # expect: nix (Nix) 2.x.x
nix flake --help       # expect: usage info (flakes enabled)
```

### 2. Enter the dev shell

From this directory:

```sh
nix develop
```

The **first** invocation will fetch and build the openXC7 toolchain — expect
**10–30 min** and ~3–5 GB of `/nix/store`. Subsequent shells start in seconds.
Prompt becomes `[nix(openXC7)] ...`.

## Build

```sh
# Inside `nix develop`
make            # synth -> pnr -> bitstream  (first run also builds chipdb, ~5-15 min)
make pnrclean   # delete bitstream/PnR artifacts but keep chipdb
make clean      # delete everything
```

Output: `build/blink.bit`.

## Program

The board is a PCIe card with no other host interface, so JTAG is the only
path to load a bitstream. Setup:

1. Card mounted in PCIe riser + ATX bench supply (12 V via PCIe slot).
2. Xilinx Platform Cable USB II (or clone) plugged into the JTAG header on
   the card and into your Mac's USB.

Then:

```sh
make detect     # confirm openFPGALoader sees the FPGA's IDCODE
make program    # load bitstream into FPGA SRAM (volatile; lost on power cycle)
```

Expected behaviour: three LEDs (red P30, green M30, yellow N30) run a walking
pattern. led[0] toggles at ~3 Hz (fastest), led[1] at ~1.5 Hz, led[2] at
~0.75 Hz (slowest) — top 3 bits of a 26-bit counter clocked at 50 MHz.

## Troubleshooting

| Symptom | Likely cause |
| ------- | ------------ |
| `openFPGALoader --detect` shows nothing | Try `--cable xilinx_dlc9` (some PC-USB-II clones identify this way); check `lsusb` / `system_profiler SPUSBDataType` |
| `nextpnr-xilinx: unknown package pin` | XDC pin name doesn't match a real package pin — re-check against prjxray-db |
| `fasm2frames: KeyError` | Mismatch between PART and the prjxray-db directory; both must include speed grade (`-2`) |
| LEDs stay dark or all on | Polarity may be inverted on this board (active-low). Flip with `assign led[i] = ~counter[25 - i];` in `rtl/blink.v` |
| `make` succeeds but FPGA stays unconfigured | Check there's no boot SPI/BPI source contending; SRAM load is volatile, so power cycle wipes it |

## Files

```
inspur-adventures/
├── flake.nix              # pins github:openXC7/toolchain-nix
├── Makefile               # synth -> pnr -> bitstream -> program
├── rtl/blink.v            # 26-bit counter driving 3 LEDs
├── constraints/blink.xdc  # AA28 clk + P30/M30/N30 LEDs (LVCMOS18)
└── build/                 # gitignored: .json .fasm .frames .bit + chipdb/
```

## Claude Code skill

A skill file at [`skills/ypcb-00338/SKILL.md`](skills/ypcb-00338/SKILL.md) packages the full bring-up procedure (every gotcha, every patch, every retry quirk) into a form Claude Code can invoke automatically. Install it with:

```sh
mkdir -p ~/.claude/skills/ypcb-00338
cp skills/ypcb-00338/SKILL.md ~/.claude/skills/ypcb-00338/
```

After that, mentioning *YPCB-00338*, *xc7k480t*, or *openXC7 on macOS* in any future Claude Code session triggers the skill.

## References

- LiteX board file: <https://github.com/litex-hub/litex-boards/commit/6d58ae6b31d80b255de12c2d3f5bfefda4c38b90>
- TiferKing hack repo: <https://github.com/TiferKing/ypcb_00338_1p1_hack>
- openXC7 Nix flake: <https://github.com/openXC7/toolchain-nix>
- openXC7 demo projects (Makefile patterns): <https://github.com/openXC7/demo-projects>
- ControlPaths writeup of the same board (Vivado route): <https://www.controlpaths.com/2025/05/18/kintex7-accelerator/>
