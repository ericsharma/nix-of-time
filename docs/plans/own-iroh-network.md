# Plan: your own iroh network instead of Tailscale

Started 2026-12-16. Goal: every machine and the phone reach each other over etd on relays you run, the phone reaches LAN web services by name from anywhere, and Tailscale goes.

## Facts that shape it (2026-12-16)

- Tailscale is already unused: every device except trigkey last connected 13 to 388 days ago (the iPhone: 54 days). Its one job is "the way in when Pangolin is broken" ([tailscale.md](../services/tailscale.md)), and etd already does that.
- etd uses n0's public relays and address lookup (`etd status`: `relays n0's`). It supports its own list (`services.etd.relays`, `ETD_RELAYS`); every machine and the app must run a version that reads it first (etd README, "Your own relays").
- The relays must not depend on Pangolin or the house: they are the break-glass path. So they run on the two public nodes, outside Traefik and Gerbil, with their own TLS.
- `*.ericsharma.xyz` is a wildcard to both nodes. Two peers meet only on the same relay server, so each relay needs a name that points at one node: `relay1` → racknerd-pangolin, `relay2` → racknerd.
- etd and E.T. are public projects: LAN access must be a general, opt-in feature, not homelab wiring.

## Phases

| # | What | Where | Size | Status |
|---|------|-------|------|--------|
| 1a | iroh-relay on both nodes: own Let's Encrypt cert (Cloudflare DNS-01), HTTPS :3341, QUIC address discovery UDP :7842 | nixos-config `pangolin-node/iroh-relay.nix` | 2 h | done 2026-12-16: both serve HTTPS with Let's Encrypt certs (to 2027-03-16) |
| 1b | DNS: `relay1`/`relay2` A records, not proxied, TTL 300 | Cloudflare (API, from node 1: the token works only from the nodes' IPs) | 5 min | done 2026-12-16 |
| 1c | etd on every machine and the app on the relays, one machine at a time. First: the iPhone and iPad run an E.T. build from 2026-11-07 or later (et-ios `e2fc4ec`, etd v0.0.26); older builds cannot read a network document with relays. Machines: all on etd 0.0.26 except the MacBook Air (not checked: asleep) | `home/optional/etd.nix`, m1-mini launchd, MacBook `etd install`, E.T. | 1 h | todo |
| 2 | LAN web access from the phone: E.T. gets an in-app browser whose traffic goes through an in-app proxy, over iroh, to etd, which opens the connection on its LAN. etd forwards only to targets its owner allows | etd + et-ios (own PLAN there) | 4–5 days | todo |
| 3 | Remove Tailscale: module, `tailscale0` firewall rules, AdGuard's tailnet address, the sops key, docs; delete the devices in the admin console | nixos-config | 1 h | todo |
| 4 | Later: relay access for network members only (iroh-relay `access = http`, answered by etd) | etd + nodes | 1 day | idea |

Decision taken for phase 2 (change it before the work starts if wrong): an in-app browser first (WKWebView with a proxy, iOS 17+), not a system-wide VPN. A Network Extension routes every app, but it is weeks of work (a packet tunnel, a user-space TCP stack) and an extra Apple entitlement. The in-app browser covers every web UI (Seerr, Sonarr, AdGuard, nam-shub, cam) with the names they have today.
