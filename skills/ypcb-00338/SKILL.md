---
name: ypcb-00338
description: Bring up an Inspur YPCB-00338/YPCB-00388-1P1 Kintex-7 (xc7k480t) PCIe accelerator card from a Mac (arm64) using only open-source tools (openXC7 via Nix, no Docker) and a Xilinx DLC10 / Platform Cable USB II clone — use when the user mentions YPCB-00338, YPCB-00388, Inspur Kintex-7 accelerator, xc7k480t, openXC7 on macOS, DLC10, XPCU, or asks how to flash this specific card.
user-invocable: true
allowed-tools:
  - Read
  - Write
  - Edit
  - Bash
  - WebFetch
  - Glob
  - Grep
---

# Bring up an Inspur YPCB-00338 with openXC7 on macOS arm64

## Hardware assumed

- **FPGA card:** Inspur YPCB-00338-1P1 (also labelled YPCB-00388-1P1) — Xilinx Kintex-7 `xc7k480t-ffg1156-2`, ~80 USD on AliExpress/eBay, retired Inspur server accelerator
- **Host:** macOS arm64 (Apple Silicon). x86_64-darwin should also work but is untested by this skill.
- **JTAG cable:** Xilinx DLC10 / Platform Cable USB II clone enumerating as `0x03fd:0x0013` in its pre-firmware state and `0x03fd:0x0008` after `xusb_xp2.hex` loads. Genuine cables and other firmware/PID combinations may need different patches.
- **Power:** PCIe riser + ATX bench supply, OR card in a regular host PC. The card draws ~12 V via the PCIe slot.

If the user has different hardware (different host OS, FT2232H cable, dev board with built-in USB-JTAG), do NOT follow this skill blindly — the patches and cable name are specific to the combo above.

## High-level pipeline

```
rtl/blink.v ──yosys──> .json ──nextpnr-xilinx──> .fasm
                                                   │
                                       fasm2frames + xc7frames2bit
                                                   │
                                                   v
                                              build/blink.bit
                                                   │
                                       openFPGALoader (XPCU + xusb_xp2.hex)
                                                   v
                                              FPGA running
```

All tools come from the openXC7 Nix flake (`github:openXC7/toolchain-nix`), with local overrides:

1. Custom devShell that drops `fpga-assembler` (`meta.platforms` is Linux-only, blocks aarch64-darwin evaluation) and `ghdl`/`yosys-ghdl` (VHDL, unused).
2. `pkgs.openfpgaloader` overridden to build from upstream master commit `be5de3c` — nixpkgs ships 0.12.1 which has **no** Xilinx Platform Cable USB II driver; the `xilinxPlatformCableUSB` driver landed post-v0.13.1.
3. `openFPGALoader` and `libftdi1` both build against libusb `1.0.29` so the shell does not mix libusb ABIs.
4. A patch on `fx2_ll.cpp::read()` that bounces small bulk reads through a 512 B buffer. macOS libusb returns `LIBUSB_ERROR_OVERFLOW` if the host buffer is smaller than the bulk endpoint's `wMaxPacketSize`; Linux is lenient; the XPCU driver issues small IDCODE reads that trigger this on macOS.
5. A patch on `fx2_ll.cpp::{read_ctrl,write_ctrl}()` that raises vendor-control timeout to 1 s and retries once on `LIBUSB_ERROR_TIMEOUT`.
6. A patch that clears the XPCU bulk endpoints (`0x02` OUT, `0x86` IN) after claiming interface 0.
7. A descriptor-aware XPCU patch that skips `set_interface_alt_setting(0, 1)` when the firmware exposes only alternate setting 0. This is the key DLC10 fix.

## Step 1. Install Nix

Determinate Systems installer is the clean choice on macOS arm64:

```sh
curl -fsSL https://install.determinate.systems/nix | sh -s -- install
```

**Important macOS pitfalls:**

- Run this in a TTY, not via piped automation. The installer prompts for sudo.
- Determinate's `/etc/zshenv` only sources Nix for SSH connections; new local shells get Nix automatically only after a **restart**. To bootstrap Nix in the current Bash environment without restarting, source:
  ```sh
  . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
  ```
- Verify with `nix --version` (expect `Determinate Nix 3.x.x` or similar).

## Step 2. Clone the project scaffold

```sh
git clone git@github.com:<you>/inspur-adventures.git
cd inspur-adventures
```

Repository structure:

```
inspur-adventures/
├── flake.nix                                        # custom devShell
├── flake.lock                                       # pinned openXC7 input
├── Makefile                                         # synth → pnr → bit → program
├── rtl/blink.v                                      # 3-LED blink
├── constraints/blink.xdc                            # AA28 clk + P30/M30/N30 LEDs (LVCMOS18)
├── patches/openfpgaloader-fx2-macos-overflow.patch  # 512 B bounce buffer
├── patches/openfpgaloader-fx2-macos-ctrl-timeout.patch
├── patches/openfpgaloader-fx2-macos-clear-halt.patch
├── patches/openfpgaloader-xpcu-skip-missing-alt.patch
├── scripts/xpcu_descriptor.py                       # inspect/load XPCU firmware descriptors
├── scripts/xpcu_reset.py                            # best-effort libusb reset helper
├── firmware/.gitkeep                                # xusb_xp2.hex fetched at build time
└── skills/ypcb-00338/SKILL.md                       # this file
```

## Step 3. Fetch the Cypress FX2 firmware

The Xilinx Platform Cable USB II is a Cypress FX2 device that needs `xusb_xp2.hex` loaded into its RAM on **every plug-in**. Without it the cable enumerates at `0x03fd:0x0013` (pre-firmware) and can't drive JTAG. The Makefile has a target that fetches it from a community mirror:

```sh
make fetch-firmware
```

The fetched file lives at `firmware/xusb_xp2.hex` and is **gitignored** (it's Xilinx-proprietary; redistribute at your own discretion). Once present, every `make detect`/`make program` will use it.

If the mirror URL ever dies, the firmware is also extractable from the free Xilinx ISE 14.7 WebPACK install at `$XILINX/14.7/ISE_DS/ISE/bin/lin64/xusb_xp2.hex` or `$VIVADO/data/xicom/xusb_xp2.hex`.

## Step 4. Build the bitstream

```sh
nix develop                # first time: 10–30 min + ~3–5 GB into /nix/store
make                       # first time also generates the chipdb (~5–15 min via pypy3)
```

After the first run, both the Nix store and the chipdb (`build/chipdb/xc7k480tffg1156.bin`, 714 MB) are cached. Subsequent `make` runs are seconds.

Expected output: `build/blink.bit` (~18 MB).

If yosys / nextpnr-xilinx errors out before that, fix the RTL/XDC rather than the toolchain — the toolchain pipeline is well-trodden once the Nix shell is healthy.

## Step 5. Connect the JTAG cable and power the card

1. Card in a powered PCIe slot (riser + ATX with the PS_ON# / green wire shorted to GND, or a real PC).
2. JTAG ribbon onto the board's JTAG header. With power on the cable's status LED should turn **green** (= cable senses target VREF). Orange = card unpowered or VREF disconnected.
3. The card's JTAG chain has an unknown device at IDCODE `0x10931093` (probably an Inspur system CPLD) in front of the FPGA. The Makefile already passes `--misc-device 0x10931093,8,inspur_cpld` to tell openFPGALoader to walk past it.

## Step 6. Detect and program

```sh
make detect    # should report idcode 0x23751093, model xc7k480t
make program   # ~35-60 s for an 18 MB bitstream at 6 MHz TCK
```

`make detect` runs at 500 kHz requested TCK (openFPGALoader maps this to 750 kHz real). `make program` runs at 6 MHz. Both targets have a 10x retry loop, but after the descriptor-aware alt-setting patch the normal path should succeed on attempt 1.

Success markers:
- `make detect` → block showing `idcode 0x23751093  model xc7k480t  irlength 6`.
- `make program` → final status includes `done 1`. `done 1` = `CONFIG_DONE` pin asserted = FPGA is running the bitstream.
- Seeing `USB alternate interface 1 not present; keeping current setting` is expected for this DLC10 firmware and means the local XPCU patch is active.

Verified working state from this scaffold:

```text
USB alternate interface 1 not present; keeping current setting
FX2 version:    fc08
CPLD version:   feff
Const0 version: b503
Const1 version: 0400
Const2 version: 0d20
status 43 connected: yes
Jtag frequency : requested 500000 Hz -> real 750000 Hz
index 0:
        idcode 0x23751093
        manufacturer xilinx
        family kintex7
        model  xc7k480t
        irlength 6
```

`make program` has also been verified to load `build/blink.bit` fully at 6 MHz and finish with `done 1`.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `error: api.github.com … Timeout` during `nix develop` | Some ISPs/firewalls block `api.github.com` specifically while leaving `github.com` reachable. | Use `git+https://` instead of `github:` URI scheme in flake inputs. Already done in this scaffold. |
| `error: Package 'fpga-as-0.0.1' … not available on the requested hostPlatform` | Upstream openXC7 devShell pulls `fpga-assembler` which is Linux-only. | Use the custom devShell in this scaffold (drops fpga-assembler). |
| `ModuleNotFoundError: No module named 'fasm'` from `fasm2frames` | `PYTHONPATH` site-packages paths concatenated without `:` separator. | The scaffold's flake adds the trailing `:` per path. |
| openFPGALoader: `xilinx_pc not found` or no `xilinx_*` in `--list-cables` | nixpkgs ships openFPGALoader 0.12.1 which has no XPCU driver. | The scaffold overrides openfpgaloader to build from master. |
| openFPGALoader: `Error: fail to open /var/empty/Xilinx/…/xusb_xp2.hex` | Cable needs firmware loaded into FX2 RAM. | `make fetch-firmware` (already wired into `detect`/`program` deps). |
| `FX2 read error: LIBUSB_ERROR_OVERFLOW` | macOS libusb requires host buffer ≥ endpoint wMaxPacketSize for bulk reads; XPCU driver does 4-byte reads. | `patches/openfpgaloader-fx2-macos-overflow.patch` (in scaffold). |
| `unable to select alternate interface 1: LIBUSB_ERROR_OTHER` | openFPGALoader tried to select alt setting 1, but this DLC10 firmware exposes only alt setting 0 after re-enumeration. | Confirm `patches/openfpgaloader-xpcu-skip-missing-alt.patch` is applied and rebuild with `nix develop --command openFPGALoader --version`. |
| `JTAG init failed with: TDO is stuck at 0` | Target FPGA unpowered, JTAG header wired wrong, or XPCU USB state wedged after an earlier failed attempt. | (a) Power-cycle the card; verify cable LED goes green. (b) Unplug/replug the USB cable. (c) Confirm patches applied. |
| `JTAG init failed with: Unknown device with IDCODE: 0x10931093` | Inspur system CPLD in chain not in openFPGALoader DB. | Add `--misc-device 0x10931093,8,inspur_cpld` (already in Makefile). |
| `Error: more than one FPGA found, Use --index-chain to force selection` | Chain-walk reports the FPGA 2–3× (artifact of the unknown-device declaration). | `--index-chain 0` (already in Makefile). |
| `Error: no device found` immediately after a failed USB operation | macOS can drop or wedge the FX2 after a timed-out control transfer. | Physical USB unplug/replug is the reliable recovery. `scripts/xpcu_reset.py` is only best-effort. |
| LEDs stay dark after `done 1` | (a) Active-low polarity, (b) clock not running, (c) wrong pin mapping. | Flash `assign led = 3'b101;` static pattern to disambiguate. If LEDs match the alternating pattern → polarity OK, clock OK, pins OK. If all same state → re-check XDC against the actual board silkscreen. |

## XPCU descriptor probe

Use the local probe when debugging firmware enumeration without running a full JTAG detect:

```sh
nix develop --command python3 scripts/xpcu_descriptor.py
nix develop --command python3 scripts/xpcu_descriptor.py --load-firmware firmware/xusb_xp2.hex
```

Known-good post-firmware output for the DLC10 shows `03fd:0008`, one interface, one alternate setting (`bAlternateSetting=0`), and bulk endpoints `0x02` OUT / `0x86` IN. Endpoint `wMaxPacketSize` may show 64 or 512 depending on the active configuration chosen by macOS/libusb; both have worked with the patched driver.

## Reference: pinout (LiteX + TiferKing agree)

| Resource | Pin | IO standard |
|---|---|---|
| 50 MHz clock | `AA28` | LVCMOS18 |
| Reset (active low, not wired) | `R28` | LVCMOS18 |
| LED 0 (red) | `P30` | LVCMOS18 |
| LED 1 (green) | `M30` | LVCMOS18 |
| LED 2 (yellow) | `N30` | LVCMOS18 |

Sources:
- LiteX board file: `litex-hub/litex-boards@6d58ae6b31d80b255de12c2d3f5bfefda4c38b90`
- TiferKing reverse-eng: `github.com/TiferKing/ypcb_00338_1p1_hack/constraints/ypcb003381p1.xdc`

## How to install this skill locally

```sh
mkdir -p ~/.claude/skills/ypcb-00338
cp skills/ypcb-00338/SKILL.md ~/.claude/skills/ypcb-00338/
```

After that, opening a new Claude Code session in this directory makes the skill discoverable. Trigger it by mentioning the board name, the chip, or the toolchain combo (`YPCB-00338`, `xc7k480t`, `openXC7 on macOS`, etc.).
