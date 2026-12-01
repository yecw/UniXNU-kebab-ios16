#!/usr/bin/env bash
# Clone Mu-Silicium at the kebab-UEFI baseline, apply GFander's patches, and build the FV.
#
# Pins and the prebuilt PE32/FAT hashes live in scripts/firmware-inputs.json.
# 9999-worktree.patch references DarwinBoot.efi without adding the file; the
# blob is copied from kebab-UEFI src/ and checked. XnuPayloadBlockIoDxe has
# no published source. Its PE32 is already inside XnuConfigFat12.img, and the
# dsc line that would compile the missing INF is removed in the checkout only.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
CACHE=$ROOT/.cache/firmware
MU=$CACHE/Mu-Silicium
UEFI=$CACHE/kebab-UEFI
PINS=$ROOT/scripts/firmware-inputs.json

python3 - "$PINS" <<'PY'
import json, sys
from pathlib import Path
pins = json.loads(Path(sys.argv[1]).read_text())
Path('/tmp/kebab-fw-pins.env').write_text(
    f"MU_GIT={pins['mu_silicium']['git']}\n"
    f"MU_COMMIT={pins['mu_silicium']['commit']}\n"
    f"UEFI_GIT={pins['kebab_uefi']['git']}\n"
    f"UEFI_COMMIT={pins['kebab_uefi']['commit']}\n"
    f"BINARIES={pins['submodules']['Binaries']}\n"
    f"BASECORE={pins['submodules']['Mu_Basecore']}\n"
)
PY
# shellcheck disable=SC1091
source /tmp/kebab-fw-pins.env
rm -f /tmp/kebab-fw-pins.env

if [ ! -d "$MU/.git" ]; then
  mkdir -p "$CACHE"
  git clone --filter=blob:none --no-checkout "$MU_GIT" "$MU"
fi
if ! git -C "$MU" cat-file -e "$MU_COMMIT^{commit}" 2>/dev/null; then
  git -C "$MU" fetch --depth 1 origin "$MU_COMMIT"
fi
git -C "$MU" checkout --detach "$MU_COMMIT"
echo "Mu-Silicium $(git -C "$MU" rev-parse HEAD)"

if [ ! -d "$UEFI/.git" ]; then
  git clone --depth 1 "$UEFI_GIT" "$UEFI"
fi
git -C "$UEFI" fetch --depth 1 origin "$UEFI_COMMIT"
git -C "$UEFI" checkout --detach "$UEFI_COMMIT"
echo "kebab-UEFI $(git -C "$UEFI" rev-parse HEAD)"

if [ ! -f "$MU/.kebab-uefi-applied" ] || [ "$(cat "$MU/.kebab-uefi-applied")" != "$UEFI_COMMIT" ]; then
  git -C "$MU" reset --hard "$MU_COMMIT"
  git -C "$MU" clean -fdq
  for patch in "$UEFI"/patches/0*.patch; do
    echo "apply $(basename "$patch")"
    git -C "$MU" apply --whitespace=nowarn "$patch"
  done
  python3 - "$UEFI/patches/9999-worktree.patch" "$CACHE/9999-no-dirty.patch" <<'PY'
import sys
from pathlib import Path
text = Path(sys.argv[1]).read_bytes()
parts = text.split(b'\ndiff --git ')
kept = [parts[0]]
for part in parts[1:]:
    path = part.split(b'\n', 1)[0]
    if path in (b'a/Binaries b/Binaries', b'a/Mu_Basecore b/Mu_Basecore'):
        continue
    kept.append(part)
Path(sys.argv[2]).write_bytes(b'\ndiff --git '.join(kept))
PY
  git -C "$MU" apply --binary "$CACHE/9999-no-dirty.patch"
  printf '%s\n' "$UEFI_COMMIT" > "$MU/.kebab-uefi-applied"
fi

# git apply does not move a mode-160000 gitlink, so 0008/0014's Binaries
# updates (a1501e0 -> 6a86d715 -> c88f2796) never reach the index. Check the
# commits out explicitly. BASE.txt and 0014 both name c88f2796.
# Do not use --recursive: Mu_Basecore's libspdm pin pulls a second OpenSSL
# plus its fuzz corpora, which the kebab FV does not compile.
git -C "$MU" submodule sync
git -C "$MU" submodule update --init \
  Binaries Mu_Basecore Common/Mu Common/Mu_OEM_Sample Silicium-ACPI \
  Silicon/Silicium/OpensslPkg/Library/OpensslLib/openssl
git -C "$MU/Mu_Basecore" submodule update --init \
  BaseTools/Source/C/BrotliCompress/brotli \
  MdeModulePkg/Library/BrotliCustomDecompressLib/brotli \
  MdePkg/Library/BaseFdtLib/libfdt
if git -C "$MU/Binaries" cat-file -e "$BINARIES^{commit}" 2>/dev/null; then
  git -C "$MU/Binaries" checkout --detach "$BINARIES"
elif git -C "$MU/Binaries" fetch origin "$BINARIES" && git -C "$MU/Binaries" cat-file -e "$BINARIES^{commit}"; then
  git -C "$MU/Binaries" checkout --detach "$BINARIES"
else
  echo "Binaries $BINARIES is not on Project-Silicium/Device-Binaries." >&2
  echo "0008/0014 record it, and 0014 says the firmware bytes match the previous pin." >&2
  echo "Staying on the Mu commit's gitlink $(git -C "$MU/Binaries" rev-parse HEAD)." >&2
fi
if ! git -C "$MU/Mu_Basecore" cat-file -e "$BASECORE^{commit}" 2>/dev/null; then
  git -C "$MU/Mu_Basecore" fetch origin "$BASECORE"
fi
git -C "$MU/Mu_Basecore" checkout --detach "$BASECORE"
test "$(git -C "$MU/Mu_Basecore" rev-parse HEAD)" = "$BASECORE"

python3 - "$PINS" "$MU" "$UEFI" <<'PY'
import hashlib, json, sys
from pathlib import Path
pins, mu, uefi = json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]), Path(sys.argv[3])
for item in pins['prebuilt']:
    dest = mu / item['path']
    src = uefi / 'src' / item['path']
    if not dest.is_file():
        if not src.is_file():
            raise SystemExit(f'missing {item["path"]} in the patch result and in kebab-UEFI src/')
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(src.read_bytes())
        print(f'copied {item["path"]} from kebab-UEFI src/')
    digest = hashlib.sha256(dest.read_bytes()).hexdigest()
    if digest != item['sha256'] or dest.stat().st_size != item['bytes']:
        raise SystemExit(f'{item["path"]}: sha256 {digest} size {dest.stat().st_size}, expected {item["sha256"]} {item["bytes"]}')
    print(f'ok {item["path"]} {digest}')
driver = mu / 'Silicon/Silicium/SiliciumPkg/Drivers/XnuPayloadBlockIoDxe/XnuPayloadBlockIoDxe.inf'
dsc = mu / 'Platforms/OnePlus/kebabPkg/kebab.dsc'
text = dsc.read_text()
line = '  SiliciumPkg/Drivers/XnuPayloadBlockIoDxe/XnuPayloadBlockIoDxe.inf\n'
if not driver.is_file() and line in text:
    dsc.write_text(text.replace(
        line,
        '  # Omitted here: XnuPayloadBlockIoDxe sources are not in the published tree.\n'
        '  # XNUPAY.EFI is already inside XnuConfigFat12.img.\n',
        1))
    print('dsc: dropped unpublished XnuPayloadBlockIoDxe component')
elif not driver.is_file():
    raise SystemExit('XnuPayloadBlockIoDxe.inf is missing and the dsc line was not found')
PY

bash "$ROOT/scripts/build-firmware.sh" "$MU"
FD="$MU/Build/kebabPkg/DEBUG_CLANGPDB/FV/SILICIUM_UEFI.fd"
if [ ! -f "$FD" ]; then
  FD="$MU/Build/kebabPkg/DEBUG_CLANGPDB/AARCH64/SILICIUM_UEFI.fd"
fi
mkdir -p "$ROOT/build/firmware"
cp "$FD" "$ROOT/build/firmware/SILICIUM_UEFI.fd"
ls -l "$ROOT/build/firmware/SILICIUM_UEFI.fd"
python3 - <<'PY'
from pathlib import Path
data = Path('build/firmware/SILICIUM_UEFI.fd').read_bytes()
if len(data) != 0x300000:
    raise SystemExit(f'FV is {len(data):#x} bytes, expected 0x300000')
print(f'FV 0x{len(data):x} bytes')
PY
