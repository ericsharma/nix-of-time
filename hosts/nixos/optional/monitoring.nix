{
  config,
  lib,
  pkgs,
  inventory,
  ...
}:

let
  dashboards = {
    node-exporter = ./dashboards/node-exporter.json;
    airgradient = ./dashboards/airgradient.json;
    trigkey-overview = ./dashboards/trigkey-overview.json;
    media-storage = ./dashboards/media-storage.json;
    portless-services = ./dashboards/portless-services.json;
  };

  # Home Assistant receives Grafana alerts on a local-only webhook and turns
  # them into a notification. The automation lives in
  # hosts/nixos/optional/homeassistant.nix and must keep this same id.
  #
  # The id is not a credential to anything sensitive, and the automation sets
  # local_only, so only the LAN can post to it. The worst a LAN client can do
  # is create a notification.
  haWebhookId = "grafana-alerts-3f9c1a7e5b";

  # One alert rule, at two severities. The query is the fraction of free space
  # on the filesystem that carries /data, so it keeps working if that ever
  # becomes its own mount.
  freeSpaceRule =
    {
      uid,
      title,
      instance ? "gmktec",
      mountpoint ? "/",
      threshold,
      forDuration,
      severity,
      summary,
    }:
    {
      inherit uid title;
      condition = "C";
      for = forDuration;
      orgId = 1;
      folderUID = "alerts";
      ruleGroup = "storage";
      # "OK" rather than the "NoData" default. A disk rule with NoData→alert
      # fires every time Grafana restarts, because the query window is empty
      # for the first evaluation — a notification that means nothing and trains
      # you to ignore the ones that do. The genuine "gmktec has gone away" case
      # is covered by its own rule below, which is what should carry it.
      noDataState = "OK";
      execErrState = "Error";
      annotations = {
        inherit summary;
      }
      // lib.optionalAttrs (instance == "gmktec" && mountpoint == "/") {
        # Links the alert to the Media Storage dashboard, so a notification is
        # one click from the trend that caused it. Grafana rejects the whole
        # provisioning file if only one of these two is set — it fails closed,
        # and Grafana then will not start at all.
        __dashboardUid__ = "media-storage";
        __panelId__ = "5"; # "Free space trend"
      };
      labels = {
        inherit severity;
        host = instance;
      };
      data = [
        {
          refId = "A";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "Prometheus";
          model = {
            refId = "A";
            expr = "node_filesystem_avail_bytes{instance=\"${instance}\",mountpoint=\"${mountpoint}\"} / node_filesystem_size_bytes{instance=\"${instance}\",mountpoint=\"${mountpoint}\"} * 100";
            instant = true;
          };
        }
        {
          refId = "B";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "__expr__";
          model = {
            refId = "B";
            type = "reduce";
            reducer = "last";
            expression = "A";
          };
        }
        {
          refId = "C";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "__expr__";
          model = {
            refId = "C";
            type = "threshold";
            expression = "B";
            conditions = [
              {
                evaluator = {
                  type = "lt";
                  params = [ threshold ];
                };
              }
            ];
          };
        }
      ];
    };

  # Summaries name labels as {{ index .Labels \"name\" }}, never {{ $labels.name }}.
  # Grafana does not turn $$ back into $ in provisioned rules, so "$$labels"
  # broke every summary that used it ("bad character U+0024", 8,998 times in
  # the 30 days to 2026-12-16), and a single $ is not safe from Nix either.
  #
  # A trigkey backup alert: fires while the query returns a value above 0.
  # "No data" means healthy here — each query below returns nothing when all
  # is well — so noDataState is OK. Multi-dimensional: one alert per series,
  # so each failed restic unit is named in its own notification.
  backupRule =
    {
      uid,
      title,
      expr,
      forDuration,
      summary,
    }:
    {
      inherit uid title;
      condition = "C";
      for = forDuration;
      orgId = 1;
      folderUID = "alerts";
      ruleGroup = "backups";
      noDataState = "OK";
      execErrState = "Error";
      annotations = { inherit summary; };
      labels = {
        severity = "critical";
        host = "trigkey";
      };
      data = [
        {
          refId = "A";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "Prometheus";
          model = {
            refId = "A";
            inherit expr;
            instant = true;
          };
        }
        {
          refId = "B";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "__expr__";
          model = {
            refId = "B";
            type = "reduce";
            reducer = "last";
            expression = "A";
          };
        }
        {
          refId = "C";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "__expr__";
          model = {
            refId = "C";
            type = "threshold";
            expression = "B";
            conditions = [
              {
                evaluator = {
                  type = "gt";
                  params = [ 0.0 ];
                };
              }
            ];
          };
        }
      ];
    };

  # ── AirGradient JSON exporter config ─────────────────────────────────────
  jsonExporterConfig = pkgs.writeText "json-exporter-config.yml" (
    builtins.toJSON {
      modules.airgradient.metrics = [
        {
          name = "airgradient_pm01";
          path = "{ .pm01 }";
          help = "PM1.0 µg/m³";
          valuetype = "gauge";
        }
        {
          name = "airgradient_pm02";
          path = "{ .pm02 }";
          help = "PM2.5 µg/m³";
          valuetype = "gauge";
        }
        {
          name = "airgradient_pm10";
          path = "{ .pm10 }";
          help = "PM10 µg/m³";
          valuetype = "gauge";
        }
        {
          name = "airgradient_rco2";
          path = "{ .rco2 }";
          help = "CO2 ppm";
          valuetype = "gauge";
        }
        {
          name = "airgradient_atmp";
          path = "{ .atmp }";
          help = "Temperature °C";
          valuetype = "gauge";
        }
        {
          name = "airgradient_rhum";
          path = "{ .rhum }";
          help = "Relative humidity %";
          valuetype = "gauge";
        }
        {
          name = "airgradient_tvoc_index";
          path = "{ .tvocIndex }";
          help = "VOC index";
          valuetype = "gauge";
        }
        {
          name = "airgradient_nox_index";
          path = "{ .noxIndex }";
          help = "NOx index";
          valuetype = "gauge";
        }
        {
          name = "airgradient_wifi";
          path = "{ .wifi }";
          help = "WiFi signal strength";
          valuetype = "gauge";
        }
      ];
    }
  );

  # ── AirGradient long-term store ───────────────────────────────────────────
  # Prometheus retention is a property of the TSDB, not of a metric: one
  # instance cannot keep air quality for a century and node_exporter for a
  # quarter. So the air quality data lives in a second, tiny Prometheus of its
  # own, and the main one drops to 90d.
  #
  # Nine gauges at 30s cost roughly 20 MB a year, so a century of them is about
  # 2 GB. The main TSDB is 19 GB after three months, which is the whole reason
  # for the split.
  #
  # The NixOS module models a single instance, so this one is a plain unit.
  # It runs as the `prometheus` user that `services.prometheus` already
  # creates, and it does NOT scrape itself — its own ~1000 process metrics kept
  # for 100y would cost more than the air quality data. The main instance
  # scrapes it instead, at 90d, in the `prometheus-airgradient` job below.
  airgradientPort = 9091;
  airgradientStateDir = "prometheus-airgradient";

  # The scrape job is identical in both files: the JSON exporter turns the
  # sensor's /measures/current into gauges, so the probe target is the sensor
  # and the address is rewritten to the exporter.
  airgradientScrapeConfig = {
    job_name = "airgradient";
    scrape_interval = "30s";
    metrics_path = "/probe";
    params = {
      module = [ "airgradient" ];
    };
    static_configs = [
      {
        targets = [ "http://192.168.0.96/measures/current" ];
        labels = {
          instance = "airgradient-one";
        };
      }
    ];
    relabel_configs = [
      {
        source_labels = [ "__address__" ];
        target_label = "__param_target";
      }
      {
        target_label = "__address__";
        replacement = "127.0.0.1:7979";
      }
    ];
  };

  airgradientPrometheusConfig = pkgs.writeText "prometheus-airgradient.yml" (
    builtins.toJSON {
      global.scrape_interval = "30s";
      scrape_configs = [ airgradientScrapeConfig ];
    }
  );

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
    # 0.0.0.0; the AirGradient instance below is already on loopback.
    listenAddress = "127.0.0.1";
    # Machine data — node_exporter, cadvisor, blackbox probes, Prometheus's own
    # metrics — is a rolling 90 day window. It is useful for "what changed last
    # week" and worthless after a quarter, and it is what makes this TSDB 19 GB
    # per three months.
    #
    # Air quality is the exception and is NOT in this instance at all. It is
    # scraped by the second Prometheus defined below, which keeps it for 100y.
    # Changing the number here does not affect the air quality history.
    #
    # No size-based retention is set, so time is the only thing that prunes.
    retentionTime = "90d";

    exporters.json = {
      enable = true;
      port = 7979;
      configFile = jsonExporterConfig;
    };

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
        static_configs = mkTargets 9100 ++ pangolinNodeTargets;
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
          targets = [ "http://${p.address}:${toString inventory.portlessPort}/" ];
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

  # ── Grafana ───────────────────────────────────────────────────────────────
  services.grafana = {
    enable = true;

    settings = {
      # Nothing scrapes Grafana's own /metrics, and graf.ericsharma.xyz is
      # public, so it leaked internals (Nuclei: grafana-metrics-exposure).
      metrics.enabled = false;
      server = {
        http_addr = "127.0.0.1";
        http_port = 3000;
      };

      security = {
        admin_user = "admin";
        admin_password = "$__env{GF_SECURITY_ADMIN_PASSWORD}";
        # Grafana's old built-in default, set explicitly because NixOS 26.05
        # removed the default. It is public, not a secret. The key encrypts
        # the data keys in grafana.db, so a new key would make every stored
        # secret unreadable, and Grafana has no official rotation. The 26.05
        # release notes call keeping it acceptable for a single node where
        # only Grafana can read the database. Rotating is a separate change
        # (see the notes: grafana-secretkey-rotation-tool).
        secret_key = "SW2YcwTIb9zpOOhoPsMm";
      };
    };

    provision = {
      # ── Datasources ───────────────────────────────────────────────────────
      datasources.settings.datasources = [
        {
          name = "Prometheus";
          # Pinned, not left to Grafana. Without an explicit uid Grafana mints a
          # random one (PBFA97CFB590B2093 here), and everything that addresses
          # the datasource by uid stops resolving. Dashboards survive that
          # because the frontend falls back to a lookup by name; the alert rules
          # below do NOT — they are evaluated server-side, where the uid is the
          # only key. All three rules sat in health=error, "data source not
          # found", from the day they were provisioned, so the disk-full alerts
          # had never once been able to fire. Keep this value in step with
          # `datasourceUid` in the rules and with the dashboard JSON.
          #
          # Pinning this on a Grafana that ALREADY holds a datasource of the
          # same name under a different uid does not migrate — the provisioner
          # exits with "Datasource provisioning error: data source not found"
          # and grafana.service then fails to start at all. A fresh install is
          # fine. The existing box was migrated once, by hand, on 2026-09-10:
          #   systemctl stop grafana
          #   sqlite3 /var/lib/grafana/data/grafana.db \
          #     "update data_source set uid='Prometheus' where name='Prometheus'"
          #   systemctl start grafana
          # Do the same before changing this value again, or add the datasource
          # to `deleteDatasources` for one deploy.
          uid = "Prometheus";
          type = "prometheus";
          url = "http://127.0.0.1:${toString config.services.prometheus.port}";
          isDefault = true;
        }
        {
          # The 100y air quality store. The AirGradient dashboard addresses
          # this uid on every panel; nothing else does. Keep the uid pinned for
          # the same reason as above — it is the only key the server side has.
          name = "Prometheus AirGradient";
          uid = "PrometheusAirGradient";
          type = "prometheus";
          url = "http://127.0.0.1:${toString airgradientPort}";
          isDefault = false;
        }
      ];

      # ── Dashboards ────────────────────────────────────────────────────────
      # Drop JSON files into hosts/optional/dashboards/ to provision them.
      # allowUiUpdates = false keeps Grafana from drifting from the declared state.
      dashboards.settings.providers = [
        {
          name = "default";
          options.path = "/etc/grafana/dashboards";
          allowUiUpdates = false;
          disableDeletion = true;
        }
      ];

      # ── Alerting ──────────────────────────────────────────────────────────
      # Grafana's own unified alerting, not Alertmanager — there is no
      # Alertmanager on this host and one rule does not justify adding it.
      alerting = {
        contactPoints.settings = {
          apiVersion = 1;
          contactPoints = [
            {
              orgId = 1;
              name = "home-assistant";
              receivers = [
                {
                  uid = "ha-webhook";
                  type = "webhook";
                  settings = {
                    url = "http://127.0.0.1:8123/api/webhook/${haWebhookId}";
                    httpMethod = "POST";
                  };
                }
                # The fleet agent (home/trigkey/fleet-agent.nix): a Claude
                # diagnosis of each newly firing alert, pushed to E.T. Resolved
                # messages let a later firing of the same alert run again.
                {
                  uid = "fleet-agent";
                  type = "webhook";
                  settings = {
                    url = "http://127.0.0.1:4260/grafana";
                    httpMethod = "POST";
                  };
                }
              ];
            }
          ];
        };

        policies.settings = {
          apiVersion = 1;
          policies = [
            {
              orgId = 1;
              receiver = "home-assistant";
              group_by = [
                "grafana_folder"
                "alertname"
              ];
              # Repeat a still-firing disk alert daily. Often enough not to be
              # forgotten, rare enough not to be trained out of noticing.
              group_wait = "30s";
              group_interval = "5m";
              repeat_interval = "24h";
            }
          ];
        };

        rules.settings = {
          apiVersion = 1;
          groups = [
            {
              orgId = 1;
              name = "storage";
              folder = "alerts";
              interval = "5m";
              rules = [
                (freeSpaceRule {
                  uid = "gmktec-disk-low";
                  title = "gmktec media disk below 15% free";
                  threshold = 15.0;
                  forDuration = "15m";
                  severity = "warning";
                  summary = "gmktec /data is below 15% free. Prune a series or a film in the Media Storage dashboard.";
                })
                (freeSpaceRule {
                  uid = "gmktec-disk-critical";
                  title = "gmktec media disk below 5% free";
                  threshold = 5.0;
                  forDuration = "5m";
                  severity = "critical";
                  summary = "gmktec /data is below 5% free. SABnzbd will pause itself when it runs out.";
                })
              ]
              # The other disks whose filling breaks something: trigkey / holds
              # Postgres (Immich, Pangolin), the Immich disk holds uploads, and
              # the T7 on gmktec holds the only backup repository.
              ++
                lib.concatMap
                  (d: [
                    (freeSpaceRule {
                      uid = "${d.id}-disk-low";
                      title = "${d.label} below 15% free";
                      inherit (d) instance mountpoint;
                      threshold = 15.0;
                      forDuration = "15m";
                      severity = "warning";
                      summary = "${d.label} is below 15% free. ${d.impact}";
                    })
                    (freeSpaceRule {
                      uid = "${d.id}-disk-critical";
                      title = "${d.label} below 5% free";
                      inherit (d) instance mountpoint;
                      threshold = 5.0;
                      forDuration = "5m";
                      severity = "critical";
                      summary = "${d.label} is below 5% free. ${d.impact}";
                    })
                  ])
                  [
                    {
                      id = "racknerd-pangolin-root";
                      label = "racknerd-pangolin /";
                      instance = "racknerd-pangolin";
                      mountpoint = "/";
                      impact = "Pangolin node 1 (20 GB VPS) stops, and its half of the public traffic fails.";
                    }
                    {
                      id = "racknerd-root";
                      label = "racknerd /";
                      instance = "racknerd";
                      mountpoint = "/";
                      impact = "Pangolin node 2 (20 GB VPS) stops, and its half of the public traffic fails.";
                    }
                    {
                      id = "trigkey-root";
                      label = "trigkey /";
                      instance = "trigkey";
                      mountpoint = "/";
                      impact = "Postgres (Immich, Pangolin cluster) stops when it runs out.";
                    }
                    {
                      id = "trigkey-immich";
                      label = "trigkey /mnt/immich-data";
                      instance = "trigkey";
                      mountpoint = "/mnt/immich-data";
                      impact = "Immich uploads fail when it runs out.";
                    }
                    {
                      id = "gmktec-backup";
                      label = "gmktec /mnt/backup (restic T7)";
                      instance = "gmktec";
                      mountpoint = "/mnt/backup";
                      impact = "Nightly restic backups fail when it runs out.";
                    }
                  ]
              ++ [
                # The counterpart to noDataState = "OK" above: this is what
                # tells you the disk figures have stopped arriving, instead of
                # every disk rule shouting at once.
                {
                  uid = "gmktec-exporter-down";
                  title = "gmktec is not reporting metrics";
                  condition = "C";
                  for = "10m";
                  orgId = 1;
                  folderUID = "alerts";
                  ruleGroup = "storage";
                  noDataState = "Alerting";
                  execErrState = "Error";
                  annotations = {
                    summary = "Prometheus cannot scrape node_exporter on gmktec. Disk figures on the Media Storage dashboard are stale.";
                    __dashboardUid__ = "media-storage";
                    __panelId__ = "9"; # "Metrics age"
                  };
                  labels = {
                    severity = "critical";
                    host = "gmktec";
                  };
                  data = [
                    {
                      refId = "A";
                      relativeTimeRange = {
                        from = 600;
                        to = 0;
                      };
                      datasourceUid = "Prometheus";
                      model = {
                        refId = "A";
                        expr = "up{instance=\"gmktec\",job=\"node\"}";
                        instant = true;
                      };
                    }
                    {
                      refId = "B";
                      relativeTimeRange = {
                        from = 600;
                        to = 0;
                      };
                      datasourceUid = "__expr__";
                      model = {
                        refId = "B";
                        type = "reduce";
                        reducer = "last";
                        expression = "A";
                      };
                    }
                    {
                      refId = "C";
                      relativeTimeRange = {
                        from = 600;
                        to = 0;
                      };
                      datasourceUid = "__expr__";
                      model = {
                        refId = "C";
                        type = "threshold";
                        expression = "B";
                        conditions = [
                          {
                            evaluator = {
                              type = "lt";
                              params = [ 1.0 ];
                            };
                          }
                        ];
                      };
                    }
                  ];
                }
              ];
            }
            # restic jobs in hosts/nixos/{trigkey,gmktec}/backup.nix. A failed oneshot
            # unit stays failed until its next good run, so the alert stays
            # firing until a backup succeeds.
            {
              orgId = 1;
              name = "backups";
              folder = "alerts";
              interval = "5m";
              rules = [
                (backupRule {
                  uid = "trigkey-restic-failed";
                  title = "trigkey restic backup failed";
                  expr = "node_systemd_unit_state{instance=~\"trigkey|gmktec\",name=~\"restic-(backups-.+|offsite)[.]service\",state=\"failed\"}";
                  forDuration = "0s";
                  # $$ escapes the $ from Grafana's env-var expansion of provisioning files.
                  summary = "{{ index .Labels \"name\" }} failed on {{ index .Labels \"instance\" }}. Read: journalctl -u {{ index .Labels \"name\" }}";
                })
                # A missing disk does not fail restic-backups-immich: the
                # unit requires the mount, so its start is cancelled and it
                # stays inactive. This rule catches that case. The `and up`
                # clause keeps it quiet when node_exporter itself is down.
                (backupRule {
                  uid = "trigkey-immich-disk-missing";
                  title = "Immich disk not mounted";
                  expr = "absent(node_filesystem_size_bytes{instance=\"trigkey\",mountpoint=\"/mnt/immich-data\"}) and on() (up{instance=\"trigkey\",job=\"node\"} == 1)";
                  forDuration = "10m";
                  summary = "/mnt/immich-data is not mounted on trigkey. Immich and its 02:00 backup will not start until the USB disk is back.";
                })
                # Catches what never fails a unit: a removed timer, a start
                # cancelled by a dependency. Each job writes its success time
                # in an ExecStartPost (trigkey/backup.nix). The textfile
                # metric's own `job` label becomes `exported_job` on scrape.
                (backupRule {
                  uid = "trigkey-restic-stale";
                  title = "trigkey restic backup is stale";
                  expr = "time() - restic_last_success_timestamp_seconds{instance=~\"trigkey|gmktec\"} > 36 * 3600";
                  forDuration = "30m";
                  summary = "restic job {{ index .Labels \"exported_job\" }} has not succeeded on {{ index .Labels \"instance\" }} for over 36 h.";
                })
                # The monthly restore drill (trigkey/restore-drill.nix). A failed drill
                # also fails its unit (unit-failed alert); this catches a drill that stopped
                # running, or one whose last run failed.
                (backupRule {
                  uid = "restore-drill-stale";
                  title = "Restore drill failing or not run";
                  expr = "(time() - restore_drill_last_success_timestamp_seconds > 35 * 86400) or (restore_drill_success == 0)";
                  forDuration = "1h";
                  summary = "The {{ index .Labels \"repo\" }} restore drill has not passed in 35 days, or its last run failed. Read: journalctl -u restore-drill";
                })
              ];
            }
            # Any failed unit on any host. 15m lets Restart= loops settle.
            # No series means no failed units, so noDataState is OK.
            {
              orgId = 1;
              name = "units";
              folder = "alerts";
              interval = "5m";
              rules = [
                (
                  (backupRule {
                    uid = "unit-failed";
                    title = "systemd unit failed";
                    expr = "node_systemd_unit_state{state=\"failed\",name!~\"restic-(backups-.+|offsite)[.]service\"} == 1"; # restic has its own critical rule
                    forDuration = "15m";
                    summary = "{{ index .Labels \"name\" }} is failed on {{ index .Labels \"instance\" }}. Read: journalctl -u {{ index .Labels \"name\" }}";
                  })
                  // {
                    ruleGroup = "units";
                    labels.severity = "warning";
                  }
                )
              ];
            }
            # optional/dreeve.nix writes the metric from the newest Endurain
            # .fit file. A lost Garmin link fails nothing — Endurain logs "not
            # linked" and skips — so freshness is the only signal. 48 h allows
            # one rest day.
            {
              orgId = 1;
              name = "fitness";
              folder = "alerts";
              interval = "15m";
              rules = [
                (
                  (backupRule {
                    uid = "endurain-garmin-stale";
                    title = "Garmin sync is stale";
                    expr = "time() - endurain_newest_activity_file_timestamp_seconds{instance=\"trigkey\"} > 48 * 3600";
                    forDuration = "1h";
                    summary = "Endurain has pulled no Garmin activity for over 48 h. Check Settings → Integrations → Garmin Connect; re-link if it says not linked.";
                  })
                  // {
                    ruleGroup = "fitness";
                    labels.severity = "warning";
                  }
                )
              ];
            }
            # optional/daybook.nix writes one series per source after every
            # import that source finished without error. 6 h = six hourly
            # runs in a row failed. It does not fire for a source whose data
            # simply stopped (that is not an import failure).
            {
              orgId = 1;
              name = "daybook";
              folder = "alerts";
              interval = "15m";
              rules = [
                (
                  (backupRule {
                    uid = "daybook-ingest-failing";
                    title = "Daybook import failing";
                    expr = "time() - daybook_last_ingest_success_timestamp_seconds{instance=\"trigkey\"} > 6 * 3600";
                    forDuration = "30m";
                    summary = "Daybook has not imported {{ index .Labels \"source\" }} for over 6 h. journalctl -u daybook-ingest.";
                  })
                  // {
                    ruleGroup = "daybook";
                    labels.severity = "warning";
                  }
                )
              ];
            }
            # The public edge: both Pangolin nodes (pangolin-node/default.nix)
            # and the daily route check (trigkey/pangolin-routes.nix). Their
            # failed units are covered by the "units" group above.
            {
              orgId = 1;
              name = "pangolin";
              folder = "alerts";
              interval = "5m";
              rules = [
                (
                  (backupRule {
                    uid = "pangolin-node-down";
                    title = "Pangolin node not reporting";
                    # 1 while the scrape fails, 0 while it works.
                    expr = "1 - up{job=\"node\",instance=~\"racknerd|racknerd-pangolin\"}";
                    forDuration = "10m";
                    summary = "Prometheus cannot reach {{ index .Labels \"instance\" }} over wg-pangolin. Either the node is down (its half of the public traffic fails) or the WireGuard link is. On that node: systemctl status wireguard-wg-pangolin podman-pangolin";
                  })
                  // {
                    ruleGroup = "pangolin";
                    labels.severity = "critical";
                  }
                )
                (
                  (backupRule {
                    uid = "pangolin-route-problem";
                    title = "Pangolin route problem";
                    expr = "pangolin_route_problem == 1";
                    forDuration = "0s";
                    summary = "{{ index .Labels \"host\" }}: {{ index .Labels \"kind\" }}. Run pangolin/check.sh on trigkey, then fix the route or its file with /pangolin-expose.";
                  })
                  // {
                    ruleGroup = "pangolin";
                    labels.severity = "warning";
                  }
                )
                (
                  (backupRule {
                    uid = "pangolin-route-check-stale";
                    title = "Pangolin route check not running";
                    expr = "time() - pangolin_route_check_last_run_seconds > 2 * 86400";
                    forDuration = "30m";
                    summary = "The daily Pangolin route check on trigkey has stopped running. systemctl list-timers pangolin-routes-check";
                  })
                  // {
                    ruleGroup = "pangolin";
                    labels.severity = "warning";
                  }
                )
              ];
            }
            # trigkey/nuclei.nix. SSO is critical: it caught nothing for six
            # days in 2026-11 because nothing checked it.
            {
              orgId = 1;
              name = "security";
              folder = "alerts";
              interval = "5m";
              rules = [
                (
                  (backupRule {
                    uid = "pangolin-sso-unenforced";
                    title = "Pangolin SSO not enforced";
                    expr = "pangolin_sso_enforced == 0";
                    forDuration = "10m";
                    summary = "{{ index .Labels \"host\" }} answers anonymous requests (HTTP {{ index .Labels \"code\" }}) although its Pangolin policy has SSO on. Check the badger middleware on both nodes.";
                  })
                  // {
                    ruleGroup = "security";
                  }
                )
                (
                  (backupRule {
                    uid = "nuclei-finding";
                    title = "Nuclei finding";
                    expr = "nuclei_finding{severity=~\"medium|high|critical\"} == 1";
                    forDuration = "0s";
                    summary = "{{ index .Labels \"template\" }} ({{ index .Labels \"severity\" }}) on {{ index .Labels \"host\" }}. Triage: docs/services/nuclei.md";
                  })
                  // {
                    ruleGroup = "security";
                    labels.severity = "warning";
                  }
                )
                (
                  (backupRule {
                    uid = "security-checks-stale";
                    title = "Security checks not running";
                    expr = "(time() - nuclei_last_run_timestamp_seconds > 8 * 86400) or (time() - pangolin_sso_check_last_run_seconds > 3 * 3600)";
                    forDuration = "30m";
                    summary = "The Nuclei scan (weekly) or the Pangolin SSO check (hourly) on trigkey has stopped running. systemctl list-timers nuclei-scan pangolin-sso-check";
                  })
                  // {
                    ruleGroup = "security";
                    labels.severity = "warning";
                  }
                )
              ];
            }
          ];
        };
      };
    };
  };

  environment.etc = lib.mapAttrs' (
    name: src: lib.nameValuePair "grafana/dashboards/${name}.json" { source = src; }
  ) dashboards;

  # ── The 100y AirGradient TSDB ─────────────────────────────────────────────
  # See the comment on airgradientPort above for why this is a second instance
  # and not a retention setting. Data lives in
  # /var/lib/prometheus-airgradient/data and is never pruned by time.
  systemd.services.prometheus-airgradient = {
    description = "Prometheus (AirGradient long-term store)";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "prometheus-json-exporter.service"
    ];
    wants = [
      "network-online.target"
      "prometheus-json-exporter.service"
    ];
    serviceConfig = {
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.prometheus}/bin/prometheus"
        "--config.file=${airgradientPrometheusConfig}"
        "--storage.tsdb.path=/var/lib/${airgradientStateDir}/data"
        # A century, expressed the same way as the old main instance did it:
        # Prometheus reads "0" as "unset" and silently falls back to 15d.
        "--storage.tsdb.retention.time=100y"
        "--web.listen-address=127.0.0.1:${toString airgradientPort}"
        # Grafana talks to it directly on the loopback address, so there is no
        # proxy prefix to declare.
        "--web.external-url=http://127.0.0.1:${toString airgradientPort}/"
        # Nothing writes to this TSDB except the scrape loop, and neither the
        # admin API nor the lifecycle API is enabled — both are off by default,
        # and naming them here is not possible: these are kingpin boolean flags,
        # which reject `=false` and take `--no-<name>` instead. Do not add
        # `--web.enable-admin-api` or `--web.enable-lifecycle`: with the admin
        # API on, one HTTP request can delete a decade of readings.
      ];
      ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
      User = "prometheus";
      Group = "prometheus";
      StateDirectory = airgradientStateDir;
      StateDirectoryMode = "0700";
      Restart = "always";
      TimeoutStopSec = "10m";

      # Hardening, matching the upstream NixOS prometheus unit.
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
    };
  };

  # Grafana must start after sops has decrypted the admin password
  sops.secrets."grafana/env" = {
    owner = "grafana";
    group = "grafana";
  };

  systemd.services.grafana = {
    serviceConfig.EnvironmentFile = config.sops.secrets."grafana/env".path;
  };
}
