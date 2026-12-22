{ ... }:

# Pangolin node 2 (198.46.199.125). A cluster node, like node 1
# (docs/plans/pangolin-cluster.md); the cluster uses /var/lib/pangolin-cluster.
{
  imports = [
    ./hardware-configuration.nix
    ../pangolin-node
    ../optional/podman.nix # oci-containers backend
    ../pangolin-node/cluster.nix # Pangolin EE + Gerbil + Traefik, state on trigkey
    ./rustdesk.nix # RustDesk signal + relay for remote help, TCP :21115-21117, UDP :21116
  ];

  networking.hostName = "racknerd";
}
