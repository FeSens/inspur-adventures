#!/usr/bin/env python3
"""Dump the XPCU's USB configuration descriptor via libusb.

The Adapt docs claim the cable needs alt setting 1 to accept bulk
commands. macOS's IOKit refuses to switch to alt 1 with kIOReturnNotFound,
so either alt 1 doesn't exist in the firmware on this cable, or
IOKit's view is incomplete. This script reads the raw descriptor
to settle the question without relying on IOKit's caches.
"""

import ctypes
import ctypes.util
import argparse
import glob
import os
import sys
import time


def find_libusb():
    for path in (
        os.environ.get("LIBUSB_DYLIB", ""),
        ctypes.util.find_library("usb-1.0") or "",
        *glob.glob("/nix/store/*libusb-1.0*/lib/libusb-1.0.dylib"),
        "/opt/homebrew/lib/libusb-1.0.dylib",
    ):
        if path:
            try:
                return ctypes.CDLL(path)
            except OSError:
                pass
    sys.exit("libusb not found")


lib = find_libusb()
lib.libusb_init.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
lib.libusb_exit.argtypes = [ctypes.c_void_p]
lib.libusb_open_device_with_vid_pid.restype = ctypes.c_void_p
lib.libusb_open_device_with_vid_pid.argtypes = [ctypes.c_void_p, ctypes.c_uint16, ctypes.c_uint16]
lib.libusb_get_device.restype = ctypes.c_void_p
lib.libusb_get_device.argtypes = [ctypes.c_void_p]
lib.libusb_get_active_config_descriptor.restype = ctypes.c_int
lib.libusb_get_active_config_descriptor.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p)]
lib.libusb_get_config_descriptor.restype = ctypes.c_int
lib.libusb_get_config_descriptor.argtypes = [ctypes.c_void_p, ctypes.c_uint8, ctypes.POINTER(ctypes.c_void_p)]
lib.libusb_free_config_descriptor.argtypes = [ctypes.c_void_p]
lib.libusb_close.argtypes = [ctypes.c_void_p]
lib.libusb_claim_interface.argtypes = [ctypes.c_void_p, ctypes.c_int]
lib.libusb_release_interface.argtypes = [ctypes.c_void_p, ctypes.c_int]
lib.libusb_control_transfer.restype = ctypes.c_int
lib.libusb_control_transfer.argtypes = [
    ctypes.c_void_p,
    ctypes.c_uint8,
    ctypes.c_uint8,
    ctypes.c_uint16,
    ctypes.c_uint16,
    ctypes.POINTER(ctypes.c_uint8),
    ctypes.c_uint16,
    ctypes.c_uint,
]
lib.libusb_error_name.restype = ctypes.c_char_p
lib.libusb_error_name.argtypes = [ctypes.c_int]


class CDESC(ctypes.Structure):
    _fields_ = [
        ("bLength", ctypes.c_uint8),
        ("bDescriptorType", ctypes.c_uint8),
        ("wTotalLength", ctypes.c_uint16),
        ("bNumInterfaces", ctypes.c_uint8),
        ("bConfigurationValue", ctypes.c_uint8),
        ("iConfiguration", ctypes.c_uint8),
        ("bmAttributes", ctypes.c_uint8),
        ("MaxPower", ctypes.c_uint8),
        ("interface", ctypes.c_void_p),
        ("extra", ctypes.c_void_p),
        ("extra_length", ctypes.c_int),
    ]


class IFACE(ctypes.Structure):
    _fields_ = [
        ("altsetting", ctypes.c_void_p),
        ("num_altsetting", ctypes.c_int),
    ]


class IFACE_DESC(ctypes.Structure):
    _pack_ = 0  # natural alignment; matches libusb's struct
    _fields_ = [
        ("bLength", ctypes.c_uint8),
        ("bDescriptorType", ctypes.c_uint8),
        ("bInterfaceNumber", ctypes.c_uint8),
        ("bAlternateSetting", ctypes.c_uint8),
        ("bNumEndpoints", ctypes.c_uint8),
        ("bInterfaceClass", ctypes.c_uint8),
        ("bInterfaceSubClass", ctypes.c_uint8),
        ("bInterfaceProtocol", ctypes.c_uint8),
        ("iInterface", ctypes.c_uint8),
        ("endpoint", ctypes.c_void_p),
        ("extra", ctypes.c_void_p),
        ("extra_length", ctypes.c_int),
    ]


class EP_DESC(ctypes.Structure):
    _fields_ = [
        ("bLength", ctypes.c_uint8),
        ("bDescriptorType", ctypes.c_uint8),
        ("bEndpointAddress", ctypes.c_uint8),
        ("bmAttributes", ctypes.c_uint8),
        ("wMaxPacketSize", ctypes.c_uint16),
        ("bInterval", ctypes.c_uint8),
        ("bRefresh", ctypes.c_uint8),
        ("bSynchAddress", ctypes.c_uint8),
        ("extra", ctypes.c_void_p),
        ("extra_length", ctypes.c_int),
    ]


def parse_ihex(path):
    base = 0
    with open(path, "r", encoding="ascii") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            if not line.startswith(":"):
                raise ValueError(f"bad ihex line: {line!r}")
            raw = bytes.fromhex(line[1:])
            size = raw[0]
            addr = (raw[1] << 8) | raw[2]
            rectype = raw[3]
            data = raw[4:4 + size]
            if ((sum(raw) & 0xff) != 0):
                raise ValueError(f"bad checksum at address 0x{addr:04x}")
            if rectype == 0x00:
                yield (base + addr) & 0xffff, data
            elif rectype == 0x01:
                break
            elif rectype == 0x02:
                base = ((data[0] << 8) | data[1]) << 4
            elif rectype == 0x04:
                base = ((data[0] << 8) | data[1]) << 16


def ctrl_out(handle, request, value, payload):
    arr = (ctypes.c_uint8 * len(payload))(*payload)
    rc = lib.libusb_control_transfer(
        handle, 0x40, request, value, 0, arr, len(payload), 1000
    )
    if rc < 0:
        name = lib.libusb_error_name(rc).decode("ascii", "replace")
        raise RuntimeError(f"control out request=0x{request:02x} value=0x{value:04x}: {name}")
    if rc != len(payload):
        raise RuntimeError(f"short control write at 0x{value:04x}: {rc}/{len(payload)}")


def load_firmware(ctx, path):
    handle = lib.libusb_open_device_with_vid_pid(ctx, 0x03fd, 0x0013)
    if not handle:
        print("pre-firmware 03fd:0013 not present; skipping firmware load")
        return
    try:
        lib.libusb_claim_interface(handle, 0)
        ctrl_out(handle, 0xA0, 0xE600, b"\x01")
        for addr, data in parse_ihex(path):
            offset = 0
            while offset < len(data):
                chunk = data[offset:offset + 64]
                ctrl_out(handle, 0xA0, addr + offset, chunk)
                offset += len(chunk)
        ctrl_out(handle, 0xA0, 0xE600, b"\x00")
        print(f"loaded firmware from {path}")
    finally:
        lib.libusb_release_interface(handle, 0)
        lib.libusb_close(handle)
    time.sleep(2.0)


def dump_descriptors(ctx):
    for vid, pid, label in [(0x03fd, 0x0013, "pre-firmware"), (0x03fd, 0x0008, "post-firmware")]:
        h = lib.libusb_open_device_with_vid_pid(ctx, vid, pid)
        if not h:
            print(f"  {label} {vid:04x}:{pid:04x} - not present")
            continue
        print(f"{label} {vid:04x}:{pid:04x}:")
        dev = lib.libusb_get_device(h)
        cfg_ptr = ctypes.c_void_p()
        rc = lib.libusb_get_active_config_descriptor(dev, ctypes.byref(cfg_ptr))
        cfg_source = "active"
        if rc != 0:
            active_rc = rc
            rc = lib.libusb_get_config_descriptor(dev, 0, ctypes.byref(cfg_ptr))
            cfg_source = f"config[0] (active rc={active_rc})"
            if rc != 0:
                print(f"  failed to get config descriptor: rc={rc} active_rc={active_rc}")
                lib.libusb_close(h)
                continue
        cfg = CDESC.from_address(cfg_ptr.value)
        print(f"  descriptor={cfg_source}  bConfigurationValue={cfg.bConfigurationValue}  bNumInterfaces={cfg.bNumInterfaces}")
        for i in range(cfg.bNumInterfaces):
            iface_addr = cfg.interface + i * ctypes.sizeof(IFACE)
            iface = IFACE.from_address(iface_addr)
            print(f"  interface[{i}]  num_altsetting={iface.num_altsetting}")
            for a in range(iface.num_altsetting):
                alt_addr = iface.altsetting + a * ctypes.sizeof(IFACE_DESC)
                alt = IFACE_DESC.from_address(alt_addr)
                print(f"    alt[{a}]  bInterfaceNumber={alt.bInterfaceNumber}  bAlternateSetting={alt.bAlternateSetting}  bNumEndpoints={alt.bNumEndpoints}  class={alt.bInterfaceClass:#x}")
                for e in range(alt.bNumEndpoints):
                    ep_addr = alt.endpoint + e * ctypes.sizeof(EP_DESC)
                    ep = EP_DESC.from_address(ep_addr)
                    direction = "IN" if (ep.bEndpointAddress & 0x80) else "OUT"
                    types = ["control", "isochronous", "bulk", "interrupt"][ep.bmAttributes & 0x03]
                    print(f"      ep[{e}]  addr=0x{ep.bEndpointAddress:02x} ({direction})  type={types}  wMaxPacketSize={ep.wMaxPacketSize}")
        lib.libusb_free_config_descriptor(cfg_ptr)
        lib.libusb_close(h)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--load-firmware", metavar="HEX", help="load xusb_xp2.hex before dumping")
    args = parser.parse_args()

    ctx = ctypes.c_void_p()
    lib.libusb_init(ctypes.byref(ctx))
    if args.load_firmware:
        load_firmware(ctx, args.load_firmware)
    dump_descriptors(ctx)
    lib.libusb_exit(ctx)


if __name__ == "__main__":
    main()
