{ pkgs, ... }:

{
  # ── Multi-Scrobbler (music scrobbling) ───────────────────────────────────────
  # Data dir: /srv/multi-scrobbler/config
  # Port: 9078
  #
  # ListenBrainz.org (source, user blindjoe) → Koito (client "koitoClient").
  # Both live in /srv/multi-scrobbler/config/listenbrainz.json, written by
  # hand because it holds the two tokens. koitoClient points at
  # http://koito:4110/apis/listenbrainz/ on the `koito` Podman network
  # (optional/koito.nix), not koito.ericsharma.xyz, so it does not depend on
  # Newt and Pangolin.

  virtualisation.oci-containers.containers.multi-scrobbler = {
    # 0.11.5, pinned by digest.
    image = "docker.io/foxxmd/multi-scrobbler@sha256:53c7e6dc574ac339fb682619ed514623d6c7d879a2b866ec8ac24b03a8eeb524";
    ports = [ "127.0.0.1:9078:9078" ];
    volumes = [
      "/srv/multi-scrobbler/config:/config"
    ];
    environment = {
      TZ = "America/New_York";
    };
    extraOptions = [ "--network=koito" ];
  };

  # The `koito` network is created by podman-koito-db.
  systemd.services.podman-multi-scrobbler = {
    after = [ "podman-koito.service" ];
    wants = [ "podman-koito.service" ];
  };

  # Multi-Scrobbler checks Koito's token once at start. If Koito does not
  # answer, it marks the client "Authentication Failed" and never retries
  # until a restart: on 2026-12-03 a host-wide restart did this, and nothing
  # reached Koito for two weeks. Wait for Koito (a 401 to a bare request
  # means it is up). Bounded: oci-containers sets TimeoutStartSec=0, and the
  # unit's Restart=always tries again after a timeout.
  systemd.services.podman-multi-scrobbler.preStart = ''
    timeout 300 ${pkgs.runtimeShell} -c "until ${pkgs.curl}/bin/curl -s -o /dev/null -m 5 -w '%{http_code}' http://127.0.0.1:4110/apis/listenbrainz/1/validate-token | grep -q 401; do sleep 5; done"
  '';

  systemd.tmpfiles.rules = [
    "d /srv/multi-scrobbler 0755 root root -"
    "d /srv/multi-scrobbler/config 0755 root root -"
  ];
}
