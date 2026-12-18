{ ... }:

{
  # ── City-Gifs (timelapse GIF gallery) ──────────────────────────────────────
  # Port: 127.0.0.1:3070 (Podman). Public: libertygifs.xyz through Pangolin
  # (pangolin/blueprints/libertygifs.yaml).
  # No persistent data — static nginx site

  virtualisation.oci-containers.containers.city-gifs = {
    image = "docker.io/blindjoe/city-gifs:1.2.0";
    ports = [ "127.0.0.1:3070:80" ];
    extraOptions = [
      "--read-only"
      "--tmpfs=/run:rw,mode=1777"
      "--tmpfs=/var/cache/nginx:rw,mode=1777"
      "--tmpfs=/tmp:rw,mode=1777"
      "--user=101:101"
      # Docker lets any user bind ports below 1024 inside a container; Podman
      # does not, and nginx here listens on 80 as uid 101.
      "--sysctl=net.ipv4.ip_unprivileged_port_start=0"
      "--security-opt=no-new-privileges:true"
      "--cap-drop=ALL"
      "--memory=512m"
      "--cpus=1"
    ];
  };
}
