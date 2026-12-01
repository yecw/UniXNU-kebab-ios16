#!/usr/bin/env python3
"""Build the 64 MiB FAT payload DarwinBoot reads at boot_b offset 0x800000.

File layout matches UniXNU scripts/unixnu/payload.py for a format-1 board:
EFI/UniXNU/unixnu.toml and EFI/UniXNU/Payloads/kernel.macho plus the ADT
from scripts/make-kebab-adt.py. mtools writes the volume, so it is not mounted.

The platform seed is not stored in the repository. Pass --unique-chip-id
or set UNIXNU_UNIQUE_CHIP_ID.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EPOCH = 315532800


def run(cmd, env=None):
    result = subprocess.run(cmd, env=env, text=True, capture_output=True)
    if result.returncode != 0:
        sys.stderr.write(result.stdout)
        sys.stderr.write(result.stderr)
        raise SystemExit(f'command failed: {cmd[0]}')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--kernel', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--unique-chip-id',
                        default=os.environ.get('UNIXNU_UNIQUE_CHIP_ID'))
    parser.add_argument('--board', type=Path, default=ROOT / 'board.toml')
    args = parser.parse_args()
    if not args.unique_chip_id:
        print('pass --unique-chip-id or UNIXNU_UNIQUE_CHIP_ID (not stored in the repo)',
              file=sys.stderr)
        return 2
    for tool in ('mformat', 'mcopy'):
        if shutil.which(tool) is None:
            print(f'{tool} is required (mtools)', file=sys.stderr)
            return 2
    if not args.kernel.is_file():
        print(f'kernel not found: {args.kernel}', file=sys.stderr)
        return 2
    board = tomllib.loads(args.board.read_text())
    payload = board['payload']
    adt = payload['adt']
    arguments = payload['kernel_args']
    line = ' '.join(arguments)
    if len(line) > 1000:
        print(f'kernel command line is {len(line)} bytes; DarwinBoot allows 1000', file=sys.stderr)
        return 2
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='kebab-payload-') as scratch:
        stage = Path(scratch) / 'stage'
        payloads = stage / 'EFI/UniXNU/Payloads'
        payloads.mkdir(parents=True)
        shutil.copyfile(args.kernel, payloads / 'kernel.macho')
        adt_out = payloads / 'kernel.macho.adt'
        command = [
            sys.executable, str(ROOT / 'scripts/make-kebab-adt.py'),
            '--output', str(adt_out),
            '--dram-size', str(payload['dram_size']),
            '--owned-memory-size', str(adt['owned_memory_size']),
            '--chip-id', str(adt['chip_id']),
            '--unique-chip-id', args.unique_chip_id,
            '--cpu-regs', str(adt['cpu_regs']),
        ]
        if adt.get('iphone_identity'):
            command.append('--iphone-identity')
        run(command)
        title = payload.get('title', 'UniXNU')
        config = (
            f'version = 1\n[boot]\ntimeout = {payload.get("timeout", 3)}\n'
            f'default = "xnu"\n[kits]\nautoload = false\n'
            f'[[entry]]\nid = "xnu"\ntitle = "{title}"\ntype = "xnu"\n'
            f'path = "Payloads/kernel.macho"\nargs = "{line}"\n'
            '[[entry]]\nid = "reset"\ntitle = "Restart"\ntype = "action"\naction = "reset"\n'
            '[[entry]]\nid = "shutdown"\ntitle = "Power off"\ntype = "action"\naction = "shutdown"\n'
        )
        (stage / 'EFI/UniXNU/unixnu.toml').write_text(config)
        for path in [stage, *stage.rglob('*')]:
            os.utime(path, (EPOCH, EPOCH))
        size_mib = int(payload.get('size_mib', 64))
        label = str(payload.get('volume', 'KEBABESP'))[:11]
        sectors = size_mib * 2048
        image = Path(scratch) / 'payload.img'
        env = dict(os.environ, MTOOLS_SKIP_CHECK='1', TZ='UTC')
        run(['mformat', '-C', '-F', '-T', str(sectors), '-v', label, '-N', '53484e47',
             '-i', str(image), '::'], env)
        for entry in sorted(stage.iterdir()):
            run(['mcopy', '-i', str(image), '-s', '-Q', '-m', str(entry), '::/'], env)
        shutil.copyfile(image, args.out)
    print(f'payload {args.out} ({args.out.stat().st_size} bytes)')
    print(f'kernel args: {line}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
