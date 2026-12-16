{ ... }:

{
  # ── Podman container runtime ─────────────────────────────────────────────────
  virtualisation.podman = {
    enable = true;
    dockerCompat = true; # provides `docker` CLI alias
    defaultNetwork.settings.dns_enabled = true; # container DNS resolution
    autoPrune.enable = true;
    # Weekly. --all also drops tagged images no container uses (left behind by
    # removed services and image bumps); the default only drops untagged ones.
    # A needed image is pulled again when its container starts.
    autoPrune.flags = [ "--all" ];
  };

  # Use Podman as the OCI backend for virtualisation.oci-containers
  virtualisation.oci-containers.backend = "podman";

}
