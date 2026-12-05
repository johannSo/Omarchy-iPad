#!/bin/sh
# RAM-boot the installed Omarchy A on the J120 with the A10X GPU DTB.
# linux/initrd: Omarchy's own (boot partition, 7.3.0-rc1-orchard-apple-16k).
# t8011-j120-gpu.dtb and powervr.ko: kernel tree ~/projects/OrchardLinux/trees/t8011-gpu
# (branch t8011-gpu-0a80, uncommitted), built with orchard build. The module and
# DTB are also installed on the iPad (updates/powervr.ko, boot entry devicetree).
cd "$(dirname "$0")" && exec orchard run --kernel linux --dtb t8011-j120-gpu.dtb --initramfs initrd \
  --firmware --device j120 --wait 30 --timeout 300 \
  --bootargs "root=PARTUUID=2ea33664-8a66-4b5c-a5d4-3b1a66dc647e rw rootwait fbcon=map:9 vt.global_cursor_default=0 pd_ignore_unused clk_ignore_unused"
