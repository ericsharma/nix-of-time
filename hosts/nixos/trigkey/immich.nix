{ ... }:

{
  services.immich = {
    enable = true;
    port = 2283;
    host = "127.0.0.1";
    mediaLocation = "/mnt/immich-data/immich";
  };

  # NixOS 26.11 ships Immich 3. The 2.7.5 → 3.x move migrates the database on
  # first start. Immich does not support downgrades: to go back, restore the
  # nightly pg_dumpall (./backup.nix). After it, assets imported before v3 need
  # Administration → Jobs → Extract Metadata → All.

  # The disk is mounted `nofail` (hardware-configuration.nix). If it is late or
  # unplugged, Immich must not start and write a new library onto the root
  # filesystem under the empty mountpoint.
  systemd.services.immich-server.unitConfig.RequiresMountsFor = "/mnt/immich-data";
}
