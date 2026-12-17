# Plan: your own iroh network instead of Tailscale

Started 2026-12-16. Paused, then resumed the same day with a simpler design: our relays first, n0's address lookup kept, n0's relays as failover (etd 0.0.27). Goal: every machine and the phone reach each other over etd on relays you run, the phone reaches LAN web services by name from anywhere, and Tailscale goes.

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
| 1c | etd on every machine and the app on the relays | `home/optional/etd.nix`, m1-mini launchd, MacBook `etd install`, E.T. | 1 h | BLOCKED on an etd fix (below). Tried on racknerd 2026-12-16, reverted (`4aad5dd`) |
| 2 | LAN web access from the phone: E.T. gets an in-app browser whose traffic goes through an in-app proxy, over iroh, to etd, which opens the connection on its LAN. etd forwards only to targets its owner allows | etd + et-ios (own PLAN there) | 4–5 days | todo |
| 3 | Remove Tailscale: module, `tailscale0` firewall rules, AdGuard's tailnet address, the sops key, docs; delete the devices in the admin console | nixos-config | 1 h | done 2026-12-17 (`2332a4b`): trigkey logged out of the tailnet, deployed on trigkey and gmktec; LAN DNS and LAN SSH unchanged. Left for the owner: delete the old devices in the Tailscale admin console |
| 4 | Later: relay access for network members only (iroh-relay `access = http`, answered by etd) | etd + nodes | 1 day | idea |

Decision taken for phase 2 (change it before the work starts if wrong): an in-app browser first (WKWebView with a proxy, iOS 17+), not a system-wide VPN. A Network Extension routes every app, but it is weeks of work (a packet tunnel, a user-space TCP stack) and an extra Apple entitlement. The in-app browser covers every web UI (Seerr, Sonarr, AdGuard, nam-shub, cam) with the names they have today.

## Blocker found in phase 1c (2026-12-16): etd has no way from n0 to its own relays

etd dials a member at the relays in its record (`network::addr_of`); a member on n0 has none, and a machine on its own relays does no address lookup. So the first machine to switch reaches nobody ("No addressing information available"), and the members on n0 never learn its new record, because only that machine could send it. The app does the same (`et-link` `adopt`/`addr`): once the document lists relays it drops n0. README's "one at a time" cannot work; all at once leaves every machine without the others' records.

Fix options (etd is a public project, so this is the owner's call):

1. **Fallback dial (etd only, half a day).** A machine on its own relays dials a member whose record has no relays at its own relays (README already requires one list everywhere). Then: release etd, switch every machine within a few minutes, and pair the iPhone, iPad and the MacBook's E.T. again (`etd invite`), because they lose all machines at once.
2. **Transition mode (etd + et-link + app build, 1 to 2 days).** While any member's record has no relays, keep n0's address lookup for those members only; stop contacting n0 once every machine lists relays. Any order works, the phone follows by itself, nothing to pair again.

The relays themselves (1a, 1b) are up and stay up; they cost nothing while unused.

## Spike: own relays + n0's lookup (2026-12-16) — all 4 tests pass

Test program: `iroh-spike` (iroh 1.4.1) on racknerd (`/root/iroh-spike`), dialed from trigkey. Both sides bind 127.0.0.1, so they meet only through a relay. Modes: `n0` = today's etd; `transition` = our relays + n0's address lookup; `own` = our relays, no lookup (today's `ETD_RELAYS`).

| # | Server → dialer | Result |
|---|-----------------|--------|
| 1 | transition → n0 | OK, 433 ms, via relay2 |
| 2 | n0 → transition | OK, 356 ms, via n0's `use1-1` |
| 3 | transition → transition | OK, 394 ms, via relay2 |
| 4 | own → own (baseline) | OK, 366 ms, via relay2 |

What this proves: a peer reaches another at a relay that is not in its own list, as long as n0's lookup is on. So the blocker above goes away with a smaller fix than option 2: **etd and the app list only our relays and always keep n0's lookup on**; if both our relays are down, add n0's relays, and drop them when ours return. Any switch order works, nothing to pair again. Still the owner's call to restart phase 1c.

## Rollout (2026-12-16)

1. etd 0.0.27 on `main` (`bb73afa`): own relays keep n0's lookup; `relays::Failover` adds n0's relays after ~1 min with none of ours answering. Done.
2. Tag `v0.0.27` (GitHub release for `install.sh`: MacBook, m1-mini). Done: released 2026-12-16 17:59 UTC.
3. nixos-config etd input at 0.0.27 (`fa1f33a`); deploy to all NixOS hosts, still on n0's. Done: trigkey, gmktec, racknerd, racknerd-pangolin run 0.0.27, all connected. Left: m1-mini (`sudo darwin-rebuild switch --flake .#m1-mini` on the mini, owner's sudo) and the MacBook Air (install.sh, when awake).
4. E.T. iOS + Mac on etd 0.0.27: handed to the Mac mini agent. In progress.
5. Switch: `git revert 4aad5dd` (brings back `inventory.etdRelays`), deploy; MacBook/m1-mini get `ETD_RELAYS`. Done for the NixOS hosts 2026-12-16 (`5084b57`): racknerd, racknerd-pangolin, gmktec, trigkey show `relays own (2), n0's address lookup`, home relays relay1/relay2, all connected to each other and to the m1-mini still on n0. m1-mini: on 0.0.27 since 2026-12-17 but still on n0's relays (its checkout was at `afddcf7`, before `5084b57`): `git pull` and `sudo darwin-rebuild switch --flake .#m1-mini` again. Phone: E.T. 202612161736 (etd 0.0.27) installed. Left: MacBook Air (`ETD_RELAYS=https://relay1.ericsharma.xyz:3341,https://relay2.ericsharma.xyz:3341 etd install` after updating), and a check from the phone: done 2026-12-17, the TestFlight build reaches trigkey on Wi-Fi and on cellular; both relays carry 5 clients.
