#!/usr/bin/env bash
# Adapted from UniXNU/UniXNU scripts/build-firehose.sh.
# Copyright (c) 2026, UniXNU contributors.
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# The previous checkout stored this path as a symlink to
# /Users/luminzhi/UniXNU/UniXNU/scripts/build-firehose.sh. That machine path is
# not part of a clean clone. This file is the script itself.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
# The kernel slice and deployment target follow the selected architecture and OS profiles.
ARCH=${UNIXNU_XNU_ARCH:-arm64}
IOS_VERSION=${UNIXNU_IOS_VERSION:-16.7}
if [ ! -d .cache/libdispatch-work/.git ]; then
  git clone --shared refer/libdispatch .cache/libdispatch-work
fi
python3 - <<'PY'
from pathlib import Path
p = Path('.cache/libdispatch-work/xcodeconfig/libfirehose_kernel.xcconfig')
s = p.read_text()
s = s.replace('$(SDKROOT)/System/Library/Frameworks/Kernel.framework',
              '$(FAKEROOT_DIR)/System/Library/Frameworks/Kernel.framework')
s = s.replace('$(SDKROOT)/usr/local/include', '$(FAKEROOT_DIR)/usr/local/include')
lines = s.splitlines()
for index, line in enumerate(lines):
    if line.startswith('HEADER_SEARCH_PATHS =') and '$(SDKROOT)/usr/include' not in line:
        lines[index] += (' $(SDKROOT)/usr/include $(FAKEROOT_DIR)/usr/local/include'
                         ' $(PROJECT_DIR)/../xnu-work/EXTERNAL_HEADERS')
s = '\n'.join(lines) + '\n'
if p.read_text() != s:
    p.write_text(s)
PY
if [ "$(uname -s)" = Linux ]; then
  # No Xcode. libfirehose_kernel is one C file; symbols stay external.
  FAKEROOT=$ROOT/.cache/fakeroot
  WORK=.cache/libdispatch-work
  CLANG=${CLANG:-clang}
  AR=${AR:-llvm-ar}
  command -v "$CLANG" >/dev/null
  command -v "$AR" >/dev/null
  mkdir -p build/firehose/obj "$FAKEROOT/usr/local/lib/kernel" "$FAKEROOT/usr/local/include/kernel/os"
  "$CLANG" --target="$ARCH-apple-ios$IOS_VERSION" -std=gnu11 -Os -g \
    -mkernel -nostdinc -Wno-packed \
    -DKERNEL=1 -DDISPATCH_USE_DTRACE=0 -DOS_ATOMIC_CONFIG_MEMORY_ORDER_DEPENDENCY=1 \
    -DOS_ATOMIC_CONFIG_STARVATION_FREE_ONLY=0 \
    -I"$WORK" -I"$FAKEROOT/System/Library/Frameworks/Kernel.framework/PrivateHeaders" \
    -I"$FAKEROOT/System/Library/Frameworks/Kernel.framework/Headers" \
    -I"$FAKEROOT/usr/local/include/os" -I"$FAKEROOT/usr/local/include/firehose" \
    -I"$FAKEROOT/usr/include" -I"$FAKEROOT/usr/local/include" -I"$WORK/../xnu-work/EXTERNAL_HEADERS" \
    -c "$WORK/src/firehose/firehose_buffer.c" -o build/firehose/obj/firehose_buffer.o
  rm -f "$FAKEROOT/usr/local/lib/kernel/libfirehose_kernel.a"
  "$AR" rcs "$FAKEROOT/usr/local/lib/kernel/libfirehose_kernel.a" build/firehose/obj/firehose_buffer.o
  unifdef -DKERNEL=1 -DOS_FIREHOSE_SPI=1 -DOS_VOUCHER_ACTIVITY_SPI_TYPES=1 -UOS_VOUCHER_ACTIVITY_SPI \
    -o "$FAKEROOT/usr/local/include/kernel/os/firehose_buffer_private.h" \
    "$WORK/os/firehose_buffer_private.h" || [ $? -eq 1 ]
else
  xcodebuild install -project .cache/libdispatch-work/libdispatch.xcodeproj \
    -target libfirehose_kernel -configuration Release -sdk iphoneos -jobs "${JOBS:-4}" \
    ARCHS="$ARCH" VALID_ARCHS="$ARCH" ONLY_ACTIVE_ARCH=NO IPHONEOS_DEPLOYMENT_TARGET="$IOS_VERSION" \
    CODE_SIGNING_ALLOWED=NO GCC_TREAT_WARNINGS_AS_ERRORS=NO \
    OBJROOT="$ROOT/build/firehose/obj" SYMROOT="$ROOT/build/firehose/sym" \
    DSTROOT="$ROOT/.cache/fakeroot" FAKEROOT_DIR="$ROOT/.cache/fakeroot"
fi
if [ -f .cache/fakeroot/usr/local/lib/kernel/liblibfirehose_kernel.a ]; then
  cp .cache/fakeroot/usr/local/lib/kernel/liblibfirehose_kernel.a \
    .cache/fakeroot/usr/local/lib/kernel/libfirehose_kernel.a
fi
if command -v xcrun >/dev/null 2>&1; then
  xcrun lipo -info .cache/fakeroot/usr/local/lib/kernel/libfirehose_kernel.a
else
  llvm-nm .cache/fakeroot/usr/local/lib/kernel/libfirehose_kernel.a >/dev/null
  echo "libfirehose_kernel.a (llvm-nm ok; lipo is an Xcode tool)"
fi
