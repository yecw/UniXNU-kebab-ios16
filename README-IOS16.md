# UniXNU-kebab-ios16

OnePlus 8T (kebab / KB2000 / SM8250) running the **iOS 16.7.16 (20H392) / XNU 8796 /
16 KiB** UniXNU port, derived from the public GFander `UniXNU-kebab` repository
(`afd09c5`). This repository carries the additions made on 2026-12-01 while bringing the
16 KiB line back up:

| Addition | Purpose |
| --- | --- |
| `scripts/build-xnu-16k-kebab.sh` | Builds XNU 8796 with the KEBAB machine config, 16 KiB pages, link address `0xfffffe0006004000` and the ordered board patch series (was untracked upstream) |
| `scripts/xnu-16k-compat/` | Five build-compatibility patches (IORPC kernelContent, qsort declaration, JETSAM config, KEBAB guard, plus the Mach-O/UBSan notes) |
| `patches/xnu-8796-kebab/0464-kebab-args-repair.patch` | Kernel-side repair of `topOfKernelData == 0` at `arm_vm_init` (the loader writes the Darwin23 boot_args layout; the 8796 kernel reads its own) |
| `scripts/pack-xnupay.py` | Packs a kernel + ramdisk into the `XNUPAY01` container used by the GFander firmware, per the public layout in `kebab-UEFI` `BootManager.c:1459-1503` |
| `docs/plans/` | Research and experiment records: missing-file inventory, firmware/loader analysis, first-light plan, experiment log |

## Status (2026-12-01)

- 16 KiB XNU 8796 kernel builds (463 board patches + 5 compat + the args repair above).
- Prelink against the iPhone X 20H392 donor kernelcache works
  (`slide=-0x1effcdc8000`, roots `apfs`/`AMFI`/`zlib`, early AMFI entry
  `0xfffffff005703c54`); donor kernelcache SHA256 `2ec297bac95bcba01046fd0148e97e7e5885c05a6c18827f39f534ba375c1221`.
- A 20H392 SHNGROOT userdata image (OS 5.6 GiB + SystemOS 2.7 GiB) can be built with the
  UniXNU `userdata` step; the raw size and window hashes are recorded in
  `docs/plans/gfander-16k-progress.md`.
- Boot reaches the kernel early console; the remaining stop is the 16 KiB bootstrap
  page-table state supplied by the loader, and the firmware/payload combination.
- GFander's verified pipeline scripts (`strip_ctf.py`, `check_loader.py`,
  `pack-payload.py`) were never published; the pieces needed here were re-derived from
  public sources (see `docs/plans/gfander-missing-files-plan.md`).

## Safety

No IPSW, Apple binaries, keybags, key blobs or private seeds are distributed here. Build
inputs are fetched from Apple's public IPSW and open-source XNU, as the recipes document.
