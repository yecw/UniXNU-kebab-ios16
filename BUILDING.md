# 从干净检出构建 kebab 的可刷 boot 镜像

入口：

```sh
scripts/build-boot.sh all
```

单独阶段：`check`、`shim`、`fetch-refer`、`kernel`、`donor`、`prelink`、`payload`、`firmware`、`image`。

这条链复现的是 iOS 16.7.16 / XNU 8796 / 16 KiB 的 GFander 布局，不是 yecw/uefi-kebab 那条 iPadOS 17 线。后者把 FAT 载荷放在 70 MiB FV 内部的 `0x300000`，固件来源也不同。本文件不使用那条线。

产物 `build/boot/kebab-boot.img` 是 96 MiB 的 Android boot image v0。它只写 `boot_b`。用户态根卷在设备已有的 userdata APFS 上，本脚本不创建、不格式化、不覆盖 userdata。

本入口还没有在新提交上做过实机启动。历史实机结果见 [docs/BUILD-BASELINE-20261029.md](docs/BUILD-BASELINE-20261029.md) 和 [docs/STATUS.md](docs/STATUS.md)。

## 主机

| 阶段 | 主机 |
| --- | --- |
| `check`、`shim`、FAT 载荷、镜像拼接 | Linux 或 macOS。Python 3.11+（用到 `tomllib`）、clang、`llvm-objcopy`、`llvm-nm`、mtools（`mformat`/`mcopy`）、bash |
| `fetch-refer`、`donor` | 能访问 GitHub 和 `updates.cdn-apple.com`。供体解压需要 `pip install lzfse` |
| `kernel` 打补丁 | git。链接需要 macOS、Xcode、iphoneos SDK，以及脚本里的 fakeroot（`libplatform` / `libdispatch` / `AvailabilityVersions`） |
| `firmware` | Linux 或 macOS。clang、make、nasm、Python 3。Mu 的 BaseTools 由脚本从源码编译。`onecrypto` 目录仍要靠 stuart 的 extdep 下载，见下文阻塞项 |
| 刷机 | 已解锁 bootloader 的 OnePlus 8T，fastboot。只使用确认过的那台设备 |

历史 Mac 全量构建还用过 `KDK_13.5_22G74` 和 `patches/hosts/macos-dxb-13.5` 的四个主机补丁。`scripts/build-xnu-16k-kebab.sh` 不应用这四个补丁。那是另一条已上机的配方，不是本入口。

## 外部输入

都不进 git。`refer/`、`.cache/`、`build/` 已忽略。

### 开源树（`feeds.toml`，`scripts/build-boot.sh fetch-refer` 会核对提交）

| 名称 | 标签 | 提交 |
| --- | --- | --- |
| xnu | `xnu-8796.141.3` | `1b191cb58250d0705d8a51287127505aa4bc0789` |
| libplatform | `libplatform-316.100.10` | `a00a4cc36da2110578bcf3b8eeeeb93dcc7f4e11` |
| libdispatch | `libdispatch-1477.100.9` | `30fe6a7d945340ce69cef121132f049e810089a5` |
| AvailabilityVersions | `AvailabilityVersions-141.1` | `933f9360f1b70dfbda5548386a3d65e0358b4f7d` |

后三项是 UniXNU 公开 fakeroot 引脚，不是 KDK 13.5 的内容。

### 固件（`scripts/firmware-inputs.json`）

| 输入 | 值 |
| --- | --- |
| Mu-Silicium | `https://github.com/Project-Silicium/Mu-Silicium.git` @ `6c6755012728c9f7de748228758bad94d1e9a660` |
| 子模块 Binaries | BASE.txt / 补丁 0014 写 `c88f2796c4664703e61da9bc7435f77a52a87621`。这个提交不在公开的 `Project-Silicium/Device-Binaries` 上。Mu 提交 `6c675501` 的 gitlink 是 `a1501e0c2e642d6ac0d8f52c85af2a67b75a7799`，公开仓库里有它。0014 写明固件字节与上一引脚相同。脚本在 `c88f2796` 取不到时留在 `a1501e0` |
| 子模块 Mu_Basecore | `cfb93724a06ff86ff5ba971413368a7809ee42a5` |
| GFander/kebab-UEFI | `https://github.com/GFander/kebab-UEFI.git` @ `5d7942ba0c006b516850266a31e1cfff7cd7e3b1` |

`scripts/prepare-firmware.sh` 检出上述 Mu 提交，按顺序 `git apply` `patches/0001`–`0038`，再应用去掉子模块脏标记后的 `9999-worktree.patch`。`9999` 里 Binaries 和 Mu_Basecore 的新旧提交都是上面这两个哈希，只多了 `-dirty`。脏工作区的 diff 没有发布，脚本丢掉这两段。`git apply` 不会移动 mode 160000 的 gitlink，所以 0008/0014 把 Binaries 从基线 `a1501e0` 改到 `c88f2796` 的记录要由脚本再 `checkout` 一次。Mu 提交 `6c675501` 自己记录的 Binaries 是 `a1501e0c2e642d6ac0d8f52c85af2a67b75a7799`。

FV 为 `FD_BASE=0x9fc00000`、`FD_SIZE=0x300000`（3 MiB）。这和 `firmware/bootshim` 的参数一致。

### kebab-UEFI 带进来的二进制

这些是 UniXNU / DarwinBoot 的 PE32 和一块 FAT12，不是 Apple IPSW。脚本在应用补丁后按 SHA-256 核对，缺文件时从 kebab-UEFI 的 `src/` 复制。

| 文件 | 字节 | SHA-256 | 能否从本仓库重编 |
| --- | --- | --- | --- |
| `Platforms/OnePlus/kebabPkg/UniXNU/DarwinBoot.efi` | 26112 | `edecb31a2b9aa956500fb7ccb956568efab23c904bf66a0911fed05b07c0b96c` | 不是 [yecw/DarwinBoot](https://github.com/yecw/DarwinBoot) `5243c68` 的产物。对比见 [DARWINBOOT-YECW.md](docs/DARWINBOOT-YECW.md)。固件继续用这块钉住的 PE32 |
| `Platforms/OnePlus/kebabPkg/UniXNU/UniXNU.efi` | 94208 | `b00af6d65552ced991e0c93d4665afb2712e5b56b0da9eb6c124bdbcd9a85d02` | 0019 引入，9999 的二进制块替换。源码提交没有钉住，不能从“最新 UniXNU”重编后当作同一文件 |
| `Platforms/OnePlus/kebabPkg/UniXNU/UniXNUDxe.efi` | 14336 | `7f7d5d1f92f5770fa6dbf780f9bf4eabc633c09d8dfe2d9a3ba3f2d61b5217e1` | 0019 留下。最终 `kebab.fdf` 不引用它 |
| `Silicon/Silicium/SiliciumPkg/Drivers/XnuRamDiskDxe/XnuConfigFat12.img` | 524288 | `e944fec022c4b6188c05f7d59c4ed9af365dd2293a3ef2686a6649f7babf92be` | 生成器是同目录的 `mkfat12_dir.py`，但它要嵌入上一次构建出的 `UfsPassThruDxe`、`ScsiBus`、`ScsiDisk` 和 `XnuPayloadBlockIoDxe`。最后这个驱动的 `.c/.inf` 不在公开树里（GitHub 上也没有）。FAT 里已经有 `XNUPAY.EFI`。第一次链接必须用这块镜像 |

`XnuTestFat12.img` 在 `src/` 里，最终 fdf 不用它。

dsc 里有一行 `XnuPayloadBlockIoDxe.inf`。源码不存在时，准备脚本只在检出目录里删掉这一行，并写明原因。FV 仍然带上上面的 FAT12，BootManager 从那块盘加载 `XNUPAY.EFI`。

### 供体 IPSW

`board.toml` 的 URL：

```
https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77006/1158E502-D76D-4226-AA06-ED5E30CD1111/iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw
```

`scripts/extract-donor-kernelcache.py` 只用 HTTP range 取 `kernelcache.release.iphone10b`，解开 IM4P/LZFSE，去掉 28 字节 FAT 头。剥头后的 Mach-O 必须是：

```
2ec297bac95bcba01046fd0148e97e7e5885c05a6c18827f39f534ba375c1221
```

这是 [docs/BUILD-BASELINE-20261029.md](docs/BUILD-BASELINE-20261029.md) 记录的供体。整包 IPSW 没有单独的公开 SHA-256 可写进本文；成员 CRC 由提取脚本核对，剥头后的哈希上面这个。

### 构建时才提供、不能写进仓库的值

`UNIXNU_UNIQUE_CHIP_ID`（或 `pack-fat-payload.py --unique-chip-id`）。`board.toml` 写明它 required，且不存放。用设备自己的 64 位芯片标识，16 进制、不带 `0x` 以外的字符按脚本要求的 16 进制整数解析。

可选：`--avb-from` 指向一块已有的 96 MiB boot 镜像，只把它 `0x5FFFFC0` 之后的 AVB footer 抄进新镜像。没有 footer 的镜像也能拼出来；锁定的 ABL 可能拒绝没有合法 AVB 的镜像。

## 步骤

```sh
python3 -m pip install lzfse          # 只为供体解压
scripts/build-boot.sh fetch-refer
scripts/build-boot.sh kernel          # Linux 上只打补丁，链接以退出码 2 结束
scripts/build-boot.sh donor
scripts/build-boot.sh firmware        # 见下面的 onecrypto 阻塞
scripts/build-boot.sh shim
UNIXNU_UNIQUE_CHIP_ID=<16 进制> scripts/build-boot.sh payload
scripts/build-boot.sh prelink         # 要有 macOS 链出的 kernel.macho
scripts/build-boot.sh image
```

`kernel` 在 macOS 上调用 `scripts/build-xnu-16k-kebab.sh`：464 个 `patches/xnu-8796-kebab/*.patch`，再加 5 个 `scripts/xnu-16k-compat/*.patch`，链接地址 `0xfffffe0006004000`。产物 `build/xnu/kernel.macho`。

`prelink` 调用 `scripts/p1-run/prelink-fix/emit_prelink.py`，slide `-0x1effcdc8000`，根是 `com.apple.filesystems.apfs`、`com.apple.driver.AppleMobileFileIntegrity`、`com.apple.AppleFSCompression.AppleFSCompressionTypeZlib`。这是文档里的调用，不是 0609 那次把依赖闭包全部链进去的 Windows `package-build.py`（那个脚本和它的绝对路径不在公开仓库）。`scripts/data/fairplay-relocation-profile-20H392.json` 只服务 FairPlayIOKit，默认不传入，避免在没有该 kext 时要求每个条目恰好消费一次。

`payload` 用 mtools 写 64 MiB、卷标 `KEBABESP` 的 FAT。里面是 `EFI/UniXNU/unixnu.toml` 和 `EFI/UniXNU/Payloads/kernel.macho` 以及 `kernel.macho.adt`。有 prelink 产物时用 prelink，否则用 `kernel.macho`。

`image` 调用 `scripts/assemble-bootimg.py`：

```
0x000000  ANDROID! 头，page 0x1000，ramdisk_size = 0
0x001000  0x70 字节 BootShim + 3 MiB FV
0x800000  上面的 FAT（XNUPAY.EFI 只在这里挂 FAT 卷）
总长      0x6000000
```

载荷不走 Android ramdisk 字段。固件从 boot 分区的固定偏移读取它。这和 `docs/FIRMWARE.md` 的测量一致。`scripts/repack-firmware.py` 仍可用于手边已经有模板镜像时只替换 FV 或载荷。

`0x800000` 处必须是 FAT 卷。`XnuPayloadBlockIoDxe`（`XnuConfigFat12.img` 里的 `XNUPAY.EFI`）不解析 `XNUPAY01`：它把 `boot_b` 的 `[0x800000, +80 MiB)` 原样发布成只读 BlockIo，再让 FAT 驱动挂载。`XNUPAY01` 头（magic、version 1、512 字节、CRC32）只服务于公开 `BootManager.c:1457-1600` 的 `XnuUfsPayloadCheck`，那是另一条路径，两种格式共用同一个偏移、二选一。因此 `scripts/pack-fat-payload.py` 是本入口唯一可用的载荷打包器；`scripts/pack-xnupay.py` 的产物不会被 UniXNU/DarwinBoot 读到。驱动本身约 150 行，可按反编译结果重写成开源版本，见 2026-12-02 的私有 RE 记录。

## 预期产物

| 路径 | 内容 |
| --- | --- |
| `build/firmware/BootShim.bin` | 112 字节，ARM64 magic 在偏移 56，`_Payload` 在文件末尾 |
| `build/firmware/SILICIUM_UEFI.fd` | 3145728 字节 |
| `build/donor/kernelcache.macho` | 上面的供体哈希 |
| `build/xnu/kernel.macho` | 仅 macOS 链接之后 |
| `build/prelink/prelink.bin` | 仅 prelink 阶段成功之后 |
| `build/payload/payload.img` | 64 MiB FAT |
| `build/boot/kebab-boot.img` | 100663296 字节 |
| `build/boot/status.txt` | `all` 每个阶段的 PASS/FAIL |

拼好后可以再核对：

```sh
python3 - <<'PY'
import struct
from pathlib import Path
b = Path('build/boot/kebab-boot.img').read_bytes()
assert b[:8] == b'ANDROID!' and len(b) == 0x6000000
assert struct.unpack_from('<I', b, 8)[0] == 0x300070
assert b[0x800000:0x800003] == b'\xeb\x3c\x90'   # FAT boot sector (XNUPAY.EFI mounts FAT)
print('layout ok', len(b))
PY
```

FAT 载荷的前三个字节是跳转指令 `eb 3c 90`。`XNUPAY01` 容器不满足这个驱动的要求，见上。

## 刷机和恢复

只写已经确认的那台设备的 `boot_b`。先把当前能启动的 `boot_b` 留一份在电脑上。

```sh
fastboot devices
fastboot getvar current-slot
fastboot flash boot_b build/boot/kebab-boot.img
```

`Sending` 和 `Writing` 都是 `OKAY` 之后才 `fastboot reboot`。不要刷 `boot_a`，不要刷 `userdata`，不要重新分区。

进 fastboot：长按电源约 15 秒关机，再按住音量下和电源。新镜像不回到 fastboot 时，用留下的上一份镜像按同样方式写回 `boot_b`。内核起来之后 USB 控制台是 CDC-ACM（VID 1209）。panic 后的恢复走已有的 fastboot 路径，不从 KDP 继续执行。

本镜像不含系统卷。设备上如果还不是 20H392 那套只读 System / 加密 Data，刷 boot 不会把用户态准备好。检查 APFS 输入可以用 `scripts/prepare-apfs-inputs.py`，那一步不等于授权格式化。

## 原先缺什么，补上了什么

| 缺口 | 处理 |
| --- | --- |
| `scripts/build-firehose.sh` 是指向 `/Users/luminzhi/UniXNU/UniXNU/scripts/build-firehose.sh` 的断链 | 换成 UniXNU 仓库里同名脚本的副本，Linux 分支不再调用 `xcrun`。许可 BSD-2-Clause-Patent，文件头保留署名 |
| 没有不依赖 `signed.img` 模板的 boot 拼接 | 新增 `scripts/assemble-bootimg.py` 和 `firmware/bootshim/BootShim.S`（Mu-Silicium `BootShim.S`，基线提交与后来的 main 相同） |
| 没有 FAT 载荷打包（`pack-payload.py` 只存在于个人机器） | `scripts/pack-fat-payload.py`，布局对齐 UniXNU `scripts/unixnu/payload.py` 的 format 1，卷用 mtools 写 |
| 没有 loader 段数/跨度/对齐/入口检查 | `scripts/check-loader.py`，判据来自 `docs/HANDOFF-2026-10-29.md` |
| 供体 kernelcache 没有可重复的提取 | `scripts/extract-donor-kernelcache.py`，复用 `scripts/extract-ios-userland.py` 的 range 请求和 DER 解析 |
| 固件树、补丁和 3 MiB 构建没有入口 | `scripts/prepare-firmware.sh` + 已有的 `scripts/build-firmware.sh`（现在接收 Mu 检出路径，并在缺少包装脚本时从源码编译 BaseTools） |
| `refer/xnu` 等依赖没有列出 | `feeds.toml` 补上 libplatform、libdispatch、AvailabilityVersions；`scripts/fetch-refer.sh` 克隆并核对提交 |
| GFander 的 `strip_ctf.py` / `check_loader.py` / `pack-payload.py` / `pack-boot.py` | 公开仓库里没有这四个文件。CTF 剥离不在本入口里做；另外三个由上面的检查器、FAT 打包和 `assemble-bootimg.py` 按已记录的布局重写 |
| `XNUPAY01` 打包 | `scripts/pack-xnupay.py` 只对齐公开 `BootManager.c` 的校验路径；`XNUPAY.EFI` 不解析它，镜像的 `0x800000` 只用 `pack-fat-payload.py` 的 FAT |

## 在这台环境里跑过和没跑过的

在编写本文件的 Linux 环境里跑过：

- `scripts/test-boot-image.py`：6 项通过。BootShim 为 112 字节，magic 与 `0x9fc00000+0x300000` 正确；拼出的镜像长 `0x6000000`，`kernel_size` 为 `0x300070`，载荷在 `0x800000`；loader 检查接受对齐的 `__TEXT_EXEC`，拒绝错位和落在段外的入口。
- `scripts/pack-fat-payload.py`：用占位内核写出 64 MiB `KEBABESP`，`EFI/UniXNU/unixnu.toml`、`kernel.macho` 和 `kernel.macho.adt` 都在卷里。芯片标识用的是测试值 `1`，不是某台设备的标识。
- `XNU_PATCH_ONLY=1 scripts/build-xnu-16k-kebab.sh`：在 `1b191cb` 上按文件名打完 464 个板级补丁和 5 个 `xnu-16k-compat` 补丁，脚本以 0 退出。有空白字符警告，没有拒绝应用的补丁。
- `scripts/extract-donor-kernelcache.py`：range 请求取回 `kernelcache.release.iphone10b`（压缩 18176350 字节），LZFSE 解开后去掉 28 字节 FAT 头，SHA-256 等于 `2ec297bac95bcba01046fd0148e97e7e5885c05a6c18827f39f534ba375c1221`。
- `scripts/prepare-firmware.sh`：在 `6c675501` 上应用了 `0001`–`0038` 和去掉脏标记的 `9999`。四个预编译文件的 SHA-256 与 `scripts/firmware-inputs.json` 一致，其中包括从 `src/` 补上的 `DarwinBoot.efi`。dsc 里不存在源码的 `XnuPayloadBlockIoDxe` 那一行已从检出中去掉。`c88f2796` 不在公开的 Device-Binaries 上，Binaries 留在 `a1501e0`。下一步停在缺失的 `onecrypto-bin_extdep`，没有编出 `SILICIUM_UEFI.fd`。
- `scripts/build-darwinboot.sh`：从 yecw/DarwinBoot `5243c68` 编出 `DarwinBoot.efi`，36864 字节，SHA-256 `0682fa731baa1a1fd7a5360b0da76e51924b56181782bbb93c85b8b8cf7956df`。与钉住的 `edecb31a…` 不同，没有替换。记录在 [DARWINBOOT-YECW.md](docs/DARWINBOOT-YECW.md)。

没跑：macOS/Xcode 上的内核链接和 prelink，完整的 `SILICIUM_UEFI.fd`，真机 fastboot，任何 userdata 写入。

## 仍然阻塞完整镜像的事项

1. **内核链接**只有 macOS/Xcode 能做。Linux 只保证补丁按文件名顺序打到 `1b191cb`。
2. **`XnuPayloadBlockIoDxe` 源码未发布。** FV 依赖 FAT12 里的 `XNUPAY.EFI`。不能从源码重编这个驱动，也就不能用 `mkfat12_dir.py` 从头生成一块等价的 `XnuConfigFat12.img`。
3. **`DarwinBoot.efi` 不能换成 yecw/DarwinBoot `5243c68` 编出的文件。** 实测 36864 字节，SHA-256 `0682fa73…`，和钉住的 26112 字节 `edecb31a…` 不同。细节在 [DARWINBOOT-YECW.md](docs/DARWINBOOT-YECW.md)。`UniXNU.efi` 仍是钉死的 PE32。
4. **Binaries `c88f2796` 不在公开的 Device-Binaries 仓库里。** 0014 称固件字节未变。脚本因此使用 Mu 提交里的 `a1501e0`。若那次未发布的提交改了 USB 固件字节，公开树复现不了。
5. **`onecrypto-bin_extdep`** 要由 `DeviceBuild.py --update`（stuart）下载。钉住的 git 提交里没有它，所以这次没有调用 EDK2 `build`。
6. **prelink 根集合**是文档中的三个 bundle，不是 0609 实机镜像的完整依赖闭包。没有 macOS 链出的内核时，这一阶段不会产出。
7. **没有 AVB footer 的新镜像**在锁定的 ABL 上可能无法启动。可用 `--avb-from` 从自己的 96 MiB 备份抄 footer。这不是一份新的签名。
8. **用户态**不在 boot 镜像里。现有加密 Data / Root / nonce 保持不动；本流程不准备新的系统卷。
