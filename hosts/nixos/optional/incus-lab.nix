{ config, pkgs, ... }:

# The test lab for etd and E.T.: throwaway machines in their own Incus project
# (plans/016-etd-test-lab.md). Needs incus.nix.
#
#   lab up, lab check, lab sh a1, lab down                   three machines with etd
#   incus launch images:ubuntu/26.04 a1 --project lab        a container
#   incus launch images:ubuntu/26.04 v1 --project lab --vm   a VM
#   incus delete -f a1 --project lab
#
# A lab machine must never join the owner's etd network: a member can do
# everything on every machine.
let
  bridge = "labbr0";
  gateway = "10.0.101.1";
in
{
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "lab";
      runtimeInputs = [
        config.virtualisation.incus.clientPackage
        pkgs.jq
      ];
      text = builtins.readFile ./incus-lab.sh;
    })
  ];

  virtualisation.incus.preseed = {
    networks = [
      {
        name = bridge;
        type = "bridge";
        config = {
          "ipv4.address" = "${gateway}/24";
          "ipv4.nat" = "true";
          "ipv6.address" = "none";
        };
      }
    ];

    # Its own pool: btrfs, so copies and snapshots are instant, and a full lab
    # cannot fill trigkey's disk. A sparse file in /var/lib/incus/disks.
    storage_pools = [
      {
        name = "lab";
        driver = "btrfs";
        config.size = "60GiB";
      }
    ];

    # trigkey also runs the real services, so the whole lab has a ceiling.
    # With a project limit, every machine must set its own (the profile does).
    projects = [
      {
        name = "lab";
        description = "Throwaway machines for etd and E.T. tests";
        config = {
          "features.images" = "true";
          "features.profiles" = "true";
          "features.storage.volumes" = "true";
          "limits.cpu" = "8";
          "limits.memory" = "8GiB";
          "limits.disk" = "60GiB";
          # No privileged machines, no host folders or devices, and no other
          # bridge than the lab's: the firewall below matches on its name.
          restricted = "true";
          "restricted.networks.access" = bridge;
          # systemd in a current distribution's container needs nesting.
          "restricted.containers.nesting" = "allow";
        };
      }
    ];

    profiles = [
      {
        name = "default";
        project = "lab";
        description = "Lab machine: 1 CPU, 1 GiB, 6 GiB disk";
        config = {
          "limits.cpu" = "1";
          "limits.memory" = "1GiB";
          "security.nesting" = "true";
        };
        devices = {
          root = {
            type = "disk";
            path = "/";
            pool = "lab";
            size = "6GiB";
          };
          eth0 = {
            type = "nic";
            name = "eth0";
            network = bridge;
          };
        };
      }
    ];
  };

  # DHCP and DNS from Incus's dnsmasq on the bridge.
  networking.firewall.interfaces.${bridge} = {
    allowedUDPPorts = [
      53
      67
    ];
    allowedTCPPorts = [ 53 ];
  };

  # Lab machines reach each other and the internet, nothing else. Own table,
  # for the reasons in incus.nix (a drop here is final).
  networking.nftables.tables.incus-lab = {
    family = "inet";
    content = ''
      chain input {
        type filter hook input priority filter; policy accept;
        iifname "${bridge}" ct state established,related accept
        # Only the lab's own dnsmasq: Podman's DNS and AdGuard listen on 53 too.
        iifname "${bridge}" ip daddr ${gateway} meta l4proto { tcp, udp } th dport 53 accept
        iifname "${bridge}" udp dport 67 accept
        iifname "${bridge}" ip protocol icmp accept
        iifname "${bridge}" drop comment "lab must not reach trigkey's ports"
      }
      chain forward {
        type filter hook forward priority filter; policy accept;
        iifname "${bridge}" ct state established,related accept
        # Podman loads br_netfilter, so machine to machine on the bridge comes
        # through here too.
        iifname "${bridge}" oifname "${bridge}" accept
        iifname "${bridge}" ip daddr { 192.168.0.0/16, 172.16.0.0/12, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16 } drop comment "lab must not reach private nets"
        iifname "${bridge}" meta nfproto ipv6 drop
      }
    '';
  };
}
