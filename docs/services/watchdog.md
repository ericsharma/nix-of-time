# Watchdog

An Always Free e2-micro in GCP that checks the homelab from outside the house, pushes to ntfy.sh, and serves a status page. Grafana and Home Assistant run on trigkey, so they can't report a power or internet outage at home. This can.

**Status page:** <https://status.ericsharma.xyz>, or <https://136-108-91-145.sslip.io> (needs no DNS of ours, so it still works if Cloudflare or the record breaks). Served by Caddy on the VM, not through Pangolin.

| Item | Value |
|------|-------|
| VM | `gcp-watchdog`, e2-micro, 30 GB pd-standard, `us-east1-b`, project `aptos-glass-door` (account `ericsharmadev@gmail.com`) |
| Address | `136.108.91.145` (static, `watchdog-ip`) |
| Module | `hosts/nixos/gcp-watchdog/default.nix`; heartbeat sender `hosts/nixos/gmktec/watchdog-heartbeat.nix` |
| Secrets | `secrets/watchdog.yaml`: `ntfy/alert-topic`, `ntfy/heartbeat-topic` |
| State | `/var/lib/watchdog/`: `<check>.fails`, `.down`, `.since`, `events.log`; the page's data is `public/status.json` |
| Page | `hosts/nixos/gcp-watchdog/status.html` (static; reads `status.json` every 30 s) |
| DNS | Cloudflare: `status` A `136.108.91.145`, DNS only (grey cloud). It overrides the `*` wildcard that points at the Pangolin nodes |
| Firewall | GCP rules, tag `watchdog`: `allow-ssh-home-iap` (tcp/22 from the home IP and IAP `35.235.240.0/20`), `allow-web-watchdog` (tcp/80, 443 from anywhere) |

## What it checks (every minute)

| Check | How | Means when down |
|-------|-----|-----------------|
| `pangolin` | `https://pangolin.ericsharma.xyz/` → 200 | Node 1 or Pangolin itself |
| `racknerd-pangolin`, `racknerd` | TCP 443 on each VPS | That VPS |
| `vault`, `polygons` | `vault…/alive`, `polygons…/` → 200 | trigkey, its Newt, or the house |
| `gmktec` | A message on the heartbeat topic in the last 45 min | gmktec, or the house |

An alert fires after 3 failed runs in a row (the heartbeat fires on its first miss). One message lists everything that just went down. A "Recovered" message follows when it comes back. `vault`, `polygons` and `gmktec` down together means the house is offline.

**Monday 09:00: "Watchdog alive".** No message on a Monday means the VM itself is down.

## Get the alerts

Install the ntfy app and subscribe to the alert topic on `ntfy.sh`. Read the topic name from `sops -d --extract '["ntfy"]["alert-topic"]' secrets/watchdog.yaml`. Anyone who knows the name can read and post to it, so keep it out of this repo.

## Deploy

```bash
nixos-rebuild switch --flake .#gcp-watchdog --target-host root@136.108.91.145   # from gmktec or trigkey
ssh root@136.108.91.145 'journalctl -u watchdog -n 20'                           # last runs
```

To add a check, add a line to `checks` in the module.

## Traps

- **SSH times out:** the home IP changed. `gcloud compute firewall-rules update allow-ssh-home-iap --source-ranges <new-ip>/32,35.235.240.0/20`.
- **ntfy.sh limit:** 250 anonymous messages per day per IP. The gmktec heartbeat uses 96 of the house's 250. Don't shorten its interval below ~10 minutes.
- **OS Login is off on purpose.** Its PAM module refuses root, which locks out deploys.
- **Reinstall:** `nix build .#nixosConfigurations.gcp-watchdog.config.system.build.googleComputeImage`, upload the `.raw.tar.gz` to a GCS bucket, then `gcloud compute images create`. Make a new host key, put its age key in `.sops.yaml` (`&gcp-watchdog`), run `sops updatekeys secrets/watchdog.yaml`, and copy the key to `/etc/ssh/ssh_host_ed25519_key` before the first `nixos-rebuild`.
- **Cost:** the VM and disk are Always Free in us-east1. Google's free-tier page says the external IP is free too. Check the January bill for an "External IP" line (~$3.65/mo if not).
