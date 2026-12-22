{ config, pkgs, ... }:

# RustDesk's own server, for remote help on family machines: `hbbs` (signal,
# ID lookup) and `hbbr` (relay, when a direct connection fails). A client needs
# the address relay2.ericsharma.xyz (this node's own A record, see
# ../pangolin-node/iroh-relay.nix) and the public key.
#
# This repository is public, and whoever has the key can use the relay. So the
# key is not in the docs: `sops -d --extract '["rustdesk"]["id_ed25519_pub"]'
# secrets/pangolin.yaml`. The sessions are end-to-end encrypted.
#
# Ports: TCP 21115 (NAT test), 21116 (signal), 21117 (relay), UDP 21116 (ID
#        registration). Not open: 21118 and 21119, for the web client only.
# Data:  /var/lib/rustdesk. NOT backed up — the key is in sops, and clients
#        register again by themselves.
let
  # `-k _`: refuse a client that does not have our key.
  keyArgs = [
    "-k"
    "_"
  ];
  service = {
    serviceConfig = {
      LoadCredential = [
        "id_ed25519:${config.sops.secrets."rustdesk/id_ed25519".path}"
        "id_ed25519.pub:${config.sops.secrets."rustdesk/id_ed25519_pub".path}"
      ];
      # Both servers read the key pair from their working directory, and make a
      # new one if it is missing.
      ExecStartPre = pkgs.writeShellScript "rustdesk-key" ''
        for f in id_ed25519 id_ed25519.pub; do
          ${pkgs.coreutils}/bin/install -m 600 "$CREDENTIALS_DIRECTORY/$f" "$f.$$"
          ${pkgs.coreutils}/bin/mv "$f.$$" "$f"
        done
      '';
      Restart = "on-failure";
      RestartSec = "5s";
      # A 1 GB VPS that also runs Pangolin: this gets killed, not Pangolin.
      MemoryMax = "100M";
      NoNewPrivileges = true;
    };
  };
in
{
  sops.secrets."rustdesk/id_ed25519".restartUnits = [
    "rustdesk-signal.service"
    "rustdesk-relay.service"
  ];
  sops.secrets."rustdesk/id_ed25519_pub" = { };

  services.rustdesk-server = {
    enable = true;
    signal.relayHosts = [ "relay2.ericsharma.xyz" ];
    signal.extraArgs = keyArgs;
    relay.extraArgs = keyArgs;
  };
  systemd.services.rustdesk-signal = service;
  systemd.services.rustdesk-relay = service;

  # Not `openFirewall`: that also opens the two web client ports.
  networking.firewall.allowedTCPPorts = [
    21115
    21116
    21117
  ];
  networking.firewall.allowedUDPPorts = [ 21116 ];
}
