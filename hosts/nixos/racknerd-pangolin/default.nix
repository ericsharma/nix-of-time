{ ... }:

# Pangolin node 1 (172.245.86.223): every public DNS record points here.
# A cluster node since 2026-10-27. The CE data from before is still in
# /var/lib/pangolin; the CE module is in git history (before plan 010).
{
  imports = [
    ./hardware-configuration.nix
    ../pangolin-node
    ../optional/podman.nix # oci-containers backend
    ../pangolin-node/cluster.nix # Pangolin EE + Gerbil + Traefik, state on trigkey
  ];

  networking.hostName = "racknerd-pangolin";
}
