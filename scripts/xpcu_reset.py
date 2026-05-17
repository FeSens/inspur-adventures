#!/usr/bin/env python3
"""
Reset the Xilinx Platform Cable USB II via libusb_reset_device.

The XPCU's macOS USB endpoint occasionally wedges after a failed
control transfer (LIBUSB_ERROR_TIMEOUT on XPCU_CMD_GPIO_TRANSFER).
Once wedged, no openFPGALoader invocation recovers — even after
firmware reload — until the device is re-enumerated. libusb_reset_device
triggers re-enumeration without a physical unplug.

Tries both the pre-firmware (0x03fd:0x0013) and post-firmware
(0x03fd:0x0008) PIDs. Exits 0 if a reset was issued, 1 if no cable
was found, 2 on libusb error. Resetting an already-healthy cable is
harmless — it just briefly re-enumerates.
"""

import ctypes
import ctypes.util
import os
import sys
import time

LIBUSB_PATHS = [
    os.environ.get("LIBUSB_DYLIB", ""),
    ctypes.util.find_library("usb-1.0") or "",
    "/nix/store/40ms9lzbmrwhx47w1m3ivd37nw9bi2dw-libusb-1.0.27/lib/libusb-1.0.dylib",
    "/opt/homebrew/lib/libusb-1.0.dylib",
    "/usr/local/lib/libusb-1.0.dylib",
]


def load_libusb():
    for path in LIBUSB_PATHS:
        if not path:
            continue
        try:
            return ctypes.CDLL(path)
        except OSError:
            continue
    # Last-ditch: search the nix store for any libusb-1.0.dylib
    import glob
    for p in glob.glob("/nix/store/*libusb-1.0*/lib/libusb-1.0.dylib"):
        try:
            return ctypes.CDLL(p)
        except OSError:
            continue
    sys.stderr.write("xpcu_reset: cannot locate libusb-1.0.dylib\n")
    sys.exit(2)


def main():
    lib = load_libusb()
    lib.libusb_open_device_with_vid_pid.restype = ctypes.c_void_p
    lib.libusb_open_device_with_vid_pid.argtypes = [ctypes.c_void_p, ctypes.c_uint16, ctypes.c_uint16]
    lib.libusb_reset_device.restype = ctypes.c_int
    lib.libusb_reset_device.argtypes = [ctypes.c_void_p]
    lib.libusb_close.restype = None
    lib.libusb_close.argtypes = [ctypes.c_void_p]
    lib.libusb_init.restype = ctypes.c_int
    lib.libusb_init.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
    lib.libusb_exit.restype = None
    lib.libusb_exit.argtypes = [ctypes.c_void_p]
    lib.libusb_error_name.restype = ctypes.c_char_p
    lib.libusb_error_name.argtypes = [ctypes.c_int]

    ctx = ctypes.c_void_p()
    if lib.libusb_init(ctypes.byref(ctx)) < 0:
        sys.stderr.write("xpcu_reset: libusb_init failed\n")
        sys.exit(2)

    reset_count = 0
    for vid, pid, label in [
        (0x03fd, 0x0013, "pre-firmware"),
        (0x03fd, 0x0008, "post-firmware"),
    ]:
        handle = lib.libusb_open_device_with_vid_pid(ctx, vid, pid)
        if not handle:
            continue
        rc = lib.libusb_reset_device(handle)
        if rc == 0:
            sys.stderr.write(f"xpcu_reset: reset {label} cable {vid:04x}:{pid:04x}\n")
            reset_count += 1
        else:
            err = lib.libusb_error_name(rc).decode("ascii", "replace")
            sys.stderr.write(f"xpcu_reset: reset_device failed on {label}: {err}\n")
        lib.libusb_close(handle)

    lib.libusb_exit(ctx)

    if reset_count == 0:
        sys.stderr.write("xpcu_reset: no XPCU cable found on USB\n")
        sys.exit(1)

    # Give the device a moment to come back after re-enumeration.
    time.sleep(1.0)


if __name__ == "__main__":
    main()
