#!/usr/bin/env bash
# From-scratch boot image for the OnePlus 8T iOS 16.7.16 line.
#
#   scripts/build-boot.sh check
#   scripts/build-boot.sh all
#
# Stages: check, shim, fetch-refer, kernel, donor, prelink, payload, firmware, image.
# `all` runs every stage and records which ones could not finish on this host.
# It does not format userdata and it only describes flashing boot_b.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
STATUS=build/boot/status.txt
mkdir -p build/boot

usage() {
  echo "usage: scripts/build-boot.sh check|shim|fetch-refer|kernel|donor|prelink|payload|firmware|darwinboot|image|all" >&2
  exit 2
}

run_stage() {
  local name=$1
  shift
  echo "== $name"
  if "$@"; then
    echo "$name PASS" | tee -a "$STATUS"
    return 0
  else
    local code=$?
    echo "$name FAIL exit $code" | tee -a "$STATUS"
    return "$code"
  fi
}

stage_check() {
  python3 -m py_compile scripts/assemble-bootimg.py scripts/check-loader.py \
    scripts/pack-fat-payload.py scripts/extract-donor-kernelcache.py \
    scripts/pack-xnupay.py scripts/repack-firmware.py
  python3 scripts/test-boot-image.py
}

stage_shim() { bash scripts/build-bootshim.sh build/firmware/BootShim.bin; }

stage_fetch_refer() { bash scripts/fetch-refer.sh; }

stage_kernel() {
  # Applies the ordered series into .cache/xnu-work. Linking is macOS-only.
  if [ "$(uname -s)" != Darwin ]; then
    if ! XNU_PATCH_ONLY=1 bash scripts/build-xnu-16k-kebab.sh; then
      return $?
    fi
    echo "kernel link needs macOS/Xcode; patches are in .cache/xnu-work" >&2
    return 2
  fi
  bash scripts/build-xnu-16k-kebab.sh
}

stage_donor() { python3 scripts/extract-donor-kernelcache.py; }

stage_prelink() {
  if [ ! -f build/xnu/kernel.macho ] || [ ! -f build/donor/kernelcache.macho ]; then
    echo "prelink needs build/xnu/kernel.macho (macOS link) and build/donor/kernelcache.macho" >&2
    return 2
  fi
  mkdir -p build/prelink
  python3 scripts/p1-run/prelink-fix/emit_prelink.py \
    --kernel build/xnu/kernel.macho \
    --prelinked build/donor/kernelcache.macho \
    --root com.apple.filesystems.apfs \
    --root com.apple.driver.AppleMobileFileIntegrity \
    --root com.apple.AppleFSCompression.AppleFSCompressionTypeZlib \
    --slide -0x1effcdc8000 \
    --output build/prelink/prelink.bin
  python3 scripts/check-loader.py build/prelink/prelink.bin
}

stage_payload() {
  local kernel=build/prelink/prelink.bin
  if [ ! -f "$kernel" ]; then
    kernel=build/xnu/kernel.macho
  fi
  if [ ! -f "$kernel" ]; then
    echo "payload needs a kernel or prelink image" >&2
    return 2
  fi
  python3 scripts/pack-fat-payload.py --kernel "$kernel" --out build/payload/payload.img
}

stage_firmware() { bash scripts/prepare-firmware.sh; }

stage_image() {
  if [ ! -f build/firmware/BootShim.bin ] || [ ! -f build/firmware/SILICIUM_UEFI.fd ] || [ ! -f build/payload/payload.img ]; then
    echo "image needs BootShim.bin, SILICIUM_UEFI.fd and payload.img" >&2
    return 2
  fi
  python3 scripts/assemble-bootimg.py \
    --shim build/firmware/BootShim.bin \
    --fd build/firmware/SILICIUM_UEFI.fd \
    --payload build/payload/payload.img \
    --out build/boot/kebab-boot.img
}

stage_all() {
  : > "$STATUS"
  local failed=0
  for stage in check shim fetch-refer kernel donor prelink payload firmware image; do
    if ! run_stage "$stage" stage_"${stage//-/_}"; then
      failed=1
    fi
  done
  echo "status: $STATUS"
  return "$failed"
}

[ $# -eq 1 ] || usage
case $1 in
  check) stage_check ;;
  shim) stage_shim ;;
  fetch-refer) bash scripts/fetch-refer.sh ;;
  kernel) stage_kernel ;;
  donor) stage_donor ;;
  prelink) stage_prelink ;;
  payload) stage_payload ;;
  firmware) bash scripts/prepare-firmware.sh ;;
  darwinboot) bash scripts/build-darwinboot.sh ;;
  image) stage_image ;;
  all) stage_all ;;
  *) usage ;;
esac
