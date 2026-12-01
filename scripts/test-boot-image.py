#!/usr/bin/env python3
"""Host checks for the boot image tools. No device, no IPSW, no firmware tree."""
import hashlib
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load(name):
    import importlib.util
    path = ROOT / 'scripts' / name
    spec = importlib.util.spec_from_file_location(name.replace('.py', '').replace('-', '_'), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


assemble_bootimg = load('assemble-bootimg.py')
check_loader = load('check-loader.py')
pack_xnupay = load('pack-xnupay.py')


def macho(entry=0xFFFFFE0006004000, segments=None):
    if segments is None:
        segments = [('__TEXT_EXEC', entry, 0x4000)]
    header = struct.pack('<IIIIIIII', 0xFEEDFACF, 0x0100000C, 0, 2, len(segments) + 1, 0, 0, 0)
    commands = b''
    for name, vmaddr, vmsize in segments:
        commands += struct.pack('<II16sQQQQIIII', 0x19, 72, name.encode().ljust(16, b'\0'),
                                vmaddr, vmsize, 0, vmsize, 7, 5, 0, 0)
    state = b'\0' * (32 * 8) + struct.pack('<Q', entry) + b'\0' * 8
    thread = struct.pack('<IIII', 0x5, 16 + len(state), 6, len(state) // 4) + state
    commands += thread
    header = struct.pack('<IIIIIIII', 0xFEEDFACF, 0x0100000C, 0, 2,
                         len(segments) + 1, len(commands), 0, 0)
    return header + commands


class BootImageTests(unittest.TestCase):
    def test_shim_is_the_kebab_stub(self):
        with tempfile.TemporaryDirectory() as scratch:
            out = Path(scratch) / 'BootShim.bin'
            subprocess.run(['bash', str(ROOT / 'scripts/build-bootshim.sh'), str(out)],
                           check=True, cwd=ROOT)
            blob = out.read_bytes()
        self.assertEqual(len(blob), 0x70)
        self.assertEqual(blob[56:64], b'ARM\x64\x00\x00\x00\x00')
        self.assertEqual(struct.unpack_from('<QQ', blob, 8), (0x9FC00000, 0x300000))

    def test_assemble_layout(self):
        subprocess.run(['bash', str(ROOT / 'scripts/build-bootshim.sh'),
                        str(ROOT / 'build/firmware/BootShim.bin')], check=True, cwd=ROOT)
        shim = (ROOT / 'build/firmware/BootShim.bin').read_bytes()
        firmware = b'\x5a' * 0x300000
        payload = b'XNUPAY01' + b'\x11' * 100
        image = assemble_bootimg.assemble(shim, firmware, payload, None)
        self.assertEqual(len(image), 0x6000000)
        self.assertEqual(image[:8], b'ANDROID!')
        kernel_size = struct.unpack_from('<I', image, 8)[0]
        self.assertEqual(kernel_size, 0x70 + 0x300000)
        self.assertEqual(image[0x1000:0x1000 + 0x70], shim)
        self.assertEqual(image[0x1070:0x1070 + 16], firmware[:16])
        self.assertEqual(image[0x800000:0x800000 + len(payload)], payload)
        self.assertEqual(struct.unpack_from('<I', image, 16)[0], 0)  # ramdisk_size

    def test_xnupay_round_trip(self):
        kernel = b'\xcf\xfa\xed\xfe' + b'K' * 200
        ramdisk = b'R' * 300
        header = bytearray(pack_xnupay.HEADER)
        kernel_off = pack_xnupay.HEADER
        ramdisk_off = pack_xnupay.align(kernel_off + len(kernel), 0x1000)
        struct.pack_into('<8sII', header, 0, pack_xnupay.MAGIC, 1, pack_xnupay.HEADER)
        struct.pack_into('<Q', header, 16, 1)
        struct.pack_into('<QQ', header, 24, kernel_off, len(kernel))
        struct.pack_into('<QQ', header, 40, ramdisk_off, len(ramdisk))
        struct.pack_into('<I', header, 56, pack_xnupay.crc(kernel))
        struct.pack_into('<I', header, 60, pack_xnupay.crc(ramdisk))
        struct.pack_into('<I', header, 64, pack_xnupay.crc(bytes(header)))
        self.assertEqual(header[:8], b'XNUPAY01')
        self.assertEqual(pack_xnupay.crc(kernel), zlib_crc(kernel))

    def test_loader_accepts_aligned_text(self):
        self.assertEqual(check_loader.evaluate(macho()), [])

    def test_loader_rejects_bad_alignment_and_entry(self):
        bad_align = macho(entry=0xFFFFFE0006000000,
                          segments=[('__TEXT_EXEC', 0xFFFFFE0006000000, 0x4000)])
        self.assertTrue(any('low 25 bits' in error for error in check_loader.evaluate(bad_align)))
        outside = macho(entry=0xFFFFFE0007004000,
                        segments=[('__TEXT_EXEC', 0xFFFFFE0006004000, 0x1000)])
        self.assertTrue(any('outside __TEXT_EXEC' in error for error in check_loader.evaluate(outside)))

    def test_avb_footer_is_kept(self):
        subprocess.run(['bash', str(ROOT / 'scripts/build-bootshim.sh'),
                        str(ROOT / 'build/firmware/BootShim.bin')], check=True, cwd=ROOT)
        shim = (ROOT / 'build/firmware/BootShim.bin').read_bytes()
        firmware = b'\x22' * 64
        payload = b'\x33' * 32
        stock = bytearray(assemble_bootimg.IMAGE_SIZE)
        stock[:8] = b'ANDROID!'
        stock[assemble_bootimg.AVB_FOOTER:] = b'\xab' * (assemble_bootimg.IMAGE_SIZE - assemble_bootimg.AVB_FOOTER)
        image = assemble_bootimg.assemble(shim, firmware, payload, bytes(stock[assemble_bootimg.AVB_FOOTER:]))
        self.assertEqual(image[assemble_bootimg.AVB_FOOTER:], bytes(stock[assemble_bootimg.AVB_FOOTER:]))
        self.assertEqual(hashlib.sha256(image[assemble_bootimg.AVB_FOOTER:]).hexdigest(),
                         hashlib.sha256(bytes(stock[assemble_bootimg.AVB_FOOTER:])).hexdigest())


def zlib_crc(data):
    import zlib
    return zlib.crc32(data) & 0xFFFFFFFF


if __name__ == '__main__':
    unittest.main(verbosity=2)
