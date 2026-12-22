# Single source of truth for facts about the homelab that more than one
# module needs to agree on. Pure data — no config, no logic. Pass via
# specialArgs.
#
# `address` — how *trigkey* reaches the host. Prometheus runs there, so this
#   is the scrape and probe address, which is why trigkey names itself
#   127.0.0.1 rather than its LAN address.
#
# `portlessAliases` — the `<name>.local` names that host publishes. Each entry
#   is `{ port; name; }`: the local TCP port behind the alias, and the human
#   name to show for it. Both consumers read this map:
#     * the host itself, via `services.portless.aliases` in its default.nix
#       (only `port` matters there — the alias key is the DNS name)
#     * monitoring/prometheus.nix on trigkey, which turns every entry into a
#       blackbox probe so the Portless Services dashboard covers both machines.
#       `name` is what the dashboard labels the row with, so the table reads
#       "SABnzbd" rather than the slug `sabnzbd`.
#   The alias key stays a slug because it IS the mDNS name; `name` is free text
#   and is never resolved. Qualify `name` only when two hosts publish the same
#   service (see `finance` below) — otherwise the bare product name is clearer.
#   A name may be published from ONE host only — mDNS suffixes a duplicate
#   (`finance-2.local`) and which host wins is unpredictable across reboots.
#   Convention: the host you develop on owns the bare name, the other prefixes
#   its own host name. See docs/networking.md.
{
  hosts = {
    trigkey = {
      address = "127.0.0.1";
      portlessAliases = {
        # local-finance also runs here on :5174; gmktec owns bare `finance`.
        "trigkey-finance" = {
          port = 5174;
          name = "Local Finance (trigkey)";
        };
        # hosts/nixos/optional/adguardhome.nix. The web UI binds 127.0.0.1;
        # DNS itself is on :53 and needs no alias.
        adguard = {
          port = 3010;
          name = "AdGuard Home";
        };
        # hosts/nixos/optional/nam-shub.nix. Binds 127.0.0.1; no auth of its
        # own. Away from home: nam-shub.ericsharma.xyz (Pangolin, SSO).
        nam-shub = {
          port = 4220;
          name = "nam-shub";
        };
        # hosts/nixos/optional/daybook.nix. Binds 127.0.0.1; no login of its
        # own. Away from home: daybook.ericsharma.xyz (Pangolin, SSO).
        daybook = {
          port = 4240;
          name = "Daybook";
        };
        # hosts/nixos/optional/ericsharma-xyz.nix. Binds 127.0.0.1; the
        # public apex still points at Vercel, so this is its only way in.
        resume = {
          port = 4208;
          name = "Resume (ericsharma.xyz)";
        };
        # hosts/nixos/optional/iroh-cam.nix. Binds 127.0.0.1; no auth, so
        # anyone on the LAN can watch the ESP32-CAM.
        cam = {
          port = 4230;
          name = "iroh-cam (ESP32-CAM)";
        };
      };
    };
    gmktec = {
      address = "192.168.0.51";
      portlessAliases = {
        sonarr = {
          port = 8989;
          name = "Sonarr";
        };
        radarr = {
          port = 7878;
          name = "Radarr";
        };
        prowlarr = {
          port = 9696;
          name = "Prowlarr";
        };
        chaptarr = {
          port = 8789;
          name = "Chaptarr";
        };
        sabnzbd = {
          port = 8080;
          name = "SABnzbd";
        };
        jellyfin = {
          port = 8096;
          name = "Jellyfin";
        };
        # Request front end (hosts/nixos/gmktec/seerr.nix). Binds 127.0.0.1;
        # this alias is the only way onto it from the LAN.
        seerr = {
          port = 5055;
          name = "Seerr";
        };
        # Secondary AdGuard Home. trigkey owns bare `adguard`.
        "gmktec.adguard" = {
          port = 3010;
          name = "AdGuard Home (gmktec)";
        };
        # hosts/nixos/gmktec/ace-typer.nix. No auth: anyone on the LAN can type
        # on the Switch through the wired controller board.
        ace = {
          port = 8171;
          name = "ACE Typer";
        };
        # local-finance dev server, started by hand from ~/local-finance.
        finance = {
          port = 5174;
          name = "Local Finance";
        };
        # Document management and archiving (hosts/nixos/gmktec/papra.nix).
        papra = {
          port = 1221;
          name = "Papra";
        };
      };
    };
  };

  # The port the portless daemon really listens on. `services.portless.
  # internalPort` defaults to the same value; nftables redirects 80 to it on
  # each host (prerouting for the LAN, output for the host itself). Probes
  # name it explicitly anyway.
  portlessPort = 1355;

  # Where `deploy <host>` (home/common/deploy.nix) sends each
  # nixosConfiguration. null: deploy only on the host itself — trigkey does
  # not trust pushed closures. A user other than root gets --sudo.
  # Not in `hosts` above on purpose: monitoring/prometheus.nix scrapes every
  # entry there.
  # etd's own iroh relays, one per Pangolin node
  # (hosts/nixos/pangolin-node/iroh-relay.nix). The main relays; etd >= 0.0.27
  # keeps n0's address lookup and uses n0's relays only while neither of these
  # answers. Every machine of the etd
  # network uses this same list: home/optional/etd.nix (Home Manager hosts)
  # and hosts/darwin/optional/etd.nix (m1-mini). The MacBook Air installs etd
  # by hand: `ETD_RELAYS=<these, comma-separated> etd install`.
  # Plan: docs/plans/own-iroh-network.md.
  etdRelays = [
    "https://relay1.ericsharma.xyz:3341"
    "https://relay2.ericsharma.xyz:3341"
  ];

  # etd's fixed UDP port per host (etd >= a43ddbb, ETD_PORT). etd asks the
  # router to forward it (NAT-PMP; the home router allows it), so the phone
  # and other members reach the host directly from outside the LAN instead of
  # through a relay. One port per host: the router forwards a port to one
  # machine. Read by home/<host> (services.etd.port) and the host's firewall.
  etdPort = {
    trigkey = 44256;
  };

  deployTargets = {
    trigkey = null;
    gmktec = "eric@192.168.0.51";
    racknerd-pangolin = "root@172.245.86.223";
    racknerd = "root@198.46.199.125";
  };
}
