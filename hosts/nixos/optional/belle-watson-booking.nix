{
  config,
  pkgs,
  belle-watson-studios,
  ...
}:

let
  port = 4222;
  user = "bellebooking";

  # The booking app lives in booking/ of the marketing site's repo, with its
  # own lockfile.
  #
  # After a change to booking/pnpm-lock.yaml the first build fails with a hash
  # mismatch. Copy the "got:" hash into pnpmDeps.hash below and build again.
  booking = pkgs.stdenv.mkDerivation (finalAttrs: {
    pname = "belle-watson-booking";
    version = "0.1.0";
    src = "${belle-watson-studios}/booking";

    nativeBuildInputs = [
      pkgs.nodejs_22
      pkgs.pnpm_11
      pkgs.pnpmConfigHook
      pkgs.makeWrapper
    ];

    pnpmDeps = pkgs.fetchPnpmDeps {
      pnpm = pkgs.pnpm_11;
      inherit (finalAttrs) pname version src;
      fetcherVersion = 4;
      hash = "sha256-w22K35ofUTtzGdTamq65epPo/ger4LUlAPtpvif9NVQ=";
    };

    buildPhase = ''
      runHook preBuild
      pnpm run build
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p $out/bin $out/share/booking
      cp -r dist $out/share/booking/web
      cp -r server/drizzle $out/share/booking/drizzle
      cp server/dist/index.mjs $out/share/booking/server.mjs
      makeWrapper ${pkgs.nodejs_22}/bin/node $out/bin/belle-watson-booking \
        --add-flags $out/share/booking/server.mjs \
        --set STATIC_DIR $out/share/booking/web \
        --set DRIZZLE_MIGRATIONS_DIR $out/share/booking/drizzle
      runHook postInstall
    '';
  });

  environment = {
    NODE_ENV = "production";
    PORT = toString port;
    BASE_URL = "https://book.bellewatsonstudio.com";
    # postgres.js reads this through src/db/connection.ts, which knows `?host=`.
    DATABASE_URL = "postgres://${user}@/${user}?host=/run/postgresql";
    STUDIO_TZ = "America/New_York";
    # Later than this many hours before the start, a cancelled credit is used.
    CANCEL_HOURS = "24";
  };

  secrets = config.sops.secrets."belle-watson-booking/env".path;

  # Only root can make an admin; the web app has no way to do it.
  makeAdmin = pkgs.writeShellScriptBin "belle-watson-booking-admin" ''
    set -euo pipefail
    [ $# -eq 1 ] || { echo "usage: sudo belle-watson-booking-admin <email>" >&2; exit 2; }
    [ "$(id -u)" -eq 0 ] || { echo "run this with sudo" >&2; exit 1; }
    exec ${pkgs.systemd}/bin/systemd-run --quiet --pipe --wait --collect \
      -p User=${user} -p EnvironmentFile=${secrets} \
      ${
        pkgs.lib.concatStringsSep " " (
          pkgs.lib.mapAttrsToList (k: v: "--setenv=${pkgs.lib.escapeShellArg "${k}=${v}"}") environment
        )
      } \
      ${booking}/bin/belle-watson-booking make-admin "$1"
  '';
in
{
  # ── Belle Watson Studio booking (Hono + React, PostgreSQL) ──────────────────
  # Port: 4222 (localhost only, Pangolin/Newt → book.bellewatsonstudio.com).
  # Data: Postgres `bellebooking`, in the nightly pg_dumpall of trigkey/backup.nix.
  # Use and repair: docs/services/belle-watson-booking.md

  # AUTH_SECRET; later also STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET, SMTP_URL,
  # MAIL_FROM and TEACHER_EMAIL.
  sops.secrets."belle-watson-booking/env".restartUnits = [ "belle-watson-booking.service" ];

  users.users.${user} = {
    isSystemUser = true;
    group = user;
    description = "Belle Watson Studio booking";
  };
  users.groups.${user} = { };

  services.postgresql = {
    enable = true;
    ensureDatabases = [ user ];
    ensureUsers = [
      {
        name = user;
        ensureDBOwnership = true;
        ensureClauses.login = true;
      }
    ];
  };

  environment.systemPackages = [ makeAdmin ];

  systemd.services.belle-watson-booking = {
    description = "Belle Watson Studio booking";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network.target"
      "postgresql.target"
    ];
    requires = [ "postgresql.target" ];
    inherit environment;

    serviceConfig = {
      User = user;
      Group = user;
      EnvironmentFile = secrets;
      ExecStart = "${booking}/bin/belle-watson-booking";
      Restart = "on-failure";
      RestartSec = "5s";

      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
    };
  };
}
