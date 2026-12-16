{ ... }:

{
  virtualisation.oci-containers.containers.cadvisor = {
    # v0.55.1, pinned by digest.
    image = "gcr.io/cadvisor/cadvisor@sha256:3de2bd5203120b866d74a9b283b2ffb8ec382fbf9dc321814700c6ea6f44ec57";
    ports = [ "9101:8080" ];
    volumes = [
      "/:/rootfs:ro"
      "/run/docker.sock:/var/run/docker.sock:ro"
      "/run/docker/containerd/containerd.sock:/run/containerd/containerd.sock:ro"
      "/sys:/sys:ro"
      "/var/lib/docker:/var/lib/docker:ro"
      "/dev/disk:/dev/disk:ro"
    ];
    extraOptions = [
      "--privileged"
      "--device=/dev/kmsg"
    ];
  };
}
