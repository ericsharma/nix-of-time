{ lib, ... }:

{
  # ── Node Exporter (hardware + OS metrics) ────────────────────────────────
  services.prometheus.exporters.node = {
    enable = true;
    port = 9100;
    enabledCollectors = [
      "systemd"
      "processes"
    ];
    # Backup jobs write their last-success time here (trigkey/backup.nix).
    extraFlags = [ "--collector.textfile.directory=/var/lib/node-exporter-textfile" ];
  };

  systemd.tmpfiles.rules = [ "d /var/lib/node-exporter-textfile 0755 root root -" ];

  # ── cAdvisor (container metrics) ─────────────────────────────────────────
  # Auto-detects Docker or Podman on the host — works on both trigkey
  # (Podman) and docker-services (Docker inside LXC).
  #
  # The patch: oci-containers starts Podman containers with --rm, so
  # containers/storage lists them in volatile-containers.json, which cadvisor
  # 0.56 never reads. Without it no trigkey container had metrics, and the log
  # had ~600 "unable to determine ... rw layer id" lines an hour. Fixed
  # upstream in v0.57.0: drop the overlay once nixpkgs has >= 0.57.
  nixpkgs.overlays = [
    (_final: prev: {
      cadvisor =
        if lib.versionAtLeast prev.cadvisor.version "0.57" then
          prev.cadvisor
        else
          prev.cadvisor.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ./cadvisor-podman-volatile.patch ];
            # The binary builds from cmd/ against a vendored copy of the
            # library (go.mod `replace => ../`, then `go mod vendor`), made in
            # a fixed-hash step the patch never reaches. Copy the patched
            # file over the vendored one.
            preBuild = (old.preBuild or "") + ''
              root=$NIX_BUILD_TOP/$sourceRoot
              v=$root/cmd/vendor/github.com/google/cadvisor/container/podman
              chmod -R u+w "$v"
              cp -f "$root/container/podman/fs.go" "$v/fs.go"
            '';
          });
    })
  ];
  services.cadvisor = {
    enable = true;
    port = 9101;
    # The NixOS default is 127.0.0.1, which only works when Prometheus scrapes
    # the host as 127.0.0.1 (trigkey). A host reached by LAN address needs a
    # wildcard bind, matching node_exporter's default and the firewall rule below.
    listenAddress = "0.0.0.0";
  };

  # LAN only: Prometheus on trigkey scrapes gmktec at its LAN address and
  # itself at 127.0.0.1 (loopback is always accepted). Not allowedTCPPorts,
  # which on trigkey also opened both ports on wg-pangolin.
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.0.0/24 tcp dport { 9100, 9101 } accept comment "node exporter and cadvisor from LAN"
  '';
}
