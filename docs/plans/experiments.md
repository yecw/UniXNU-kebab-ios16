# 实验记录（每轮刷机一条）

格式：日期 | 镜像 sha | 参数快照 | 本轮问题 | 结果/判定 | 下一步

| 日期 | 镜像 | 参数 | 问题 | 结果 | 下一步 |
| --- | --- | --- | --- | --- | --- |
| 2026-12-01 | 573dae60 | apfs-load+load+client+pm+register+gop+phase4+vsync | 显示生命周期是否破坏 Data | 4 次都到 exec 0x140 | 加 swap 门 |
| 2026-12-01 | ad6b3a75 | 同上 + validate | validate 是否影响 Data | 3 次 `Data mount failed:2`（01:05/01:10） | 做无 validate 对照 |
| 2026-12-01 | 02247fa9 | 同上，无 validate（对照） | 确认 validate 是否元凶 | **也 panic**（01:10:11）→ validate 无关 | 按计划 E1 band 阶梯定位 |
| 2026-12-01 | 654ba542 (E15) | 参考首帧全集 + RamBlock seed 等待（IOFindBSDRoot 先例） | Data ENOENT 竞态是否可修 | 待刷 | 若到 exec → 竞态修复；若仍 panic → 看 wait 是否执行/媒体是否真缺失 |
| 2026-12-01 | 7afc5d6a (E11) | phase=4 + band4/band5 探针 | 死点是否在 load_init_program 之后 | 照片：黄3+青4+橙5+灰7 → **已进入 load_init_program**，之后才是 Data ENOENT panic（与 boot-log-analysis 结论一致：非 DSC 卡死） | E13：pm=0 + 完整首帧 + marks-only USB |
| 2026-12-01 | be120cc1 (E10) | phase=4 + 色带，late probe 后加 band4 | 挂点在 probe 内还是之后 | 照片：黄3+青4+灰7 → late probe **正常返回**，挂点在 bsd_autoconf 之后 | E11：load_init_program 入口画 band5 |
| 2026-12-01 | 3bcf9444 (E9) | phase=2，色带，USB 关 | start 分支是否为挂点 | 仍黄+灰：phase=2 也调用 start（参考注释：只有 phase=4 走 DT attach 分支）→ 对照 phase 默认 1 能到 exec，确证"执行 start → 挂" | E10：late probe 返回后加 band4 标记 |
| 2026-12-01 | dc94083f (E8) | 色带 + USB 关 + pm 关 | PM 生命周期是否为挂点 | 仍黄+灰（band7 在，pm 无关）→ 结合 band7=registerService 说明 start() 已返回、挂点在 start 之后到 DSC 之间 | E9：phase=2 完全不走 start 分支 |
| 2026-12-01 | b0a0a67d (E7) | USB 关 + 色带 | exec 是否到达 | 照片：黄 band3 + 灰 band7，无 4/5/6 → 卡在 display start 之后、bsd_init 完成前；E6"稳定"是挂住（板子禁了 watchdogd） | E8：关 pm |
| 2026-12-01 | c6275264 (E6) | 完整集，USB 控制台关 | USB 逐字符写是否为 Data 竞态源 | **不再 20 秒复位、屏幕不变** → 竞态确认：控制台写拖慢启动 | E7：色带确认 exec 是否到达 |
| 2026-12-01 | a342d10f (E5) | 完整集，无 reached | 排除色带绘制 | 仍停 336 后 → 色带无关；对照"成功 4 次"的 573dae60，唯一差异是 USB tee 版本（当时被 panic 分支大量跳过→启动快） | E6：关 USB 控制台验证竞态 |
| 2026-12-01 | 95161f62 (E3) | 完整集 + reached，gop 关 | GOP 映射是否为 DSC 前卡死源 | 灰 band7 消失（start 未到 registerService，符合预期）；仍停 336 后 → GOP 无关；新怀疑 reached 画带本身 | E5 基线（无 reached） |
| 2026-12-01 | ce8569bb | 完整集 + reached=1 | E1：band 阶梯 | 照片：黄 band3（late probe 到达）+ 灰 band7（start/registerService 到达）；USB 日志止于 335/336 后，DSC map(318) 未出现 → 死在 late probe 之后、DSC 映射之前 | E3：关 GOP 映射 |
