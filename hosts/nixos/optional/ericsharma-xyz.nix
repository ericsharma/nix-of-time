{
  config,
  pkgs,
  ericsharma-xyz,
  ...
}:

{
  # ── ericsharma.xyz (personal website, static HTML + /api/ping + /api/votes) ─
  # Site port:  4208 (localhost only, fronted by Pangolin/Newt → ericsharma.xyz)
  # Ping port:  4218 (localhost only; reached only via nginx = /api/ping)
  # Votes port: 4219 (localhost only; reached only via nginx = /api/votes)
  #
  # No build step: the flake input is a directory containing index.html at its
  # root, so nginx serves the /nix/store path directly. Bump with
  # `nix flake update ericsharma-xyz`.
  #
  # The source repo is private, so nix needs a GitHub token to fetch it at
  # rebuild time. `nix.extraOptions` !include's a sops-decrypted file
  # (`access-tokens = github.com=…`) into the system nix.conf, so subsequent
  # rebuilds on the host pick up the token automatically. First-time bootstrap
  # (before /run/secrets/nix/github-token exists) needs a one-shot env var:
  #   sudo NIX_CONFIG="access-tokens = github.com=$(gh auth token)" \
  #     nixos-rebuild switch --flake .#trigkey
  sops.secrets."nix/github-token" = { };
  nix.extraOptions = ''
    !include ${config.sops.secrets."nix/github-token".path}
  '';

  # Secret ntfy topic URL for POST /api/ping (kept out of public git).
  sops.secrets."ericsharma-ping/ntfy-url" = {
    sopsFile = ../../../secrets/trigkey/ericsharma-ping.yaml;
    key = "ntfy-url";
    mode = "0400";
  };

  systemd.services.ericsharma-ping = {
    description = "ericsharma.xyz anonymous ping relay (ntfy)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    environment = {
      HOST = "127.0.0.1";
      PORT = "4218";
    };
    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 ${./ericsharma-ping.py}";
      Restart = "on-failure";
      RestartSec = "5s";
      DynamicUser = true;
      LoadCredential = "ntfy-url:${config.sops.secrets."ericsharma-ping/ntfy-url".path}";

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
      CapabilityBoundingSet = "";
      MemoryMax = "64M";
    };
  };

  # Persistent salt for voter cookie/IP+UA/email HMAC hashes (never public).
  sops.secrets."ericsharma-votes/vote-salt" = {
    sopsFile = ../../../secrets/trigkey/ericsharma-votes.yaml;
    key = "vote-salt";
    mode = "0400";
  };

  users.users.ericsharma-votes = {
    isSystemUser = true;
    group = "ericsharma-votes";
    description = "ericsharma.xyz rendition voting API";
  };
  users.groups.ericsharma-votes = { };

  services.postgresql = {
    enable = true;
    ensureDatabases = [ "ericsharma-votes" ];
    ensureUsers = [
      {
        name = "ericsharma-votes";
        ensureDBOwnership = true;
        ensureClauses.login = true;
      }
      {
        # Read-only role used by Grafana's Unix-socket datasource (SELECT granted
        # on `votes` by ericsharma-votes.py at startup).
        name = "grafana";
        ensureClauses.login = true;
      }
    ];
  };

  systemd.services.ericsharma-votes = {
    description = "ericsharma.xyz rendition voting API (PostgreSQL)";
    after = [
      "network-online.target"
      "postgresql.service"
      "postgresql-setup.service"
    ];
    wants = [ "network-online.target" ];
    requires = [ "postgresql.service" ];
    wantedBy = [ "multi-user.target" ];
    environment = {
      HOST = "127.0.0.1";
      PORT = "4219";
      DATABASE_URL = "dbname=ericsharma-votes user=ericsharma-votes host=/run/postgresql";
    };
    serviceConfig = {
      ExecStart = "${
        pkgs.python3.withPackages (ps: [ ps.psycopg ])
      }/bin/python3 ${./ericsharma-votes.py}";
      Restart = "on-failure";
      RestartSec = "5s";
      User = "ericsharma-votes";
      Group = "ericsharma-votes";
      LoadCredential = [
        "vote-salt:${config.sops.secrets."ericsharma-votes/vote-salt".path}"
        "ntfy-url:${config.sops.secrets."ericsharma-ping/ntfy-url".path}"
      ];

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      CapabilityBoundingSet = "";
      MemoryMax = "96M";
    };
  };

  services.nginx = {
    enable = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;
    appendHttpConfig = ''
      map $http_x_forwarded_for $ping_limit_key {
        default $http_x_forwarded_for;
        ""      $binary_remote_addr;
      }
      limit_req_zone $ping_limit_key zone=ericsharma_ping:1m rate=6r/m;
      limit_req_zone $ping_limit_key zone=ericsharma_votes:1m rate=20r/m;
    '';

    virtualHosts."ericsharma.xyz" = {
      listen = [
        {
          addr = "127.0.0.1";
          port = 4208;
        }
      ];
      root = "${ericsharma-xyz}";
      extraConfig = ''
        absolute_redirect off;
      '';
      locations."/" = {
        tryFiles = "$uri $uri/index.html $uri/ =404";
      };
      locations."= /api/ping" = {
        proxyPass = "http://127.0.0.1:4218";
        extraConfig = ''
          client_max_body_size 2k;
          limit_req zone=ericsharma_ping burst=4 nodelay;
          limit_req_status 429;
          proxy_http_version 1.1;
          proxy_read_timeout 10s;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Real-IP $remote_addr;
        '';
      };
      locations."= /api/votes" = {
        proxyPass = "http://127.0.0.1:4219";
        extraConfig = ''
          client_max_body_size 4k;
          limit_req zone=ericsharma_votes burst=10 nodelay;
          limit_req_status 429;
          proxy_http_version 1.1;
          proxy_read_timeout 10s;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Real-IP $remote_addr;
        '';
      };
    };
  };
}
