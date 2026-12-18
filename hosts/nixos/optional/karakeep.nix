{ config, ... }:

# ── Karakeep (bookmarks: app + Meilisearch + headless Chrome) ────────────────
# Podman on trigkey (moved out of the docker-services LXC on 2026-12-18).
# Port: 127.0.0.1:3088. Public: bookmark.ericsharma.xyz (Pangolin, Karakeep's
# own login and API keys; pangolin/blueprints/bookmark.yaml).
# Data: /srv/docker-services/karakeep/{data,meilisearch}, where the LXC kept
# it. nam-shub reads data/db.db read-only (optional/nam-shub.nix). Backed up
# by the `docker-services` restic job.
#
# Isolation: headless Chrome fetches any URL a bookmark names, so a saved
# link could point it at the LAN. The stack gets its own subnet, and the
# nftables table below drops anything from it to private networks. trigkey
# itself already admits only DNS from podman* interfaces (nixos-fw).

let
  podman = "${config.virtualisation.podman.package}/bin/podman";
  dataDir = "/srv/docker-services/karakeep";
  subnet = "10.89.20.0/24";
in
{
  virtualisation.oci-containers.containers = {

    karakeep-meilisearch = {
      image = "docker.io/getmeili/meilisearch:v1.13.3";
      volumes = [ "${dataDir}/meilisearch:/meili_data" ];
      environmentFiles = [ config.sops.secrets."docker-services/karakeep/env".path ];
      environment = {
        MEILI_NO_ANALYTICS = "true";
      };
      extraOptions = [ "--network=karakeep" ];
    };

    karakeep-chrome = {
      # Docker Hub copy of the image Karakeep documents: gcr.io/zenika-hub
      # refuses pulls since 2026; same image ID (bdc5d762e8c4).
      image = "docker.io/zenika/alpine-chrome:123";
      cmd = [
        "--no-sandbox"
        "--disable-gpu"
        "--disable-dev-shm-usage"
        "--remote-debugging-address=0.0.0.0"
        "--remote-debugging-port=9222"
        "--hide-scrollbars"
      ];
      extraOptions = [ "--network=karakeep" ];
    };

    karakeep-web = {
      # Pinned by digest: the :release image built 2026-02-22 (it has no version
      # label). Bump deliberately.
      image = "ghcr.io/karakeep-app/karakeep@sha256:20754dbdafb11dfe288bbb1c2342a7855081b08ea069e86fcf2d4a2d945d3653";
      ports = [ "127.0.0.1:3088:3000" ];
      volumes = [ "${dataDir}/data:/data" ];
      environmentFiles = [ config.sops.secrets."docker-services/karakeep/env".path ];
      environment = {
        MEILI_ADDR = "http://karakeep-meilisearch:7700";
        BROWSER_WEB_URL = "http://karakeep-chrome:9222";
        DATA_DIR = "/data";
      };
      dependsOn = [
        "karakeep-meilisearch"
        "karakeep-chrome"
      ];
      extraOptions = [ "--network=karakeep" ];
    };

  };

  systemd.services.podman-karakeep-meilisearch.preStart = ''
    ${podman} network exists karakeep || ${podman} network create --subnet ${subnet} karakeep
  '';
  systemd.services.podman-karakeep-chrome = {
    after = [ "podman-karakeep-meilisearch.service" ];
    requires = [ "podman-karakeep-meilisearch.service" ];
  };
  # Karakeep resolves Chrome's name to an IP once, at start, and keeps it.
  # A restarted Chrome gets a new IP, so restart the web app with it.
  systemd.services.podman-karakeep-web = {
    after = [ "podman-karakeep-chrome.service" ];
    partOf = [ "podman-karakeep-chrome.service" ];
  };

  # Podman will not create a missing bind-mount source (Docker did), so each
  # data dir is declared. Postgres/Redis images fix their own ownership.
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0755 root root -"
    "d ${dataDir}/data 0755 root root -"
    "d ${dataDir}/meilisearch 0755 root root -"
  ];

  # A drop in any base chain is final, so other tables cannot undo it.
  # Traffic inside the subnet (container to container) stays allowed.
  networking.nftables.tables.karakeep-isolation = {
    family = "inet";
    content = ''
      chain forward {
        type filter hook forward priority filter; policy accept;
        ip saddr ${subnet} ct state established,related accept
        ip saddr ${subnet} ip daddr ${subnet} accept
        ip saddr ${subnet} ip daddr { 192.168.0.0/16, 172.16.0.0/12, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16 } drop comment "karakeep must not reach private nets"
      }
    '';
  };

  # The key keeps its docker-services/ prefix: one sops file serves every host.
  sops.secrets."docker-services/karakeep/env" = { };
}
