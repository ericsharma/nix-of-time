# Grafana alerting: the contact points (Home Assistant webhook, fleet agent),
# the routing policy and every alert rule. The Prometheus datasource the rules
# query is in grafana.nix; its uid "Prometheus" is the only key they use.
{ lib, ... }:

let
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
in
{
  # Grafana's own unified alerting, not Alertmanager — there is no
  # Alertmanager on this host and one rule does not justify adding it.
  services.grafana.provision.alerting = {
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
                uid = "portless-cert-expiry";
                title = "Portless certificate expires within 30 days";
                # One certificate per host, shared by all of its aliases.
                expr = "time() + 30 * 86400 - min by (instance) (probe_ssl_earliest_cert_expiry{job=\"portless\"})";
                forDuration = "10m";
                summary = "Renew the Portless certificate on {{ index .Labels \"instance\" }} with scripts/portless-cert.sh and deploy that host.";
              })
              // {
                ruleGroup = "security";
                labels.severity = "warning";
              }
            )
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
}
