#!/usr/bin/env python3
"""Check a prelinked kernel against the loader limits in docs/HANDOFF-2026-10-29.md.

    segment count <= 64
    span from the lowest vmaddr to the highest end <= 0x0fe00000
    lowest segment vmaddr has low 25 bits 0x4000
    entry PC lies in __TEXT_EXEC
"""
import argparse
import struct
import sys
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
LC_UNIXTHREAD = 0x5
LC_MAIN = 0x80000028
ARM_THREAD_STATE64 = 6
SPAN_MAX = 0x0FE00000
LOW_MASK = 0x1FFFFFF
LOW_BITS = 0x4000


def parse(blob: bytes):
    if len(blob) < 32 or struct.unpack_from('<I', blob, 0)[0] != MH_MAGIC_64:
        raise SystemExit('not a thin little-endian 64-bit Mach-O (FAT images must be thinned first)')
    ncmds, sizeofcmds = struct.unpack_from('<II', blob, 16)
    offset = 32
    end = 32 + sizeofcmds
    if end > len(blob):
        raise SystemExit('load commands extend past the file')
    segments = []
    entry = None
    for _ in range(ncmds):
        if offset + 8 > end:
            raise SystemExit('truncated load command')
        cmd, cmdsize = struct.unpack_from('<II', blob, offset)
        if cmdsize < 8 or offset + cmdsize > end:
            raise SystemExit('load command size is invalid')
        if cmd == LC_SEGMENT_64 and cmdsize >= 72:
            name = blob[offset + 8:offset + 24].split(b'\0', 1)[0].decode()
            vmaddr, vmsize = struct.unpack_from('<QQ', blob, offset + 24)
            segments.append((name, vmaddr, vmsize))
        elif cmd == LC_UNIXTHREAD and entry is None:
            flavor, count = struct.unpack_from('<II', blob, offset + 8)
            state = offset + 16
            # arm_thread_state64: x[29], fp, lr, sp, pc. pc is uint64 number 32.
            if flavor == ARM_THREAD_STATE64 and count >= 66 and state + 33 * 8 <= offset + cmdsize:
                entry = struct.unpack_from('<Q', blob, state + 32 * 8)[0]
        elif cmd == LC_MAIN and entry is None:
            entryoff = struct.unpack_from('<Q', blob, offset + 8)[0]
            entry = ('main', entryoff)
        offset += cmdsize
    return segments, entry


def evaluate(blob: bytes):
    segments, entry = parse(blob)
    live = [(name, vmaddr, vmsize) for name, vmaddr, vmsize in segments if vmsize]
    errors = []
    if len(segments) > 64:
        errors.append(f'{len(segments)} segments, limit 64')
    if not live:
        errors.append('no non-empty segment')
        return errors
    low = min(vmaddr for _, vmaddr, _ in live)
    high = max(vmaddr + vmsize for _, vmaddr, vmsize in live)
    if high - low > SPAN_MAX:
        errors.append(f'span {high - low:#x} exceeds {SPAN_MAX:#x}')
    if low & LOW_MASK != LOW_BITS:
        errors.append(f'lowest vmaddr {low:#x} low 25 bits are {low & LOW_MASK:#x}, need {LOW_BITS:#x}')
    text = [(vmaddr, vmsize) for name, vmaddr, vmsize in live if name == '__TEXT_EXEC']
    if entry is None:
        errors.append('no LC_UNIXTHREAD or LC_MAIN entry')
    elif isinstance(entry, tuple):
        errors.append('LC_MAIN is not the XNU arm64 entry (expected LC_UNIXTHREAD)')
    elif not any(vmaddr <= entry < vmaddr + vmsize for vmaddr, vmsize in text):
        errors.append(f'entry {entry:#x} is outside __TEXT_EXEC')
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('macho', type=Path)
    args = parser.parse_args()
    errors = evaluate(args.macho.read_bytes())
    if errors:
        print(f'{args.macho}: loader check failed', file=sys.stderr)
        for error in errors:
            print(f'  {error}', file=sys.stderr)
        return 1
    print(f'{args.macho}: loader check passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())
