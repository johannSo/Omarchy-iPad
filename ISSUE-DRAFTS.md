# Issue drafts (not filed; for review)

## 1. OrchardLinux/m1n1 (PR) / orchard (issue): J120 `orchard launch` fails: no apcie,t8011 storage in m1n1

**Title:** J120 (A10X): launcher can't start an installed system, m1n1 has no `apcie,t8011` storage

On a J120 (iPad7,1, iPadOS 17.7.11 21H461) with Omarchy A installed, `orchard launch`
and the Orchard app stop with "this loader has no storage support for the device".
m1n1's boot manager `STORAGE_INIT` returns 0 because `main_storage_start()`
(src/utils.c) and `apcie_socs[]` (src/apcie_nvme.c) know only `apcie,t8010`,
`apcie,s8003` and `apcie,s8000`; the J120 ADT says `apcie,t8011`.

Differences from T8010 that a port needs (from the J120 live ADT and Linux's
`pcie-apple-h9p.c` T8011 path):

- apcie `reg`: 6 ports with two windows each, so rc/phy/phy-ip are indexes
  13/14/15 (0x600000000, 0x600008000, 0x60a000000), not 9/10/11.
- Common init: PHY tunables, CTL3 enable, wait RC 0x24 bit 0, clear 0x30 bit 0,
  common tunables (port windows of enabled ports only).
- Port 0: NVMe mode (CTL1=1, then RC 0x110=1) before the port powers up;
  port ready on RC 0x24 bit 4; pipe reset RC 0x128 bit 4, wait 0x104 bit 0;
  pipe-clock wait on LINKSTS bit 2 (two ungated samples); T8011 config/port
  tunables; storage port clears 0x130 bit 1.
- GPIOs use the S8000 function encoding (mask 0x27f, value 0x202).
- NVMMU init polls bit 16; pci-l1pm-control 0x4054000f.

A port of this is on branch `t8011-apcie-nvme` (one commit, afaff35b, local).
Built through an orchard worktree's lock. Device test: PENDING.

## 2. orchard: J120 boot freezes at "PM: genpd: Disabling unused power domains"

**Title:** J120: boot freezes after "PM: genpd: Disabling unused power domains" (or "Run /init")

Seen on a J120 with orchard nightly 2026-11-30 (kernel 7.3.0-rc1, 0a808a73) and
the installed Omarchy A kernel. Every boot of RAM payloads and the installed
system froze: the screen ends at "PM: genpd: Disabling unused power domains",
or a line later at "Run /init as init process", since genpd powers the unused
domains off from a workqueue. No panic or SError is shown; the CPU hangs.
With `pd_ignore_unused clk_ignore_unused` every boot completes (hardware-check
RAM payload several times; installed Omarchy A, rootfs from NVMe, greetd up).

The clock pass is not it: "clk: Disabling unused clocks" prints and returns
before the genpd line. With `pd_ignore_unused` every domain still on is either
`apple,always-on` or has an attached device (genpd summary attached), so the
domain cut at late init is probably one whose consumer has not probed or
attached yet at that point (PCIe is a candidate: the controller probe waits for
its DARTs while ANS is live). Not yet bisected per domain.

This may be the board README's "About half of the boots fail early".

Workaround: add `pd_ignore_unused clk_ignore_unused` to the entry
(`/etc/orchard/boot-entry` options, then `boot-entries sync`).
