#!/usr/bin/env python3
"""Assemble a kebab Android boot image without a pre-existing template.

Layout recorded in docs/FIRMWARE.md and GFander/kebab-UEFI BootManager.c:

    0x000000  Android boot header v0, page 0x1000
    0x001000  BootShim (0x70) + SILICIUM_UEFI.fd
    0x800000  UniXNU payload (FAT volume or XNUPAY01 container)
    0x6000000 total (96 MiB)

The payload is not the Android ramdisk. ABL loads the kernel section; the
firmware reads the payload from this fixed offset of the boot partition.
An optional stock image can donate the AVB footer at 0x5FFFFC0, which the
published BootManager says must be left in place on images that have one.
"""
import argparse
import hashlib
import struct
import sys
from pathlib import Path

PAGE = 0x1000
PAYLOAD_OFFSET = 0x800000
IMAGE_SIZE = 0x6000000
AVB_FOOTER = 0x5FFFFC0
KERNEL_ADDR = 0x8000
TAGS_ADDR = 0x01E00000


def boot_header(kernel_size: int) -> bytes:
    header = bytearray(PAGE)
    header[0:8] = b'ANDROID!'
    struct.pack_into('<10I', header, 8,
                     kernel_size, KERNEL_ADDR,
                     0, 0,            # ramdisk_size, ramdisk_addr
                     0, 0,            # second_size, second_addr
                     TAGS_ADDR, PAGE,
                     0, 0)            # header_version, os_version
    return bytes(header)


def assemble(shim: bytes, firmware: bytes, payload: bytes, footer: bytes | None) -> bytes:
    if len(shim) != 0x70:
        raise SystemExit(f'shim is {len(shim)} bytes; kebab uses 0x70')
    kernel = shim + firmware
    kernel_pages = (len(kernel) + PAGE - 1) // PAGE * PAGE
    if PAGE + kernel_pages > PAYLOAD_OFFSET:
        raise SystemExit('kernel section overlaps the payload at 0x800000')
    if PAYLOAD_OFFSET + len(payload) > IMAGE_SIZE:
        raise SystemExit('payload does not fit in the 96 MiB image')
    if footer is not None:
        if len(footer) != IMAGE_SIZE - AVB_FOOTER:
            raise SystemExit('AVB footer slice has the wrong length')
        if PAYLOAD_OFFSET + len(payload) > AVB_FOOTER:
            raise SystemExit('payload overlaps the AVB footer')
    image = bytearray(IMAGE_SIZE)
    image[:PAGE] = boot_header(len(kernel))
    image[PAGE:PAGE + len(kernel)] = kernel
    image[PAYLOAD_OFFSET:PAYLOAD_OFFSET + len(payload)] = payload
    if footer is not None:
        image[AVB_FOOTER:] = footer
    return bytes(image)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--shim', type=Path, required=True)
    parser.add_argument('--fd', type=Path, required=True)
    parser.add_argument('--payload', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--avb-from', type=Path,
                        help='96 MiB image whose bytes at 0x5FFFFC0 are copied in as the AVB footer')
    args = parser.parse_args()
    shim = args.shim.read_bytes()
    firmware = args.fd.read_bytes()
    payload = args.payload.read_bytes()
    footer = None
    if args.avb_from:
        stock = args.avb_from.read_bytes()
        if len(stock) != IMAGE_SIZE or stock[:8] != b'ANDROID!':
            print('AVB source must be a 96 MiB ANDROID! image', file=sys.stderr)
            return 1
        footer = stock[AVB_FOOTER:]
    image = assemble(shim, firmware, payload, footer)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(image)
    digest = hashlib.sha256(image).hexdigest()
    kernel_size = len(shim) + len(firmware)
    print(f'wrote {args.out} ({len(image)} bytes)')
    print(f'  kernel {kernel_size:#x} at 0x{PAGE:x} (shim {len(shim):#x} + fd {len(firmware):#x})')
    print(f'  payload {len(payload):#x} at 0x{PAYLOAD_OFFSET:x}')
    print(f'  sha256 {digest}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
