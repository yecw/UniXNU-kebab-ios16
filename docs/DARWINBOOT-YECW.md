# yecw/DarwinBoot 不能替换钉住的 DarwinBoot.efi

对比对象是 GFander/kebab-UEFI `5d7942ba` 的
`src/Platforms/OnePlus/kebabPkg/UniXNU/DarwinBoot.efi`，以及从
[yecw/DarwinBoot](https://github.com/yecw/DarwinBoot) `5243c68ec332a227fe3680cd5da6d5a0e127035c`
编出的 `DarwinBoot.efi`。编译在本仓库的 Linux 检出上完成，工具链是
Mu-Silicium `6c675501` 的 BaseTools、Mu-Basetools Linux-x86 和 LLVM 18。
协议头来自 UniXNU `47657585` 的 `package/UniXNUPkg`。

`scripts/build-darwinboot.sh` 拉取这两个提交并编译。它把产物写到
`build/firmware/DarwinBoot-yecw.efi`，不覆盖固件树里那块钉住的 PE32。
`scripts/build-boot.sh darwinboot` 会调用它。`all` 不调用它，启动镜像仍使用
SHA-256 `edecb31a…` 的那块文件。

## 不是同一文件

| | 钉住的 PE32 | yecw `5243c68` 实测 |
| --- | --- | --- |
| 大小 | 26112 | 36864 |
| SHA-256 | `edecb31a2b9aa956500fb7ccb956568efab23c904bf66a0911fed05b07c0b96c` | `0682fa731baa1a1fd7a5360b0da76e51924b56181782bbb93c85b8b8cf7956df` |
| PDB 路径 | `/home/albert/Codex/UEFI/Mu-Silicium/build/DarwinBoot/...` | 本次工作区的 Mu 树 |

模块 GUID 相同，都是 `1B64AF87-8415-4B57-9B16-680D70913B9F`，和 kebab `9999`
里 fdf 的槽位一致。协议 GUID 也相同：`{0x0f0a492e,0x5a6a,0x49f6,{0xa1,0xbf,0x74,0x3c,0x87,0xab,0x1c,0xfe}}`。
能放进同一个 FV 槽位，不代表行为相同。

## 字符串和源码对照

钉住的文件含有 `means the kernel entry code ran`、`darwinboot-memory-size`、
`PackedRAMDisk`、`4 KiB granule`、`Incompatible Version`。没有 `com.apple.kernel`，
也没有 `marks the loader handoff`。

`5243c68` 的源码和本次编译的文件含有 `marks the loader handoff before the kernel
branch.`、`com.apple.kernel`、`darwinboot-loader-inputs`、`darwinboot-memory-excluded`、
`darwinboot-memory-outside`。没有 `means the kernel entry code ran`。

这两句绿条分别来自 `578cf86`（2026-10-25，改成现在这句）之前和之后。
`com.apple.kernel` 是 `3c75734`（2026-11-01）加入的 fileset 解析。钉住的 PE32
属于 `578cf86` 之前的字符串时代，不是 `5243c68`。仓库 README 仍写着不接受
`MH_FILESET`；`5243c68` 的 `ParseKernel` 已经接受 `MH_EXECUTE` 和根类型为
`MH_FILESET` 的 fileset，CPU 子类型 0 或 2。

两边都没有 `XNUPAY` 这四个字符。DarwinBoot 通过 EFI Simple File System 读
`EFI/UniXNU/unixnu.toml` 和内核文件。`XNUPAY01` 由 kebab-UEFI `BootManager.c`
校验，`XNUPAY.EFI` 在 `XnuConfigFat12.img` 里，源码没有公开。换 DarwinBoot
不会补上这个驱动。

## 16 KiB

`5243c68` 的 `PlaceImage` 把一部分放置对齐到 `SIZE_16KB`。UEFI 分配仍用
`EFI_PAGE_SIZE`，AArch64 EDK2 上是 4 KiB。两边都打印 `4 KiB granule`，那一行
读的是 `ID_AA64MMFR0`，不是 XNU 的页大小。iOS 16 / 8796 内核自己是 16 KiB
页。对齐到 16 KiB 是放置要求，不是把固件页改成 16 KiB。

## boot-args 和 XNU 8796

8796.141.3 的 `pexpert/pexpert/arm64/boot.h` 里 `BOOT_LINE_LENGTH` 是 608，
`boot_args` 大小是 0x2e0。`CommandLine` 在 0x6c，`bootFlags` 在 0x2d0，
`memSizeActual` 在 0x2d8。补丁 `0448` 断言 `sizeof(boot_args) == 0x2e0`。

`5243c68` 的 `BootArgs.h` 是 Darwin 23 布局：`CommandLine` 1024 字节，
`MemorySizeActual` 在 0x478，结构大小 0x480，`Revision` 和 `Version` 都写成 2。
前半段到 `CommandLine` 起点与 8796 重合，所以短于 608 字节的命令行仍落在内核
会读的那一段。文档里的 kebab 命令行短于 608 字节。超出 608 字节的部分会盖住
内核眼里的 `bootFlags` 和 `memSizeActual`。内核读到的 `memSizeActual` 落在
加载器那 1024 字节命令行的零尾里，所以是 0。加载器写在 0x478 的值，8796 不会读。

`topOfKernelData` 在两边都在偏移 0x20。`0464` 只在这个字段落在
`physBase .. physBase+memSize` 之外时改成 `physBase+64MiB`。它不改命令行长度，
也不把 0x480 布局映射成 0x2e0。要让 `5243c68` 按 8796 的尾部写参数，需要改
`BootArgs.h`：命令行 608 字节，`bootFlags` 在 0x2d0，`memSizeActual` 在 0x2d8，
结构大小 0x2e0。本次没有打这个补丁。

## 和钉住的 UniXNU.efi 的协议

`5243c68` 安装的协议修订是 `UNIXNU_LOADER_REVISION`（0x00020000）。`Boot()`
无条件读 `Request->KextCount`，并且在 `Request->DeviceTree != NULL` 时返回
`EFI_UNSUPPORTED`。修订 1 的请求没有 `KextCount` 字段。钉住的 `UniXNU.efi`
（94208 字节，`b00af6d6…`）没有源码可对，不能证明它填的是修订 2 的请求。
在确认之前，不能把新的 DarwinBoot 和这块 `UniXNU.efi` 配在一起。

## 结论

不能当作替换件。固件继续使用 26112 字节、SHA-256 `edecb31a…` 的 PE32。
`scripts/build-darwinboot.sh` 只负责拉源码、编译和打印上述比较。
