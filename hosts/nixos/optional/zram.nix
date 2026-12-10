{ ... }:

# Compressed swap in RAM, tuned for zram rather than for a disk.
# Not in ../common: the RackNerd nodes also have a disk swap partition, and
# page-cluster = 0 / swappiness = 180 assume zram is the only swap.
# Source: https://lowendspirit.com/discussion/11543
{
  # No swap partition on trigkey or gmktec. zram absorbs the rare spike
  # (Immich ML, a large build) instead of the OOM killer.
  zramSwap.enable = true;

  # zswap in front of zram compresses each page twice. It is off by kernel
  # default today; pin it off so a kernel default change cannot turn it on.
  # Source: https://blog.bosscher.ch/posts/linux_memory_hierarchy/
  boot.kernelParams = [ "zswap.enabled=0" ];

  # No disk swap behind zram, so a full zram stalls the box in reclaim before
  # the kernel OOM killer acts. NixOS runs systemd-oomd by default but gives
  # it no cgroup to watch. This lets it kill the system.slice unit with the
  # most reclaim when system.slice memory pressure stays above 80% for 30 s.
  # Not enableUserSlices: oomd kills a whole leaf cgroup, and on trigkey every
  # tmux pane (each Claude session) shares one, manymux.service.
  systemd.oomd.enableSystemSlice = true;

  boot.kernel.sysctl = {
    # zram swap-in is a decompress, not a disk seek. Prefer to compress cold
    # anonymous pages over dropping page cache.
    "vm.swappiness" = 180;
    # Default 3 reads 8 pages ahead on each swap-in. That is wasted work on zram.
    "vm.page-cluster" = 0;
    # Start kswapd earlier, so allocations do not stall in direct reclaim.
    "vm.watermark_boost_factor" = 0;
    "vm.watermark_scale_factor" = 125;
  };
}
