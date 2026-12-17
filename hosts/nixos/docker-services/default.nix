{
  modulesPath,
  lib,
  pkgs,
  ...
}:

let
  serviceModules = lib.filter (p: lib.hasSuffix ".nix" (toString p)) (
    lib.filesystem.listFilesRecursive ./services
  );
in
{
  imports = serviceModules ++ [
    (modulesPath + "/virtualisation/lxc-container.nix")
    ./sops.nix
  ];

  # ── LXC container ────────────────────────────────────────────────────────
  boot.isContainer = true;
  networking.hostName = "docker-services";
  networking.useDHCP = true;

  # Same bad os-release date fix as hosts/nixos/common (not imported here).
  system.nixos.extraOSReleaseArgs.SUPPORT_END = "2027-06-30";

  # Guard: abort activation if this config is applied to the wrong host.
  # Prevents accidentally writing a docker-services generation to the trigkey
  # system profile (which corrupts the bootloader's boot entry list).
  system.activationScripts.check-hostname = ''
    actual=$(cat /proc/sys/kernel/hostname)
    expected="docker-services"
    if [ "$actual" != "$expected" ]; then
      echo "ERROR: This config is for $expected but activating on $actual." >&2
      echo "Use --target-host root@10.0.100.10 to deploy to the LXC container." >&2
      exit 1
    fi
  '';

  # ── Docker (multi-container DNS works out of the box) ────────────────────
  virtualisation.docker.enable = true;
  virtualisation.oci-containers.backend = "docker";

  # ── SSH (for nixos-rebuild --target-host from trigkey) ───────────────────
  services.openssh.enable = true;
  services.openssh.settings.PasswordAuthentication = false;
  services.openssh.settings.PermitRootLogin = "prohibit-password";

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFQ4z1+PkPXFCY7Ts9XJbchYdT/oGKpifwdWK/axxf2H eric@ericsharma.xyz"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO5VwnSo02kL3IXOVayB8NGXykpqML1aysXuxX5iLhjS eric@trigkey"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGR6UVY3UPBuoN9Zr8JVg+xds+ovd+HVJQEdYsEiIS8E root@trigkey"
  ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  # ── Metrics ──────────────────────────────────────────────────────────────
  # Prometheus on trigkey scrapes the node job on every inventory host. Not
  # optional/monitoring/exporters.nix: its cAdvisor service would collide
  # with the cAdvisor container on 9101. Scrapes arrive from 10.0.100.1.
  services.prometheus.exporters.node = {
    enable = true;
    port = 9100;
    enabledCollectors = [ "systemd" ];
  };
  networking.firewall.interfaces.eth0.allowedTCPPorts = [ 9100 ];

  # ── System packages ───────────────────────────────────────────────────────
  environment.systemPackages = [
    pkgs.vim
    pkgs.docker
  ];

  system.stateVersion = "25.11";
}
