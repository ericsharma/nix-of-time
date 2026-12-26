# Every hour, keep only the newest Rust build of each repo, up to limitGB.
# What it removes and why: pkgs/cargo-target-cap.nix. Import with a limit:
#   (import ../optional/cargo-target-cap.nix { limitGB = 20; })
#
# Hourly, not daily: on 2026-12-24 Autopilot's builds took 50 GB on gmktec in
# 80 minutes, and trigkey lost 137 GB in 14 hours on 2026-12-25.
#
# NOT backed up — build output only.
{
  limitGB ? 20,
}:
{ pkgs, ... }:
let
  cap = pkgs.callPackage ../../pkgs/cargo-target-cap.nix { inherit limitGB; };
in
{
  home.packages = [ cap ];

  systemd.user.services.cargo-target-cap = {
    Unit.Description = "Keep only the newest Rust build of each repo, up to ${toString limitGB} GB";
    Service = {
      Type = "oneshot";
      ExecStart = "${cap}/bin/cargo-target-cap";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };

  systemd.user.timers.cargo-target-cap = {
    Unit.Description = "Keep only the newest Rust build of each repo, hourly";
    Timer = {
      OnCalendar = "hourly";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
