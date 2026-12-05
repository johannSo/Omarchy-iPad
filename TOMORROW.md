# A10X GPU bring-up — day sheet (2026-12-01)

Device: **J120**, iPad Pro 2 12.9" Wi-Fi (iPad7,1), T8011 / A10X. Omarchy A is
installed on it (installer log 2026-11-30). RAM boots only for GPU work.

## What the prep established (2026-11-30, offline)

| Fact | A10 (T8010, works) | A10X (T8011, ours) | Source |
|---|---|---|---|
| GPU kext | `AGXG9P` | **`AGXG9G`** (own kext) | 21H461 kernelcache kext list |
| Firmware kext | `AGXFirmwareKextG9PRTBuddy` | `AGXFirmwareKextG9GRTBuddy` | same |
| Firmware image | 0x5b320 B @ 0xd41edf, sha256 1044794… | **0x5c320 B @ 0x1080a1f, sha256 f9c8b823…** | `__TEXT,__const` after `\0Release\0`; size from `requestFirmwareBinary` (movz 0xc320 / movk 0x5) |
| Firmware build | RTKit-2419.140.12 | same RTKit, same ARM32 reset code, identical strings | `strings`, header words |
| RGX / Fender / IOP MMIO | 0x201000000 / 0x201d00000 / 0x201d20000 | **identical** | ADT `sgx`, `gfx-kf` reg |
| Mailbox IRQs (Linux order) | 189 190 191 192 | **185 186 187 188** | ADT gfx-kf `[186,185,188,187]` |
| sgx IRQs | 185-188, 193 | 181-184, 189 (all minus 4) | ADT sgx; `meta-sw-interrupt` decodes to AIC word 5 bit 29 = 189 |
| PMGR GFX | index 5 → 0x80328 | index 7 → **0x80338** (already `ps_gfx` in t8011-pmgr.dtsi) | ADT pmgr devices |
| GFX-SGX / GFX-KF / GFX-BUSY | 148/149/150, alias GFX | same | ADT pmgr devices |
| GPU perf states | filled by iBoot | static ADT has `perf-state-count = 0` → read the live ADT (`orchard capture-adt`) | ADT |
| Display | ADBE pipe (`disp0,t8010`, many regs) | **H9G pipe** (`disp0,t8011`, one 0xe0000 window, subframe/KSF props) → simpledrm only for now | ADT disp0 |
| CORE_ID / BVNC | 0x011b0602 → 13.10.6.2, 6 clusters | **unknown — first thing to read on the device** | — |

The kexts don't compare CORE_ID against a constant, so the BVNC can't be read
offline. Cluster count matters: the A7 firmware refused to record a draw with
the wrong one (pvr_apple.c device_info_init).

## What is ready

- Tools: `podman` 6.2.1, `ipsw` 3.1.756 (checksum-verified), arm64 emulation;
  `orchard doctor` is all ready.
- Apple data (local, not in any repo): `apple-data/21H461/`. It holds both
  kernelcaches, the DeviceTree im4p files, the parsed ADT JSON (`dt/`) and the
  extracted firmware (`fw/`).
- Firmware staged (gitignored): `gpu/tools/a10/rootfs/lib/firmware/apple/gfx-t8011.bin`
  (+ gfx-t8010.bin). Reproducible with `gpu/tools/a10/tools/extract-firmware-t8011.sh`.
- gpu repo, branch `a10x-prep` (uncommitted):
  - `tools/a10/payload.toml` → `orchard.toml`. orchard 0.3.5 refuses the old file.
  - `tools/a10/tools/extract-firmware-t8011.sh`.
- Kernel worktree `~/projects/OrchardLinux/trees/t8011-gpu`, branch `t8011-gpu`
  at ce191fb3 (= orchard's kernel lock). It has one uncommitted change in
  `t8011.dtsi`: the `gpu` alias, `gpu_opp`, the `gpu@201000000`
  (`apple,t8011-gpu`, `firmware-name = "apple/gfx-t8011.bin"`) and
  `gpu_mbox` nodes. These are inert until the driver matches the compatible.
- Mesa: `~/projects/OrchardLinux/mesa` (main). Images
  `orchard-mesa-g9p:{sid,trixie}` and `orchard-mesa-g9p-runtime:sid` are
  built (arm64).
- No push rights on OrchardLinux/linux or /mesa. A PR needs a fork under
  johannSo.

## Morning, in order

1. **Driver match.** In `trees/t8011-gpu`:
   - `pvr_apple_t8010.c`: add `pvr_apple_chip_t8011`, a copy of the t8010 struct
     with `.fw_name = "apple/gfx-t8011.bin"`. Keep `perf_state_max` at 6 until
     the live ADT says otherwise.
   - `pvr_drv.c`: add `{ .compatible = "apple,t8011-gpu", .data = &pvr_device_data_apple_t8011 }`
     and declare the chip in `pvr_apple.h`.
   - `pvr_device.c` `pvr_gpu_support_level()`: the A10X BVNC goes here once it
     is read. Until then expect a refusal that names the BVNC. That refusal is
     the measurement.
   - `pvr_apple.c` `pvr_apple_device_info_init()`: `num_clusters` from the
     CORE_ID's N, not a fixed 6.
2. **Build:** `orchard build gpu/tools/a10 --device j120 --kernel ~/projects/OrchardLinux/trees/t8011-gpu`.
3. **Boot (needs your go, iPad in DFU):** `orchard run gpu/tools/a10 --yes`.
   Then, before loading any driver:
   - `orchard capture-adt`: keep the live `sgx` perf-states.
   - Power on Fender as the A10 notes do: write 0x11 to 0x201d01000 and wait
     until it reads back 1. Then `devmem 0x201000018 64` gives CORE_ID and
     `devmem 0x201000020` gives CORE_REVISION.
4. `modprobe powervr exp_hw_support=1`. Expect the RTKit HELLO (endpoints
   0x20/0x21), the init data accepted (`U+0x14 == 1`), then
   `out/pvr-*` compute/triangle and `vk-tri` / `vk-suite.sh`.
5. **Mesa:** add `src/imagination/common/device_info/apple-a10x.h`, a copy of
   apple-a10.h with the A10X BVNC and `num_clusters`. Add its case in
   `pvr_device_info.c`. Then Zink kmscube onto simpledrm (PRIME copy).

**If the init data is refused:** capture what the G9G kext writes on iPadOS
(palera1n + `gpu/tools/a10/ios-capture`). Then diff it against the A10's.

---

## Results, 2026-12-02 (on the J120)

**Milestone:** the A10X GPU firmware boots under Linux, accepts the A10-format
init data, and powervr registers the GPU (`GFX firmware initialized`,
`[drm] Initialized powervr 1.0.0 … minor 1`). Log:
`apple-data/live/logs/2026-12-02-first-init.kmsg`.

### What was found
- **Boot freeze (not GPU):** the J120 freezes when the kernel switches off
  unused power domains (`PM: genpd: Disabling unused power domains`, async, so
  the last screen line is either that or `Run /init`). It hit every
  `orchard build` image and, intermittently, stock ones. Workaround:
  bootargs `pd_ignore_unused clk_ignore_unused`. Worth an orchard issue; the
  domain is still unknown. (The AOP also crash-logs at boot; may be related.)
- **Firmware memory map:** the G9G firmware's data ends at 0x8ff04 (start-up
  literal at fw 0x470), against the A10's 0x8ecc4. All data sections are
  +0x1000. The A10 layout put the RTKit crashlog buffer on top of the firmware
  data, so RTKit stalled after HELLO. Fix: per-chip `fw_runtime = 0x90000`
  (`pvr_apple_chip`, branch `t8011-gpu-0a80`, uncommitted).
- **GPU perf states:** 4 (426, 616, 848, 1086 MHz) from the live ADT, so
  `perf_state_max = 4`.
- **Open blocker: the host CPU cannot touch RGX registers on the A10X.** Any
  AP read of 0x201000000+ hangs the CPU. This holds cold, with the core at
  Fender state 1 or 4, with the firmware running, and with Fender +0x10 = 7.
  (On the A10 the same reads work.) The driver only needs that for the
  CORE_ID read (skipped with `gpuid=`), for `switch_vm` (MMU CBASE writes on
  the first job) and for fault dumps. Leads: Fender +0x3008 = 0xAAA (six
  2-bit fields, A10X only) and +0x3014 = 0x80000000; the G9G kext/firmware
  may reach RGX through another path. The BVNC is still unknown: 13.10.12.2
  is a placeholder.
- **Runtime PM:** after idling, the power-off stalls with `Fender power state 0
  not reached (0x10)`; the firmware still shuts down cleanly.
- Fender with the firmware running: +0x14=6, +0x1000=1, +0x1004=5,
  +0x200c=0x0C500000, +0x2010=8, +0x201c=0x100000, +0x2040=6, +0x2048=1,
  +0x2050=0xF, +0x2054=0x2F, +0x3008=0xAAA, +0x3014=0x80000000.

### Boot recipe that works
Our own `orchard build` images are fine too once the bootargs carry
`pd_ignore_unused` (not yet retested). The proven one:

    K=~/.cache/orchard/components/kernel-j120/b4339232*/kernel/Image.gz      # stock kernel 0a808a73
    I=~/.cache/orchard/recipes/nightly-20261130-31425a6ba2f2/examples/hardware-check/out/apple-16k/initramfs.cpio.gz
    D=<newest ~/.cache/orchard/components/kernel-tree-j120/*/kernel/j120.dtb> # our tree, GPU nodes on
    orchard run --kernel $K --dtb $D --initramfs $I --firmware --device j120 \
      --bootargs "console=tty0 loglevel=7 rdinit=/init pd_ignore_unused clk_ignore_unused"
    orchard push <tree build>/…/powervr.ko /root/gpu/powervr.ko
    orchard push apple-data/21H461/fw/gfx-t8011.bin /lib/firmware/apple/gfx-t8011.bin
    orchard exec -- sh -c 'modprobe gpu-sched; modprobe drm_exec; modprobe drm_gpuvm;
      insmod /root/gpu/powervr.ko exp_hw_support=1 gpuid=13.10.12.2'

Live kernel log on the PC: `orchard exec -- cat /dev/kmsg > log` (BusyBox
dmesg has no -w). The user enters DFU with `orchard dfu enter`.

### Next
1. Find how the A10X reaches RGX: the G9G kext's RGX accessors and the
   firmware's use of Fender +0x3000..+0x3014; then try +0x3008 values.
2. Get the real BVNC (from the firmware's data in the window, or once RGX
   is reachable).
3. First job: a userspace test (vk-compute-test needs Mesa on the device).
4. Fix the stuck Fender power-off; find the genpd domain that freezes the J120.

## Results, 2026-12-02 evening: Omarchy A runs

- Omarchy A boots from the SSD by RAM boot of its own kernel/initrd/dtb
  (pulled to scratchpad/omarchy/) with `pd_ignore_unused clk_ignore_unused`:
  `orchard run --kernel linux --dtb t8011-j120.dtb --initramfs initrd --firmware --device j120
   --bootargs "root=PARTUUID=2ea33664-8a66-4b5c-a5d4-3b1a66dc647e rw rootwait fbcon=map:9 vt.global_cursor_default=0 pd_ignore_unused clk_ignore_unused"`
- The workaround is now persistent in /etc/orchard/boot-entry (backup .orig) and
  the boot entry (boot-entries sync).
- Disk: nvme0n1p1 Container (APFS), p2 boot (vfat, 89e42a05), p3 omarchy-a (ext4, 2ea33664).
  The hardware-check RAM payload sets the NVMe disk ro.
- m1n1 T8011 storage port: ~/projects/OrchardLinux/trees/m1n1-t8011 (branch
  t8011-apcie-nvme, afaff35b, local commit). Built via orchard worktree
  ~/projects/OrchardLinux/trees/orchard-t8011-m1n1 (lock -> file:// m1n1 clone).
  Loader: ~/.cache/orchard/components/m1n1/4cb42953.../m1n1.bin. Next: `orchard launch --m1n1 <it>`.
- genpd freeze: clk pass is fine; domain not identified yet (see ISSUE-DRAFTS.md).
- ADT sgx power-gates [148 GFX-SGX, 150 GFX-BUSY] are virtual (flag 16), not a hidden GPU domain.

## 2026-12-02 night: RGX blocker SOLVED (dwi)

- Cause of every RGX hang on the A10X: PMGR `dwi` (PS 0x20e080110) is off at
  Linux handover (reads 0xA00). DWI carries voltage requests to the PMIC (A8X
  finding, gpu/a8x/DWI-CORE-ID.md). With `devmem 0x20e080110 32 0xf` (-> 0xFF),
  then ps_gfx on, then Fender +0x1000=0x11: CORE_ID reads fine.
- GPU bridges 7/9 (0x201f00000/0x201f80000) still held iBoot's settings
  (0xf / 0xc0010005 / 0xff / 0xff): no replay needed.
- **A10X BVNC = 13.7.12.2**: CORE_ID 0x011B0C02, CORE_REVISION 0x000D0700
  (A10: 0x011b0602 / 0x000d0a00 = 13.10.6.2). 12 clusters.
- powervr without gpuid= then read it itself, booted fw, Fender state 4,
  renderD128. Runtime-suspended fine after.
- DON'T read Fender while the GPU is runtime-suspended (GFX off): hard hang, reboot.
- Fixes: t8011-pmgr.dtsi ps_dwi `apple,always-on`; pvr_device.c 13.7.12.2
  experimental; pvr_apple.c num_clusters 12. Mesa worktree
  ~/projects/OrchardLinux/trees/mesa-a10x (branch a10x-device-info): apple-a10x.h.
- Next: Vulkan smoke on Omarchy A (gpuid=13.10.6.2 trick = A10 Mesa table, or
  the A10X Mesa build); then render path per-cluster regs (pvr_apple_t8010.c
  apple->cluster/cluster0/cluster1 from A10 captures) for 12 clusters.

## 2026-12-02 late night: A10X GPU desktop WORKS

- First Vulkan run (installed Mesa, gpuid=13.10.6.2): geometry jobs finished,
  fragment jobs hung (stamp 0). Cause: **G9G's StartTA/Start3D register blocks
  differ from G9P's.** From the fw disassembly (Start3D loads fw 0xc02c-0xc2c2,
  StartTA clusters up to 0xb164):
  - Start3D 64-bit block: 0xfa8, 0xfb0, 0xfb8, **0xfc0 x3 pipes** (A10: x2),
    0xf48..0xf68, 0xf28, 0x6a0..0x6b8, 0xf30, **0x11020 x12, 0x11080 x12**, 0xfd0
    = 42 words (A10: 29). The 32-bit block is unchanged.
  - StartTA: 0x11030 for **12** clusters (34 words; A10 28).
- Fix (kernel tree t8011-gpu, uncommitted): job structs carry regs64_count;
  pvr_apple_t8010.c builds the block from {clusters, pipes} = {6,2} for the A10
  (same 29/28 words as before) and {12,3} for the A10X, cluster n taking the
  extension's value n % 6. No uAPI or Mesa change.
- Result: `gpu-probe` PASS (Zink on PowerVR, 2048x2732, green read back);
  Omarchy's login session picks the GPU desktop by itself (Labwc gles2 on
  renderD128 via Zink, Quickshell on Qt Quick GPU). Screenshots correct; no GPU
  errors; runtime suspend/resume works.
- Installed on the iPad (reversible):
  - /usr/lib/modules/7.3.0-rc1-orchard-apple-16k/updates/powervr.ko (+ depmod)
  - /etc/modprobe.d/powervr-a10x.conf: exp_hw_support=1 gpuid=13.10.6.2
  - /usr/lib/modules/<v>/dtb/t8011-j120-gpu.dtb, /etc/orchard/boot-entry
    devicetree=t8011-j120-gpu.dtb (backup boot-entry.pre-gpu), synced.
  - Revert: restore boot-entry.pre-gpu + boot-entries sync, rm updates/powervr.ko
    + depmod, rm the modprobe.d file.
- Boot kit (outside the scratchpad): Omarchy-ipad/boot-kit/j120-omarchy-gpu/boot.sh
- Session restart without reboot: stop greetd, kill the old labwc (logind
  leaves it running), rm /run/greetd.run, start greetd.
- Open: Mesa with apple-a10x.h (trees/mesa-a10x) through the mesa package so
  the kernel can report the real 13.7.12.2 (drop gpuid=); remove bringup
  logging; genpd culprit; m1n1 launcher test; commits/PRs when asked.

## 2026-12-04: Mesa knows the A10X, the gpuid= stand-in is gone

- The Mesa package `mesa 1:27.0.0.4-2` with `0001-a10x-device-info.patch` (recipe in
  ~/projects/OrchardLinux/trees/packages-a10x, branch mesa-a10x, uncommitted) was built
  with `orchard build --device j120 --packages ...` on the **pi** (native arm64,
  15 min; x1 under qemu takes 4-5 h). Setup there: ~/orchard-build/{omarchy-a,packages-a10x},
  orchard in ~/.local/bin. The build log ends with a PermissionError after mesa is done:
  build.py hardlinks the package (owned by the container's uid 1001) and Ubuntu's
  fs.protected_hardlinks refuses. The package is fine; fix belongs in omarchy-a tools/build.py.
- The package is in boot-kit/j120-omarchy-gpu/ (sha256 35e92f20...).
- Installed on the iPad with pacman -U. /etc/modprobe.d/powervr-a10x.conf is now
  `options powervr exp_hw_support=1` (old one with gpuid=13.10.6.2 is in
  /etc/orchard/powervr-a10x.conf.gpuid-bak). The driver now uses the real BVNC 13.7.12.2.
- gpu-probe: `GPU-PROBE PASS renderer=zink Vulkan 1.2(PowerVR Apple A10X ...)`;
  labwc runs on gles2/zink on renderD128.
- Revert: copy the .gpuid-bak back to /etc/modprobe.d/powervr-a10x.conf (works with
  either Mesa). The old mesa 1:27.0.0.4-1 is not in the pacman cache.
- The published mesa is now 1:27.0.0.5-1 (f61699f4), so `pacman -Syu` would replace
  ours with one that lacks the A10X entry; then the desktop falls back to software
  rendering until the gpuid= stand-in is restored or the patch lands upstream.
- USB network gadget stalled once ~1 min after boot (NETDEV WATCHDOG on the host);
  replugging the cable fixed it.

## 2026-12-04: kernel PR opened

- https://github.com/OrchardLinux/linux/pull/174 "drm/imagination: apple: Add the A10X (T8011) GPU",
  branch t8011-a10x-gpu on fork johannSo/linux (worktree ~/projects/OrchardLinux/trees/t8011-a10x-gpu),
  5 commits on origin/main 0f45b24b, Signed-off-by johannSo. Bring-up logging dropped; num_clusters
  switch: A7 4, A10X 12, else 6. Builds with orchard build (j120); the rebased build is not booted yet.
- Follow-ups: Mesa PR (A10X device info) to OrchardLinux/mesa, packages recipe, orchard PR
  (J120 firmware recipe for gfx-t8011.bin + kernel bump) after the kernel PR merges.

## 2026-12-05: #174 merged, stock kernel works, follow-up PRs

- linux#174 merged (henrikklee added c656ae4d: A10X geometry block at +0x780 so all 34 StartTA
  words fit). orchard 0.3.24 locks linux 33fa48a3 (has it); gfx-t8011.bin recipe exists (83187007).
- iPad now: omarchy-a 0.4.10, linux-orchard-apple-16k 0.3.24 (installed over the old unowned
  kernel files, 37 platform files + modules overwritten; none were owned), mesa 1:27.0.0.6-2
  (A10X patch, built on the pi; package in boot-kit/j120-0.3.24/). Boot entry back to stock
  (boot-entry.orig: t8011-j120.dtb, no pd_ignore_unused); backups boot-entry.pre-0.3.24/.pre-gpu.
  updates/powervr.ko and t8011-j120-gpu.dtb removed. modprobe.d keeps exp_hw_support=1 until linux#188.
- Stock test (RAM boot: package vmlinuz + stock dtb + old initrd + stock bootargs): no freeze
  without pd_ignore_unused (the freezes were genpd turning DWI off); gpu-probe PASS A10X, labwc on
  GPU, no GPU errors, runtime suspend. Screenshot logs/j120-0.3.24-gpu-desktop.png.
  Unrelated: apple-aop "co-processor has crashed" (-62) in that boot.
- `orchard launch` (CLI 0.3.20): m1n1 says "No installed system was found" on this 11-30 install.
  Not investigated. USB NCM gadget stalls ~1 min after boot/replug (NETDEV WATCHDOG), repeatedly.
- PRs: mesa#58 (A10X device info), linux#188 (A10X supported, CI green), orchard#582
  (J120 gpu_desktop working, J121/J207/J208 untested). After mesa#58 a Mesa release is needed for
  the packages repo to pick it up (packages tracks mesa releases).
- pi: podman, libarchive-tools installed (omarchy-a build needs them); orchard 0.3.20.
- 15:00-15:31 `orchard launch` fixed: stale loaders (`orchard data update`), then an m1n1 apcie-nvme
  stale-completion bug (cid 27/43, logs/launch-0.3.24-j120-nvme-stale-cqe.log). Fix eef31712 on
  m1n1 branch apcie-nvme-cqe-phase (trees/m1n1-cqe); `orchard launch --m1n1
  boot-kit/m1n1-cqe-fix/m1n1.bin` boots the installed system. PR OrchardLinux/m1n1#26
  (refs orchard#570). Host GUIs updated (launcher 0.3.18).
