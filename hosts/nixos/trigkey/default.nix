{
  config,
  lib,
  pkgs,
  inventory,
  ...
}:

{
  # Every module this host runs, listed by hand, the same way gmktec does it.
  # The modules in ../optional have no enable flags: importing one turns its
  # service on. A new file there does nothing until a host lists it here.
  imports = [
    # ── Shared modules (../optional), alphabetical ──
    ../optional/adguardhome.nix # primary DNS ad blocker (gmktec runs the secondary)
    ../optional/belle-watson-booking.nix # book.bellewatsonstudio.com: sessions, passes, Stripe
    ../optional/belle-watson-studios.nix # bellewatsonstudio.com, static (nginx)
    ../optional/daybook.nix # Daybook: one timeline from five services (plan 014)
    ../optional/dawarich.nix # Dawarich location history + PostGIS (Podman), LAN proxy :3030
    ../optional/docs-site.nix # docs.ericsharma.xyz, built from docs/ (nginx)
    ../optional/dreeve.nix # Dreeve activity analytics (Podman)
    ../optional/ericsharma-xyz.nix # ericsharma.xyz, static (nginx); GitHub token for private inputs
    ../optional/et-push.nix # APNs key for E.T. push notifications
    ../optional/et-summary.nix # E.T. read-aloud summaries through the m1-mini models
    ../optional/eternatv-options.nix # options the radio and EternaTV modules share
    ../optional/eternatv-sidecar.nix # EternaTV sidecar API and its Postgres database
    ../optional/hermes-agent.nix # Nous Research Hermes Agent
    ../optional/homeassistant.nix # Home Assistant
    ../optional/incus.nix # Incus, its bridge, and the LXC forward isolation
    ../optional/incus-lab.nix # test lab for etd and E.T.: own Incus project, bridge and limits
    ../optional/iroh-cam.nix # ESP32-CAM viewer over iroh (cam.local)
    ../optional/jellyfin.nix # Jellyfin with Garage-backed libraries
    ../optional/kavita-epub-fix.nix # timer that repairs EPUBs for Kavita
    ../optional/city-gifs.nix # Liberty GIFs gallery (Podman)
    ../optional/endurain.nix # Endurain fitness + Postgres + Redis (Podman)
    ../optional/karakeep.nix # Karakeep bookmarks + Meilisearch + Chrome (Podman)
    ../optional/kavita.nix # Kavita reader (Podman)
    ../optional/rybbit.nix # Rybbit analytics: ClickHouse + Postgres (Podman)
    ../optional/koito.nix # Koito listening analytics + Postgres (Podman)
    ../optional/memos.nix # Memos notes (Podman)
    ../optional/monitoring/exporters.nix # node_exporter and cAdvisor
    ../optional/monitoring/prometheus.nix # Prometheus :9090, scrape targets, portless probes
    ../optional/monitoring/airgradient.nix # AirGradient exporter, 100y Prometheus :9091
    ../optional/monitoring/grafana.nix # Grafana :3000, datasources, dashboards
    ../optional/monitoring/alerts.nix # Grafana alert rules and contact points
    ../optional/nam-shub.nix # nam-shub wisdom index
    ../optional/options-ledger.nix # Options Ledger SPA and its API proxy
    ../optional/p2poker-relay.nix # iroh relay for the p2poker clients
    ../optional/p2poker-sequencer.nix # p2poker always-on dealer
    ../optional/p2poker.nix # p2poker room directory
    ../optional/pgweb.nix # pgweb Postgres browser
    ../optional/pirousync.nix # PiroueSync server and database
    ../optional/podman.nix # Podman as the oci-containers backend
    ../optional/polygon-dynamics.nix # polygons.ericsharma.xyz, static (nginx)
    ../optional/portless.nix # *.local names on the LAN (aliases in inventory.nix)
    ../optional/radio-video.nix # EternaTV HLS video channels
    ../optional/radio.nix # Icecast and Liquidsoap radio
    ../optional/scrobbler.nix # Multi-Scrobbler (Podman)
    ../optional/synths.nix # synths.ericsharma.xyz, static (nginx)
    ../optional/vaultwarden.nix # Vaultwarden
    ../optional/wg-pangolin.nix # WireGuard to the Pangolin nodes
    ../optional/zram.nix # zram swap and zram-tuned vm sysctls

    # ── This host only ──
    ./hardware-configuration.nix
    ../common
    ./newt.nix
    ./backup.nix
    ./immich.nix
    ./garage.nix
    ./garage-webui.nix
    ./eric-portfolio-backfill.nix
    ./kavita-nfs.nix
    ./pangolin-db.nix # PostgreSQL db + Valkey for the Pangolin cluster, on wg-pangolin
    ./nuclei.nix # weekly Nuclei scan + hourly SSO check of public Pangolin resources
    ./pangolin-routes.nix # daily check of Pangolin routes against pangolin/blueprints/
    ./restore-drill.nix # monthly restore drill of the restic backups

    # Deliberately NOT imported:
    #   ./nxbt.nix — Bluetooth Switch controller, off since 2026-10-08. The
    #     wired board on gmktec replaced it, and its kernel patch makes trigkey
    #     build its own kernel. To turn it on: docs/services/nxbt.md.
  ];

  # ── Boot ─────────────────────────────────────────────────────────────────────
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # ── Networking ───────────────────────────────────────────────────────────────
  networking.hostName = "trigkey";
  networking.useDHCP = false;
  networking.interfaces.enp1s0.useDHCP = true;

  networking.firewall.enable = true;

  # Every port on this host is scoped with extraInputRules, never
  # allowedTCPPorts. allowedTCPPorts opens a port on every interface,
  # including wg-pangolin (the public Pangolin nodes). Scoped rules admit the
  # LAN. gmktec follows the same pattern.
  #
  # SSH: LAN only; from anywhere else, E.T. or `etd-ssh trigkey` over etd.
  # openFirewall would open 22 everywhere.
  services.openssh.openFirewall = false;
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.0.0/24 tcp dport 22 accept comment "ssh from LAN"
    iifname "enp1s0" udp dport ${toString inventory.etdPort.trigkey} accept comment "etd direct, router-forwarded (inventory.etdPort)"
  '';

  # ── Sudo ─────────────────────────────────────────────────────────────────────
  # Passwordless sudo for wheel on this host. Single-user homelab, SSH key-only,
  # public exposure goes through Newt/Pangolin — the practical threat-model delta
  # vs. requiring a password is small, and it lets Claude run rebuild/systemctl
  # non-interactively without handing control back for password prompts.
  security.sudo.wheelNeedsPassword = false;

  # ── Extra SSH keys ───────────────────────────────────────────────────────────
  # ../common authorises only the eric@ericsharma.xyz workstation key; these
  # are trigkey-only additions, merged with it.
  users.users.eric.openssh.authorizedKeys.keys = [
    # gmktec holds a different key; lets a Claude session on gmktec ssh into
    # trigkey (mirrors the trigkey key authorised in hosts/nixos/gmktec).
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBbzujAWHoq5q6WUSqYt6sVfBp4LjrD9wm+e0kP3x14b gmktec-deploy"
    # E.T. iOS tmux client on Eric's iPhone. Secure Enclave key: it can't
    # leave the phone. Revoke by deleting this line.
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBA6aXpSJrlSs8thqORjHOnwu0J1lPknOTr2ubyISJ4ppS4Mshgeof2fvUvmCB1wgf13cNlumVR2Ph3/4T7TBS4I= E.T.@iPhone"
  ];

  # ── Portless (LAN mDNS proxy) ────────────────────────────────────────────────
  # Each key becomes `<key>.local` on the Wi-Fi via avahi. See
  # ../optional/portless.nix for the module itself.
  #
  # The names are declared in inventory.nix, not here, because
  # monitoring/prometheus.nix reads the same map to build a blackbox probe per
  # alias — one edit there adds the name and its dashboard row together. Add an
  # alias in inventory.nix, rebuild both hosts, done.
  services.portless.aliases = inventory.hosts.trigkey.portlessAliases;

  # ── State version — do not change after initial install ──────────────────────
  system.stateVersion = "25.11";
}
