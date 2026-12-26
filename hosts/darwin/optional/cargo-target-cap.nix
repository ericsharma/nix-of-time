{ config, pkgs, ... }:

# Every hour, keep only the newest Rust build of each repo, up to 20 GB. Same
# script as home/optional/cargo-target-cap.nix, without home-manager. What it
# removes and why: pkgs/cargo-target-cap.nix.
#
# On 2026-12-26 ~/etd/target held 48 GB here and the disk was 96% full.
let
  cap = pkgs.callPackage ../../../pkgs/cargo-target-cap.nix { limitGB = 20; };
  home = config.users.users.${config.system.primaryUser}.home;
in
{
  environment.systemPackages = [ cap ];

  launchd.user.agents.cargo-target-cap.serviceConfig = {
    ProgramArguments = [ "${cap}/bin/cargo-target-cap" ];
    StartInterval = 3600;
    RunAtLoad = true;
    ProcessType = "Background";
    StandardOutPath = "${home}/Library/Logs/cargo-target-cap.log";
    StandardErrorPath = "${home}/Library/Logs/cargo-target-cap.log";
  };
}
