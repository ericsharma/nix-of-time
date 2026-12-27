{ config, ... }:

{
  # ── Papra (minimalistic document management and archiving) ───────────────────
  # Data dir: /srv/papra/app-data  (SQLite db + uploaded documents)
  # Port: 1221
  #
  # Papra bundles its own SQLite database, so a single container is the whole
  # stack — no sidecar DB, which is why this is a plain Podman module here
  # rather than a docker-services/ entry. See docs/architecture.md.
  #
  # It lives in gmktec/ and NOT in ../optional/ on purpose: only gmktec runs
  # it. A second Papra on trigkey would share AUTH_SECRET and an APP_BASE_URL
  # that points back at gmktec, with its own empty /srv/papra/app-data.
  # Host-specific services belong in the host directory, next to jellyfin.nix
  # and sabnzbd.nix.
  #
  # AUTH_SECRET signs session cookies and must stay stable across restarts, or
  # every user is silently logged out on rebuild. It comes from sops as a full
  # env file so the value never lands in the world-readable Nix store.
  #
  # APP_BASE_URL is the URL browsers reach Papra on. Papra uses it to build
  # absolute links (email confirmations, share URLs) — a mismatch here shows up
  # as broken links, not a hard failure. On gmktec the value is the portless
  # LAN name (declared in inventory.nix under gmktec.portlessAliases); on a host
  # that reverse-proxies Papra publicly, override APP_BASE_URL in the
  # environment file to that URL.

  virtualisation.oci-containers.containers.papra = {
    # Pinned by digest (the image built 2026-07-04 that was running). Bump deliberately.
    image = "ghcr.io/papra-hq/papra@sha256:a7fedb3d052b734c932b7879844c72f1d6569ede44e3a675f1dc61e45e38c059";
    ports = [ "127.0.0.1:1221:1221" ];
    volumes = [
      "/srv/papra/app-data:/app/app-data"
    ];
    # Private ID range: container uid N runs as host uid 300000+N, so the
    # image's `nonroot` (999) is host 300999 and owns nothing else on the box.
    # Kept clear of eric's rootless range (100000-165535 in /etc/subuid).
    extraOptions = [
      "--uidmap=0:300000:65536"
      "--gidmap=0:300000:65536"
    ];
    environmentFiles = [
      config.sops.secrets."papra/env".path
    ];
  };

  sops.secrets."papra/env".restartUnits = [ "podman-papra.service" ];

  # The papra image runs as `nonroot` (uid/gid 999), NOT root, and the uidmap
  # above shifts that to host 300999. The bind mount must be owned by that ID,
  # or migration fails with `EACCES: permission denied, mkdir './app-data/db'`.
  # If a future image renumbers its user, this and the uidmap move together.
  systemd.tmpfiles.rules = [
    "d /srv/papra 0755 root root -"
    "d /srv/papra/app-data 0750 300999 300999 -"
  ];
}
