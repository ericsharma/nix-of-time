{
  config,
  lib,
  ...
}:

# Base for the RackNerd VPSs that are (or will be) Pangolin nodes: the public
# edge. Not on the LAN and not homelab peers — see docs/fleet/pangolin-nodes.md.
# The stack itself is ./cluster.nix, imported by each node.
{
  imports = [
    ../common
    ../optional/wg-pangolin.nix # cluster network to trigkey and the other node
    ./iroh-relay.nix # etd's own relay: relay1/relay2.ericsharma.xyz, HTTPS :3341, UDP :7842
  ];

  # ── Secrets ──────────────────────────────────────────────────────────────────
  # Their own file, encrypted to personal + trigkey + the nodes only. These are
  # the most exposed machines in the fleet: they must not hold an age key that
  # opens secrets/secrets.yaml (every homelab secret).
  sops.defaultSopsFile = lib.mkForce ../../../secrets/pangolin.yaml;

  # ── Boot ─────────────────────────────────────────────────────────────────────
  # BIOS + GPT: GRUB's core goes in vda1 (each host's hardware-configuration.nix).
  boot.loader.grub.enable = true;

  # ~1 GB RAM. zram compresses ~3.8:1 here (2026-11-19: 266 MB in 69 MB) and
  # was already 57% full at the default 50%. 100% caps the device at ~965 MB of
  # data, ~250 MB real RAM. Disk swap (vda3, prio -2) stays as the overflow.
  zramSwap = {
    enable = true;
    memoryPercent = 100;
  };
  # Prefer zram over dropping page cache. Not 180 like ../optional/zram.nix:
  # the disk swap behind it is a slow VPS disk.
  boot.kernel.sysctl."vm.swappiness" = 100;

  # ── Networking ───────────────────────────────────────────────────────────────
  # RackNerd hands out the public address by DHCP (Ubuntu's netplan used dhcp4
  # too). No static config to drift from the panel.
  networking.useDHCP = true;

  networking.firewall.enable = true;
  networking.firewall.allowedTCPPorts = [ 22 ];

  # ── Metrics ──────────────────────────────────────────────────────────────────
  # node_exporter for trigkey's Prometheus (job "node", alerts in
  # optional/monitoring/alerts.nix, group "pangolin"). It listens on this node's
  # wg-pangolin address only, and the firewall admits :9100 on that interface
  # only, so the public internet never reaches it. The systemd collector feeds
  # the "systemd unit failed" alert (podman-pangolin, gerbil, traefik).
  services.prometheus.exporters.node = {
    enable = true;
    listenAddress = lib.head (
      lib.splitString "/" (lib.head config.networking.wireguard.interfaces.wg-pangolin.ips)
    );
    port = 9100;
    enabledCollectors = [ "systemd" ];
  };
  # The address exists only once the WireGuard interface is up.
  systemd.services.prometheus-node-exporter = {
    after = [ "wireguard-wg-pangolin.service" ];
    requires = [ "wireguard-wg-pangolin.service" ];
  };
  networking.firewall.interfaces.wg-pangolin.allowedTCPPorts = [ 9100 ];

  # ── SSH ──────────────────────────────────────────────────────────────────────
  # Deploys run as root from trigkey (nixos-rebuild --target-host root@…), key
  # only. eric keeps a sudo password: etd runs as eric, and every etd network
  # member can run commands as eric — that must not be root here.
  services.openssh.settings.PermitRootLogin = lib.mkForce "prohibit-password";
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO5VwnSo02kL3IXOVayB8NGXykpqML1aysXuxX5iLhjS trigkey"
  ];
  users.users.eric.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO5VwnSo02kL3IXOVayB8NGXykpqML1aysXuxX5iLhjS trigkey"
  ];

  system.stateVersion = "25.11";
}
