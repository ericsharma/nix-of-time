{ config, pkgs, ... }:

{
  virtualisation.oci-containers.containers = {

    koito-db = {
      image = "postgres:16";
      volumes = [ "/srv/koito/db:/var/lib/postgresql/data" ];
      environmentFiles = [ config.sops.secrets."docker-services/koito/env".path ];
      extraOptions = [
        "--network=koito"
        "--health-cmd=pg_isready -U postgres -d koitodb"
        "--health-interval=5s"
        "--health-timeout=5s"
        "--health-retries=5"
      ];
    };

    koito = {
      # Pinned by digest: the :latest image built 2026-02-04 (it has no version
      # label). Bump deliberately.
      image = "gabehf/koito@sha256:1a3fd3f5e5a2f71703e026e9cfdaa456344fa25e41626869f4a9d6a6e86b7ab3";
      ports = [ "4110:4110" ];
      volumes = [ "/srv/koito/data:/etc/koito" ];
      environmentFiles = [ config.sops.secrets."docker-services/koito/env".path ];
      dependsOn = [ "koito-db" ];
      extraOptions = [ "--network=koito" ];
    };

  };

  # ── Docker network ────────────────────────────────────────────────────────
  systemd.services.docker-koito-db.preStart = ''
    docker network create koito 2>/dev/null || true
  '';

  # ── Wait for DB healthy before starting app ───────────────────────────────
  systemd.services.docker-koito.preStart = ''
    # Bounded: oci-containers sets TimeoutStartSec=0, so an endless wait would never fail the unit.
    timeout 300 ${pkgs.runtimeShell} -c "until docker inspect --format '{{.State.Health.Status}}' koito-db 2>/dev/null | grep -q healthy; do sleep 2; done"
  '';
}
