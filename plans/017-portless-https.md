# HTTPS for the 17 Portless LAN names

Deployed 2026-12-27 to gmktec and trigkey. See [client trust and renewal](../docs/networking.md#trust-https-on-a-client).

## Deployment results

- All 17 names returned 200 after redirects from both hosts using their normal
  resolvers and trust stores. HTTP redirects preserved paths and queries.
  Prometheus recorded 17 successful TLS probes with the gmktec Finance dev
  server running. It was stopped again after the check.
- gmktec needed a Portless restart to republish mDNS after activation. Even
  with all publisher processes present, Avahi timed out on gmktec's names.
  Check with `avahi-resolve -4 -n jellyfin.local` from trigkey.
- The camera page answered. Both a direct backend snapshot and an HTTPS
  snapshot timed out while iroh-cam reported no address for the camera.
- The root signing key is SOPS-encrypted to the personal recipient. The
  operator can decrypt it on trigkey, so it is not fully offline. No proxy
  receives that key. Renew server certificates manually on the 30-day alert.
- Client enrollment, login flows and E.T. over cellular remain unverified.

The following is the original plan, tested in isolation on 2026-12-26 at `38656df`.

## Recommendation

Keep the six trigkey names and eleven gmktec names in `inventory.nix`. Terminate
TLS at Portless on each host. Keep its HTTP connections to the local backends,
Avahi announcements, separate direct service ports and Pangolin routes unchanged.
Existing HTTP links should redirect to the same path and query on HTTPS.

Use **one private CA** for the fleet and [custom certificates](https://portless.sh/https)
for the two proxies. Each client needs to trust the public root once. Portless's
automatic mode would create two independent CAs and keep signing keys in the
proxy state directories. If installing a CA is impractical, use names under an
owned domain with DNS-01 certificates and LAN DNS instead. That would require
changes to name resolution and E.T. routing. Portless 0.13.0 forces `.local` in
LAN mode, and the iOS proxy directs `.local` names through etd.

## Evidence

- Both hosts had a listener on 1355 and none on 80 or 443. Live Prometheus
  reported 16 successful HTTP probes. Only `finance.local`, the manually
  started dev server on gmktec, failed.
- In an isolated network, Portless 0.13.0 routed all 17 names to stand-in
  HTTP backends. Its automatic HTTPS mode worked with OpenSSL on PATH.
  On 1355 it redirected `http://sonarr.local/test?q=1` to
  `https://sonarr.local:1355/test?q=1`. The existing Nix TLS switch alone also
  moves the nftables redirect from 80 to 443, leaving LAN HTTP links without
  a firewall rule.
- A temporary CLI change let the non-root process try binding 443 with only
  `CAP_NET_BIND_SERVICE`. With one test root and two server certificates,
  all 17 names passed curl verification, port-free redirects, forwarded host
  and scheme checks, and blackbox_exporter 0.29.1 HTTPS probes. A wrong
  hostname failed verification. Avahi was stubbed. Actual apps, LAN discovery
  and device trust still need end-to-end checks.

## Rollout

1. Keep the signing key offline. Issue separate server keys and certificates
   with explicit DNS SANs generated from each host's alias keys, including
   `gmktec.adguard.local`. A single wildcard misses that name. Deliver only the
   appropriate leaf key to each host via runtime credentials. Keep private
   keys out of Git and the Nix store. Arrange renewal, expiry monitoring and
   a Portless restart on replacement. Reissue when adding a name.
2. Distribute the public root over an authenticated channel and check its
   fingerprint. Test on a laptop, iPhone and Jellyfin clients before switching.
   For manually installed profiles on iOS, [enable full trust](https://support.apple.com/en-us/102390).
3. In `pkgs/portless.nix`, let the service opt out of the CLI's automatic
   sudo request for privileged ports. The tested guard added
   `process.env.PORTLESS_SYSTEMD_BIND !== "1"` to the low-port sudo branch.
   Only set that variable in the systemd service. Keep the existing
   `portless` user and bind capability. The kernel still enforces bind rights.
4. In `hosts/nixos/optional/portless.nix`, use
   `proxy start --lan --foreground --port 443 --https --skip-trust --cert … --key …`.
   Remove the 1355 NAT and firewall rules. Admit TCP 80 and 443 only from
   the existing LAN subnet. Keep UDP 5353. Portless supplies the port 80
   redirect. Update the reconcile parser to accept bare `.local` URLs as
   well as `.local:1355` and test removing an alias. Retire `inventory.portlessPort`
   when the probes use 443.
5. In `hosts/nixos/optional/monitoring/prometheus.nix`, target
   `https://${p.address}/`. Keep `headers.Host = p.fqdn` and
   `follow_redirects = false`. Set `fail_if_not_ssl = true`,
   `tls_config.server_name = p.fqdn` and `tls_config.ca_file` to the
   public root. This [checks the name](https://github.com/prometheus/blackbox_exporter/blob/master/CONFIGURATION.md#tls_config)
   while connecting by IP.
6. Switch E.T. bookmarks in `home/trigkey/default.nix` and Seerr's application
   and Jellyfin links in `hosts/nixos/gmktec/seerr.nix`. Verify Papra's
   `APP_BASE_URL` in its managed environment. Update LAN URLs in the docs.
   E.T. supports CONNECT and currently adds HTTP to typed bare names.

## Acceptance and rollback

- Stage gmktec first, then trigkey. Check HTTP redirects and trusted HTTPS
  from another LAN client and from the hosts themselves. An IP-based probe
  can pass while mDNS fails, especially for the dotted AdGuard alias.
- Check E.T. over cellular, Seerr login and playback links, Papra login,
  camera streaming and Finance live updates. Recheck Finance's public mode
  before sharing the screen. It uses [localStorage, which is separate for HTTP and HTTPS](https://developer.mozilla.org/en-US/docs/Web/API/Window/localStorage).
- Compare the dashboard to the baseline and start the gmktec Finance server
  for a full 17-name check. Confirm the probes negotiated TLS.
- If a client fails, restore the previous NixOS generations and any changed
  application URLs. Keep the public root available until rollback is complete.
