{
  description = "Inspur YPCB-00338 (xc7k480t) blink via openXC7 on macOS arm64";

  inputs = {
    openxc7.url = "git+https://github.com/openXC7/toolchain-nix";
    nixpkgs.follows = "openxc7/nixpkgs";
  };

  outputs = { self, openxc7, nixpkgs, ... }:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "aarch64-darwin"
        "x86_64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
    in {
      # Custom devShell built on top of openXC7's packages.
      # We drop fpga-assembler (meta.platforms is Linux-only on
      # aarch64-darwin, blocks evaluation) and ghdl/yosys-ghdl
      # (we don't use VHDL). Everything else mirrors the upstream
      # openXC7 devShell, including its shellHook env vars so the
      # Makefile's NEXTPNR_XILINX_PYTHON_DIR / PRJXRAY_DB_DIR / PYPY3
      # references resolve identically.
      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          ox = openxc7.packages.${system};
          # Trailing ':' is the PATH separator — without it the concatenated
          # paths run together into one malformed entry and Python can't
          # find e.g. the fasm module.
          pyPkg = p: "${p}/lib/python3.12/site-packages/:";

          # nixpkgs ships openFPGALoader 0.12.1 which has NO Xilinx
          # Platform Cable USB II driver (MODE_XPCU was added later, in
          # master commit db92a5a). Our cable enumerates as 0x03fd:0x0013
          # which is the exact VID:PID the driver matches. Build from a
          # pinned master commit until a release ships with it.
          openfpgaloader-xpcu = pkgs.openfpgaloader.overrideAttrs (old: {
            version = "git-be5de3c";
            src = pkgs.fetchFromGitHub {
              owner = "trabucayre";
              repo = "openFPGALoader";
              rev = "be5de3c59667a73df810a6791b68ed71ef4a0212";
              hash = "sha256-F8yddHA4yTGJCMZmtv/Adhts0Dv2yv8yfdI+73dKS1k=";
            };
            # On macOS, libusb_bulk_transfer returns LIBUSB_ERROR_OVERFLOW
            # when the host buffer is smaller than the bulk endpoint's
            # wMaxPacketSize (512 B). This breaks the XPCU driver's 4-byte
            # IDCODE reads. Patch fx2_ll.cpp to bounce small reads through
            # a 512 B stack buffer.
            patches = (old.patches or []) ++ [
              ./patches/openfpgaloader-fx2-macos-overflow.patch
            ];
          });
        in {
          default = pkgs.mkShell {
            buildInputs = [
              ox.nextpnr-xilinx
              ox.prjxray
              ox.fasm
              pkgs.yosys
              openfpgaloader-xpcu
              pkgs.pypy310
              pkgs.python312Packages.pyyaml
              pkgs.python312Packages.textx
              pkgs.python312Packages.simplejson
              pkgs.python312Packages.intervaltree
            ];

            shellHook = ''
              export NEXTPNR_XILINX_DIR=${ox.nextpnr-xilinx}
              export NEXTPNR_XILINX_PYTHON_DIR=${ox.nextpnr-xilinx}/share/nextpnr/python/
              export PRJXRAY_DB_DIR=${ox.nextpnr-xilinx}/share/nextpnr/external/prjxray-db
              export PRJXRAY_PYTHON_DIR=${ox.prjxray}/usr/share/python3/
              export PYTHONPATH=$PYTHONPATH:$PRJXRAY_PYTHON_DIR:${pyPkg ox.fasm}${pyPkg pkgs.python312Packages.textx}${pyPkg pkgs.python312Packages.arpeggio}${pyPkg pkgs.python312Packages.pyyaml}${pyPkg pkgs.python312Packages.simplejson}${pyPkg pkgs.python312Packages.intervaltree}${pyPkg pkgs.python312Packages.sortedcontainers}
              export PYPY3=${pkgs.pypy310}/bin/pypy3.10
            '';
          };
        });
    };
}
