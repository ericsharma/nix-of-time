{
  config,
  pkgs,
  ...
}:

# etd's own iroh relay, one per node (docs/plans/own-iroh-network.md). The
# relays are the break-glass path into the fleet, so they depend on nothing
# but this VPS: not Pangolin, not Traefik or Gerbil, not the house. TLS is
# their own Let's Encrypt cert (Cloudflare DNS-01 with the token Traefik
# already has), on a port of their own.
#
# Each name points at ONE node (an A record per relay, not the *.ericsharma.xyz
# wildcard, which goes to both): two peers meet only on the same relay server.
#
# Open to everyone, like n0's public relays: the traffic through it is end-to-end
# encrypted QUIC between endpoints, and the limits below bound a flood. Members
# only (iroh-relay `access = http`, answered by etd) is phase 4 of the plan.
let
  hostname =
    {
      racknerd-pangolin = "relay1.ericsharma.xyz";
      racknerd = "relay2.ericsharma.xyz";
    }
    .${config.networking.hostName};
  httpsPort = 3341;
  quicPort = 7842; # iroh's default for QUIC address discovery
  certDir = config.security.acme.certs.${hostname}.directory;

  relayConfig = (pkgs.formats.toml { }).generate "iroh-relay.toml" {
    enable_relay = true;
    # Plain HTTP serves only the captive-portal check; keep it on loopback.
    http_bind_addr = "127.0.0.1:3340";
    tls = {
      https_bind_addr = "0.0.0.0:${toString httpsPort}";
      quic_bind_addr = "0.0.0.0:${toString quicPort}";
      cert_mode = "Manual";
      manual_cert_path = "${certDir}/cert.pem";
      manual_key_path = "${certDir}/key.pem";
    };
    # Lets a peer learn its public address, so more connections go direct.
    enable_quic_addr_discovery = true;
    enable_metrics = false;
    # Far above what etd sends (terminal output, small files), small enough
    # that one client cannot fill a 1 GB VPS. Same shape as p2poker-relay.nix.
    limits = {
      accept_conn_limit = 10.0;
      accept_conn_burst = 50;
      client.rx = {
        bytes_per_second = 2097152;
        max_burst_bytes = 8388608;
      };
    };
  };
in
{
  security.acme = {
    acceptTerms = true;
    defaults.email = "contact@ericsharma.xyz";
    certs.${hostname} = {
      dnsProvider = "cloudflare";
      # CLOUDFLARE_DNS_API_TOKEN, the same file Traefik reads (cluster.nix).
      environmentFile = config.sops.secrets."traefik/env".path;
      group = "iroh-relay";
      # A renewed cert is read at start only.
      reloadServices = [ "iroh-relay.service" ];
    };
  };

  users.users.iroh-relay = {
    isSystemUser = true;
    group = "iroh-relay";
  };
  users.groups.iroh-relay = { };

  systemd.services.iroh-relay = {
    description = "iroh relay for etd (${hostname})";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "network-online.target"
      "acme-${hostname}.service"
    ];
    after = [
      "network-online.target"
      "acme-${hostname}.service"
    ];
    serviceConfig = {
      ExecStart = "${pkgs.iroh-relay}/bin/iroh-relay --config-path ${relayConfig}";
      User = "iroh-relay";
      Group = "iroh-relay";
      Restart = "on-failure";
      RestartSec = "5s";
      # A 1 GB VPS that also runs Pangolin: the relay gets killed, not Pangolin.
      MemoryMax = "200M";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
    };
  };

  networking.firewall.allowedTCPPorts = [ httpsPort ];
  networking.firewall.allowedUDPPorts = [ quicPort ];
}
