{
  description = "Inspur YPCB-00338 (xc7k480t) blink via openXC7 on macOS arm64";

  inputs = {
    # Use git+https rather than the `github:` URI scheme so Nix clones
    # over plain git instead of hitting api.github.com (which has been
    # timing out from this network).
    openxc7.url = "git+https://github.com/openXC7/toolchain-nix";
  };

  outputs = { self, openxc7, ... }: {
    # Re-export the openXC7 dev shell for every supported system.
    # openXC7's flake uses the legacy `devShell.<system>` output; modern
    # Nix expects `devShells.<system>.default`, so we wrap.
    # `nix develop` from this directory gives: yosys, nextpnr-xilinx,
    # prjxray, fasm, fpga-assembler, openfpgaloader, pypy3 + python deps,
    # and the env vars NEXTPNR_XILINX_DIR / PRJXRAY_DB_DIR / PYPY3.
    devShells = builtins.mapAttrs
      (system: shell: { default = shell; })
      openxc7.devShell;
  };
}
