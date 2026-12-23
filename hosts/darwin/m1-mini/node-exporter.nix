# Host metrics for Prometheus on trigkey (job `node`, instance `m1-mini`;
# target in hosts/nixos/optional/monitoring/prometheus.nix).
#
# Not nix-darwin's services.prometheus.exporters.node: it creates a system
# user, and macOS holds that until someone clicks Allow on the Mac's screen,
# so a remote darwin-rebuild hangs. The exporter needs no user of its own.
{ lib, pkgs, ... }:

{
  launchd.daemons.node-exporter.serviceConfig = {
    # Binds every address, like the NixOS hosts: trigkey scrapes it over the
    # LAN. Read-only metrics, no login.
    ProgramArguments = [
      (lib.getExe pkgs.prometheus-node-exporter)
      "--web.listen-address=:9100"
    ];
    UserName = "nobody";
    KeepAlive = true;
    RunAtLoad = true;
  };
}
