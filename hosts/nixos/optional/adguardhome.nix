{ config, lib, ... }:

let
  # DHCP reservations on the router.
  lanAddresses = {
    trigkey = "192.168.0.202";
    gmktec = "192.168.0.51";
  };

  # Not 0.0.0.0: dnsmasq (incusbr0 on trigkey) and aardvark-dns (podman bridges
  # on both hosts) already hold :53 on their bridge addresses, and a wildcard
  # bind collides with them.
  bindHosts = [
    "127.0.0.1"
    lanAddresses.${config.networking.hostName}
  ];
in
{
  # ── AdGuard Home (network-wide DNS ad blocker) ───────────────────────────────
  # Runs on trigkey (primary DNS) and gmktec (secondary DNS), with the same
  # settings. Each instance keeps its own query log and stats.
  # DNS: 53 on the LAN and loopback addresses
  # Web UI: 127.0.0.1:3010, on the LAN as https://adguard.local (trigkey) and
  #   https://gmktec.adguard.local (gmktec), via inventory.nix
  # Data: /var/lib/AdGuardHome (query log + stats only, not backed up — the
  #   config that matters is below)
  #
  # The LAN gets it through the router's DHCP DNS setting.
  # See docs/services/adguardhome.md.
  #
  # The web UI has no login. It is LAN-only through portless. Anyone on the
  # LAN can pause blocking; nothing more.

  # mdns4_minimal skips multi-label names. Preserve the existing Avahi
  # alias for Apple clients and make it work on both hosts (including etd).
  networking.hosts.${lanAddresses.gmktec} = [ "gmktec.adguard.local" ];

  services.adguardhome = {
    enable = true;
    # Nix owns every key set below and rewrites it on each start. Keys set in
    # the UI (per-client settings, blocked services) survive restarts. Custom
    # rules do not: `user_rules` is set below, so add rules here, not in the UI.
    mutableSettings = true;
    settings = {
      # Web UI. Grafana holds 3000 on trigkey.
      http.address = "127.0.0.1:3010";
      dns = {
        bind_hosts = bindHosts;
        port = 53;
        # Off. The default is 20 queries per second for each /24, so the whole LAN
        # shared one limit and AdGuard dropped the rest without an answer. A
        # client then waits 5 s and fails (2026-12-24: 1810 seconds at the limit
        # in 4.5 days). `.local` names failed too, because nss-mdns first asks
        # DNS for the `local` SOA. The limit is for public resolvers; the
        # firewall rule below admits the LAN only.
        ratelimit = 0;
        upstream_dns = [
          "https://dns.quad9.net/dns-query"
          "https://cloudflare-dns.com/dns-query"
        ];
        upstream_mode = "load_balance";
        # Resolves the DoH hostnames above. Plain IPs, so DNS never depends on
        # itself.
        bootstrap_dns = [
          "9.9.9.9"
          "1.1.1.1"
        ];
        # Reverse lookups for LAN addresses go to the router, which knows the
        # DHCP hostnames. This is what puts names instead of IPs in the query log.
        use_private_ptr_resolvers = true;
        local_ptr_upstreams = [ "192.168.0.1" ];
        # On by default: AdGuard then answers from this host's /etc/hosts, where
        # NixOS puts `127.0.0.2 <hostName>`. The whole LAN got 127.0.0.2 for
        # `trigkey`, so each client reached itself. `rewrites` below has the
        # real addresses.
        hostsfile_enabled = false;
      };
      filtering = {
        protection_enabled = true;
        filtering_enabled = true;
        # Bare host names, the same answer from both instances.
        rewrites = lib.mapAttrsToList (domain: answer: {
          inherit domain answer;
          enabled = true;
        }) lanAddresses;
      };
      # iCloud Private Relay sends Safari's lookups to Apple, past this
      # blocker. Apple's documented network opt-out is an NXDOMAIN for these
      # two names; devices then show "Private Relay is turned off for this
      # network". Away from home, Private Relay works as normal.
      # https://developer.apple.com/support/prepare-your-network-for-icloud-private-relay/
      user_rules = [
        "||mask.icloud.com^$dnsrewrite=NXDOMAIN"
        "||mask-h2.icloud.com^$dnsrewrite=NXDOMAIN"
      ];
      filters = [
        {
          enabled = true;
          id = 1;
          name = "AdGuard DNS filter";
          url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
        }
        {
          enabled = true;
          id = 2;
          name = "OISD big";
          url = "https://big.oisd.nl";
        }
        # Malware, phishing, and scam domains — the two lists above cover ads
        # and trackers only. Low breakage by design.
        {
          enabled = true;
          id = 3;
          name = "HaGeZi Threat Intelligence Feeds";
          url = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/tif.txt";
        }
      ];
    };
  };

  # DNS for the LAN only. Not allowedUDPPorts, which would open 53 on every
  # interface, including the container bridges.
  networking.firewall.extraInputRules = lib.mkAfter ''
    ip saddr 192.168.0.0/24 udp dport 53 accept comment "AdGuard DNS from LAN"
    ip saddr 192.168.0.0/24 tcp dport 53 accept comment "AdGuard DNS from LAN"
  '';
}
