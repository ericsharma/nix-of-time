{ pkgs, ... }:

let
  yaml = pkgs.formats.yaml { };

  # ── Helpers ───────────────────────────────────────────────────────────────
  # Every "light" in this house is a smart plug, so the entities live in the
  # switch domain, not the light domain. tapping the card body toggles it.
  lightTile = entity: name: {
    type = "tile";
    inherit entity name;
    icon = "mdi:lightbulb";
    tap_action.action = "toggle";
  };

  tile = entity: name: icon: {
    type = "tile";
    inherit entity name icon;
  };

  section = heading: icon: cards: {
    type = "grid";
    cards = [
      {
        type = "heading";
        inherit heading;
        heading_style = "title";
        icon = icon;
      }
    ]
    ++ cards;
  };

  # The three ceiling fixtures (Tuya AC sockets), driven as one group.
  overheadSwitches = [
    "switch.a_c_socket_1"
    "switch.a_c_socket_2"
    "switch.a_c_socket_3"
  ];

  # Every switch that drives a light. Used by the "all off" button.
  allLightSwitches = overheadSwitches ++ [
    "switch.fireplace_light"
    "switch.dresser_light"
    "switch.tp_link_power_strip_c7b1_plug_5"
    "switch.work_power_strip_kasa_smart_plug_d375_3"
    "switch.work_power_strip_corner_lamp_light"
  ];

  lovelaceConfig = {
    title = "Home";
    views = [

      # ── 1. Lights — the main screen ─────────────────────────────────────
      {
        title = "Lights";
        path = "lights";
        icon = "mdi:lightbulb-group";
        type = "sections";
        max_columns = 3;

        badges = [
          {
            type = "entity";
            entity = "person.eric";
            name = "Eric";
          }
          {
            type = "entity";
            entity = "person.belle";
            name = "Belle";
          }
          {
            type = "entity";
            entity = "sensor.sun_next_setting";
            name = "Sunset";
          }
        ];

        sections = [
          # The three ceiling fixtures, grouped so they can be found and
          # driven as one set. The lamps stay under their rooms below.
          (section "Overhead" "mdi:ceiling-light" (
            [
              (lightTile "switch.a_c_socket_1" "Eric Overhead")
              (lightTile "switch.a_c_socket_2" "Couch Overhead")
              (lightTile "switch.a_c_socket_3" "Kitchen Overhead")
            ]
            ++ [
              {
                type = "button";
                name = "All Overhead Off";
                icon = "mdi:ceiling-light-outline";
                show_state = false;
                tap_action = {
                  action = "perform-action";
                  perform_action = "switch.turn_off";
                  target.entity_id = overheadSwitches;
                };
              }
            ]
          ))

          (section "Living Room" "mdi:sofa" [
            (lightTile "switch.fireplace_light" "Fireplace Light")
          ])

          (section "Kitchen & Dining" "mdi:silverware-fork-knife" [
            (lightTile "switch.tp_link_power_strip_c7b1_plug_5" "Dining Table Lamp")
          ])

          (section "Bedroom" "mdi:bed" [
            (lightTile "switch.dresser_light" "Dresser Light")
          ])

          (section "Workspace" "mdi:desk" [
            (lightTile "switch.work_power_strip_kasa_smart_plug_d375_3" "Corner Lamp")
            (lightTile "switch.work_power_strip_corner_lamp_light" "Desk Lamp")
          ])

          (section "Everything" "mdi:power" [
            {
              type = "button";
              name = "All Lights Off";
              icon = "mdi:lightbulb-off-outline";
              show_state = false;
              tap_action = {
                action = "perform-action";
                perform_action = "switch.turn_off";
                target.entity_id = allLightSwitches;
              };
            }
          ])
        ];
      }

      # ── 2. Media ─────────────────────────────────────────────────────────
      {
        title = "Media";
        path = "media";
        icon = "mdi:television";
        type = "sections";
        max_columns = 2;

        sections = [
          (section "Living Room" "mdi:television" [
            {
              type = "media-control";
              entity = "media_player.apple_tv";
            }
            (tile "remote.apple_tv" "Apple TV Remote" "mdi:remote-tv")
            (tile "media_player.43s450g" "TV" "mdi:television")
          ])
        ];
      }

      # ── 3. Air Quality — AirGradient ─────────────────────────────────────
      {
        title = "Air Quality";
        path = "air-quality";
        icon = "mdi:air-filter";
        type = "sections";
        max_columns = 2;

        badges = [
          {
            type = "entity";
            entity = "sensor.air_quality_pm2_5";
            name = "PM2.5";
          }
          {
            type = "entity";
            entity = "sensor.air_quality_carbon_dioxide";
            name = "CO₂";
          }
          {
            type = "entity";
            entity = "sensor.air_quality_temperature";
            name = "Temp";
          }
        ];

        sections = [
          (section "Particulates" "mdi:blur" [
            (tile "sensor.air_quality_pm2_5" "PM2.5" "mdi:blur")
            (tile "sensor.air_quality_pm1" "PM1" "mdi:blur")
            (tile "sensor.air_quality_pm10" "PM10" "mdi:blur")
            (tile "sensor.air_quality_pm0_3" "PM0.3 Count" "mdi:grain")
          ])

          (section "Gases & Climate" "mdi:molecule-co2" [
            (tile "sensor.air_quality_carbon_dioxide" "CO₂" "mdi:molecule-co2")
            (tile "sensor.air_quality_voc_index" "VOC Index" "mdi:chemical-weapon")
            (tile "sensor.air_quality_nox_index" "NOx Index" "mdi:smog")
            (tile "sensor.air_quality_temperature" "Temperature" "mdi:thermometer")
            (tile "sensor.air_quality_humidity" "Humidity" "mdi:water-percent")
          ])

          (section "Trend" "mdi:chart-line" [
            {
              type = "history-graph";
              hours_to_show = 24;
              title = "24 h Air Quality";
              entities = [
                "sensor.air_quality_pm2_5"
                "sensor.air_quality_carbon_dioxide"
                "sensor.air_quality_voc_index"
              ];
            }
          ])

          (section "Device" "mdi:cog" [
            (tile "number.air_quality_display_brightness" "Display Brightness" "mdi:brightness-6")
            (tile "number.air_quality_led_bar_brightness" "LED Bar Brightness" "mdi:led-strip-variant")
            (tile "select.air_quality_led_bar_mode" "LED Bar Mode" "mdi:led-strip")
            (tile "update.air_quality_firmware" "Firmware" "mdi:chip")
          ])
        ];
      }

      # ── 4. Power — strips, lab machines, live draw ───────────────────────
      {
        title = "Power";
        path = "power";
        icon = "mdi:flash";
        type = "sections";
        max_columns = 3;

        badges = [
          {
            type = "entity";
            entity = "sensor.tp_link_power_strip_c7b1_current_consumption";
            name = "Server Strip";
          }
          {
            type = "entity";
            entity = "sensor.work_power_strip_current_consumption";
            name = "Work Strip";
          }
          {
            type = "entity";
            entity = "sensor.linux_box_current_consumption";
            name = "trigkey";
          }
        ];

        sections = [
          (section "Home Lab" "mdi:server" [
            (tile "switch.linux_box" "trigkey (KP125M)" "mdi:server")
            (tile "switch.tp_link_power_strip_c7b1_plug_6" "trigkey-pve" "mdi:server")
            (tile "switch.tp_link_power_strip_c7b1_plug_4" "gmktec-pve" "mdi:server")
            (tile "switch.tp_link_power_strip_c7b1_plug_2" "Router" "mdi:router-network")
            (tile "switch.tp_link_power_strip_c7b1_modem" "Modem" "mdi:router-wireless")
            (tile "switch.tp_link_power_strip_c7b1_plug_3" "Server Strip Plug 3 (free)" "mdi:power-socket-us")
          ])

          (section "Workspace" "mdi:desktop-classic" [
            (tile "switch.work_power_strip_mac_mini" "Mac Mini" "mdi:apple")
            (tile "switch.work_power_strip_imac" "iMac" "mdi:desktop-mac")
            (tile "switch.work_power_strip_kasa_smart_plug_d375_4" "Work Strip Plug 5 (free)"
              "mdi:power-socket-us"
            )
            (tile "switch.work_power_strip_kasa_smart_plug_d375_5" "Work Strip Plug 6" "mdi:power-socket-us")
          ])

          (section "Strip Masters" "mdi:power-plug" [
            (tile "switch.tp_link_power_strip_c7b1" "Server Power Strip" "mdi:power-plug")
            (tile "switch.work_power_strip" "Work Power Strip" "mdi:power-plug")
          ])

          (section "Live Draw" "mdi:speedometer" [
            {
              type = "entities";
              entities = [
                {
                  entity = "sensor.linux_box_current_consumption";
                  name = "trigkey";
                }
                {
                  entity = "sensor.tp_link_power_strip_c7b1_plug_4_current_consumption";
                  name = "gmktec-pve";
                }
                {
                  entity = "sensor.tp_link_power_strip_c7b1_plug_6_current_consumption";
                  name = "trigkey-pve";
                }
                {
                  entity = "sensor.tp_link_power_strip_c7b1_plug_2_current_consumption";
                  name = "Router";
                }
                {
                  entity = "sensor.tp_link_power_strip_c7b1_modem_current_consumption";
                  name = "Modem";
                }
                {
                  entity = "sensor.mac_mini_current_consumption";
                  name = "Mac Mini";
                }
                {
                  entity = "sensor.imac_current_consumption";
                  name = "iMac";
                }
              ];
            }
            {
              type = "history-graph";
              hours_to_show = 24;
              title = "24 h Power Draw";
              entities = [
                "sensor.linux_box_current_consumption"
                "sensor.tp_link_power_strip_c7b1_current_consumption"
                "sensor.work_power_strip_current_consumption"
              ];
            }
          ])

          (section "This Month" "mdi:calendar-month" [
            {
              type = "entities";
              entities = [
                {
                  entity = "sensor.linux_box_this_month_s_consumption";
                  name = "trigkey";
                }
                {
                  entity = "sensor.tp_link_power_strip_c7b1_this_month_s_consumption";
                  name = "Server Strip";
                }
                {
                  entity = "sensor.work_power_strip_this_month_s_consumption";
                  name = "Work Strip";
                }
                {
                  entity = "sensor.linux_box_this_month_s_consumption_cost";
                  name = "trigkey Cost";
                }
              ];
            }
          ])
        ];
      }

      # ── 5. System — network, phones, device health ───────────────────────
      {
        title = "System";
        path = "system";
        icon = "mdi:heart-pulse";
        type = "sections";
        max_columns = 3;

        sections = [
          (section "Network" "mdi:wan" [
            (tile "binary_sensor.archer_ax21_wan_status" "WAN" "mdi:wan")
            (tile "sensor.archer_ax21_download_speed" "Download" "mdi:download")
            (tile "sensor.archer_ax21_upload_speed" "Upload" "mdi:upload")
            (tile "sensor.archer_ax21_external_ip" "External IP" "mdi:ip-network")
          ])

          (section "People & Phones" "mdi:account-group" [
            (tile "device_tracker.erics_iphone" "Eric's iPhone" "mdi:cellphone")
            (tile "sensor.erics_iphone_battery_level" "Eric Battery" "mdi:battery")
            (tile "device_tracker.iphone_22" "Belle's iPhone" "mdi:cellphone")
            (tile "sensor.iphone_22_battery_level" "Belle Battery" "mdi:battery")
          ])

          # Reachability of every Kasa plug. When a plug is unavailable, its
          # signal level and cloud-connection rows here say why: dead entities
          # mean the plug is off the network, "unavailable" with the plug on
          # the LAN means the KLAP login failed.
          (section "Plug Health" "mdi:access-point-network" [
            {
              type = "entities";
              title = "Signal";
              entities = [
                {
                  entity = "sensor.linux_box_signal_level";
                  name = "trigkey plug";
                }
                {
                  entity = "sensor.fireplace_light_signal_level";
                  name = "Fireplace Light";
                }
                {
                  entity = "sensor.dresser_light_signal_level";
                  name = "Dresser Light";
                }
              ];
            }
            {
              type = "entities";
              title = "Cloud Connection";
              entities = [
                "binary_sensor.tp_link_power_strip_c7b1_cloud_connection"
                "binary_sensor.work_power_strip_cloud_connection"
                "binary_sensor.linux_box_cloud_connection"
                "binary_sensor.fireplace_light_cloud_connection"
                "binary_sensor.dresser_light_cloud_connection"
              ];
            }
          ])

          (section "Home Assistant" "mdi:home-assistant" [
            (tile "sensor.backup_backup_manager_state" "Backup State" "mdi:backup-restore")
            (tile "sensor.backup_last_successful_automatic_backup" "Last Backup" "mdi:clock-check-outline")
            (tile "todo.shopping_list" "Shopping List" "mdi:cart")
          ])
        ];
      }

    ]; # views
  }; # lovelaceConfig

  # Home Assistant 2026.5 changed the frontend fallback default_panel from
  # "lovelace" to the auto-generated "home" panel, and its storage migration
  # only writes default_panel = "lovelace" for storage-mode installs. Seed
  # frontend.system_data so `/` opens our YAML dashboard instead of `/home`.
  frontendSystemData = pkgs.writeText "frontend.system_data" (
    builtins.toJSON {
      version = 1;
      minor_version = 1;
      key = "frontend.system_data";
      data.core.default_panel = "lovelace";
    }
  );
in
{
  services.home-assistant = {
    enable = true;
    # 8123 is opened from the LAN only, below. NixOS 26.11 removed
    # openFirewall: HA 2026.8 sets the port in the UI, not in YAML.

    extraComponents = [
      "tplink"
      "tuya"
      "apple_tv"
      "androidtv_remote"
      "upnp"
      "airgradient"
    ];

    config = {
      default_config = { };

      # HA 2026.5 deprecated `lovelace.mode = "yaml"` (removed in 2026.8) in
      # favor of an explicit `dashboards.lovelace` entry.
      lovelace = {
        resource_mode = "yaml";
        dashboards.lovelace = {
          mode = "yaml";
          filename = "ui-lovelace.yaml";
          title = "Overview";
          icon = "mdi:view-dashboard";
          show_in_sidebar = true;
        };
      };

      # No `http` block: HA 2026.8 reads HTTP settings from the UI
      # (Settings → System → Network), stored in /var/lib/hass/.storage/http.
      # That file already trusts 127.0.0.1 and ::1 as proxies with
      # use_x_forwarded_for, so Pangolin requests through the local newt
      # tunnel do not get 400 Bad Request.

      # The kasa library logs one ERROR line per module per poll for a plug it
      # cannot authenticate against. That filled home-assistant.log with 1.3 GB
      # of noise. Keep the first failure visible, drop the repeats.
      logger = {
        default = "info";
        logs."kasa.smart.smartdevice" = "critical";
      };

      # ── Declarative automations ─────────────────────────────────────────
      # Kept separate from "automation ui" below, which is the UI editor's own
      # file. HA merges the two lists.
      #
      # Grafana posts every firing and resolved alert here. The webhook id is
      # shared with hosts/nixos/optional/monitoring/alerts.nix — change one
      # and you must change the other. local_only keeps it off the Pangolin path, so
      # only the LAN can reach it.
      automation = [
        {
          id = "grafana-alert-notification";
          alias = "Grafana alert → notification";
          mode = "queued";
          trigger = [
            {
              platform = "webhook";
              webhook_id = "grafana-alerts-3f9c1a7e5b";
              allowed_methods = [ "POST" ];
              local_only = true;
            }
          ];
          action = [
            {
              service = "persistent_notification.create";
              data = {
                title = "{{ trigger.json.title | default('Grafana alert', true) }}";
                message = "{{ trigger.json.message | default('No detail supplied.', true) }}";
                # A stable id per alert name, so a repeat replaces the old
                # notification instead of stacking a new one every day.
                notification_id = "grafana-{{ trigger.json.groupKey | default('alert', true) | replace(' ', '-') }}";
              };
            }
          ];
        }
      ];

      "automation ui" = "!include automations.yaml";
      "scene ui" = "!include scenes.yaml";
      "script ui" = "!include scripts.yaml";
    };
  };

  # Web UI from the LAN. TP-Link discovery uses UDP broadcasts, so inbound
  # ports stay open for the device replies (nftables, which Incus requires,
  # drops them otherwise). The devices are on the LAN, so LAN-only is enough.
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.0.0/24 tcp dport 8123 accept comment "home assistant from LAN"
    ip saddr 192.168.0.0/24 udp dport { 1900, 5353, 9999, 20002 } accept comment "home assistant device discovery from LAN"
  '';

  # Lovelace dashboard YAML + empty include files for automations/scenes/scripts
  systemd.tmpfiles.rules = [
    "L+ /var/lib/hass/ui-lovelace.yaml - - - - ${yaml.generate "ui-lovelace.yaml" lovelaceConfig}"
    "f  /var/lib/hass/automations.yaml 0644 hass hass - -"
    "f  /var/lib/hass/scenes.yaml      0644 hass hass - -"
    "f  /var/lib/hass/scripts.yaml     0644 hass hass - -"
  ];

  # Keep `lovelace` as the default frontend panel (in both system_data and any
  # per-user frontend profile) and remove the stale pre-YAML `.storage/lovelace`
  # file so HA 2026.5's storage migration does not try to register a duplicate
  # `lovelace` dashboard over our YAML one.
  systemd.services.home-assistant.preStart = ''
    mkdir -p /var/lib/hass/.storage
    if [ -s /var/lib/hass/.storage/frontend.system_data ]; then
      ${pkgs.jq}/bin/jq '.data.core.default_panel = "lovelace"' \
        /var/lib/hass/.storage/frontend.system_data > /var/lib/hass/.storage/frontend.system_data.tmp
      mv /var/lib/hass/.storage/frontend.system_data.tmp /var/lib/hass/.storage/frontend.system_data
      chmod 0600 /var/lib/hass/.storage/frontend.system_data
    else
      install -m 0600 ${frontendSystemData} /var/lib/hass/.storage/frontend.system_data
    fi
    for f in /var/lib/hass/.storage/frontend.user_data_*; do
      [ -s "$f" ] || continue
      ${pkgs.jq}/bin/jq 'del(.data.default_panel)' "$f" > "$f.tmp"
      mv "$f.tmp" "$f"
      chmod 0600 "$f"
    done
    rm -f /var/lib/hass/.storage/lovelace
  '';
}
