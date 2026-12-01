#!/usr/bin/env bash
# Build the 0x70-byte BootShim used in front of the 3 MiB kebab FV.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
OUT=${1:-build/firmware/BootShim.bin}
FD_BASE=${FD_BASE:-0x9fc00000}
FD_SIZE=${FD_SIZE:-0x300000}
CLANG=${CLANG:-clang}
OBJCOPY=${OBJCOPY:-llvm-objcopy}
command -v "$CLANG" >/dev/null
command -v "$OBJCOPY" >/dev/null
mkdir -p "$(dirname "$OUT")" build/firmware
OBJ=build/firmware/BootShim.o
"$CLANG" --target=aarch64-linux-gnu -c firmware/bootshim/BootShim.S -o "$OBJ" \
  -DREQUIRES_KERNEL_HEADER=1 -DFD_BASE="$FD_BASE" -DFD_SIZE="$FD_SIZE"
"$OBJCOPY" -O binary "$OBJ" "$OUT"
python3 - "$OUT" "$OBJ" "$FD_BASE" "$FD_SIZE" <<'PY'
import struct, subprocess, sys
path, obj, base_s, size_s = sys.argv[1:]
base, size = int(base_s, 16), int(size_s, 16)
blob = open(path, 'rb').read()
if len(blob) != 0x70:
    raise SystemExit(f'BootShim is {len(blob)} bytes, the kebab image uses 0x70')
if blob[56:64] != b'ARM\x64\x00\x00\x00\x00':
    raise SystemExit(f'ARM64 magic mismatch: {blob[56:64]!r}')
got = struct.unpack_from('<QQ', blob, 8)
if got != (base, size):
    raise SystemExit(f'header base/size {tuple(hex(v) for v in got)} != {(hex(base), hex(size))}')
nm = subprocess.check_output(['llvm-nm', '-n', obj], text=True)
payload = next(int(line.split()[0], 16) for line in nm.splitlines() if line.endswith(' _Payload'))
if payload != len(blob):
    raise SystemExit(f'_Payload at {payload:#x}, shim length {len(blob):#x}; a literal pool follows the label')
print(f'BootShim {path} ({len(blob)} bytes), FD {base:#x}+{size:#x}')
PY
