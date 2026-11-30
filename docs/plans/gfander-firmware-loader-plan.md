# GFander iOS16 / XNU 8796 / 16 KiB 线：固件与 loader 侧链路、缺口、最小镜像方案

- 日期：2026-12-01（只读调研；未构建、未刷机、未修改源码）
- 范围：`/Users/luminzhi/UniXNU` 下与 **GFander iOS16/8796/16K** 线相关的固件树、预编译 loader/UniXNU、boot_args 布局、
  `build-firmware.sh` / `repack-firmware.py` / `pack-bootimg.sh` 三个打包入口、可刷镜像构建序列与验收判据。
- 关联文档（本文件不重复其内容）：
  - `docs/gfander-16k-progress.md`：16K 内核/prelink/payload/两个候选镜像的**当前进度**；
  - `docs/selfdev-to-reference.md`：设备仓库驱动的自研→参考盘点；
  - `docs/shengufs-migration.md`：存储迁移（与 16K 线无关，除 root/userdata 事项外不要混批）；
  - `kebabwork/notes/kernel-16k-plan.md`：10063/4K 树做 16K 的备选路线与 32 MiB 块同余分析（对 loader 有直接约束）。
- 时间点说明：本文件写作时 `docs/gfander-16k-progress.md:9-14` 记录的两个候选镜像已生成；`logs/flash-boota-16k.log:1-13`
  显示 **02:25 把 `prelink-gfloader` 候选刷到了 `boot_a`**（不是 `boot_b`），随后重启；**没有任何后续串口/屏幕结果落盘**
  （`logs/live.log` 最后一条 recorder 是 02:06 之前的旧内容）。因此下文的"已知结果"只到"已构建/已刷写"，不含 16K 上机结论。

---

## 0. 结论速览

1. **三套（实际四套）固件树分工明确**：`Mu-Silicium/` 是我们 4K 主线（有 Nov19 修好的 Sec/KebabRamDisk/PCD，也有**未验证**的 USB device 栈）；
   `Mu-Silicium-gfander/` 是 GFander UEFI 源码 + 预编译 PE 的 16K 参考树（当前是小 payload 布局）；
   `kebab-UEFI/` 是他改动的补丁/源码快照（不可单独构建，但**26 KB DarwinBoot、94 KB UniXNU、14 KB UniXNUDxe 的来源**）；
   `uefi-kebab/` 是 yecw 的另一个 kebab 固件 overlay，只作交叉参考。§1。
2. **16K 线不建议用 gfloader，也不建议把 bigheap 当长期方案**：gfloader 的 GFander 26 KB loader 是"只认
   `darwinboot-memory-size`、要求一整段连续窗口"的老版（HANDOFF 2026-11-17 00:25 段），Nov17 用它时内核在 `arm_vm_init`
   之前就黑屏（`HANDOFF-CODEX.md:846-848`）；而本机 DRAM 最大连续段是 7 GiB **在 0xC0000000**（`GFander-kebab/board.toml:81-85` 注释），
   同源的旧版 loader 窗口逻辑用 Preferred 0x80000000 系列（我们源码中的实现见 `UniXNU/drivers/DarwinBoot/DarwinBootPkg/Driver/DarwinBoot.c:573`），
   **预期 NO WINDOW**（待屏幕确认）。bigheap 的 loader 是 Darwin 23 布局、不写 8796 的 `0x2d0/0x2d8`（`HANDOFF-CODEX.md:792`），
   只能当诊断通道。**正确方向是用我们自己的 DarwinBoot 源码重建 FD**（它已同时写两套布局，`DarwinBoot.c:1014-1032`）。
3. **boot_args 布局问题应在 loader 修，不在内核"兼容"**：我们的 `BootArgs.h` 是 Darwin 23 的 `CommandLine[1024]`（`BootArgs.h:8-31`），
   8796 是 `BOOT_LINE_LENGTH=608`（`kebabwork/xnu8796/build/xnu/obj/EXPORT_HDRS/pexpert/pexpert/arm64/boot.h:26`），
   两套结构里 `topOfKernelData` 都在 `0x20`，差异只在 `bootFlags@0x2d0`、`memSizeActual@0x2d8`；
   loader 在 `CopyMem(CommandLine)` 之后补写这两个 8796 字段即可（`DarwinBoot.c:1026-1032`），
   且命令行 <612 字节时落在 1024 字节 CommandLine 的未用尾部，安全。内核侧"兜底修 top"只是诊断（Nov17 fix3 系列，自研）。
4. **payload 偏移有两套互不兼容的链**：我们的 kebab 链是 `FD 内 +0x300000`（`pack-bootimg.sh:39-65`、`kebabwork/BOOT-CANDIDATES.md:28`）；
   GFander/上游的 96 MiB 模板链是 boot image 内 `+0x800000`（`GFander-kebab/scripts/repack-firmware.py:5-10,26`、`GFander-kebab/docs/FIRMWARE.md:61-78`）。
   16K 候选镜像已按 **0x300000 链**打包并用字节比对确认（见 §3）。
5. **最小可刷镜像有两条路**：① 不构建，直接刷已生成的 `prelink-fix3-oldfw` 候选（bigheap，预期 boot_args 报错，用于取证）；
   ② 构建"当前 Mu-Silicium + 关闭 USB device 栈 + 大 payload 布局"的 FD，dd 进 `kebabwork/out16/.../payload.img`，
   用 `pack-bootimg.sh` 重新打包（推荐，但需要一次源码配置改动与用户批准，见 §5）。§4 给完整命令与判据。
6. **参考里没有 / 需要用户批准的部分**：loader 32 MiB 对齐改动、内核侧 boot_args 兜底、把 USB device 栈关回 11-19 已知可用配置、
   缺失的 GFander 打包脚本（`strip_ctf.py`/`check_loader.py`/`pack-payload.py`，`docs/gfander-16k-progress.md:25`）、
   无 trust cache 的 bring-up payload、**当前已把 `boot_a` 覆盖**这一事实的处理。§5/§6 逐项列出。
7. **prelink 候选本身还没有任何运行时资格**：`kebabwork/prelink-16k.json` 明确写 `loadable=false`、`abi_qualified=false`、
   `instruction_relocation_complete=false`（工具自己的非声称字段）；可以拿来上机 bring-up，但不能当作"可加载/ABI 合格"证据。

---

## 1. 固件树：关系、用途、预编译产物来源

### 1.1 四棵树

| 树 | 基线/HEAD | 实际用途 | 对 16K 线的作用 |
| --- | --- | --- | --- |
| `Mu-Silicium/` | HEAD `a4c986f`（分支 `fw-cdc`，2026-11-22；`Binaries`/`Mu_Basecore` 子模块 dirty） | 我们 4K 主线固件（bigheap/usb-dxe/cdc 等镜像都由它出）；payload 大布局 `0x300000..0x4600000`（`kebab.fdf:50-51`）；`KebabRamDiskPrebuilt`（`kebab.dsc:128`、`kebab.fdf:125`） | **推荐重建 16K FD 的树**：loader 由源码 `DarwinBootPkg/Driver/DarwinBoot.inf` 编入（`kebab.dsc:124`、`kebab.fdf:120`），即带 `0x2d0/0x2d8` 双写的 `kebab-bringup f0a3491`（`HANDOFF-CODEX.md:74,1604,717-718`、`DarwinBoot.c:1026-1032`）；Sec 写入已删、`PcdDebugPropertyMask=0x2F`、`PcdFrameBufferDelay=0`（`SiliciumPkg.dsc.inc:69,80,104`）；`SKIP_ALL=1` 保留（`Mu_Basecore/MdeModulePkg/Core/Dxe/Event/Event.c:256`） |
| `Mu-Silicium-gfander/` | base `42fe563`（Mu-Silicium 2026-10-21）+ `kebab-UEFI/src/` 覆盖；工作树 2.4 GB（`HANDOFF-CODEX.md:636`） | 16K/8796 参考固件：GFander 的 `MemoryMapLib.c`/`RamManager.c`/`BootManager.c`（UniXNU 菜单）/UFMC，加**预编译** `UniXNU.efi`/`DarwinBoot.efi`（`kebab.fdf:102-113`）；`KebabFwLogDxe` 被注释（`kebab.fdf:91`，注释写明它把 7 GiB 连续窗劈开）；当前 `Resources/Configs/kebab.toml:10-12` 是**小布局** `0x2300000`（payload 32 MiB），只能装 ≤32 MiB kernel | GFander loader 候选（gfloader）的 FD 来源；**不能直接装 62 MB prelinked kernel**，要装必须把 `kebab.toml`/`kebab.fdf` 改回 `0x4600000/0x4300000`（HANDOFF 2026-11-17 00:25 段） |
| `kebab-UEFI/` | 基线 Project-Silicium/Mu-Silicium `6c675501` + 38 commits + `9999-worktree.patch`（`BASE.txt`、`README.md:7-16`） | GFander 的**改动快照**：`patches/` 可重放、`src/` 是改过的源码目录（含预编译 PE）；不能单独构建（要先 clone 上游再叠 patch，`README.md:44-56`） | 26 KB `DarwinBoot.efi` / 94 KB `UniXNU.efi` 的来源与 FDF 打包方式（`kebab.fdf:93-113`）；他改的 UEFI 内存窗口/菜单逻辑的权威源码 |
| `uefi-kebab/` | yecw/UniXNU-kebab 固件 overlay（`README.md:1-8`） | 另一个 kebab 固件树：两个关键修复（`Sec.c` 的 `0x17C10008`、`KebabRamDisk` prebuilt，`README.md:34-44`）与我们 Nov19 的根因结论一致 | 交叉参考/排障；**不是 GFander 线**，不要混用其 Prebuilt/配置 |

### 1.2 预编译产物与 sha256（本机实测）

| 文件 | 大小 | sha256 | 来源/证据 | 用途 |
| --- | ---: | --- | --- | --- |
| `kebab-UEFI/src/Platforms/OnePlus/kebabPkg/UniXNU/DarwinBoot.efi`（`Mu-Silicium-gfander` 同文件） | 26,112 | `edecb31a2b9aa956500fb7ccb956568efab23c904bf66a0911fed05b07c0b96c` | FDF 注释：Built from `github.com/UniXNU/DarwinBoot`（`kebab.fdf:105`）；二进制 PDB 路径 `/home/albert/Codex/UEFI/Mu-Silicium/.../DarwinBoot.pdb`；strings 中只出现 **`darwinboot-memory-size`**（没有 outside/loader-inputs/excluded 表）；BASE.txt 未 pin DarwinBoot 提交 → **provenance gap** | gfloader 候选的 8796 loader |
| 同上 `UniXNU.efi` | 94,208 | `b00af6d65552ced991e0c93d4665afb2712e5b56b0da9eb6c124bdbcd9a85d02` | patch 0019 记录"Built offline from UniXNU/UniXNU @ b6ae99c1"（`kebab-UEFI/patches/0019-...patch:4-16`），FDF 里 FILE GUID `9B665204-…`（`kebab.fdf:96-98`） | GFander FD 的 UniXNU 启动器（菜单） |
| 同上 `UniXNUDxe.efi` | 14,336 | `7f7d5d1f92f5770fa6dbf780f9bf4eabc633c09d8dfe2d9a3ba3f2d61b5217e1` | 同一离线构建；但 patch 0020 已改为 `XnuBootEntryDxe` 追加 boot option、**不再 pack UniXNUDxe**（`kebab-UEFI/patches/0020-...patch:4-20`） | 遗留未用 |
| `kebabwork/prebuilt-fast-usb/UniXNU.efi` | 154,624 | `08fa69dd4f159b4f6af4549331e583d8b38f9335e8a157aecb16311eb8a91cdd` | 从**我们的 bigheap FD**（2026-11-15）抽出；HANDOFF gfloader2 段同样记录 `08fa69dd`（`HANDOFF-CODEX.md:833-839`） | gfloader/appswap 用 bigheap 的 UniXNU app |
| `kebabwork/prebuilt-fast-usb/UniXNUDxe.efi` | 74,752 | `49fb07214eaeedaec503df9411fe318edec6e7da3f4e8b05340f7bb0ce4aedcb` | 同上（bigheap 的 PE） | gfloader2 的 UniXNUDxe 替换 |
| `Mu-Silicium/Build/.../AARCH64/DarwinBoot.efi`（我们源码构建） | 97,792 | `01bb0e2d1b5fe3c5cd1d71a5bc79a28b32f7c303d4df58208b624f22a12c7721` | 源码分支 `kebab-bringup` `f0a3491`（`HANDOFF-CODEX.md:74,1604`）；strings 含 `ExitBootServices attempt`（`HANDOFF-CODEX.md:188`）；源码里有 8796 双写（`DarwinBoot.c:1026-1032`） | **推荐 16K loader**（需重建 FD） |
| `kebabwork/SILICIUM_UEFI-bigheap.fd` | 73,400,320 | `eb272293b7c879712021498071b653c6a7ac47a02b8bc91e23577227c19ca307` | 2026-11-15 已验证能到菜单/xnu 的 FD（`HANDOFF-CODEX.md:138-140`）；其 DarwinBoot 是 Darwin 23 布局（`HANDOFF-CODEX.md:792`） | fix3-oldfw 候选的固件底座 |
| `kebabwork/SILICIUM_UEFI-16k-gfloader.fd` | 73,400,320 | `8242bc9a256eb50e6dbc3e9d4abbca236e5998864346079a538728ac259090aa` | 2026-11-17 02:35 构建的"重编基座 + GFander 26 KB loader + bigheap app"FD（`HANDOFF-CODEX.md:825-831`） | gfloader 候选的固件底座 |
| `kebabwork/SILICIUM_UEFI-16k-prelink-gfloader.fd` / 对应 img | 73,400,320 / 74,199,040 | `4feadd041946719b0cff5ec55b717201c49baa9845c05edc50fec1aef6803462` / img `ce348f31580c0f968f95f737c1edec570d1bc6868723a4c6cbe87321bb9b5c3b` | 前 3 MiB 与 Nov17 gfloader FD 完全相同，只在 payload 区被替换为 `payload.img`（逐字节 diff 起点 ≥0x300000） | **已刷 boot_a** 的候选（`logs/flash-boota-16k.log:2`） |
| `kebabwork/SILICIUM_UEFI-16k-prelink-fix3-oldfw.fd` / 对应 img | 73,400,320 / 74,199,040 | `46d049c82d4dd5f7db070d914affa941a0bc4cd150bc8047ef07dffaa1c5c328` / img `999c8d7a6c1455b9d0c291ea8e4c2d46c25fd5dd0eec47756f8c95621fc3c677` | 前 3 MiB 与 `SILICIUM_UEFI-bigheap.fd` 相同（diff 起点 ≥0x300000） | 备选/取证候选（bigheap 固件） |

> 16K 线的构建输入（2026-12-01 02:22）：native kernel `GFander-kebab/build/xnu/kernel.macho` 24,340,936 B
> sha256 `bf50e1faac7fe050bbe85a387fff3994ce226271c7522299812c98ac9f012d66`；prelink 报告 `kebabwork/prelink-16k.json`：
> `native_sha256=bf50e1…`、`candidate_sha256=f6d6991cc47f323fa77e35749b017441a765f8400f2036d8d45ee48a2273b774`、
> `slide=-0x1effcdc8000`、`early_security_initializers={AMFI:0xfffffff005703c54}`、`components=14`、`extents=56`；
> prelink 产物 `kebabwork/prelink-16k.bin` 62,234,624 B sha256 `f6d6991c…`。
> 该 62 MB 文件就是 payload 里的 `kernel.macho`（`kebabwork/out16/kebab/payload/payload.json` 的 `kernel_sha256` 与之相同）。

---

## 2. 16K 线的 loader：选谁、boot_args 怎么修

### 2.1 16K 对 loader 的四条硬要求

| # | 要求 | 证据 |
| --- | --- | --- |
| R1 | **8796 boot_args 布局**：`CommandLine[608]`、`bootFlags@0x2d0`、`memSizeActual@0x2d8`；`topOfKernelData@0x20` 两套相同 | `kebabwork/xnu8796/.../apexpert/pexpert/arm64/boot.h:26,57-77`（8796 结构体）；`UniXNU/drivers/DarwinBoot/DarwinBootPkg/Driver/BootArgs.h:8-31`（我们的 1024/0x478 布局）；`HANDOFF-CODEX.md:695-701` |
| R2 | **PA 与 VA 的 32 MiB 块同余**：16K 内核对 32 MiB L2 块断言 `(physBase ^ virtBase) & 0x1ffffff == 0`；我们的 kernel `__TEXT vmaddr=0xfffffe0006004000`（低 25 位 0x4000），所以装载地址必须 `& 0x1ffffff == 0x4000` | `GFander-kebab/docs/HANDOFF-2026-10-29.md:183`；`GFander-kebab/docs/HANDOFF-2026-10-29.md:123`（候选校验"最低段 &0x1ffffff==0x4000"）；`kebabwork/notes/kernel-16k-plan.md:21,119` |
| R3 | **能装载 62 MB、段跨度约 0x3004000..0xad41541 的 prelinked 镜像**（含 14 个 donor 组件、56 extents），并把 `darwinboot-memory-size=0x1BFE00000` 当成窗口 | `kebabwork/prelink-16k.json`（extents/组件）；`GFander-kebab/scripts/make-kebab-adt.py:277`（`darwinboot-memory-size`）；`DarwinBoot.c:916-918`（ADT 读窗口，缺省用 `WINDOW_SIZE`） |
| R4 | **能发布 FD+0x300000 的 payload**（我们的 kebab 链；`KebabRamDiskPrebuilt` 读 FD 偏移 0x300000） | `Mu-Silicium/Platforms/OnePlus/kebabPkg/kebab.fdf:50-51`（payload 区 RAW）；`Mu-Silicium-gfander/Platforms/OnePlus/kebabPkg/kebab.dsc:90`（payload embedding 注释）；`UniXNU-kebab-stevedang/firmware/README.md:6-23`；`kebabwork/notes/firmware-usb-cdc-console.md:249-262` |

### 2.2 Nov17 的三种组合（gfloader / fastfv / bigheap）各自优缺点

| 组合 | 固件构成（证据） | loader | 已知结果 | 优点 | 缺点/风险 |
| --- | --- | --- | --- | --- | --- |
| **gfloader** | 重编 Mu-Silicium 基座（快 flush、payload cap、BDS 0）+ **GFander 26 KB DarwinBoot** + bigheap 的 `UniXNU.efi`（gfloader2 再换 `UniXNUDxe`+AdvancedLog）`HANDOFF-CODEX.md:825-839`；镜像 `kebabwork/SILICIUM_UEFI-16k-gfloader.fd` | GFander 26 KB（8796 原生布局） | Nov17 "B3/B4 用 GFander 26 KB loader 后，内核在 `arm_vm_init` 之前卡死（黑屏）"（`HANDOFF-CODEX.md:846-848`）；本次 16K 候选已刷 `boot_a`，**结果未落盘** | 唯一"boot_args 原生 8796"的 loader；最接近 GFander 环境 | 老版 loader strings 中只出现 `darwinboot-memory-size`（无 outside/loader-inputs/excluded 表；HANDOFF 2026-11-17 00:25 段）；与它同源的窗口逻辑里 Preferred 是 `0x80000000/0x81000000/0x88000000/0x90000000/0xA0000000`（我们源码中的对应实现 `DarwinBoot.c:573`），且要求单段连续窗口；而本机最大连续段是 **0xC0000000 起 7 GiB**（`GFander-kebab/board.toml:81-85`）→ **预期 NO WINDOW/黑屏**；其 UniiXNU app 还是 bigheap 的 154 KB PE，与 FD 内 loader 版本组合未验证 |
| **bigheap（fix3-oldfw）** | 2026-11-15 已验证 FD（`kebabwork/SILICIUM_UEFI-bigheap.fd`，sha `eb2722…`），payload 换成 prelink 16K | **我们的旧 DarwinBoot**（Darwin 23 布局） | 11-17 用 bigheap + native 16K 内核**跑到了 `arm_vm_init`**，`physBase=0xC0004000`、`memSize` 正确，但 `avail_start=args->topOfKernelData` 读到 **0**（`HANDOFF-CODEX.md:678-701`） | ABL 已验证、payload/menu 稳定；日志慢但完整；是唯一"能加载 payload"的保底 | 不写 8796 `0x2d0/0x2d8`（`HANDOFF-CODEX.md:792`）；只按 2 MiB 对齐（`DarwinBoot.c:25`），不保证 32 MiB+0x4000；BDS 3 秒与 10 ms/行整屏 flush 烘死在 PE 里（`HANDOFF-CODEX.md:749,844-849`） |
| **fastfv** | 保留 bigheap SEC/FD，把 compact FVMAIN 换成重编快速/静默版（`HANDOFF-CODEX.md:841-855`） | 我们的 loader（重编 FVMAIN 内） | 构建时 "UEFI 解析通过：96 个 FFS、84 个 PE"，**未刷**（`HANDOFF-CODEX.md:850-854`） | 兼顾 ABL 已验证的 FD 外壳与快日志/新 loader | 历史 workaround：其动机（重编固件 no-OS）已在 11-19 根因修复（SEC 写 + KebabRamDisk 重写，`HANDOFF-CODEX.md:1047-1066`），现在没必要；且 fastfv 没有与 62 MB prelinked payload 组合验证过 |
| **推荐：当前 Mu-Silicium 重建 FD** | `./unixnu firmware -D GFander-kebab --uefi Mu-Silicium`；FD 布局 `0x4600000`（`kebab.fdf:50-51`），loader 由源码编入（`kebab.dsc:124`） | **我们的源码 DarwinBoot**（`DarwinBoot.c:1014-1032`） | 未构建/未刷（本文件给出的方案） | 同时满足 R1（双写 8796 字段）、R2 可验证（期望装载在 `0xC0004000`）、R3（有 excluded/outside 支持，`DarwinBoot.c:542-602`）、R4（Prebuilt KebabRamDisk 已知能发布 payload）；Nov19 的 Sec/KebabRamDisk/PCD 修复都在 | **当前树 USB device 栈（A2+）未验证能到菜单**：A 镜像（`unixnu-kebab-usb-dxe.img`）没到菜单、UsbConfig 后崩（`HANDOFF-CODEX.md:952-964`）；`PcdFrameBufferDelay` 等已 OK；loader 仍是 2 MiB 对齐，必须核对 Address（R2） |

> **推荐结论**：第一优先 **推荐行**（重建 FD，需先按 §5 把 USB device 栈关回 11-19 已知可用配置）；
> 第二优先 **bigheap 候选**（预期 boot_args 失败，但能给"loader 打印/内核读到的字段"取证）；
> **gfloader 只作为"参考 boot_args 布局"对照**，其 NO WINDOW 预期已被本机 DRAM 图解释，不宜作为主路线。

### 2.3 boot_args：为什么"改 loader"是对的，以及改哪几行

两套结构逐字段对照（均从源码计算）：

| 字段 | 8796 arm64（`BOOT_LINE_LENGTH=608`） | 我们的 Darwin 23（`BootArgs.h`） | 是否相同 |
| --- | --- | --- | --- |
| `Revision/Version/virtBase/physBase/memSize` | 0x0/0x2/0x8/0x10/0x18 | 同 | 相同 |
| `topOfKernelData` | 0x20 | 0x20（`BootArgs.h:15`） | **相同**（所以 `top=0` 不能用"布局错位"解释） |
| `CommandLine` | 0x6c + 608 = 0x2cc | 0x6c + 1024 = 0x46c（`BootArgs.h:21`） | 长度不同 |
| `bootFlags` | **0x2d0** | 0x470 | 不同 |
| `memSizeActual` | **0x2d8** | 0x478（`BootArgs.h:24,30`） | 不同 |

- loader 已实现的修法（决策记录 `HANDOFF-CODEX.md:717-718`，代码 `UniXNU/drivers/DarwinBoot/DarwinBootPkg/Driver/DarwinBoot.c:1026-1032`）：
  `CopyMem(Args->CommandLine, CommandLine, 1024)` 之后，额外
  `*(UINT64 *)((UINT8 *)Args + 0x2d0) = 0;`、
  `*(UINT64 *)((UINT8 *)Args + 0x2d8) = WindowSize;`。
  **前提是我们 payload 的 kernel 命令行 < 612 字节**（`payload.py:30-44` 的有效上限是 1000 字节，但 612 是这里的硬条件）。
  当前 payload 行（`kebabwork/out16/kebab/payload/payload.json` 的 `kernel_args`）约 150 字节，安全。
- 为什么不在内核侧"兼容"：8796 的 `arm_vm_init` 读的是同一个 `boot_args` 指针；`topOfKernelData@0x20` 相同，
  说明 `top=0` 不是字段错位，而是 **loader 没写/写到别处/内核读到另一份**。Nov17 的 fix3 在 `arm_vm_init` 入口把
  `topOfKernelData` 改成 `physBase+0x4000_0000`（`kebabwork/BOOT-CANDIDATES.md:15-16`、`HANDOFF-CODEX.md:762-766`）
  是**自研兜底**，会把"为什么读到 0"永久掩盖；正确顺序是 loader 打印 `physBase/memSize/topOfKernelData/memSizeActual`
  与它写出的四个字段（同一地址），内核侧只加**只读打印**（诊断），确认后才决定是否兜底。
- 若 loader 重建后 `top` 仍为 0：优先怀疑"UniXNU → DarwinBoot → kernel"三段里 args 指针/拷贝路径不同，
  而不是继续加内核兜底；这需要一次带打印的镜头发问（见 §4 判据）。

### 2.4 32 MiB 对齐：loader 目前只是"可能正确"

- `AllocateWindow` 的 Preferred 路径是 `Preferred[i] + (Kernel->Base & (BLOCK_SIZE-1))`，`BLOCK_SIZE=SIZE_2MB`
  （`DarwinBoot.c:25,573-578`）；`AllocateSpan` 用 `ALIGN_VALUE(PhysicalStart, 2MiB) + (Kernel.Base & 2MiB-1)`（`:594-600`）。
  我们的 kernel `Kernel.Base & 2MiB-1 = 0x4000`；只要起始段是 **32 MiB 对齐**（如 `0xC0000000`、`0x80000000`），
  结果就是 `0xC0004000/0x80004000`，满足 R2；若落在"奇数个 2 MiB"（如 `0x81000000`），结果 `0x81004000`，低 25 位 = `0x1004000`，
  16K 内核会 panic（`kebabwork/notes/kernel-16k-plan.md:119`）。
- 本机期望：ADT 给 `darwinboot-memory-size=0x1BFE00000`（`GFander-kebab/scripts/make-kebab-adt.py:277`；
  board 值 `GFander-kebab/board.toml:85`），loader 只有一个满足 7 GiB 的连续段 **0xC0000000..0x280000000**（board 注释 `:82-85`），
  因此预期 `Address=0xC0004000`（与 11-17 实测 `physBase=0xC0004000` 一致，`HANDOFF-CODEX.md:681,687`）。
- **必须实机核对** DarwinBoot 打印的 `args pa 0x%lx window 0x%lx bytes`（`DarwinBoot.c` 的 `Print` 行）：
  `(pa & 0x1ffffff) == 0x4000` 且 `window == 0x1BFE00000`（打印点在 `DarwinBoot.c:1117`）。否则改 loader：把 `BLOCK_SIZE` 换 `SIZE_32MB`
  （最小改动，`DarwinBoot.c:25`）或把 Preferred 改成 32 MiB 对齐集合；**这是 loaders 侧代码改动，需用户批准**（§5）。

---

## 3. 三个打包入口：输入/输出、正确组合顺序、0x300000 vs 0x800000

### 3.1 三个入口

| 入口 | 位置 | 输入 | 输出 | 在本线的角色 |
| --- | --- | --- | --- | --- |
| `build-firmware.sh` | `GFander-kebab/scripts/build-firmware.sh:1-33` | 一个 Mu-Silicium 检出（cwd），EDK2 工具链 | `Build/kebabPkg/DEBUG_CLANGPDB/FV/SILICIUM_UEFI.fd`（3 MiB） | 只出 FD（无 payload）；GFander 的独立 EDK2 驱动（不依赖 stuart）。我们也可用下面 `unixnu firmware` 等价入口 |
| `unixnu firmware` | `UniXNU/scripts/unixnu/firmware.py:18-72`；命令见 `kebabwork/BOOT-CANDIDATES.md:27` | `board.toml [firmware]`（dsc/fd/packages）+ `--uefi <Mu-Silicium>`；FD 的 base/size 读 `Resources/Configs/kebab.toml`（`firmware.py:28`） | 写回该 Mu-Silicium 检出的 `Build/.../SILICIUM_UEFI.fd`（`firmware.py:18-20,72`） | 推荐的 FD 构建入口；FD 大小由 `kebab.toml` 决定：我们树 `0x4600000`（`Mu-Silicium/Resources/Configs/kebab.toml:10-12`），gfander 树当前 `0x2300000`（`Mu-Silicium-gfander/Resources/Configs/kebab.toml:10-12`） |
| `repack-firmware.py` | `GFander-kebab/scripts/repack-firmware.py:1-70` | **模板 boot image**（96 MiB v0，已含 shim+3 MiB FV+0x800000 payload）、新 FV（必须与模板 `kernel_size-0x70` 等长）、可选 payload（写到 `0x800000`） | 完整 flash 镜像 | GFander/上游 96 MiB 模板链；**不是我们的 kebab 0x300000 链**；需要模板且 payload 在 boot image 0x800000（`repack-firmware.py:5-10,26,46-63`；`GFander-kebab/docs/FIRMWARE.md:61-78,89-115`） |
| `pack-bootimg.sh` | `UniXNU-kebab-stevedang/scripts/pack-bootimg.sh:1-90` | FD（≤0x300000 时可用第 4 参数带 payload；本线 FD 已含 0x4600000 的 payload 区）、live DTB、输出路径、[payload] | Android boot image **v2**：kernel = shim + FD(+payload at +0x300000)；ramdisk 为空；DTB 由 mkbootimg 带上 | **我们的 kebab 链**；16K 两个候选就是这条链（header `kernel_size=0x4600070`、payload 与 `payload.img` 逐字节相同，见下） |
| `unixnu bootimg` | `UniXNU/scripts/unixnu/bootimg.py:1-15,72-140` | FD + DTB + ramdisk（缺省=payload step 的输出） | gzip(BootShim+FD)+DTB 的 boot image；payload 作为 **ramdisk** | 上游现代链（payload 走 ramdisk，不是 KebabRamDisk 的 0x300000） |

### 3.2 两套偏移为什么不能混用

| 链 | payload 位置 | 谁读 payload | 需要的固件特性 | 适用 |
| --- | --- | --- | --- | --- |
| **kebab 链（本线采用）** | 固件 FD 内 `FD_BASE+0x300000`（`kernel_size = 0x70 + 0x4600000`） | FD 里 `KebabRamDiskPrebuilt` 把 payload 区发布成 BlockIo → PartitionDxe/FatPkg → UniXNU 读 `\EFI\UniXNU\unixnu.toml`；kernel/ADT 在 payload FAT 的 `EFI/UniXNU/Payloads/` 下 | FD 必须含 payload 区（`kebab.fdf:50-51`：区域 `0x00300000` 长 `0x4300000` 的 RAW 文件）；payload 区 ≥ `0x4300000`；KebabRamDisk 的 cap 必须 ≥ MBR 解析出的 `0x407A000`（HANDOFF:952 的坑） | 16K 候选/4K 主线；**已验证可到菜单/内核** |
| **GFander/上游模板链** | boot image 内 `0x800000`（模板固定布局） | 96 MiB 模板的 payload 区；由 GFander 的 UEFI/payload 加载链读取（不是我们这套 KebabRamDisk at 0x300000） | 必须有 96 MiB 模板（`repack-firmware.py:46-47` 拒绝长度不一致）；payload 不在 FD 里 | GFander iOS16 参考链/`unixnu bootimg` 的 ramdisk 链；**不能直接套到我们的 FD** |

### 3.3 16K 候选镜像的实际字节事实（验证 0x300000 链）

- 两个候选镜像：`ANDROID!`、v2、`page_size=4096`、`kernel_size=0x4600070`、`ramdisk_size=0`（实测 header）。
- 镜像内 payload 偏移 = `0x1000 (header) + 0x70 (shim) + 0x300000`，与 `kebabwork/out16/kebab/payload/payload.img`
  **逐字节相同**（sha `8d53a31d…`，67,108,864 B；`mdir` 可见 `EFI/UniXNU/Payloads/kernel.macho` 62,234,624 B + `kernel.macho.adt` 14,084 B）。
- FD 与 Nov17 对应 FD 的 diff 起点均 ≥0x300000，证明"只换 payload、固件前 3 MiB 不变"。

---

## 4. 最小可刷镜像：命令序列与每步判据

> 前提：一切刷机需**用户当次确认**；HANDOFF 硬限制是"只刷 boot_b、不要动 boot_a（Android+APatch）"。
> **当前事实是 02:25 已经把候选刷进 `boot_a`**（`logs/flash-boota-16k.log:1-13`），所以恢复/槽位安排必须先和用户确认（§6）。

### 4.0 已完成的构建输入（可复现命令；产物已存在，未再执行）

```sh
# 0a. 16K native kernel（历史命令见 kebabwork/BOOT-CANDIDATES.md:25-26、HANDOFF-CODEX.md:727）
cd /Users/luminzhi/UniXNU/UniXNU
UNIXNU_IOS_VERSION=16.7 ./unixnu kernel -D /Users/luminzhi/UniXNU/GFander-kebab
# 产物 GFander-kebab/build/xnu/kernel.macho；判据：Mach-O arm64、__TEXT vmaddr=0xfffffe0006004000、
# 无 __CTF 段（本机 24,340,936 B，sha bf50e1fa…；Nov17 的旧内核是 24,382,128 B/69f261fa…，不要混用）

# 0b. prelink（GFander 的 p1-run 工具；复现 docs/gfander-16k-progress.md:12 的产物）
python3 /Users/luminzhi/UniXNU/GFander-kebab/scripts/p1-run/prelink-fix/emit_prelink.py \
  --kernel  /Users/luminzhi/UniXNU/GFander-kebab/build/xnu/kernel.macho \
  --prelinked /Users/luminzhi/UniXNU/kebabwork/ipsw16/kernelcache20H392.macho \
  --root com.apple.filesystems.apfs \
  --root com.apple.driver.AppleMobileFileIntegrity \
  --root com.apple.AppleFSCompression.AppleFSCompressionTypeZlib \
  --slide=-0x1effcdc8000 \
  --early-security-init com.apple.driver.AppleMobileFileIntegrity=0xfffffff005703c54 \
  --output /Users/luminzhi/UniXNU/kebabwork/prelink-16k.bin
# 判据：62,234,624 B / sha f6d6991c…；prelink-16k.json：native_sha256=bf50e1fa…、candidate=f6d6991c…、
# slide=-0x1effcdc8000、early_security_initializers={AMFI:0xfffffff005703c54}、components=14；
# 注意 loadable/abi_qualified/instruction_relocation_complete 均为 false（工具的非声称字段，不是验收）

# 0c. payload（ADT 由 device 的 make-kebab-adt.py 生成；不要 echo/记录 unique_chip_id）
cd /Users/luminzhi/UniXNU/UniXNU
UNIXNU_UNIQUE_CHIP_ID="$(cat /Users/luminzhi/UniXNU/secrets/UNIXNU_UNIQUE_CHIP_ID)" \
./unixnu payload -D /Users/luminzhi/UniXNU/GFander-kebab \
  --out /Users/luminzhi/UniXNU/kebabwork/out16 \
  --kernel /Users/luminzhi/UniXNU/kebabwork/prelink-16k.bin
# 判据：out16/kebab/payload/payload.img 67,108,864 B sha 8d53a31d…；
# payload.json：kernel_sha256=f6d6991c…（=payload_kernel_sha256）、adt_sha256=f36c6887…、payload_sha256=8d53a31d…
```

### 4.1 已生成产物的快速路径（不构建）

| # | 命令（精确路径） | 校验判据 |
| --- | --- | --- |
| 0 | `cd /Users/luminzhi/UniXNU && sha256sum kebabwork/prelink-16k.bin kebabwork/out16/kebab/payload/payload.img` | 分别为 `f6d6991c…`、`8d53a31d…`；prelink 62,234,624 B；payload 67,108,864 B |
| 1 | `python3 -c 'import json;d=json.load(open("kebabwork/prelink-16k.json"));print(d["native_sha256"],d["candidate_sha256"],d["components"].__len__(),d["early_security_initializers"])'` | `native=b f50e1fa…`（= kernel.macho sha）、`candidate=f6d6991c…`、14 组件、AMFI=`0xfffffff005703c54`；同时注意 `loadable=false/abi_qualified=false`（非声称） |
| 2 | `python3 - <<'PY'`（读镜像 header，见下）`PY` | `ANDROID!`、v2、kernel_size=`0x4600070`、ramdisk=0；payload 区 sha 与 payload.img 一致 |
| 3 | 刷机（用户确认）：`fastboot flash boot_b kebabwork/unixnu-kebab-16k-prelink-fix3-oldfw.img`（备选/取证）或已刷的 gfloader 候选（在 boot_a） | `Sending/Writing OKAY`；**先确认当前 slot**（`fastboot getvar current-slot`），不要覆盖最后一个可用基线 |

```python
# 校验候选镜像：header + payload 位置 + sha（只读）
import struct, hashlib
from pathlib import Path
img_path = Path('/Users/luminzhi/UniXNU/kebabwork/unixnu-kebab-16k-prelink-fix3-oldfw.img')
payload  = Path('/Users/luminzhi/UniXNU/kebabwork/out16/kebab/payload/payload.img').read_bytes()
img = img_path.read_bytes()
assert img[:8] == b'ANDROID!', 'not an Android boot image'
assert struct.unpack_from('<I', img, 8)[0]  == 0x4600070, 'kernel_size'
assert struct.unpack_from('<I', img, 16)[0] == 0,         'ramdisk_size must be 0'
assert struct.unpack_from('<I', img, 40)[0] == 2,         'header_version must be 2'
off = 0x1000 + 0x70 + 0x300000
assert img[off:off + len(payload)] == payload, 'payload is not at FD+0x300000'
print(len(img), hashlib.sha256(img).hexdigest())
```

**对两个候选的预测**（用于判读，不是结论）：
- `prelink-gfloader`（已在 boot_a）：若黑屏在 UniXNU 菜单/ DarwinBoot 前后 → 符合 GFander 老 loader 的窗口预期；若出现 DarwinBoot 打印
  `args pa 0x… window 0x…` 再黑屏 → 记录 pa/window，检查 `(pa & 0x1ffffff)==0x4000`。
- `prelink-fix3-oldfw`（bigheap）：预期进菜单、进内核后在 `arm_vm_init` 出现 `topOfKernelData=0`/`phystokv(0)` 一类 panic
  （因为其 loader 不写 8796 字段，`HANDOFF-CODEX.md:792`），这正好用来证明"必须换 loader"。

### 4.2 推荐路径：重建 FD + 重新打包（需一次配置改动与用户批准）

**Step 0：预检（不刷机）**

```sh
cd /Users/luminzhi/UniXNU
sha256sum GFander-kebab/build/xnu/kernel.macho kebabwork/prelink-16k.bin \
         kebabwork/out16/kebab/payload/payload.img prep/dtb/kebab-live.dtb
```
判据：kernel `bf50e1fa…`（24,340,936 B）、prelink `f6d6991c…`、payload `8d53a31d…`、
live DTB `8022e13b76259bfc8dcb96991293f1e127794b14ba2730f0dfda8e46ab675d43`（787,079 B；`HANDOFF-CODEX.md:42-44`）。
`pgrep -fl 'unixnu|build-xnu|xnu-work|make'` 必须为空（`HANDOFF-CODEX.md` 的并发构建教训）。

**Step 1：把 Mu-Silicium 的 USB device 栈关回 11-19 已知可用配置（需批准；§5-3）**
- `Mu-Silicium/Platforms/OnePlus/kebabPkg/Include/DXE.inc`：注释 `UsbfnDwc3Dxe/UsbDeviceDxe/UsbModeSet/UsbConfigDxe/UsbCdcConsole/UsbInitDxe`
  （当前在 `Mu-Silicium/Platforms/OnePlus/kebabPkg/Include/DXE.inc:74-100` 一带）；`APRIORI.inc` 同步删掉对应行；`RamoopsDump`（`:101` 附近）也先关（它读 `0xB0000000`，与 DXE 堆/ramoops 归属未验证，`uefi-kebab/README.md:30-32`）。
- 保留：`Sec.c` 无 `0x17C10008` 写、`KebabRamDiskPrebuilt`（`kebab.dsc:128`/`kebab.fdf:125`）、`PcdDebugPropertyMask=0x2F`
  （`SiliciumPkg.dsc.inc:69,80`）、`PcdFrameBufferDelay=0`（`:104`）、`SKIP_ALL=1`（`Event.c:256`）。
- 判据：`git -C Mu-Silicium diff` 只含这两处 USB/Ramoops 行；`grep -c "UsbfnDwc3Dxe\|UsbInitDxe" DXE.inc` 只剩注释。

**Step 2：构建 FD**

```sh
cd /Users/luminzhi/UniXNU/UniXNU
UNIXNU_UNIQUE_CHIP_ID="$(cat /Users/luminzhi/UniXNU/secrets/UNIXNU_UNIQUE_CHIP_ID)" \
./unixnu firmware -D /Users/luminzhi/UniXNU/GFander-kebab \
  --uefi /Users/luminzhi/UniXNU/Mu-Silicium
```
（`--uefi` 必须是我们那棵 `Mu-Silicium`，不是 `Mu-Silicium-gfander`——后者当前是小 payload 布局且是 GFander 老 loader。）
判据：`Mu-Silicium/Build/kebabPkg/DEBUG_CLANGPDB/FV/SILICIUM_UEFI.fd` 存在、大小 `73,400,320`（`0x4600000`）、sha256 记录；
`strings` 里有 `ExitBootServices attempt`（我们的 loader）；用 FV 工具确认 `KebabRamDisk` PE 的 sha 是 `2f22018a…`(70,144 B)；
FVMAIN taken < `0x300000`。

**Step 3：把 payload 注入 FD 的 0x300000**

```sh
cp /Users/luminzhi/UniXNU/Mu-Silicium/Build/kebabPkg/DEBUG_CLANGPDB/FV/SILICIUM_UEFI.fd /tmp/kebab-16k-loader.fd
dd if=/Users/luminzhi/UniXNU/kebabwork/out16/kebab/payload/payload.img \
   of=/tmp/kebab-16k-loader.fd bs=4096 seek=$((0x300000/4096)) conv=notrunc status=progress
```
判据（python 两行）：`open(fd).read()[0:0x300000]` 与构建出的 FD 前 3 MiB 相同；`fd[0x300000:0x300000+len(payload)] == payload`；
FD 总长仍 `0x4600000`。**不要**把 payload 叠到 FD 末尾（`0x4600000` 之后），否则 kernel_size 变化、boot header 失效。

**Step 4：打包 boot image（v2，负载在 +0x300000）**

```sh
/Users/luminzhi/UniXNU/UniXNU-kebab-stevedang/scripts/pack-bootimg.sh \
  /tmp/kebab-16k-loader.fd \
  /Users/luminzhi/UniXNU/prep/dtb/kebab-live.dtb \
  /Users/luminzhi/UniXNU/kebabwork/unixnu-kebab-16k-prelink-loader.img
```
判据：输出 `ANDROID!` v2、`kernel_size=0x4600070`、`ramdisk_size=0`、文件 74,199,040 B；
payload 在镜像 `0x1000+0x70+0x300000` 与 payload.img 逐字节相同；DTB 段存在；sha256 记录到 `kebabwork/BOOT-CANDIDATES.md` 或本轮日志。

**Step 5：刷机（用户当次确认）**

```sh
fastboot devices                     # 必须看到设备；未确认前不要刷
fastboot getvar current-slot         # 记录当前槽
fastboot flash boot_b /Users/luminzhi/UniXNU/kebabwork/unixnu-kebab-16k-prelink-loader.img
fastboot --set-active=b
fastboot reboot
```
判据：`Sending/Writing` 均 OKAY；不要 `fastboot boot`（ABL 拒绝未签名镜像）；`boot_a` 保持不动（但当前已被覆盖，见 §6）。

**Step 6：首启判读（屏幕 + 记录）**

| 现象 | 含义 | 下一步 |
| --- | --- | --- |
| UniXNU 菜单出现 | FD 外/UniXNU/loader 启动到菜单 | 选 `xnu`，看 DarwinBoot 打印 |
| DarwinBoot 打印 `NO WINDOW` | loader 没找到窗口（gfloader 预期；或我们的 Preferred/对齐问题） | 记录 window 值；loaders 改动（§5-1） |
| `args pa 0x… window 0x…`（`DarwinBoot.c:1117`）且 `(pa&0x1ffffff)==0x4000` | R2 满足 | 继续看内核早期控制台（`75/76/77` 等，`BOOT-CANDIDATES.md:15-16`） |
| 内核在 `arm_vm_init` 前黑屏 | loader/boot_args/镜像装载问题 | 用 bigheap 候选对照；在 loader 加四个字段打印（只读诊断） |
| `illegal PA 0x0`/`phystokv` panic | `topOfKernelData`/boot_args 未按 8796 写入 | 换推荐 loader（不是加内核兜底）；记录 panic 串 |
| 内核进入 `bsd_init`/mountroot | boot_args + 装载均过关 | 剩余是 root/userdata/trust cache（§6、`docs/gfander-16k-progress.md:25-26`） |

---

## 5. 参考里没有、需要用户批准才能做的部分

| # | 事项 | 为什么参考里没有/不能直接照搬 | 需要的批准 |
| ---: | --- | --- | --- |
| 1 | **loader 的 32 MiB 对齐改动**（`BLOCK_SIZE=SIZE_2MB`→`SIZE_32MB` 或 Preferred 改为 32 MiB 对齐集合；`DarwinBoot.c:25,573-601`） | 参考的 GFander 26KB loader 是另一套窗口逻辑；我们的 loader 来自 UniXNU/DarwinBoot，**只按 2 MiB 对齐**。证据只到"必须检查/可能改"（`kebabwork/notes/kernel-16k-plan.md:119`），没有现成 patch | 需要用户批准对 `UniXNU/drivers/DarwinBoot` 的代码改动；若实测 `pa` 已满足 0x4000 可不动 |
| 2 | **内核侧 boot_args 兜底**（Nov17 fix3 风格：`topOfKernelData` 为 0 时改成 `physBase+0x4000_0000`，`kebabwork/BOOT-CANDIDATES.md:15-16`） | 自研；会掩盖 root cause。参考主张 loader 修正（`DarwinBoot.c:1026-1032` 已有双写） | 只作为**临时诊断**需用户明确同意；长期不用 |
| 3 | **把 Mu-Silicium 的 USB device 栈/RamoopsDump 关掉**（§4 Step 1） | 当前树是 A2+CDC 实验配置（`HANDOFF-CODEX.md:952-964`：A 镜像没到菜单、UsbConfig 之后同步异常）；11-19 的已知可用配置是 USB 全关。参考的 GFander 固件默认开 USB（`kebab-UEFI/src/.../DXE.inc`），但那是他的 UFS/XNUPAY 链，不是我们的 | 需要用户批准这次配置改动（一次构建，仅本地） |
| 4 | **用 `unixnu payload` + `pack-bootimg.sh` 取代 GFander 的 `strip_ctf.py`/`check_loader.py`/`pack-payload.py`/`pack-boot.py`** | GFander 的这四个打包脚本在本地不存在（`docs/gfander-16k-progress.md:25` 记录缺失）；我们只能用现有链。好在当前 kernel 无 `__CTF` 段（实测 segments 无 `__CTF`），所以暂不需要 strip_ctf | 需要用户认可"打包链自研替代"；若未来构建开 CTF，需另补 strip 步骤 |
| 5 | **payload 里没有 trust cache**（`payload.json` 的 `trust_cache_sha256:null`） | 16K 线第一阶段只求到内核/早期用户态；8796 的 AMFI/launchd 需要 boot chain 的静态 TC。IPSW 里有 `StaticTrustCache`（`GFander-kebab/board.toml:20` 的 fetch 列表），但还没打进 16K payload | 后续需要用户决定：做 trust cache bundle（可参考 `refs/UniXNU-kebab/scripts/extract-ios-trustcache.py`、DarwinBoot `ValidTrustCaches`） |
| 6 | **20H392 userdata/root 重建**（`rd=ufsroot0`/root 匹配） | 不可逆；`docs/gfander-16k-progress.md:25-26` 已列为最后一步。16K kernel 的 `kernel_args` 仍带 `rd=ufsroot0`/`ufsroot=userdata`（payload.json），没有可用 userdata 时只能停在内核早期 | 用户批准后才做；先只做"到 arm_vm_init/早期控制台" |
| 7 | **当前 `boot_a` 已被 16K gfloader 候选覆盖**（`logs/flash-boota-16k.log:1-13`，含 `vbmeta_a` no-verify、`--set-active=a`） | 与 HANDOFF 硬限制"boot_a=Android+APatch 不要动"冲突；且之后没有落盘结果。这会改变"保底可启动镜像"的假设 | 需要用户决定：恢复 Android/APatch 槽、还是接受 boot_a 作为 16K 测试槽；任何回刷/恢复都要用户确认 |
| 8 | **GFander 预编译 PE 的 provenance**（26 KB DarwinBoot 没 pin 具体 UniXNU/DarwinBoot commit；`kebab-UEFI/BASE.txt` 只 pin 了 Mu-Silicium/Binaries/Mu_Basecore） | 无法证明该 26 KB PE 对应哪版源码；无法做"源码=二进制"复现 | 若坚持用 gfloader：需要用户接受"预编译黑盒"；否则改用我们源码构建的 loader（推荐） |

---

## 6. 当前状态、风险与下一步顺序

1. **当前可刷/已刷**：16K prelink 候选两个（`ce348f31…` gfloader、`999c8d7a…` fix3-oldfw）；gfloader 已刷到 **boot_a**（02:25），结果未采集。
2. **最小下一步（不刷机也能做）**：
   - 采集 02:25 那次启动的屏幕/串口（若设备已回 fastboot/Android，先记录；没有结果就不要重复刷）；
   - 按 §4.2 Step 1-4 构建"推荐 loader"候选（需要 §5-3 的批准），并预先把 `boot_b` 的基线镜像/槽位状态查清。
3. **刷机顺序建议**：先 `fix3-oldfw`（取证 boot_args，见预测），再"推荐 loader"；不要先反复刷 gfloader。
4. **明确不要做**：不要把 `repack-firmware.py`/96 MiB 模板链套到我们的 FD+0x300000 链；不要在 USB device 栈未验证时把它带进首启镜像；
   不要用内核侧兜底掩盖 `topOfKernelData=0`；不要混用 `Mu-Silicium-gfander`（小布局/GFander 老 loader）与 `Mu-Silicium`（大布局/我们的 loader）的 FD。
5. **验收边界**：本文件的所有 `boot_args`/窗口/预编译结论都是源码+字节级推导；只有 §4 Step 6 的屏幕判据与后续串口日志才算实机证据。

---

## 7. 250 字以内摘要

16K/8796 线固件侧梳理结论：四棵树分工为——`Mu-Silicium`（4K 主线，含 Nov19 修复与源码 DarwinBoot，但 USB 栈未验证）、`Mu-Silicium-gfander`（GFander UEFI+预编译 PE 的 16K 参考树，小 payload 布局）、`kebab-UEFI`（改动快照/26KB DarwinBoot、94KB UniXNU 来源）、`uefi-kebab`（交叉参考）。gfloader 的 GFander 26KB loader 只认 `darwinboot-memory-size`、要求连续窗口，与本机 7 GiB@0xC0000000 的 DRAM 图冲突（预期 NO WINDOW，Nov17 亦黑屏）；bigheap loader 不写 8796 `0x2d0/0x2d8`，只能取证。推荐用我们源码 DarwinBoot 重建 FD（已双写 8796 字段，需核对 32 MiB+0x4000 装载地址）。payload 偏移必须坚持 FD+0x300000 链，勿混 96 MiB 模板的 0x800000。需用户批准：loader 对齐改动、USB 栈回退、打包链替代、trust cache/userdata、以及 boot_a 已被覆盖的槽位恢复。

（约 245 字；本文件只读，未构建/刷机/改码）
