# 计划：kebab 首次出画面（参考栈，禁止自研）

更新：2026-12-01。所有动作必须写 `参考: 文件:行号`；参考里没有就不做，先回到本计划讨论。

## 0. 当前事实（有日志/图片证据）

| 项 | 状态 | 证据 |
| --- | --- | --- |
| 内核链接 + 镜像 | 成功 | `unixnu-kebab-*.img`，参考显示栈 `build-gop-legacy-display.py` 已产出 `libNativeLegacyDisplay.late.a` |
| 用户态 | **可达** | `348 : exec count` 多次涨到 0x140（`logs/live.log` 00:46–00:48） |
| 显示生命周期参数 | 参考完整集 | apfs-load / load / client / pm / register / gop / phase=4 / vsync=60（`refs/alioth/board.toml:495-590`）|
| Data 挂载 | **不稳定** | 有时到 exec，有时 `offline scratch Data mount failed: 2 @kern_exec.c:8465`（01:10:11 抓到原文） |
| 控制台 | 可用但自研 | USB 日志 + 面板静音（社区参考 0094）；panic 文本能打出来（01:10:11 抓到） |
| 面板 | 未见 UI | 只有系统启动画面/红条；显示 backend 是否 start 未证实 |

## 1. 三个未解问题（按优先级）

### P1（阻塞一切）Data 挂载 ENOENT 与显示生命周期相关

- 现象 A：`apfs-load + load + client`（不含 pm/register/gop/phase=4）→ 稳定到 exec（`573dae60` 时 4/4 成功；`7d53b723` 也成功）。
- 现象 B：加上 `pm + register + gop + phase=4` → 多次成功到 exec（00:46–00:48），但之后多次 `Data mount failed: 2`（01:05、01:10）。
- 源码事实：`validate/transfer/cpu-present` 只在 `NativeLegacyDisplay::validateSwap`（`UniXNU/drivers/GopFramebuffer/NativeLegacyDisplay.cpp:912`）里被读，**不可能**影响 Data 挂载；因此现象差异只能来自 (a) 竞态、(b) 二进制/补丁差异、(c) 我改过的控制台补丁改变时序。
- 参考中同款 panic 的已知根因是**编译进内核的 UUID 与 seed 不一致**（`refs/alioth/docs/evidence/2026-10-27-boot-diagnostics.md:797-870`）；本机三方已核对一致（seed=defconfig=`owner-data-volume.h`=9CBCD367…），**不是**该原因。
- 参考里 `native_owner_data_prepare` **没有等待/重试**（`UniXNU/patches/xnu-12377/offline-owner-systemos-mount.patch:194-240`），说明参考板上 Data 卷在挂载时必然已发布。

**诊断设计（一次刷机回答一个问题）：**

| 实验 | 配置 | 回答 |
| --- | --- | --- |
| E1 | 参考完整集 + `offline-legacy-reached=1`（band 阶梯） | 色带 3/4/5/6 判定死点；band5 出现=Data 已挂、死后面 |
| E2 | 完整集但 **phase=2**（`LegacyDisplayProbe.cpp:1230-1240`：phase 2/3/4 都保留实例，但只有 4 走 probe/start 分支） | 区分"保留实例"与"start 显示硬件" |
| E3 | 完整集但 `offline-legacy-gop=0` | 排除 `startHardware` 映射 GOP 的影响 |
| E4 | 完整集但 `offline-legacy-pm=0` | 排除 PM 生命周期回调 |
| E5 | 稳定基线（无 pm/register/gop/phase）重复 3 次冷启动 | 确认基线本身是否 100% 稳定 |

判定树：E1 若 band3 黄后停 → 死点在 late probe；band4 青后停 → bsd_init 后、exec 前（Data/root/union）；band5 橙后停 → Data 已过，死点在 exec/AMFI；band6 红 → 已到用户态，问题在显示/合成器。E2/E3/E4 用二分法把 P1 收敛到具体 start 子步骤。

### P2 显示 backend 是否真正 start（出画面的前提）

- 判据（参考已提供）：`native_legacy_stage`、`native_legacy_start_result`、band 8 (紫=客户端提交 swap)、band 9 (白=传输写 scanout)（`package/LegacyDisplayProbe.cpp:967-1010`、`refs/alioth/board.toml:545-565`）。
- 需要内核侧把 stage/verdict 打到 USB 或 band：参考的 band 阶梯已提供，**优先用 band**（不自研）。
- 里程碑 M2：band8 出现（说明 backboardd/CA 已找到 display 并提交 swap）。

### P3 日志/诊断通道可靠性

- 现状：自写 USB 控制台（`10063-kebab-usb-console.patch` + `cnptee` + `panel-mute`），与显示/时序耦合，已多次因它丢失日志。
- 参考正解：官方 **QcomXnuUsbDebug**（`refs/QcomXnuUsbDebug`，含 `patches/darwin23`、`soc/Sm8250.h`，README `docs/integration.md`）。
- 接入步骤（参考）：6 个内核单元加 `-DXNU_QCOM_USB_DEBUG=1` 与头路径；`scripts/build.py --soc soc/Sm8250.h` 产出 `libQcomXnuUsbDebug.a`；归档进内核；参数 `qcom-usb-debug=1`；随后删除自写 usb-console/usb-early 补丁与 `kebab_usb.c`。
- 风险：官方模块声明的验收平台是 SM8550/Darwin22；Darwin23 patch 存在但"待完整内核链接和实机验收"（README）。SM8250 配置已提供。属于**中等工程量**，但它是后续所有调试的基础，建议在 P1 收敛前先做。

## 2. 从"内核能跑"到"第一次出画面"的里程碑

| 里程碑 | 内容 | 判据 | 依赖 |
| --- | --- | --- | --- |
| M0 | P1 收敛：参考显示生命周期下 Data 100% 挂载 | 连续 3 次冷启动都有 `348 exec` | E1–E5 |
| M1 | display 注册 + start 成功 | band4/5 出现且日志中 `native_legacy_start_result != 0` | M0 |
| M2 | 客户端提交 swap | band8 紫 | M1 + SpringBoard/backboardd 运行 |
| M3 | CPU 拷贝写 scanout（首帧） | band9 白 + 面板图像 | M2 + `validate/transfer/cpu-present` |
| M4 | 桌面稳定 | SpringBoard 渲染且可交互 | M3 + 触摸/HID（ShengHidInput，参考 `refs/alioth/board.toml:137-150`） |

## 3. 每轮刷机的固定纪律

1. 一个镜像只回答一个问题（E1–E5 顺序执行），记录到 `docs/experiments.md`；
2. 每轮同时带上"下一轮探针包"：band 阶梯 + 必要的 mark（已有白名单机制）；
3. 刷机前确认唯一的 flasher 守护（`pgrep -fl flash-` 只允许一个），防止旧守护抢刷；
4. 每次刷机前记录：镜像 sha、参数快照、本轮问题、预期判定。

## 4. 自研 → 参考替换（并行，不阻塞 P1）

按 `docs/selfdev-to-reference.md`、`docs/selfdev-patches-inventory.md`、`docs/shengufs-migration.md`：

| 批次 | 内容 | 状态 |
| --- | --- | --- |
| B1 | 删除参考 archive 已提供的重复桩、死桩（9 个符号） | **已完成**（提交 `9baba83`，链接通过） |
| B2 | 面板静音改社区参考 0094 | **已完成** |
| B3 | 官方 QcomXnuUsbDebug 替换自写 USB 控制台 | 待做（P3） |
| B4 | 显示归档 HID 跳过 → ShengHidInput + IOHIDFamily 预链 | 待做（M4） |
| B5 | `KebabBlockStorage`/`KebabRamDisk`/`kebab-ufs` → ShengUfs+VerifiedRoot | 待做（大工程，见 shengufs-migration.md；不修 P1） |
| B6 | 163 条 kebab 补丁：84 探针删、39 功能逐项定去留、19+20 换参考实现 | 待逐项提交（需重生成上下文，一次性批量删除已证明不可行） |

## 5. 立即执行的下一步（按顺序，不跳步）

1. **停止随机构建/刷机**；等待用户确认计划。
2. 构建 E1（完整集 + `offline-legacy-reached=1`），刷机一次，拍照/读日志判定 band 死点。
3. 按 E1 结果执行 E2/E3/E4 中对应的一支（最多 2 次刷机）收敛 P1。
4. P1 收敛后接 B3（QcomXnuUsbDebug），再按 M1→M4 推进。
5. 每完成一个实验/批次，更新本文件与 `docs/experiments.md`，并提交。
