#!/usr/bin/env python3
"""Fetch the 20H392 donor kernelcache and check the published SHA-256.

The IPSW URL is board.toml [ipsw]. This does not download the whole archive:
scripts/extract-ios-userland.py reads one zip member with HTTP ranges. The
member is an IM4P container. lzfse (pip install lzfse) decompresses it. A
28-byte FAT header is removed when that leaves the Mach-O whose hash is the
one in docs/BUILD-BASELINE-20261029.md.

Nothing from the IPSW is written into git.
"""
import argparse
import hashlib
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def der_items(buf: bytes):
    """Load the DER walker from scripts/extract-ios-userland.py (hyphenated name)."""
    import importlib.util
    path = ROOT / 'scripts/extract-ios-userland.py'
    spec = importlib.util.spec_from_file_location('extract_ios_userland', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.der_items(buf)

DONOR_SHA256 = '2ec297bac95bcba01046fd0148e97e7e5885c05a6c18827f39f534ba375c1221'
DEFAULT_URL = (
    'https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77006/'
    '1158E502-D76D-4226-AA06-ED5E30CD1111/'
    'iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw'
)
MEMBER = 'kernelcache.release.iphone10b'


def im4p_payload(data: bytes) -> bytes:
    if not data or data[0] != 0x30:
        raise SystemExit('kernelcache member is not a DER IM4P')
    body = next(der_items(data), (None, None, 0))[1]
    if body is None:
        raise SystemExit('truncated IM4P sequence')
    items = list(der_items(body))
    if not items or items[0][1] != b'IM4P':
        raise SystemExit('DER payload is not IM4P')
    for tag, value, _declared in items:
        if tag == 0x04:
            return value
    raise SystemExit('IM4P has no octet string')


def thin_fat(data: bytes) -> bytes:
    if data[:4] not in (b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca'):
        return data
    endian = '>' if data[:4] == b'\xca\xfe\xba\xbe' else '<'
    nfat = struct.unpack(endian + 'I', data[4:8])[0]
    if nfat != 1:
        raise SystemExit(f'FAT kernelcache has {nfat} slices; expected 1')
    _cpu, _sub, offset, size, _align = struct.unpack(endian + 'iIIII', data[8:28])
    if offset != 28:
        raise SystemExit(f'FAT slice offset is {offset}, the recorded header is 28 bytes')
    return data[offset:offset + size]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ipsw', default=DEFAULT_URL,
                        help='IPSW URL or a local .ipsw path')
    parser.add_argument('--member', default=MEMBER)
    parser.add_argument('--out', type=Path, default=ROOT / 'build/donor/kernelcache.macho')
    parser.add_argument('--cache', type=Path, default=ROOT / 'build/donor/ipsw')
    args = parser.parse_args()
    try:
        import lzfse
    except ImportError:
        print('pip install lzfse  (the IM4P payload is LZFSE-compressed)', file=sys.stderr)
        return 2
    args.cache.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [sys.executable, str(ROOT / 'scripts/extract-ios-userland.py'), args.ipsw,
         '-o', str(args.cache), '-m', args.member],
        check=True)
    member = args.cache / args.member
    if not member.is_file():
        # The extractor keeps a leading directory when the zip has one.
        found = list(args.cache.rglob(Path(args.member).name))
        if len(found) != 1:
            raise SystemExit(f'extracted member not found under {args.cache}')
        member = found[0]
    payload = im4p_payload(member.read_bytes())
    if payload[:4] == b'bvx2' or payload[:3] == b'bvx':
        payload = lzfse.decompress(payload)
    macho = thin_fat(payload)
    digest = hashlib.sha256(macho).hexdigest()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(macho)
    print(f'wrote {args.out} ({len(macho)} bytes) sha256 {digest}')
    if digest != DONOR_SHA256:
        print(f'hash != recorded donor {DONOR_SHA256}', file=sys.stderr)
        return 1
    print('donor hash matches docs/BUILD-BASELINE-20261029.md')
    return 0


if __name__ == '__main__':
    sys.exit(main())
