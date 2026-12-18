{ config, pkgs, ... }:

# ── Koito (listening analytics: app + PostgreSQL) ────────────────────────────
# Podman on trigkey. Moved out of the docker-services LXC on 2026-12-18; the
# data stays where the LXC kept it, /srv/docker-services/koito, so the
# `docker-services` restic job still covers it (the Postgres dump rides in
# `container-databases`).
#
# Port: 127.0.0.1:4110. Public: koito.ericsharma.xyz (Pangolin, Koito's own
# login; pangolin/blueprints/koito.yaml).
# Network: `koito`. KOITO_DATABASE_URL names the host `koito-db`, and
# Multi-Scrobbler (optional/scrobbler.nix) joins this network to reach
# http://koito:4110.
#
# A stale March 2026 copy sits at /srv/koito. It is not used.

let
  podman = "${config.virtualisation.podman.package}/bin/podman";
  dataDir = "/srv/docker-services/koito";
in
{
  virtualisation.oci-containers.containers = {

    koito-db = {
      image = "docker.io/library/postgres:16";
      volumes = [ "${dataDir}/db:/var/lib/postgresql/data" ];
      environmentFiles = [ config.sops.secrets."docker-services/koito/env".path ];
      extraOptions = [ "--network=koito" ];
    };

    koito = {
      # Pinned by digest: the :latest image built 2026-02-04 (it has no version
      # label). Bump deliberately.
      image = "docker.io/gabehf/koito@sha256:1a3fd3f5e5a2f71703e026e9cfdaa456344fa25e41626869f4a9d6a6e86b7ab3";
      ports = [ "127.0.0.1:4110:4110" ];
      volumes = [ "${dataDir}/data:/etc/koito" ];
      environmentFiles = [ config.sops.secrets."docker-services/koito/env".path ];
      dependsOn = [ "koito-db" ];
      extraOptions = [ "--network=koito" ];
    };

  };

  systemd.services.podman-koito-db.preStart = ''
    ${podman} network exists koito || ${podman} network create koito
  '';

  # Wait for Postgres before starting the app. Bounded: oci-containers sets
  # TimeoutStartSec=0, so an endless wait would never fail the unit.
  systemd.services.podman-koito.preStart = ''
    timeout 300 ${pkgs.runtimeShell} -c "until ${podman} exec koito-db pg_isready -q; do sleep 2; done"
  '';

  # Podman will not create a missing bind-mount source (Docker did), so each
  # data dir is declared. Postgres/Redis images fix their own ownership.
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0755 root root -"
    "d ${dataDir}/db 0755 root root -"
    "d ${dataDir}/data 0755 root root -"
  ];

  # The key keeps its docker-services/ prefix: one sops file serves every host.
  sops.secrets."docker-services/koito/env" = { };
}
