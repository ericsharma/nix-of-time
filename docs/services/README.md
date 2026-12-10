# Service inventory

Every service with its port, module, and data path. Module paths are relative to `hosts/nixos/`.

Host pages: [trigkey](../fleet/trigkey.md) · [gmktec](../fleet/gmktec.md) · [docker-services](../fleet/docker-services.md) · [Pangolin nodes](../fleet/pangolin-nodes.md) · Media: [overview](../media/README.md) · Switch: [overview](switch.md) · Exposure: [networking](../networking.md)

## trigkey — native

| Service | What | Port | Module | Data |
|---------|------|------|--------|------|
| [Immich](https://immich.app/) | Photos and video, mobile upload | 2283 | `trigkey/immich.nix` | `/mnt/immich-data/immich` |
| [Vaultwarden](https://github.com/dani-garcia/vaultwarden) | Password manager, signups off | 8222 | `optional/vaultwarden.nix` | `/var/lib/vaultwarden` |
| [Garage S3](../media/garage.md) | Object storage | 3900 S3, 3901 RPC, 3902 web, 3903 admin | `trigkey/garage.nix` | `/var/lib/garage/` |
| Garage WebUI | Bucket and key dashboard | 3909 | `trigkey/garage-webui.nix` | — |
| [Newt](https://docs.pangolin.dev/) | Pangolin tunnel client | — | `trigkey/newt.nix` | — |
| [Home Assistant](https://www.home-assistant.io/) | Home automation, AirGradient sensor | 8123 | `optional/homeassistant.nix` | `/var/lib/hass` |
| [Prometheus](monitoring.md) | Metrics, 90d; air quality 100y | 9090, 9091 | `optional/monitoring.nix` | `/var/lib/prometheus2`, `/var/lib/prometheus-airgradient` |
| [Grafana](monitoring.md) | Dashboards | 3000 | `optional/monitoring.nix` | `/var/lib/grafana` |
| [Syncthing](syncthing.md) | Vault sync, feeds transcription | 8384 UI (loopback), 22000 | `optional/syncthing.nix` | `/srv/obsidian/` |
| [TapMap](https://github.com/olalie/tapmap) | Live network connection map | 8050 | `optional/tapmap.nix` | `/srv/tapmap/` |
| [Hermes Agent](hermes-agent.md) | AI agent, CLI + gateway | — | `optional/hermes-agent.nix` | `/var/lib/hermes/.hermes` |
| [Tailscale](tailscale.md) | Mesh VPN with SSH | UDP 41641 | `optional/tailscale.nix` | — |
| [AdGuard Home](adguardhome.md) | DNS ad blocker for LAN + tailnet, `adguard.local` | 53 DNS, 3010 UI | `optional/adguardhome.nix` | `/var/lib/AdGuardHome` |
| [Jellyfin](../media/jellyfin.md) | Guitar library, server 1 of 2 | 8096 | `optional/jellyfin.nix` | `/srv/jellyfin/media` (rclone mount) |
| Options Ledger | Options dashboard + quote proxy | 4205 SPA, 4206 API | `optional/options-ledger.nix` | `/var/lib/options-ledger-server/` |
| p2poker | Room directory for the p2poker apps (Hono ws-relay) | 4207 nginx, 4217 directory | `optional/p2poker.nix` | — |
| p2poker relay | iroh relay for native p2poker peers | 4227 | `optional/p2poker-relay.nix` | — |
| p2poker dealer | Always-on p2poker dealer: opens tables, deals without a seat (`POST /tables`) | 4237 | `optional/p2poker-sequencer.nix` | `/var/lib/p2poker-sequencer` (dealer key, not backed up) |
| PGWeb | PostgreSQL web UI, `pg.ericsharma.xyz` behind Pangolin SSO | 5435 | `optional/pgweb.nix` | — |
| [Security checks](nuclei.md) | Weekly Nuclei scan + hourly SSO check of every public Pangolin route | — | `trigkey/nuclei.nix` | `/var/lib/nuclei/` |
| [Radio](../media/eternatv.md) | Icecast stream | 8000 Icecast, 8001 public edge | `optional/radio.nix` | `/var/lib/radio/` |
| [Radio Video](../media/eternatv.md) | HLS video channels | 8088 HLS, 8089 API (no auth) | `optional/radio-video.nix` | `/var/lib/radio-video/` |
| [EternaTV sidecar](../media/eternatv.md) | Session gate for captures | 8090 | `optional/eternatv-sidecar.nix` | Postgres `eternatv` |
| Belle Watson Studios | Static SPA | 4204 | `optional/belle-watson-studios.nix` | — |
| ericsharma.xyz | Personal site | 4208 | `optional/ericsharma-xyz.nix` | — |
| Polygon Dynamics | Outer billiards WebGL renderer, `polygons.ericsharma.xyz` | 4211 | `optional/polygon-dynamics.nix` | — |
| [Synths](https://github.com/ericsharma/synths) | Browser synth engines (FM-1 firmwares), EternaTV audio sources, `synths.ericsharma.xyz` | 4241 | `optional/synths.nix` | — |
| Docs site | This documentation | 4209 | `optional/docs-site.nix` | — |
| nam-shub | Wisdom index, `nam-shub.local`, no auth | 4220 | `optional/nam-shub.nix` | `~/nam-shub/data/` |
| [iroh-cam](iroh-cam.md) | ESP32-CAM viewer over iroh, `cam.local`, no auth | 4230 | `optional/iroh-cam.nix` | `~/.config/iroh-cam/` (viewer key, not backed up) |
| [etd](https://github.com/ericsharma/etd) | E.T. reaches tmux over iroh (user service) | — (iroh, no open port) | `home/trigkey/etd.nix` (repo root) | `~/.config/etd/` |
| [NXBT](nxbt.md) | Bluetooth Switch controller. **Off** since 2026-10-08 | — | `trigkey/nxbt.nix` (not imported) | — |

## trigkey — Podman

| Service | What | Port | Module | Data |
|---------|------|------|--------|------|
| [Dreeve](https://github.com/dreeveapp/dreeve) | Activity analytics; pulls Endurain files every 15 min | 7080 | `optional/dreeve.nix` | `/srv/strava/` |
| [Kavita](https://www.kavitareader.com/) | Books, manga, comics | 5000 | `optional/kavita.nix` | `/srv/kavita/` |
| [Ladder](ladder.md) | Paywall-stripping proxy, `ladder.local`, no auth | 4210 | `optional/ladder.nix` | stateless |
| [FlareSolverr](ladder.md) | Cloudflare solver for Ladder, no auth | 8191 | `optional/flaresolverr.nix` | stateless |
| [Memos](https://www.usememos.com/) | Notes (SQLite) | 5230 | `optional/memos.nix` | `/srv/memos` |
| [Multi-Scrobbler](https://github.com/FoxxMD/multi-scrobbler) | Scrobble aggregator | 9078 | `optional/scrobbler.nix` | `/srv/multi-scrobbler/` |
| [Networking Tools](https://github.com/Lissy93/networking-toolbox) | DNS, ping, traceroute in a browser | 3069 | `optional/networking-tools.nix` | — |
| [PiroueSync](https://github.com/ericsharma/PiroueSync) | Synced music playback for ballet class | 4203 | `optional/pirousync.nix` | — |
| [Termix](https://github.com/LukeGus/Termix) | Browser terminal | 8080 | `optional/termix.nix` | `/srv/termix/` |
| [WhisperX](transcription.md) | Watched-folder transcription | — | `optional/whisper-transcription.nix` | `/srv/transcription/` |

## docker-services LXC

All run inside the LXC at `10.0.100.10`. The stateful ones keep data on trigkey in `/srv/docker-services/<service>/`.

| Service | What | Port | Module |
|---------|------|------|--------|
| [Koito](https://github.com/gabehf/koito) | Listening analytics (app + Postgres) | 4110 | `docker-services/services/koito.nix` |
| [Karakeep](https://github.com/karakeep-app/karakeep) | Bookmarks (app + Meilisearch + Chrome) | 3088 | `docker-services/services/karakeep.nix` |
| [Dawarich](https://github.com/Freika/dawarich) | Location history (Rails + PostGIS + Redis + Sidekiq) | 3000; LAN at trigkey:3030 via `optional/dawarich.nix` | `docker-services/services/dawarich.nix` |
| [City-Gifs](https://github.com/blindjoe/city-gifs) | Timelapse GIF gallery, stateless | 3070 | `docker-services/services/city-gifs.nix` |
| [cAdvisor](https://github.com/google/cadvisor) | Container metrics, stateless | 9101 | `docker-services/services/cadvisor.nix` |
| [Cobalt](https://github.com/imputnet/cobalt) | Media download API, stateless | 9000 | `docker-services/services/cobalt.nix` |
| [Rybbit](https://github.com/rybbit-io/rybbit) | Web analytics (+ ClickHouse + Postgres) | 3001 API, 3002 web | `docker-services/services/rybbit.nix` |
| [Endurain](https://codeberg.org/endurain-project/endurain) | Fitness tracking, Garmin sync (+ Postgres + Redis) | 8080 | `docker-services/services/endurain.nix` |

## gmktec

| Service | What | Port | Module | Data |
|---------|------|------|--------|------|
| [restic REST server](backup.md) | Stores trigkey's backups on the T7 | 8000 (trigkey only) | `gmktec/backup-server.nix` | `/mnt/backup/restic` |
| [AdGuard Home](adguardhome.md) | Secondary DNS ad blocker, `gmktec.adguard.local` | 53 DNS, 3010 UI | `optional/adguardhome.nix` | `/var/lib/AdGuardHome` |
| Newt | Pangolin tunnel client | — | `gmktec/newt.nix` | — |
| [MeshLLM](meshllm.md) | Local LLM API, CPU | 9337 API, 3131 console (loopback) | `gmktec/meshllm.nix` | `/var/lib/mesh-llm/` |
| SABnzbd | Download client, through Proton VPN | 8080 LAN | `gmktec/sabnzbd.nix` | `/data/usenet/` |
| [Proton VPN](proton-vpn.md) | WireGuard namespace `proton` with kill switch; only SABnzbd uses it | — | `gmktec/proton-vpn.nix` | — |
| Prowlarr | Indexer manager | 9696 LAN | `gmktec/prowlarr.nix` | `/var/lib/prowlarr/` |
| Sonarr | TV | 8989 LAN | `gmktec/sonarr.nix` | `/var/lib/sonarr/`, `/data/media/tv` |
| Radarr | Film | 7878 LAN | `gmktec/radarr.nix` | `/var/lib/radarr/`, `/data/media/movies` |
| [Chaptarr](https://github.com/Chaptarr/chaptarr) | Ebooks (Readarr fork, Podman) into Kavita over NFS, `chaptarr.local`. Use: [Media](../media/README.md#pipelines) | 8789 LAN | `gmktec/chaptarr.nix`, server `trigkey/kavita-nfs.nix` | `/srv/chaptarr/config/`, books in trigkey `/srv/kavita/books/books/chaptarr` |
| [Jellyfin](../media/jellyfin.md) | `/data` library with VAAPI, server 2 of 2 | 8096 LAN | `gmktec/jellyfin.nix` | `/data/media/`, `/var/lib/jellyfin` |
| [Seerr](https://github.com/seerr-team/seerr) | Film and series requests into Radarr/Sonarr, `seerr.local`, not backed up. Use: [Media](../media/README.md#pipelines) | 5055 (loopback) | `gmktec/seerr.nix` | `/var/lib/jellyseerr/config/` |
| Piper | Text to speech | 5000 LAN | `gmktec/piper.nix` | — |
| [Papra](https://github.com/papra-hq/papra) | Documents (SQLite), `papra.local`, not backed up | 1221 LAN | `gmktec/papra.nix` | `/srv/papra/app-data/` |
| [Sunshine](sunshine.md) | Moonlight stream host for the Switch capture card. UI `https://192.168.0.51:47990` | 47984, 47989, 47990, 48010 TCP; 47998-48000, 48002, 48010 UDP — all LAN | `gmktec/sunshine.nix` | `~eric/.config/sunshine/` (not backed up) |
| [ACE Typer](switch.md) | FireRed ACE box codes through the ESP32-S3 board, `ace.local`, no auth | 8171 (loopback) | `gmktec/ace-typer.nix` | stateless |
| [Pokémon Automation](pokemon-automation.md) | Switch automation in the Sunshine sway session | — | `gmktec/pokemon-automation.nix` | `~eric/.local/state/pokemon-automation/` (not backed up) |
| media metrics | `du` of `/data` as node-exporter metrics | — | `gmktec/media-metrics.nix` | `/var/lib/node-exporter-textfile` |
| `/data` tree | Shared media root, group `media`, 2775 setgid | — | `gmktec/media-storage.nix` | `/data/` |

Sonarr and Radarr **move** finished downloads into the library (nothing seeds). A move is atomic only within one filesystem, so `/data` must stay one filesystem.

## Both hosts

| Service | What | Port | Module | Data |
|---------|------|------|--------|------|
| [Portless](../networking.md#portless--lan-names) | `*.local` names for LAN services | 80, 1355, UDP 5353 | `optional/portless.nix`, aliases in `inventory.nix` | `/var/lib/portless` |
| node exporter, cAdvisor | Host and container metrics | 9100, 9101 | `optional/monitoring/exporters.nix` | — |
| [manymux](https://github.com/rayfish/manymux) | Persistent terminal sessions (`mm`), user service, `MM_SSH=etd-ssh`; also on m1-mini | — (unix socket) | etd module (`home/optional/etd.nix`, repo root), m1-mini: `hosts/darwin/optional/manymux.nix` | `~/.config/manymux/` |

## Pangolin nodes — public VPSs

| Service | What | Port | Module | Data |
|---------|------|------|--------|------|
| [Pangolin](pangolin.md) | Reverse proxy + tunnel server (Gerbil, Traefik) for every public service, on racknerd-pangolin | 80, 443, 5432, UDP 443, 51820, 21820 | `pangolin-node/pangolin.nix` | `/var/lib/pangolin/` |

## gcp-watchdog — GCP e2-micro

| Service | What | Port | Module | Data |
|---------|------|------|--------|------|
| [Watchdog](watchdog.md) | Checks the edge, trigkey routes and gmktec's heartbeat from outside; alerts via ntfy.sh; status.ericsharma.xyz | 80/443 status page; 22 from home IP + IAP | `gcp-watchdog/default.nix`, `gmktec/watchdog-heartbeat.nix` | `/var/lib/watchdog/` |
