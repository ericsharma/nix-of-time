# Host metrics for Prometheus on trigkey (job `node`, instance `m1-mini`;
# target in hosts/nixos/optional/monitoring/prometheus.nix).
{
  # Binds every address, like the NixOS hosts: trigkey scrapes it over the LAN.
  # Read-only metrics, no login. launchd restarts it (KeepAlive).
  services.prometheus.exporters.node = {
    enable = true;
    port = 9100;
  };
}
