# Networking and exposure

Nothing listens on a public port. Services bind to loopback, public traffic arrives through an outbound tunnel, and LAN access is opened one port at a time.

## Pick an exposure tier

| Tier | How | Use when |
|------|-----|----------|
| **Loopback** (default) | Bind `127.0.0.1`, no firewall rule | Always, unless you have a stated reason |
| **LAN** | A `*.local` alias, or a firewall rule scoped to `192.168.0.0/24` | Useful from a phone or laptop at home, and safe without a login |
| **Public** | A Pangolin route to a loopback port. Never a firewall rule. | Needed away from home |

Move a service up a tier only with a reason. A LAN port on a service with no login is a decision, not a default.

## Public: Newt and Pangolin

To publish a service:

1. Confirm it binds `127.0.0.1`.
2. In the Pangolin dashboard, route `<name>.ericsharma.xyz` to `127.0.0.1:<port>` through that host's Newt.

No NixOS change is needed. Newt dials out to `https://pangolin.ericsharma.xyz`, so no inbound port is open and nothing is forwarded on the router.

| Host | Newt module | sops secret |
|------|-------------|-------------|
| trigkey | `hosts/nixos/trigkey/newt.nix` | `newt/env` |
| gmktec | `hosts/nixos/gmktec/newt.nix` | `newt-gmktec/env` |

**Never publish a service that has no login.** SABnzbd, Prowlarr, Sonarr, and Radarr have none. The only thing keeping them private is that no Pangolin route exists.

### Public routes

42 hostnames on 2026-11-25. The list lives in the `pangolin` database on trigkey, not here:

```bash
sudo -u postgres psql -d pangolin -At -c 'select "fullDomain" from resources where "fullDomain" is not null order by 1'
```

Every one is checked from outside: an hourly SSO check on the SSO-on routes and a weekly Nuclei scan of all of them ([security checks](services/nuclei.md)). pgweb (`pg.ericsharma.xyz`) has no login and connects as a PostgreSQL superuser. It must stay behind SSO.

## Firewall

Each module opens what it needs, and nothing more.

**trigkey** uses scoped `extraInputRules` (or a per-interface rule) for every port. `allowedTCPPorts` would open a port on every interface, including `wg-pangolin` (the public Pangolin nodes) and the Incus bridges (`incusbr0`, `labbr0`).

| Port | Service | Admits |
|------|---------|--------|
| 22 | SSH | LAN |
| 53 TCP/UDP | AdGuard Home DNS | LAN |
| 3030 | Dawarich nginx proxy | LAN |
| 3900 | Garage S3 API | LAN |
| 8096 | Jellyfin (guitar library) | LAN |
| 8123 | Home Assistant | LAN |
| UDP 1900, 5353, 9999, 20002 | Home Assistant device discovery | LAN |
| 9100, 9101 | node exporter, cAdvisor | LAN |
| 2049 | NFS (Kavita books) | gmktec only |
| 5432, 6379 | Pangolin PostgreSQL and Valkey | `wg-pangolin` only |
| 53 TCP/UDP, UDP 67 | Incus dnsmasq (DNS, DHCP) | `incusbr0` and `labbr0` only |

Loopback only, no rule: Prometheus (9090), garage-webui (3909).

**gmktec** uses scoped `extraInputRules`, except SSH:

| Port | Service | Admits |
|------|---------|--------|
| 22 | SSH | any |
| 9100, 9101 | node exporter, cAdvisor | LAN |
| 8000 | restic REST server | trigkey only |
| 8080, 9696, 8989, 7878 | SABnzbd, Prowlarr, Sonarr, Radarr | LAN |
| 8096, UDP 7359 | Jellyfin, Jellyfin discovery | LAN |
| 5000 | Piper TTS | LAN |
| 53 TCP/UDP | AdGuard Home DNS (secondary) | LAN |
| 8081 | `llama-server`, when started by hand with `--host 0.0.0.0` | LAN |
| 47984, 47989, 47990, 48010; UDP 47998-48000, 48002, 48010 | Sunshine (pairing, web UI, RTSP, streams) | LAN |

Portless adds TCP 443 (HTTPS), TCP 80 (redirect only) and UDP 5353 (mDNS), scoped to the LAN, on both hosts.

**Don't use `openFirewall = true` on gmktec.** It opens the port on every interface, and some modules open extra ports (Jellyfin adds DLNA). One scoped `extraInputRules` line opens exactly one thing.

## Portless — LAN names

[Portless](https://portless.sh) gives LAN services a `<alias>.local` name, so nobody needs a port number. Both hosts run it. Module: `hosts/nixos/optional/portless.nix`.

### Trust HTTPS on a client

Install the public root `certs/portless/ca.crt` from this checkout on each client.
Both NixOS hosts already trust it. Verify its SHA-256 fingerprint over a trusted
channel before installing it. On an iPhone or iPad, install the profile and
[enable full trust](https://support.apple.com/en-us/102390) for **Portless LAN Root**.

```bash
openssl x509 -in certs/portless/ca.crt -noout -sha256 -fingerprint
curl --cacert certs/portless/ca.crt -I https://adguard.local/
```

Portless redirects old HTTP links to HTTPS. TLS ends at the proxy. Loopback
connections to backends and any direct LAN ports keep their own protocols.
Services without a login still admit anyone on the LAN.

### Add a name

1. In `inventory.nix`, under the host's `portlessAliases`, add `<alias> = { port = <port>; name = "<Display Name>"; };`
2. Reissue that host's certificate as described below and deploy the host.
3. Deploy trigkey if the alias is on gmktec. This updates the **Portless Services** dashboard and E.T. bookmarks.

The key is the mDNS name, so keep it a slug. `name` is only the dashboard label.

### Renew a certificate

Grafana warns 30 days before expiry. From the repository root with the personal
SOPS identity, run the following for the affected host. Use the same procedure
after adding or removing names. A build checks all declared names against the
certificate.

```bash
host=gmktec  # or trigkey
nix shell nixpkgs#openssl nixpkgs#jq nixpkgs#sops -c scripts/portless-cert.sh "$host"
deploy "$host"
```

Keep the updated `certs/portless/<host>.crt` and `secrets/<host>/portless.yaml`
together. Each proxy receives only its own server key through systemd.
`secrets/portless-ca.yaml` is encrypted to the personal identity only. Preserve
that identity for renewals. Replacing the root requires updating all clients.
`/var/lib/portless` holds disposable route state.

### Current names

| Name | Host | Port | Serves |
|------|------|------|--------|
| `sonarr.local` | gmktec | 8989 | Sonarr |
| `radarr.local` | gmktec | 7878 | Radarr |
| `prowlarr.local` | gmktec | 9696 | Prowlarr |
| `chaptarr.local` | gmktec | 8789 | Chaptarr |
| `ace.local` | gmktec | 8171 | ACE Typer |
| `sabnzbd.local` | gmktec | 8080 | SABnzbd |
| `jellyfin.local` | gmktec | 8096 | Jellyfin |
| `seerr.local` | gmktec | 5055 | Seerr |
| `finance.local` | gmktec | 5174 | local-finance dev server, started by hand |
| `papra.local` | gmktec | 1221 | Papra |
| `gmktec.adguard.local` | gmktec | 3010 | AdGuard Home web UI (secondary) |
| `trigkey-finance.local` | trigkey | 5174 | local-finance dev server, started by hand |
| `adguard.local` | trigkey | 3010 | AdGuard Home web UI |
| `nam-shub.local` | trigkey | 4220 | nam-shub wisdom index |
| `resume.local` | trigkey | 4208 | ericsharma.xyz personal site |
| `daybook.local` | trigkey | 4240 | Daybook |
| `cam.local` | trigkey | 4230 | iroh-cam viewer (ESP32-CAM) |

### Rules

- **One host per name.** mDNS renames a duplicate (`jellyfin-2.local`), and which host wins changes across reboots. The host you develop on owns the bare name; the other prefixes its host name with a hyphen (`trigkey-finance`).
- **`.local` is required.** mDNS answers only for `.local` ([RFC 6762](https://www.rfc-editor.org/rfc/rfc6762)), and portless forces it in LAN mode.
- **No dots in alias names.** A multi-label name like `a.b.local` resolves on Apple devices, but not through the hosts' own `mdns4_minimal` or Windows' built-in mDNS. Both NixOS hosts pin the existing exception `gmktec.adguard.local` to gmktec in `adguardhome.nix` for E.T. and local clients.
- **Is it up?** Check the Grafana **Portless Services** dashboard. See [Monitoring](services/monitoring.md#portless-probes).
- **App is up but every name fails to resolve?** Run `pgrep -c avahi-publish`. If it prints 0, the publishers died. Fix: `sudo systemctl restart portless`. Why: a comment on `requires` in the module.
- **A name fails only sometimes, after 5 s?** On the hosts, each `.local` lookup first asks DNS for the `local` SOA (nss-mdns does this), so it needs AdGuard to answer. See [AdGuard Home](services/adguardhome.md).


## Internal networking

- Both hosts use DHCP on `enp1s0`. Reserve the `inventory.nix` addresses by MAC in the router.
- `incusbr0` (`10.0.100.0/24`) is Incus's default bridge. Nothing is on it since the docker-services LXC was deleted on 2026-12-23.
- `labbr0` (`10.0.101.0/24`) is the test lab: its machines reach each other and the internet, not the LAN or trigkey's ports. See `hosts/nixos/optional/incus-lab.nix`.
- `proton-br` on gmktec (`192.168.15.0/24`) is the bridge to the `proton` namespace. Only SABnzbd runs there, and its traffic leaves through Proton. See [Proton VPN](services/proton-vpn.md).
- Each Podman stack has its own network; Podman's DNS resolves container names on it. See [Architecture](architecture.md#when-to-use-which).

## When Pangolin is broken

Get in with E.T. or `etd-ssh trigkey`: etd runs over our own iroh relays on the Pangolin nodes, which do not depend on Pangolin ([plan](plans/own-iroh-network.md)).
