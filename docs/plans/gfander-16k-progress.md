# GFander iOS16 / XNU 8796 / 16 KiB 线：当前进度（2026-12-01）

用户决定从 4K iPadOS17 线切到 GFander 线后，本文件记录已完成的构建与产物。

## 已完成

| 步骤 | 结果 | 证据 |
| --- | --- | --- |
| 16K 内核构建 | ✅ 成功 | `GFander-kebab/build/xnu/kernel.macho`（463 板级补丁 + 5 compat；`XNU_NATIVE_PAN=1` 修掉 `Invalid register name "pan"`） |
| 参考源码 | 复用 | `GFander-kebab/refer/*` 软链到 `kebabwork/xnu8796/refer/*` 与 `kebabwork/xnu8796/xnu`（xnu-8796.141.3） |
| donor kernelcache | ✅ 提取并校验 | `kebabwork/ipsw16/kernelcache20H392.macho`，sha256 `2ec297bac95bcba01046fd0148e97e7e5885c05a6c18827f39f534ba375c1221`，与 `GFander-kebab/docs/BUILD-BASELINE-20261029.md` 记录的 donor 一致 |
| prelink（GFander 原位工具） | ✅ 成功 | `kebabwork/prelink-16k.bin` 62,234,624 B；命令：`scripts/p1-run/prelink-fix/emit_prelink.py --root apfs --root AMFI --root zlib --slide=-0x1effcdc8000 --early-security-init AMFI=0xfffffff005703c54` |
| payload + ADT | ✅ | `kebabwork/out16/kebab/payload/payload.img`（64 MiB，ADT 由 `make-kebab-adt.py` 生成） |
| boot 镜像（两个候选） | ✅ | `kebabwork/unixnu-kebab-16k-prelink-gfloader.img` sha256 `ce348f31…`（GFander 26KB loader 固件）；`kebabwork/unixnu-kebab-16k-prelink-fix3-oldfw.img` sha256 `999c8d7a…`（bigheap 旧固件） |

## 与 Nov17 的路线差异

Nov17 走的是 **native（无 prelink）**，`kernel-16k-plan.md` 已论证它会丢掉 13 个 Apple kext。
本次走的是 GFander **真正验证过的路线**：prelink 到 iPhone X 20H392 kernelcache。

## 待办

1. 首次上机（需用户当次确认只刷 `boot_b`）：先用 `gfloader` 候选（loader 布局与 8796 一致），失败再看 `fix3-oldfw`（bigheap 固件日志慢但能加载 payload）。
2. boot_args 布局（8796 `BOOT_LINE_LENGTH=608`/`memSizeActual@0x2d8`）与 `topOfKernelData=0` 的修复验证。
3. GFander 打包链缺失文件（`strip_ctf.py`/`check_loader.py`/`pack-payload.py`）：后台调研中，见 `docs/gfander-missing-files-plan.md`（plumbing）与 `docs/gfander-firmware-loader-plan.md`（gfander-reuse）。
4. 20H392 userdata/root 重建（最后做，不可逆）。

## 2026-12-01 续：公开资料与主机侧补齐

| 项 | 结果 |
| --- | --- |
| 公开仓库 | `kebabwork/mined-repos/`：`kebab-UEFI`（含 `BootManager.c:1459-1503` XNUPAY01 格式源码与预编译 PE）、`KebabCPU`、`KebabEarlyConsole`、`UniXNU-kebab-full`（全历史，含 `origin/ios16`） |
| 缺失脚本结论 | `strip_ctf.py`/`check_loader.py`/`pack-payload.py` 从未进入任何公开 git 历史（真私有）；payload 格式已由公开源码补齐，无需这些脚本 |
| 20H392 userdata | ✅ 用 Nov17 的 `kebabwork/xnu8796/scripts/unixnu/userdata.py` 构建：`kebabwork/xnu8796/out/kebab/userdata/userdata-root.img`，8,380,219,392 B，sha256 `2c2aca3f…`；OS 5,635,081,728 B @0x100000、SystemOS 2,743,074,816 B @0x150000000（报告 `userdata-root.json`） |
| GFander 格式 boot 镜像 | ✅ 新增 `GFander-kebab/scripts/pack-xnupay.py`（按公开 XNUPAY01 结构）；用它把 prelinked 16K 内核 + ADT 装进 96 MiB 容器：`kebabwork/unixnu-kebab-gfander-16k-prelink.img`，sha256 `5dbfa32e…` |
| 已删除内容 | 清理磁盘时删除了 Nov17 的旧 16K 诊断镜像（fix3/fix5/fix9 等），其二进制不再可用；后续 bootstrap 修复只能按参考重新推导（GFander 固件/loader 这条路可能不需要它们） |

## 下一步（设备侧，需用户）

1. 进 fastboot：`vbmeta_a`（关校验）+ `unixnu-kebab-16k-repair.img`（验证 ABL/内核）；
2. 授权后写 userdata（8.4 G）：`fastboot flash userdata kebabwork/xnu8796/out/kebab/userdata/userdata-root.img`；
3. 试 GFander 格式镜像：`kebabwork/unixnu-kebab-gfander-16k-prelink.img`（boot_b 或 boot_a）。
