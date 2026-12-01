/*
 * Boot shim placed in front of the 3 MiB kebab firmware volume.
 *
 * Copied from Project-Silicium/Mu-Silicium BootShim/BootShim.S at
 * 6c6755012728c9f7de748228758bad94d1e9a660. The same source is on later
 * main. Built with REQUIRES_KERNEL_HEADER=1, FD_BASE=0x9fc00000 and
 * FD_SIZE=0x300000 it is 0x70 bytes and _Payload is the last byte, so the
 * firmware volume is appended immediately after this image.
 *
 * SPDX-License-Identifier: BSD-2-Clause-Patent
 */

_Head:
  adr   x1, _Payload    /* Set _Entry address */
  b     _Start          /* Jump to the real code */

#if REQUIRES_KERNEL_HEADER == 1
_StackBase:
  .quad FD_BASE         /* Text Offset */

_StackSize:
  .quad FD_SIZE         /* Image Size */
  .quad 0               /* Flags */
  .quad 0               /* Reserved */
  .quad 0               /* Reserved */
  .quad 0               /* Reserved */
  .ascii "ARM\x64"      /* ARM64 Magic */
  .long 0               /* Reserved */
#endif

_Start:
  mov   x4, x1
  ldr   x5, =FD_BASE
  cmp   x4, x5
  beq   _Entry
  ldr   x6,  =FD_SIZE

_CopyLoop:
  ldp   x2, x3, [x4], #16
  stp   x2, x3, [x5], #16
  subs  x6, x6, #16
  b.ne  _CopyLoop
  ldr   x5, =FD_BASE

_Entry:
  br    x5

_Dead:
  b     _Dead

.text
.align 4

_Payload:
