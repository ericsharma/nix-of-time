{
  pkgs,
  lib,
  inventory,
  ...
}:

{
  imports = [
    ../common
    ../optional/claude-gstack.nix
    ../optional/claude-adhd.nix
    ../optional/claude-skills.nix
    ./workspace.nix
    ./manymux-checkpoint.nix
    ./et-notify.nix
    # trigkey is the first machine of the etd network (it made the network
    # key) and the one that sends pushes (./et-notify.nix sets
    # ETD_NOTIFY_COMMAND).
    ../optional/etd.nix
    (import ../optional/cargo-target-cap.nix { limitGB = 20; })
    ./fleet-agent.nix # alert -> Claude diagnosis -> E.T. push
    ../optional/manymux.nix
  ];

  home.packages = [
    pkgs.astroterm
  ];

  # LAN web pages in E.T.'s Browser, from anywhere (et-ios docs/PLAN-lan.md):
  # the app asks etd here for a TCP connection on the LAN. trigkey resolves
  # every portless name, gmktec's too, so only trigkey forwards. Loopback-only
  # services (Grafana, pgweb, Prometheus) stay closed: etd opens loopback only
  # for an exact rule, and there is none.
  services.etd.forward = [
    "*.local:*"
    "192.168.0.0/24:*"
  ];
  # Direct paths from outside the LAN: a fixed port the router forwards
  # (inventory.etdPort; the firewall opens it in hosts/nixos/trigkey).
  services.etd.port = inventory.etdPort.trigkey;
  # Every portless name of every host (inventory.nix), as `Name → https://x.local`.
  services.etd.lanBookmarks = lib.listToAttrs (
    lib.concatMap (
      host:
      lib.mapAttrsToList (
        alias: a: lib.nameValuePair a.name "https://${alias}.local"
      ) host.portlessAliases
    ) (lib.attrValues inventory.hosts)
  );
}
