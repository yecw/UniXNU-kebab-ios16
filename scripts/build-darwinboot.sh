#!/usr/bin/env bash
# Fetch yecw/DarwinBoot and build DarwinBoot.efi. Does not replace the pinned PE32.
#
# The comparison is in docs/DARWINBOOT-YECW.md. The built file is not a drop-in
# for Platforms/OnePlus/kebabPkg/UniXNU/DarwinBoot.efi.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
DARWINBOOT_GIT=https://github.com/yecw/DarwinBoot.git
DARWINBOOT_COMMIT=5243c68ec332a227fe3680cd5da6d5a0e127035c
UNIXNU_GIT=https://github.com/UniXNU/UniXNU.git
UNIXNU_COMMIT=47657585ad2b357de7d544e7bd94057d0cef6c13
PINNED_SHA256=edecb31a2b9aa956500fb7ccb956568efab23c904bf66a0911fed05b07c0b96c
MU=${MU:-$ROOT/.cache/firmware/Mu-Silicium}
SRC=$ROOT/.cache/darwinboot/src
UNIXNU=$ROOT/.cache/darwinboot/UniXNU

if [ ! -x "$MU/Mu_Basecore/BaseTools/BinWrappers/PosixLike/build" ]; then
  echo "Mu BaseTools are not built. Run scripts/prepare-firmware.sh first, or set MU=." >&2
  exit 2
fi

mkdir -p "$ROOT/.cache/darwinboot"
if [ ! -d "$SRC/.git" ]; then
  git clone --depth 1 "$DARWINBOOT_GIT" "$SRC"
fi
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$DARWINBOOT_COMMIT" ]; then
  git -C "$SRC" fetch origin "$DARWINBOOT_COMMIT"
  git -C "$SRC" checkout --detach "$DARWINBOOT_COMMIT"
fi
if [ ! -d "$UNIXNU/.git" ]; then
  git clone --depth 1 --filter=blob:none --sparse "$UNIXNU_GIT" "$UNIXNU"
  git -C "$UNIXNU" sparse-checkout set package/UniXNUPkg
fi
if [ "$(git -C "$UNIXNU" rev-parse HEAD)" != "$UNIXNU_COMMIT" ]; then
  git -C "$UNIXNU" fetch origin "$UNIXNU_COMMIT"
  git -C "$UNIXNU" checkout --detach "$UNIXNU_COMMIT"
fi

BIN="$HOME/.local/share/kebab-fw-bin"
mkdir -p "$BIN"
ln -sfn "$(command -v python3)" "$BIN/python"
export EDK_TOOLS_PATH="$MU/Mu_Basecore/BaseTools"
export EDK_TOOLS_BIN="$EDK_TOOLS_PATH/Bin/Mu-Basetools_extdep/Linux-x86"
export PATH="$BIN:$EDK_TOOLS_BIN:$EDK_TOOLS_PATH/BinWrappers/PosixLike:$EDK_TOOLS_PATH/Bin/mu_nasm_extdep/Linux-x86-64:/usr/lib/llvm-18/bin:$PATH"
export WORKSPACE="$MU"
export PACKAGES_PATH="$MU:$MU/Mu_Basecore:$SRC:$UNIXNU/package"
cd "$MU"
build -p DarwinBootPkg/DarwinBoot.dsc -m DarwinBootPkg/Driver/DarwinBoot.inf \
  -a AARCH64 -t CLANGPDB -b DEBUG -n "$(nproc)"
EFI="$MU/build/DarwinBoot/DEBUG_CLANGPDB/AARCH64/DarwinBoot.efi"
mkdir -p "$ROOT/build/firmware"
cp "$EFI" "$ROOT/build/firmware/DarwinBoot-yecw.efi"
python3 - "$ROOT/build/firmware/DarwinBoot-yecw.efi" "$PINNED_SHA256" "$DARWINBOOT_COMMIT" <<'PY'
import hashlib, sys
from pathlib import Path
built = Path(sys.argv[1]).read_bytes()
pinned_sha = sys.argv[2]
digest = hashlib.sha256(built).hexdigest()
print(f'yecw DarwinBoot {sys.argv[3]}')
print(f'built {len(built)} bytes sha256 {digest}')
print(f'pinned DarwinBoot.efi sha256 {pinned_sha} (26112 bytes)')
if digest == pinned_sha:
    print('drop-in: yes, byte identical')
else:
    print('drop-in: no')
    print('see docs/DARWINBOOT-YECW.md')
PY
