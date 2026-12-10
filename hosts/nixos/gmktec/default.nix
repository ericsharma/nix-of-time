{
  config,
  lib,
  pkgs,
  inventory,
  ...
}:

{
  # Unlike trigkey, this host does NOT glob all of ../optional. Those modules
  # carry no enable flags — each one turns its service on unconditionally, and
  # many are bound to trigkey's hardware (Immich mount, Garage, Newt tunnel,
  # the Incus LXC). List the wanted modules explicitly instead.
  imports = [
    ./hardware-configuration.nix
    ../common
    ../optional/monitoring/exporters.nix # node_exporter :9100, cAdvisor :9101
    ./backup-server.nix # restic REST server on the T7 external SSD
    ./backup.nix # restic job for gmktec's own state (Papra, *arr, Jellyfin DBs) 05:45
    ./watchdog-heartbeat.nix # 15-minute ntfy heartbeat for the GCP watchdog
    ./meshllm.nix # local OpenAI-compatible inference API on :9337 (loopback)
    ./piper.nix # text-to-speech HTTP API on :5000 (LAN)
    ./newt.nix # Newt tunnel to pangolin.ericsharma.xyz
    ./media-storage.nix # shared /data tree + `media` group (hardlink-safe)
    ./proton-vpn.nix # `proton` network namespace: WireGuard to Proton VPN, kill switch
    ./sabnzbd.nix # Usenet downloader on :8080 (LAN), runs inside the proton namespace
    ./prowlarr.nix # indexer manager on :9696 (LAN)
    ./sonarr.nix # TV series management on :8989 (LAN)
    ./radarr.nix # film management on :7878 (LAN)
    ./chaptarr.nix # ebook management on :8789 (LAN), library on trigkey over NFS
    ./media-metrics.nix # per-directory /data sizes for Prometheus
    ./jellyfin.nix # media server for /data/media on :8096 (LAN)
    ./seerr.nix # request front end for Jellyfin/Sonarr/Radarr on :5055 (loopback, seerr.local)
    ./seerr-recs.nix # weekly AI picks into Seerr watchlist + Discover rows (claude -p, eric)
    ../optional/portless.nix # *.local names for the LAN UIs on this host
    ../optional/podman.nix # OCI container runtime (Podman as oci-containers backend)
    ./papra.nix # document management + archiving on :1221 (LAN)
    ./sunshine.nix # Moonlight stream host on :47990 + headless sway session
    ./steam.nix # Steam + Proton in the sway session, "Steam" app in Sunshine
    ./pokemon-automation.nix # Pokémon Automation in the sway session, ESP32-S3 controller
    ./ace-typer.nix # ACE box-code typing page on :8171 (loopback, ace.local), same ESP32-S3
    ../optional/adguardhome.nix # secondary DNS ad blocker on :53 (LAN), UI gmktec.adguard.local
    ../optional/zram.nix # zram swap + zram-tuned vm sysctls (no swap partition)

    # Deliberately NOT imported:
    #   ../optional/tailscale.nix — the sops secret tailscale/authkey is a
    #     single-use key already consumed by trigkey. Mint a second key, store
    #     it under its own sops name, then import a host-local variant.
  ];

  # ── Boot ─────────────────────────────────────────────────────────────────────
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # ── Networking ───────────────────────────────────────────────────────────────
  networking.hostName = "gmktec";
  networking.useDHCP = false;
  networking.interfaces.enp1s0.useDHCP = true;

  networking.firewall.enable = true;
  networking.firewall.allowedTCPPorts = [ 22 ];

  # llama-server, launched by hand for ad-hoc inference. Scoped to the LAN
  # subnet rather than added to allowedTCPPorts, which would also accept from
  # any other interface. The server has no authentication of any kind, so
  # whoever can reach the port can use the model and read every prompt — keep
  # this off the public path. Requires `--host 0.0.0.0` on llama-server; the
  # default 127.0.0.1 bind makes the rule inert.
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.0.0/24 tcp dport 8081 accept comment "llama-server from LAN"
  '';

  # ── Portless (LAN mDNS proxy) ────────────────────────────────────────────────
  # Each key becomes `<key>.local` on the Wi-Fi via avahi. See
  # ../optional/portless.nix for the module itself.
  #
  # The names are declared in inventory.nix, not here, because monitoring.nix
  # on trigkey reads the same map to build a blackbox probe per alias — one
  # edit there adds the name and its dashboard row together. Add an alias in
  # inventory.nix, rebuild both hosts, done.
  services.portless.aliases = inventory.hosts.gmktec.portlessAliases;

  # ── llama.cpp ────────────────────────────────────────────────────────────────
  # The CLI tools only — no `services.llama-cpp`. That module runs a second
  # llama-server, and MeshLLM (./meshllm.nix) already serves an OpenAI-compatible
  # API on :9337. Enable it here only if you want a dedicated second endpoint,
  # and give it a port other than 9337.
  #
  # From nixos-unstable, not 25.11. Stable ships build 6981, which predates the
  # `gemma4` architecture and fails to load those GGUFs with
  # "unknown model architecture: 'gemma4'". Unstable is on 9190 and supports it.
  # llama.cpp adds architectures constantly, so a stable channel is always some
  # months behind whatever model you just downloaded — this is exactly the
  # fast-moving-package case the unstable overlay in flake.nix exists for.
  #
  # CPU-only build. Same reasoning as MeshLLM: the 5825U's Vega iGPU shares DDR4
  # bandwidth with the CPU, so a Vulkan build rarely beats 8 threads here and
  # pulls in a mesa userspace.
  environment.systemPackages = [ pkgs.unstable.llama-cpp ];

  # Lets eric read MeshLLM's model cache, so llama.cpp can reuse the Qwen3-4B
  # GGUF already on disk instead of downloading a second 2.5 GB copy. The state
  # dir is 0750 mesh-llm:mesh-llm, so group membership is what grants this.
  # Nothing in there is sensitive — it is a re-derivable model and runtime cache —
  # and eric already has passwordless sudo, so this is no privilege increase.
  users.users.eric.extraGroups = [ "mesh-llm" ];

  # ── Sudo ─────────────────────────────────────────────────────────────────────
  # Same reasoning as trigkey: single-user homelab, SSH key-only, so passwordless
  # sudo for wheel keeps remote rebuilds non-interactive.
  security.sudo.wheelNeedsPassword = false;

  # ── SSH access from trigkey ──────────────────────────────────────────────────
  # ../common authorises only the eric@ericsharma.xyz workstation key. trigkey
  # holds a different key, so add it here (host-local, not in ../common) to let
  # trigkey drive remote rebuilds of this host.
  users.users.eric.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO5VwnSo02kL3IXOVayB8NGXykpqML1aysXuxX5iLhjS trigkey"
  ];

  # ── Remote deploys from trigkey ──────────────────────────────────────────────
  # `nixos-rebuild --target-host eric@gmktec` pushes an unsigned closure, which
  # the daemon refuses unless the SSH user is trusted. eric already has
  # passwordless sudo here, so this grants no new privilege.
  nix.settings.trusted-users = [
    "root"
    "eric"
  ];

  # ── State version — do not change after initial install ──────────────────────
  system.stateVersion = "25.11";
}
