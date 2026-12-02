# DarwinBoot：钉住的 PE32 与 yecw 源码的关系（2026-12-02 更正）

> 2026-12-01 的初版根据字符串和大小差异判断“不能替换”。对四个闭源 EFI 的反编译
> 推翻了其中两条理由，本文改为实测结论。反编译材料只作私有研究，不进入本仓库。

## 结论

**yecw/DarwinBoot `5243c68` 是协议和 boot_args 上的兼容替换件。** 两版真正的区别在
内核放置算法（以及 fileset / RootPolicies / 窗口排除表等新特性），需要上机验证，
不是“不能用”。初版“不能替换”的两条理由不成立：

1. 初版说 `5243c68` 改了 boot_args 布局（1024 字节命令行），而钉住版是 608 字节。
   反编译钉住的 26112 字节 PE32 后确认：它同样是 **Darwin 23 布局**——结构 `0x480`、
   `CommandLine[1024]@0x6c`、`BootFlags@0x470`、`MemorySizeActual@0x478`、
   `Revision=Version=2`。两版完全一致。
2. 初版说 `5243c68` 的 revision-2 请求（`KextCount`）与钉住的 `UniXNU.efi` 不兼容。
   反编译确认钉住的 `UniXNU.efi`（`b00af6d6…`）总是发 revision-2 请求
   （`ZeroMem(&Req, 0x48)`，`Kexts@+0x38`、`KextCount@+0x40`），而钉住的
   `DarwinBoot.efi` 也检查 `KextCount==0`、`DeviceTree==NULL`、`CurrentEL==EL1`。
   `5243c68` 做完全相同的检查并安装同样的 revision `0x20000`。

## 与 8796 内核的 boot_args 差异本来就存在

XNU 8796（iOS 16）的 `boot_args` 是 `0x2e0`：`CommandLine[608]`、`bootFlags@0x2d0`、
`memSizeActual@0x2d8`。两版 DarwinBoot 都按 Darwin 23 写 `0x480`，所以在 608 字节之后
内核读到的是命令行缓冲区的零尾：`bootFlags=0`、`memSizeActual=0`。GFander 的端口
在这套布局下能进 SpringBoard，说明 8796 内核容忍这一点（`memSizeActual==0` 时退回
`memSize`）。要彻底对齐可以给 DarwinBoot 补一个 8796 尾部布局，但这不是换用 yecw
版本的前提。

## 对比数据（保留）

| | 钉住的 PE32 | yecw `5243c68` 实测 |
| --- | --- | --- |
| 大小 | 26112 | 36864 |
| SHA-256 | `edecb31a2b9aa956500fb7ccb956568efab23c904bf66a0911fed05b07c0b96c` | `0682fa731baa1a1fd7a5360b0da76e51924b56181782bbb93c85b8b8cf7956df` |
| 对应上游 | `d099354`/`0639d4b` | `5243c68` |
| boot_args | Darwin 23，`0x480` | Darwin 23，`0x480` |
| loader 协议 | revision `0x20000`，要求 `KextCount==0`、`DeviceTree==NULL` | 相同 |
| 放置算法 | 旧版 `AllocateWindow` | 16 KiB 放置、窗口排除表、loader-inputs/outside（ADT 有属性才启用） |

字符串差异（`marks the loader handoff`、`com.apple.kernel`、`DARWINBOOT: command line: %a`）
只说明钉住版来自更早的上游提交，不构成协议差异。

## 固件里其它两块（同一批反编译）

- **`UniXNU.efi`**：等于上游 `32aee10` 加上 GFander 在 `Loader->Boot()` 前清屏的三行
  （`ConOut->Reset/ClearScreen/SetCursorPosition(0,0)`）。可以从上游源码重建。
- **`XNUPAY.EFI`（`XnuPayloadBlockIoDxe`）**：不解析 `XNUPAY01`。它找 GPT 分区名
  `boot_b`、块大小 4096、分区 ≥ 88 MiB、LBA0 是 `ANDROID!`，然后把
  `[0x800000, +80 MiB)` 发布成只读 BlockIo，让 FAT 驱动挂载。所以 `0x800000` 处必须是
  FAT 卷（`scripts/pack-fat-payload.py`），不能是 `XNUPAY01` 容器（`scripts/pack-xnupay.py`
  那个格式只服务于公开 `BootManager.c` 的校验路径）。

## 动作

`scripts/build-darwinboot.sh` 仍只负责拉源码、编译和比较，不覆盖固件里钉住的 PE32。
改用 `5243c68` 需要一次单独的上机验证（放置算法不同），失败可回退到钉住版。
