# The main Prometheus: 90 days of node, cAdvisor and blackbox data for every
# host in inventory.nix, plus the Pangolin nodes and m1-mini. Air quality is not here; it
# has its own 100y instance in airgradient.nix.
{
  config,
  lib,
  pkgs,
  inventory,
  ...
}:

let
  airgradientPort = import ./airgradient-port.nix;

  # ── Scrape targets ────────────────────────────────────────────────────────
  # Sourced from inventory.nix at the repo root — add new hosts there and
  # they automatically become labeled Prometheus targets.
  mkTargets =
    port:
    lib.mapAttrsToList (
      name:
      { address, ... }:
      {
        targets = [ "${address}:${toString port}" ];
        labels = {
          instance = name;
        };
      }
    ) inventory.hosts;

  # The Pangolin nodes, scraped over wg-pangolin (their addresses are the
  # `members` in optional/wg-pangolin.nix). Not in inventory.hosts: they run no
  # cAdvisor and publish no portless names. Node job only.
  pangolinNodeTargets =
    lib.mapAttrsToList
      (name: ip: {
        targets = [ "${ip}:9100" ];
        labels.instance = name;
      })
      {
        racknerd-pangolin = "10.100.0.11";
        racknerd = "10.100.0.12";
      };

  # m1-mini, over the LAN. Not in inventory.hosts for the same reasons: no
  # cAdvisor, no portless names. Exporter: hosts/darwin/m1-mini/node-exporter.nix.
  darwinNodeTargets = [
    {
      targets = [ "192.168.0.5:9100" ];
      labels.instance = "m1-mini";
    }
  ];

  # ── Portless probes ───────────────────────────────────────────────────────
  # One entry per `<alias>.local` name published anywhere in the fleet, flattened
  # out of inventory.hosts.*.portlessAliases. Adding an alias there adds the
  # blackbox module, the scrape target, and the dashboard row in one edit.
  portlessProbes = lib.concatMap (
    hostName:
    lib.mapAttrsToList (alias: def: {
      inherit alias;
      # `name` is the human label for the dashboard; `alias` is still the mDNS
      # name and what the proxy routes on. See inventory.nix.
      inherit (def) port name;
      host = hostName;
      inherit (inventory.hosts.${hostName}) address;
      fqdn = "${alias}.local";
      # An alias may hold dots (`a.b`). Blackbox module names are
      # free-form, but a dot in one reads as a nested key to anything that
      # later parses the config, so flatten it.
      module = "portless_${lib.replaceStrings [ "." ] [ "_" ] alias}";
    }) inventory.hosts.${hostName}.portlessAliases
  ) (lib.attrNames inventory.hosts);

  # Probes go to the proxy, not to the service port, because that is what the
  # `.local` URL actually exercises: it catches a dead backend (502 from the
  # proxy) *and* a route the daemon has forgotten (404), which a direct port
  # check would miss. The Host header is what portless routes on, so each alias
  # needs its own module — the target URL carries only the host's address.
  blackboxConfig = pkgs.writeText "blackbox-exporter.yml" (
    builtins.toJSON {
      modules = lib.listToAttrs (
        map (
          p:
          lib.nameValuePair p.module {
            prober = "http";
            timeout = "5s";
            http = {
              method = "GET";
              headers.Host = p.fqdn;
              # Dial the inventory IP, but send SNI and verify the alias.
              fail_if_not_ssl = true;
              tls_config = {
                server_name = p.fqdn;
                ca_file = "${../../../../certs/portless/ca.crt}";
              };
              # A LAN UI behind a login answers 401/403 and is still up; the
              # *arrs and Jellyfin answer 200 or a redirect. 502 is left out on
              # purpose — that is portless reporting its backend is gone, which
              # is exactly the "service is down" case this dashboard is for.
              valid_status_codes = [
                200
                204
                301
                302
                303
                307
                308
                401
                403
              ];
              # The redirect target is a *.local name, and blackbox resolves
              # with Go's own resolver, which does not consult nss-mdns. Chasing
              # the redirect would fail on DNS and report a healthy service as
              # down. The 3xx itself is proof enough that the route works.
              follow_redirects = false;
              preferred_ip_protocol = "ip4";
            };
          }
        ) portlessProbes
      );
    }
  );
in
{
  # ── Prometheus ────────────────────────────────────────────────────────────
  services.prometheus = {
    enable = true;
    port = 9090;
    # Grafana is the only client and it runs here. The NixOS default is
    # 0.0.0.0; the AirGradient instance (airgradient.nix) is already on loopback.
    listenAddress = "127.0.0.1";
    # Machine data — node_exporter, cadvisor, blackbox probes, Prometheus's own
    # metrics — is a rolling 90 day window. It is useful for "what changed last
    # week" and worthless after a quarter, and it is what makes this TSDB 19 GB
    # per three months.
    #
    # Air quality is the exception and is NOT in this instance at all. It is
    # scraped by the second Prometheus in airgradient.nix, which keeps it for 100y.
    # Changing the number here does not affect the air quality history.
    #
    # No size-based retention is set, so time is the only thing that prunes.
    retentionTime = "90d";

    # Probes every portless alias in the fleet. Listens on 127.0.0.1 only —
    # Prometheus is the sole client and it runs on this host.
    exporters.blackbox = {
      enable = true;
      port = 9115;
      listenAddress = "127.0.0.1";
      configFile = blackboxConfig;
    };

    scrapeConfigs = [
      {
        job_name = "node";
        scrape_interval = "15s";
        static_configs = mkTargets 9100 ++ pangolinNodeTargets ++ darwinNodeTargets;
      }
      {
        job_name = "cadvisor";
        scrape_interval = "15s";
        static_configs = mkTargets 9101;
      }
      # NOTE: the `airgradient` job is deliberately absent here. It belongs to
      # the 100y instance, and scraping the sensor from both would write the
      # same samples into a TSDB that throws them away after 90 days.
      {
        job_name = "json-exporter";
        static_configs = [ { targets = [ "127.0.0.1:7979" ]; } ];
      }
      # ── Prometheus itself ─────────────────────────────────────────────────
      # Without this there is no record of the TSDB's own state, and the two
      # series that answer "is anything being deleted?" do not exist:
      #
      #   prometheus_tsdb_lowest_timestamp_seconds  how far back data goes
      #   prometheus_tsdb_time_retentions_total     blocks dropped by retention
      #
      # Both are counters on /metrics that reset when the process restarts, so
      # reading them by hand proves nothing about last month. Stored as a
      # series they become a history: a flat lowest-timestamp means nothing is
      # being trimmed, and a rising retentions_total names the culprit
      # immediately.
      #
      # This gap is not hypothetical. Every metric in this TSDB begins
      # 2026-05-23, roughly ten weeks after the stack was built on 2026-03-12,
      # and retentionTime has been "100y" since the first commit — so
      # something removed ten weeks of data and nothing recorded what. Do not
      # remove this job.
      {
        job_name = "prometheus";
        scrape_interval = "30s";
        static_configs = [
          {
            targets = [ "127.0.0.1:${toString config.services.prometheus.port}" ];
            labels = {
              instance = "trigkey";
            };
          }
        ];
      }
      # ── The long-term instance, watched from here ─────────────────────────
      # Same reasoning as the job above, applied to the TSDB that must survive
      # for a century: if it ever starts dropping blocks, the evidence has to
      # exist somewhere. It is recorded here, at 90d, rather than in the
      # long-term store itself, because ~1000 process metrics kept for 100y
      # would dwarf the nine gauges the store exists for.
      {
        job_name = "prometheus-airgradient";
        scrape_interval = "30s";
        static_configs = [
          {
            targets = [ "127.0.0.1:${toString airgradientPort}" ];
            labels = {
              instance = "trigkey";
            };
          }
        ];
      }
      # ── Portless aliases ──────────────────────────────────────────────────
      # The target is the proxy on each host; the blackbox module carries the
      # Host header that selects the route, so `module` rides along as a label
      # and is relabelled into the query string, then dropped so it does not
      # end up on every series.
      {
        job_name = "portless";
        scrape_interval = "30s";
        metrics_path = "/probe";
        static_configs = map (p: {
          targets = [ "https://${p.address}/" ];
          labels = {
            instance = p.host;
            alias = p.fqdn;
            service = p.alias;
            # Human name for the dashboard. Kept as a separate label rather
            # than replacing `service`, because `service` is the slug that
            # matches the mDNS name and existing panels key on it.
            service_name = p.name;
            backend_port = toString p.port;
            module = p.module;
          };
        }) portlessProbes;
        relabel_configs = [
          {
            source_labels = [ "__address__" ];
            target_label = "__param_target";
          }
          {
            source_labels = [ "module" ];
            target_label = "__param_module";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:${toString config.services.prometheus.exporters.blackbox.port}";
          }
          {
            regex = "module";
            action = "labeldrop";
          }
        ];
      }
    ];
  };
}
